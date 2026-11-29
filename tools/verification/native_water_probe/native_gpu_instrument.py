"""Portable reversible GPU prefix diagnostics; strict failure exits nonzero."""
import sys
sys.dont_write_bytecode = True
import json, os, time, traceback
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import renderdoc as rd
from probe_common import absolute_path as bounded, file_sha, sha, js, run_entry
from native_pixel_debug import obj, tex, subresource, fval

def execute(config,out):
    capture_path=bounded(config['capture']); capture_sha=file_sha(capture_path)
    if capture_sha!=config['capture_sha256']: raise ValueError('Capture SHA mismatch')
    if not str(rd.GetVersionString()).startswith('1.47'): raise ValueError('RenderDoc 1.47 required')
    patches=config.get('patches',[])
    if len(patches)>10: raise ValueError('Too many diagnostic variants')
    validated=[]
    for patch in patches:
        path=bounded(patch['path']); raw=path.read_bytes()
        if sha(raw)!=patch['sha256']: raise ValueError('Patch SHA mismatch')
        if not patch['name'].replace('-','').replace('_','').isalnum(): raise ValueError('Unsafe patch name')
        validated.append((patch,raw))
    eid=int(config['event_id']); points=config['points']
    status=dict(status='running',config=config,capture_sha256=capture_sha,
        renderdoc_version=str(rd.GetVersionString()),variants=[],strict_validation_failures=[],
        scope='Replayed native GPU diagnostics. Completion is not strict validation: inspect strict_validation_passed. Not live game or production Godot.')
    import native_pixel_debug as helper
    status['helper_sha256']=file_sha(Path(helper.__file__))
    js(out/'status.json',status)
    cap=rd.OpenCaptureFile(); ctl=None; original_id=None; created=None; installed=False
    try:
        code=cap.OpenFile(str(capture_path),'',None)
        if code!=rd.ResultCode.Succeeded: raise RuntimeError('OpenFile: '+str(code))
        code,ctl=cap.OpenCapture(rd.ReplayOptions(),None)
        if code!=rd.ResultCode.Succeeded or ctl is None: raise RuntimeError('OpenCapture: '+str(code))
        ctl.SetFrameEvent(eid,True); pipe=ctl.GetPipelineState()
        original_id=pipe.GetShader(rd.ShaderStage.Pixel)
        source=bytes(pipe.GetShaderReflection(rd.ShaderStage.Pixel).rawBytes)
        if sha(source)!=config['pixel_shader_sha256']: raise ValueError('Original PS SHA mismatch')
        encodings=list(ctl.GetTargetShaderEncodings());status['target_encodings']=[str(x) for x in encodings]
        if rd.ShaderEncoding.DXBC not in encodings: raise ValueError('Replay backend does not support raw DXBC')
        descriptor=pipe.GetOutputTargets()[0]
        textures={str(t.resourceId):t for t in ctl.GetTextures()}
        info=tex(textures[str(descriptor.resource)]);sub=subresource(descriptor)
        if info['samples']!=1 or info['byte_size']>64*1024*1024: raise ValueError('Target bound')
        if len(points)>8 or any(not 0<=x<info['width'] or not 0<=y<info['height'] for x,y in points): raise ValueError('Point bound')
        status['target']=info; status['original_shader']=str(original_id)
        status['viewport']=obj(pipe.GetViewport(0))
        status['samplers']=obj(list(pipe.GetSamplers(rd.ShaderStage.Pixel,False)))
        status['sampler_bindings']=[dict(index=i,name=str(s.name),slot=int(s.fixedBindNumber),set=int(s.fixedBindSetOrSpace)) for i,s in enumerate(pipe.GetShaderReflection(rd.ShaderStage.Pixel).samplers)]
        status['output_merger']=obj(ctl.GetD3D11PipelineState().outputMerger)
        baseline=bytes(ctl.GetTextureData(descriptor.resource,sub)); (out/'cold-target.bin').write_bytes(baseline)
        status['baseline_settle']=[dict(step=0,sha256=sha(baseline))]
        stable_pairs=0
        for settle in range(1,6):
            ctl.SetFrameEvent(eid,True);current=bytes(ctl.GetTextureData(descriptor.resource,sub))
            same=current==baseline
            status['baseline_settle'].append(dict(step=settle,sha256=sha(current),exact_previous=same))
            stable_pairs=stable_pairs+1 if same else 0
            baseline=current
            if stable_pairs>=2: break
        if stable_pairs<2: status['strict_validation_failures'].append('Unmodified GPU target did not stabilize in preflight')
        (out/'baseline.bin').write_bytes(baseline)
        status['baseline_sha256']=sha(baseline)
        status['baseline_pixels']=[dict(x=x,y=y,rgba=[fval(v) for v in ctl.PickPixel(descriptor.resource,x,y,sub,rd.CompType.Typeless).floatValue]) for x,y in points]
        ctl.SetFrameEvent(eid-1,True);predraw=bytes(ctl.GetTextureData(descriptor.resource,sub))
        status['predraw_settle']=[dict(step=0,sha256=sha(predraw))]
        stable_pairs=0
        for settle in range(1,6):
            ctl.SetFrameEvent(eid-1,True);current=bytes(ctl.GetTextureData(descriptor.resource,sub))
            same=current==predraw
            status['predraw_settle'].append(dict(step=settle,sha256=sha(current),exact_previous=same))
            stable_pairs=stable_pairs+1 if same else 0
            predraw=current
            if stable_pairs>=2: break
        if stable_pairs<2: status['strict_validation_failures'].append('Unmodified predraw target did not stabilize in preflight')
        (out/'baseline-predraw.bin').write_bytes(predraw);status['predraw_sha256']=sha(predraw)
        ctl.SetFrameEvent(eid,True)
        if bytes(ctl.GetTextureData(descriptor.resource,sub))!=baseline: status['strict_validation_failures'].append('Unmodified before/after replay not stable')
        js(out/'status.json',status)
        if config.get('pixel_history',False):
            # Bounded by the outer watchdog; current frame event limits the replay.
            x,y=points[0]
            history=list(ctl.PixelHistory(descriptor.resource,x,y,sub,rd.CompType.Typeless))
            js(out/'pixel-history.json',dict(x=x,y=y,entries=obj(history),target_event=eid))
            status['pixel_history_entries']=len(history)
        variants=[(dict(name='identity-control',sha256=sha(source)),source)]+validated
        for patch,raw in variants:
            row=dict(name=patch['name'],expected_shader_sha256=sha(raw),state='building')
            status['variants'].append(row);js(out/'status.json',status)
            created,message=ctl.BuildTargetShader('main',rd.ShaderEncoding.DXBC,raw,rd.ShaderCompileFlags(),rd.ShaderStage.Pixel)
            row['build_message']=str(message);row['replacement_resource']=str(created)
            if created==rd.ResourceId.Null(): raise RuntimeError('BuildTargetShader failed: '+str(message))
            try:
                installed=True;ctl.ReplaceResource(original_id,created)
                ctl.SetFrameEvent(eid-1,True);candidate_pre=bytes(ctl.GetTextureData(descriptor.resource,sub))
                (out/(patch['name']+'-predraw.bin')).write_bytes(candidate_pre)
                row['predraw_sha256']=sha(candidate_pre);row['predraw_unchanged']=candidate_pre==predraw
                if candidate_pre!=predraw: status['strict_validation_failures'].append(patch['name']+': predraw mismatch')
                ctl.SetFrameEvent(eid,True)
                rp=ctl.GetPipelineState();reflection=rp.GetShaderReflection(rd.ShaderStage.Pixel)
                row['observed_shader_sha256']=sha(bytes(reflection.rawBytes))
                # Some API versions expose the original resource despite replacement.
                # In that case binding is unconfirmed, so preserve evidence but fail strict checks.
                row['reflection_matches_patch']=row['observed_shader_sha256']==sha(raw)
                if not row['reflection_matches_patch']:
                    status['strict_validation_failures'].append(patch['name']+': replacement reflection hash mismatch')
                (out/(patch['name']+'-observed.asm')).write_text(ctl.DisassembleShader(rd.ResourceId.Null(),reflection,''),encoding='utf8')
                candidate=bytes(ctl.GetTextureData(descriptor.resource,sub))
                name=patch['name']+'.bin';(out/name).write_bytes(candidate)
                row.update(file=name,sha256=sha(candidate),bytes=len(candidate),matches_baseline=candidate==baseline,
                    pixels=[dict(x=x,y=y,rgba=[fval(v) for v in ctl.PickPixel(descriptor.resource,x,y,sub,rd.CompType.Typeless).floatValue]) for x,y in points])
                ctl.SetFrameEvent(eid,True);repeat=bytes(ctl.GetTextureData(descriptor.resource,sub))
                row['repeat_sha256']=sha(repeat);row['repeat_exact']=repeat==candidate
                row['repeat_pixels']=[dict(x=x,y=y,rgba=[fval(v) for v in ctl.PickPixel(descriptor.resource,x,y,sub,rd.CompType.Typeless).floatValue]) for x,y in points]
                if not row['repeat_exact']:
                    (out/(patch['name']+'-repeat.bin')).write_bytes(repeat)
                    status['strict_validation_failures'].append(patch['name']+': repeat mismatch')
                if patch['name']=='identity-control' and candidate!=baseline:
                    status['strict_validation_failures'].append(patch['name']+': identity mismatch')
            finally:
                if installed: ctl.RemoveReplacement(original_id);installed=False
                if created is not None and created!=rd.ResourceId.Null():ctl.FreeTargetResource(created);created=None
                ctl.SetFrameEvent(eid,True);restored=bytes(ctl.GetTextureData(descriptor.resource,sub))
                row['restored_sha256']=sha(restored);row['restored_exact']=restored==baseline
                row['restored_pixels']=[dict(x=x,y=y,rgba=[fval(v) for v in ctl.PickPixel(descriptor.resource,x,y,sub,rd.CompType.Typeless).floatValue]) for x,y in points]
                if restored!=baseline:
                    (out/(patch['name']+'-restored.bin')).write_bytes(restored)
                    status['strict_validation_failures'].append(patch['name']+': restore mismatch')
                row['state']='restored';js(out/'status.json',status)
        status['capture_sha256_after']=file_sha(capture_path)
        if status['capture_sha256_after']!=capture_sha: raise RuntimeError('Capture changed')
        status['strict_validation_passed']=not status['strict_validation_failures']
        status['status']='evidence_collected';js(out/'status.json',status)
    finally:
        try:
            if ctl is not None:
                try:
                    if installed: ctl.RemoveReplacement(original_id)
                finally:
                    try:
                        if created is not None and created!=rd.ResourceId.Null():ctl.FreeTargetResource(created)
                    finally: ctl.Shutdown()
        finally: cap.Shutdown()


def main():
    return run_entry(execute, __file__)


if __name__ == '__main__':
    raise SystemExit(main())
