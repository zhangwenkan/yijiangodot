"""Portable RenderDoc 1.47 evidence collection. Inputs are read-only."""
import sys
sys.dont_write_bytecode = True
import json, math, os, time, traceback
from pathlib import Path
# qrenderdoc may execute --py without adding the script directory to sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import renderdoc as rd
from probe_common import absolute_path as bounded, file_sha, sha, js, run_entry

def fval(x):
    x = float(x)
    return x if math.isfinite(x) else ('NaN' if math.isnan(x) else ('+Infinity' if x > 0 else '-Infinity'))
def obj(value, depth=0):
    if value is None or isinstance(value, (str, bool, int)): return value
    if isinstance(value, float): return fval(value)
    if depth > 6: return str(value)
    if isinstance(value, (list, tuple)) or (hasattr(value,'__len__') and hasattr(value,'__getitem__')):
        return [obj(x, depth+1) for x in value]
    if type(value).__name__ == 'ResourceId': return str(value)
    result = {}
    for key in dir(value):
        if key.startswith('_') or key in ('this', 'thisown'): continue
        try: v = getattr(value, key)
        except Exception: continue
        if callable(v): continue
        result[key] = obj(v, depth+1)
    return result or str(value)
def var(v):
    n = min(16, max(0, int(v.rows)*int(v.columns)))
    return dict(name=str(v.name), type=str(v.type), rows=int(v.rows), columns=int(v.columns),
                f32=[fval(x) for x in v.value.f32v[:n]], u32=[int(x) for x in v.value.u32v[:n]],
                members=[var(x) for x in v.members])
def state(s):
    return dict(step_index=int(s.stepIndex), next_instruction=int(s.nextInstruction), flags=str(s.flags),
                changes=[dict(before=var(c.before), after=var(c.after)) for c in s.changes])
def tex(t):
    return dict(resource=str(t.resourceId), width=int(t.width), height=int(t.height),
                depth=int(t.depth), arraysize=int(t.arraysize), mips=int(t.mips),
                samples=int(t.msSamp), format=str(t.format.Name()), byte_size=int(t.byteSize))
def subresource(d):
    sub=rd.Subresource(); sub.mip=int(d.firstMip); sub.slice=int(d.firstSlice); sub.sample=0; return sub
def execute(config, out):
    if not str(rd.GetVersionString()).startswith('1.47'): raise ValueError('RenderDoc 1.47 required')
    capture_path=bounded(config['capture']); digest=file_sha(capture_path)
    if digest != config['capture_sha256']: raise ValueError('Capture SHA mismatch')
    eid=int(config['event_id']); points=config.get('points', [])
    if not 0 < eid < 1000000 or len(points)>8: raise ValueError('Configured event/point bound exceeded')
    status=dict(status='running', scope='Offline replay and simulated shader debugging; not live or Godot equivalence.',
        capture=dict(path=str(capture_path), sha256=digest), event_id=eid, config=config,
        renderdoc_version=str(rd.GetVersionString()), points=[])
    js(out/'status.json', status)
    cap=rd.OpenCaptureFile(); controller=None
    try:
        result=cap.OpenFile(str(capture_path), '', None)
        if result != rd.ResultCode.Succeeded: raise RuntimeError('OpenFile: '+str(result))
        result,controller=cap.OpenCapture(rd.ReplayOptions(),None)
        if result != rd.ResultCode.Succeeded or controller is None: raise RuntimeError('OpenCapture: '+str(result))
        controller.SetFrameEvent(eid,True); pipe=controller.GetPipelineState()
        refl=pipe.GetShaderReflection(rd.ShaderStage.Pixel); actual=sha(bytes(refl.rawBytes))
        if actual != config['pixel_shader_sha256']: raise ValueError('Pixel shader SHA mismatch')
        status['pixel_shader_sha256']=actual
        textures={str(t.resourceId):t for t in controller.GetTextures()}
        targets=list(pipe.GetOutputTargets())
        if not targets or str(targets[0].resource) not in textures: raise ValueError('Missing color target')
        target=targets[0]; info=tex(textures[str(target.resource)])
        if info['samples'] != 1 or info['byte_size']>64*1024*1024: raise ValueError('Target exceeds readback contract')
        sub=subresource(target)
        status['target']=info; status['target_descriptor']=obj(target)
        status['viewport']=obj(pipe.GetViewport(0))
        status['samplers']=obj(list(pipe.GetSamplers(rd.ShaderStage.Pixel,False)))
        status['output_merger']=obj(controller.GetD3D11PipelineState().outputMerger)
        blend=controller.GetD3D11PipelineState().outputMerger.blendState.blends[0]
        status['blend0']=dict(enabled=bool(blend.enabled),write_mask=int(blend.writeMask),
            color=dict(source=str(blend.colorBlend.source),destination=str(blend.colorBlend.destination),operation=str(blend.colorBlend.operation)),
            alpha=dict(source=str(blend.alphaBlend.source),destination=str(blend.alphaBlend.destination),operation=str(blend.alphaBlend.operation)))
        status['input_resources']=obj(list(pipe.GetReadOnlyResources(rd.ShaderStage.Pixel,False)))
        raw=bytes(controller.GetTextureData(target.resource,sub)); (out/'target-after.bin').write_bytes(raw)
        status['target_after']=dict(file='target-after.bin',bytes=len(raw),sha256=sha(raw))
        for p in points:
            if len(p)!=2 or not 0<=int(p[0])<info['width'] or not 0<=int(p[1])<info['height']:
                raise ValueError('Point outside target')
        status['gpu_after']=[dict(x=int(x),y=int(y),rgba=[fval(z) for z in controller.PickPixel(target.resource,int(x),int(y),sub,rd.CompType.Typeless).floatValue]) for x,y in points]
        controller.SetFrameEvent(eid-1,True)
        raw=bytes(controller.GetTextureData(target.resource,sub)); (out/'target-before.bin').write_bytes(raw)
        status['target_before']=dict(file='target-before.bin',bytes=len(raw),sha256=sha(raw))
        status['gpu_before']=[dict(x=int(x),y=int(y),rgba=[fval(z) for z in controller.PickPixel(target.resource,int(x),int(y),sub,rd.CompType.Typeless).floatValue]) for x,y in points]
        js(out/'status.json',status)
        started=time.monotonic()
        for x,y in points:
            controller.SetFrameEvent(eid,True)
            trace=None; record=dict(x=int(x), y=int(y), complete=False, states=[])
            path=out/('pixel-%04d-%04d.json'%(x,y))
            try:
                trace=controller.DebugPixel(int(x),int(y),rd.DebugPixelInputs())
                record['valid']=trace is not None and trace.debugger is not None
                if not record['valid']: raise RuntimeError('No fragment trace at configured pixel')
                record['inputs']=[var(v) for v in trace.inputs]
                record['constant_blocks']=[var(v) for v in trace.constantBlocks]
                js(path,record)
                for batch in range(64):
                    if time.monotonic()-started > 120: raise RuntimeError('Debug time bound exceeded')
                    states=list(controller.ContinueDebug(trace.debugger))
                    if not states: record['complete']=True; break
                    record['states'].extend(state(s) for s in states)
                    if len(record['states'])>5000: raise RuntimeError('Debug state bound exceeded')
                    js(path,record)
                if not record['complete']: raise RuntimeError('Debug batch bound exceeded')
            finally:
                try: js(path,record)
                finally:
                    if trace is not None: controller.FreeTrace(trace)
            status['points'].append(dict(x=x,y=y,file=path.name,sha256=file_sha(path),states=len(record['states']),complete=record['complete']))
            js(out/'status.json',status)
        controller.SetFrameEvent(eid,True)
        raw=bytes(controller.GetTextureData(target.resource,sub)); (out/'target-restored.bin').write_bytes(raw)
        status['target_restored']=dict(file='target-restored.bin',bytes=len(raw),sha256=sha(raw))
        status['target_repeat_exact']=status['target_after']['sha256']==status['target_restored']['sha256']
        if not status['target_repeat_exact']: raise RuntimeError('Replay target changed after debug')
        status['capture_sha256_after']=file_sha(capture_path)
        status['strict_validation_failures']=[]
        if status['capture_sha256_after'] != digest: status['strict_validation_failures'].append('Capture changed')
        status['strict_validation_passed']=status['target_repeat_exact'] and not status['strict_validation_failures']
        status['status']='evidence_collected'; js(out/'status.json',status)
    finally:
        try:
            if controller is not None: controller.Shutdown()
        finally: cap.Shutdown()


def main():
    return run_entry(execute, __file__)


if __name__ == '__main__':
    raise SystemExit(main())
