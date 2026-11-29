"""Portable CPU audit of archived frozen captures; no renderer. Packaged adaptation has separate CPU validation and inherits no GPU-run claim."""
from pathlib import Path
import argparse, hashlib, io, json, re, struct
import numpy as np
from PIL import Image

COLORS = ['coral_mask', *['foam_'+str(i) for i in range(1,5)], 'distortion_1','distortion_2', *['water_'+str(i) for i in range(1,5)]]
NORMALS = ['waves_2_normal','waves_1_normal','water_4_normal','water_3_normal','water_2_normal','water_1_normal']
STAGES = ['00-original-cap','01-baseline-8x','02-candidate-8x','03-restored-8x','04-final-original-cap']
VIEWS = ['harbor-default','harbor-route-nearby']

def sha(data): return hashlib.sha256(data).hexdigest()
def valid_sha(value): return isinstance(value,str) and re.fullmatch('[0-9a-f]{64}',value) is not None
def hash_map(value): return isinstance(value,dict) and bool(value) and all(isinstance(k,str) and k and valid_sha(v) for k,v in value.items())
def diff(a,b):
    delta=np.abs(a.astype(np.float64)-b.astype(np.float64))
    mask=np.any(delta!=0,axis=-1) if delta.ndim==3 else delta!=0
    ys,xs=np.nonzero(mask)
    return {'pixels':int(mask.sum()),'components':int(np.count_nonzero(delta)), 'max':float(delta.max(initial=0)), 'mean':float(delta.mean()), 'bbox':[int(xs.min()),int(ys.min()),int(xs.max()),int(ys.max())] if xs.size else None}

def review_camera_restore(report, file, check):
    """Audit only the four proven mutable serialization lines, never images.

    water_accumulation_pass.gd builds last_frame from each rendered camera and
    uploads it. restore_frozen_state restores the camera and serializes without
    an intervening render. Therefore this validates the last rendered cache,
    not a new rendered frame after camera restoration.
    """
    result={'scope':'Exactly four known mutable Compositor serialization lines. No additional post-camera-restore rendered frame was captured. Runtime/image failure verdicts remain unchanged.'}
    start=len(report.get('failures',[]))
    try:
        before=report['camera_before'];after=report['camera_after_restore']
        if not isinstance(before,dict) or not before or not isinstance(after,dict) or not after:
            raise ValueError('Missing camera snapshots')
        check({k:v for k,v in before.items() if k!='compositor'}=={k:v for k,v in after.items() if k!='compositor'},'camera all non-Compositor fields exact')
        a=before['compositor'];b=after['compositor']
        check({k:v for k,v in a.items() if k!='value'}=={k:v for k,v in b.items() if k!='value'},'camera Compositor identity/type/path exact')
        av=a['value'];bv=b['value'];al=av.splitlines();bl=bv.splitlines()
        if not isinstance(av,str) or not isinstance(bv,str): raise ValueError('Missing serialized Compositor')
        changed=[i+1 for i,(x,y) in enumerate(zip(al,bl)) if x!=y]
        check(len(al)==len(bl) and len(changed)==4,'camera exactly four changed Compositor lines')
        frame_pattern=r'"last_frame":PackedByteArray\(([^)]*)\)'
        def get_frame(text):
            matches=re.findall(frame_pattern,text)
            if len(matches)!=1: raise ValueError('Expected exactly one Water last_frame cache')
            data=bytes(map(int,matches[0].split(',')))
            if len(data)!=432: raise ValueError('Expected 432-byte Water last_frame')
            return data
        af=get_frame(av);bf=get_frame(bv)
        byte_offsets=[i for i,(x,y) in enumerate(zip(af,bf)) if x!=y]
        float_offsets=[i for i in range(0,432,4) if af[i:i+4]!=bf[i:i+4]]
        check(byte_offsets==[176,177,178,180,181,182,184,185,186,240,241,242,248,249,250] and float_offsets==[176,180,184,240,248],'camera Water cache only five known translation floats change')
        scripts=['res://source_hdr_dof_candidate/source_hdr_dof_effect.gd','res://source_separate_translucency/separate_effect.gd','res://source_atmosphere_candidate/source_atmosphere_effect.gd']
        def counter_rows(text):
            rows=[]
            for match in re.finditer(r'"frames": (\d+)',text):
                owners=list(re.finditer(r'"script":Resource\([^\n]*?"(res://[^\"]+)"\)',text[:match.start()]))
                if not owners: raise ValueError('Counter has no effect script')
                rows.append({'script':owners[-1].group(1),'frames':int(match.group(1))})
            return rows
        ca=counter_rows(av);cb=counter_rows(bv)
        check([r['script'] for r in ca]==scripts and [r['script'] for r in cb]==scripts,'camera exactly three known effect counters')
        check(len(ca)==len(cb)==3 and all(r['frames']==30 for r in ca) and all(r['frames']==291 for r in cb),'camera recorded effect counters exactly 30 to 291')
        def normalize(text):
            text=re.sub(frame_pattern,'"last_frame":<independently reviewed>',text)
            return re.sub(r'"frames": \d+','"frames":<independently reviewed>',text)
        na=normalize(av);nb=normalize(bv)
        check(na==nb,'camera all remaining complete Compositor content exact')
        correspondence=[]
        for capture,expected,label in [(report['captures'][0],af,'harbor-default-00-original-cap'),(report['captures'][-1],bf,'harbor-route-nearby-04-final-original-cap-repeat')]:
            prefix='camera cache '+label
            check(capture['label']==label,prefix+' correct first/last capture')
            state_bytes=file(capture['state']['file']);ubo=file(capture['ubo_file'])
            check(sha(state_bytes)==capture['state']['sha256'] and sha(ubo)==capture['ubo_sha256'],prefix+' actual state and GPU UBO SHA')
            state=json.loads(state_bytes)
            check(get_frame(state['camera']['compositor']['value'])==expected,prefix+' all 432 bytes match actual capture state')
            check(len(ubo)==5696,prefix+' audited GPU UBO length')
            def compact(offset):
                values=struct.unpack_from('<16f',expected,offset)
                return struct.pack('<12f',*(values[i] for i in [0,4,8,12,1,5,9,13,2,6,10,14]))
            matrix_checks={
                'projection_0_64':expected[0:64]==ubo[0:64],
                'inverse_projection_64_128':expected[64:128]==ubo[64:128],
                'view_to_world_compact_128_176':compact(192)==ubo[128:176],
                'world_to_view_compact_176_224':compact(128)==ubo[176:224],
                'view_to_world_full_512_576':expected[192:256]==ubo[512:576],
            }
            for name,ok in matrix_checks.items(): check(ok,prefix+' exact captured GPU '+name)
            correspondence.append({'capture':label,'state_sha256':sha(state_bytes),'scene_ubo_sha256':sha(ubo),'frame_cache_sha256':sha(expected),'camera_transform':state['camera_transform'],'camera_origin':list(struct.unpack_from('<3f',expected,240)),'gpu_matrix_exact_checks':matrix_checks})
        result.update(changed_lines_1_based=changed,changed_byte_offsets=byte_offsets,changed_float_offsets=float_offsets,counters_before=ca,counters_after=cb,normalized_compositor_sha256=sha(na.encode()),compositor_sha256_before=sha(av.encode()),compositor_sha256_after=sha(bv.encode()),compositor_instance_id_before=a.get('instance_id'),compositor_instance_id_after=b.get('instance_id'),capture_correspondence=correspondence)
    except (KeyError,TypeError,ValueError,IndexError,struct.error) as exc:
        check(False,'camera structured evidence is complete: '+str(exc))
        result['error']=str(exc)
    check(len(report.get('failures',[]))==start,'camera review preserves runtime failure list')
    return result

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--project',type=Path,required=True,help='Project or exact preserved baseline project')
    parser.add_argument('--source-map',type=Path,help='Optional JSON map of recorded source keys to relocated exact files; SHA checks are never bypassed')
    args=parser.parse_args()
    root=args.input.resolve(strict=True);out=args.output.resolve();project=args.project.resolve(strict=True)
    if out.exists() or any(out.is_relative_to(p) or p.is_relative_to(out) for p in [root,project,Path(__file__).resolve().parent]):
        parser.error('Output must be fresh and disjoint from capture input, project and tools')
    source_map=json.loads(args.source_map.read_text(encoding='utf-8-sig')) if args.source_map else {}
    if not isinstance(source_map,dict) or not all(isinstance(k,str) and isinstance(v,str) for k,v in source_map.items()):
        parser.error('--source-map must be a JSON object of recorded-key to file-path strings')
    def source_path(name):
        if name in source_map:
            mapped=Path(source_map[name])
            return mapped if mapped.is_absolute() else args.source_map.resolve().parent/mapped
        return project/name[6:] if name.startswith('res://') else Path(name)
    checks=[];failures=[]
    def check(value,message):
        ok=bool(value);checks.append({'check':message,'passed':ok})
        if not ok: failures.append(message)
    def file(name):
        path=(root/name).resolve(strict=True)
        assert path.is_relative_to(root)
        return path.read_bytes()
    raw=file('water-sampler-report.json');report=json.loads(raw)
    check(report.get('schema')=='water_sampler_isolated_v1','report schema')
    check(report.get('status')=='evidence_collected','collection completed')
    before=report.get('source_hashes_before');after=report.get('source_hashes_after')
    check(hash_map(before) and hash_map(after),'complete nonempty source hash maps')
    check(hash_map(before) and before==after,'sources preserved across runtime')
    if hash_map(before):
        for name,digest in before.items():
            path=source_path(name)
            check(path.is_file() and sha(path.read_bytes())==digest,'current input hash '+name)
    check(report.get('no_owner_install') is True,'no new shader owner')
    check(report.get('owner_before_pause')==report.get('owner_after_restore') and isinstance(report.get('owner_before_pause'),dict) and bool(report['owner_before_pause']),'owner fully restored')
    check(report.get('viewport_before')==report.get('viewport_after_restore') and isinstance(report.get('viewport_before'),dict) and bool(report['viewport_before']),'viewport restored')
    camera_evidence=review_camera_restore(report,file,check)
    check(report.get('shutdown',{}).get('status')=='restored','renderer restored and shut down')
    original=file('original-assembled-water.gdshader');candidate=file('candidate-assembled-water.gdshader')
    edit=report.get('shader_edit',{})
    check(sha(original)==edit.get('original_sha256') and sha(candidate)==edit.get('candidate_sha256'),'actual shader file hashes')
    expected=original.decode('utf8')
    for name in NORMALS+COLORS:
        hint='hint_normal' if name in NORMALS else 'source_color'
        old=f'uniform sampler2D {name} : {hint}, repeat_enable;'
        new=f'uniform sampler2D {name} : {hint}, repeat_enable, filter_linear_mipmap_anisotropic;'
        check(expected.count(old)==1,'single expected declaration '+name)
        expected=expected.replace(old,new)
    check(expected.encode('utf8')==candidate,'only 17 permitted sampler declarations change')
    materials_before=json.loads(file('all-materials-before.json'));materials_after=json.loads(file('all-materials-after-restore.json'))
    check(bool(materials_before.get('materials')) and materials_before==materials_after,'all recorded material state restored')
    check(materials_before.get('count')==report.get('inventory',{}).get('material_count'),'full material inventory count')
    textures=report.get('textures',[])
    check(len(textures)==17 and {r.get('parameter') for r in textures}==set(NORMALS+COLORS),'17 unique source texture bindings')
    for texture in textures:
        name=texture['parameter'];path=texture.get('texture',{}).get('path','')
        check(path.startswith('res://') and path.endswith('_native.dds'),name+' native DDS binding')
        data=source_path(path).read_bytes() if path.startswith('res://') else b''
        check(len(data)>128 and data[:4]==b'DDS ',name+' DDS container')
        check(sha(data)==texture.get('file_sha256'),name+' DDS file SHA')
        check(sha(data[128:])==texture.get('payload_sha256'),name+' runtime compressed payload SHA')
        check(len(data)>128 and struct.unpack_from('<I',data,28)[0]==texture.get('mip_count_including_base'),name+' mip chain count')
        if name in COLORS: check(texture.get('format')==17 and texture.get('mip_count_including_base')==11,name+' BC1 11-level format')
    rows=report.get('captures',[]);loaded={}
    labels={v+'-'+s+suffix for v in VIEWS for s in STAGES for suffix in ['', '-repeat']}
    check(len(rows)==20 and len({r.get('label') for r in rows})==20 and {r.get('label') for r in rows}==labels,'20 unique complete captures')
    original_cap=report['viewport_before']['anisotropic_filtering_level']
    base_water=None;owner_control=None;clock=None
    for row in rows:
        label=row['label'];w=int(row['width']);h=int(row['height'])
        buffers={}
        for field,key in [('hdr_file','hdr_sha256'),('depth_file','depth_sha256'),('ubo_file','ubo_sha256'),('png_file','png_file_sha256')]:
            data=file(row[field]);buffers[field]=data
            check(valid_sha(row.get(key)) and sha(data)==row.get(key),label+' '+field+' SHA')
        check((w,h)==(1280,720),label+' extent')
        check(len(buffers['hdr_file'])==w*h*8 and len(buffers['depth_file'])==w*h*4 and len(buffers['ubo_file'])==5696,label+' raw sizes')
        hdr=np.frombuffer(buffers['hdr_file'],dtype='<f2').reshape(h,w,4)
        depth=np.frombuffer(buffers['depth_file'],dtype='<f4').reshape(h,w)
        png_image=Image.open(io.BytesIO(buffers['png_file']));png=np.array(png_image.convert('RGBA'))
        check(sha(png_image.tobytes())==row.get('png_pixels_sha256'),label+' decoded PNG pixel SHA')
        check(png.shape==(h,w,4) and np.isfinite(hdr).all() and np.isfinite(depth).all(),label+' finite HDR/depth and PNG dimensions')
        state_bytes=file(row['state']['file']);check(sha(state_bytes)==row['state']['sha256'],label+' state SHA')
        state=json.loads(state_bytes);is_candidate='02-candidate-8x' in label
        cap=3 if any(s in label for s in STAGES[1:4]) else original_cap
        check(state.get('viewport_filters',{}).get('anisotropic_filtering_level')==cap and row.get('viewport_anisotropy_enum')==cap,label+' expected viewport cap')
        expected_filters=dict(report['viewport_before'],anisotropic_filtering_level=cap)
        check(state['viewport_filters']==expected_filters and state['project_filters']==report['project_filters_before'],label+' other filtering unchanged')
        check(state.get('engine_time_scale')==0 and state.get('scene_process_mode')==4,label+' frozen scene')
        owner=state['owner'];check(owner['control']['is_processing'] is False and owner['control']['process_mode']==4,label+' owner paused')
        if owner_control is None: owner_control=owner['control']
        check(owner['control']==owner_control,label+' paused owner controls preserved')
        check(state.get('temporary_water_shader_override') is is_candidate and owner.get('temporary_water_shader_override') is is_candidate,label+' expected temporary override')
        check(owner.get('owner_errors')==(['later shader owner must restore first'] if is_candidate else []),label+' expected owner diagnostics')
        water=state['water'];check(water['shader_sha256']==sha(candidate if is_candidate else original),label+' exact shader')
        if base_water is None: base_water=water
        check(water['uniforms']==base_water['uniforms'] and water['material_id']==base_water['material_id'] and water['priority']==base_water['priority'] and water['next_pass_id']==base_water['next_pass_id'],label+' Water material and all uniforms unchanged')
        check(state.get('material_count_checked')==materials_before.get('count'),label+' all material references checked')
        clocks=struct.unpack_from('<4f',buffers['ubo_file'],2816)+(struct.unpack_from('<f',buffers['ubo_file'],5664)[0],)
        if clock is None: clock=clocks
        check(clock==clocks and np.isfinite(clocks).all(),label+' full UBO clock and TAA stable')
        loaded[label]={'hdr':hdr,'depth':depth,'png':png,'ubo':buffers['ubo_file'],'state':state,'raw_hdr':buffers['hdr_file'],'raw_depth':buffers['depth_file'],'raw_png':png_image.tobytes()}
    pairs=[]
    for view in VIEWS:
        baseline=loaded[view+'-'+STAGES[0]]
        for label in sorted(l for l in loaded if l.startswith(view+'-')):
            check(loaded[label]['ubo']==baseline['ubo'],label+' complete UBO matches view')
            check(loaded[label]['state']['camera_transform']==baseline['state']['camera_transform'],label+' camera transform matches view')
        controls=[(s,s+'-repeat',True,True) for s in STAGES]+[(STAGES[1],STAGES[3]+suffix,True,True) for suffix in ['', '-repeat']]+[(STAGES[0],STAGES[4]+suffix,True,True) for suffix in ['', '-repeat']]
        effects=[(STAGES[0],STAGES[1],False,False),(STAGES[1],STAGES[2],False,True)]
        for a,b,strict,depth_exact in controls+effects:
            left=loaded[view+'-'+a];right=loaded[view+'-'+b]
            diffs={k:diff(left[k],right[k]) for k in ['hdr','png','depth']}
            if strict: check(left['raw_hdr']==right['raw_hdr'] and left['raw_png']==right['raw_png'],view+' '+a+'/'+b+' full image bytes exact')
            if depth_exact: check(left['raw_depth']==right['raw_depth'],view+' '+a+'/'+b+' same-cap depth bytes exact')
            pairs.append({'view':view,'a':a,'b':b,'strict':strict,**diffs})
    check(isinstance(report.get('failures'),list) and type(report.get('strict_validation_passed')) is bool and report['strict_validation_passed']==(not report['failures']),'strict flag agrees with failures')
    result={'schema':'water_sampler_cpu_review_v2','map':report.get('map'),'driver':report.get('driver'),'report_sha256':sha(raw),'checks':checks,'failures':failures,'runtime_failures':report.get('failures'),'runtime_strict_passed':report.get('strict_validation_passed') is True,'passed':not failures and report.get('strict_validation_passed') is True,'pairs':pairs,'camera_restore_evidence':camera_evidence,'scope':'Separate cap-only and Water17 sampler effects. Camera Resource serialization is checked with exactly three known frame counters and one last-rendered Water frame cache reviewed separately against actual capture state and GPU Scene UBO. Camera restoration was not followed by an additional rendered capture. No image-repeat failure waiver, material-ID mask, native equality, performance or art acceptance claim.'}
    out.mkdir(parents=True,exist_ok=False);(out/'audit.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf8')
    print(json.dumps({'output':str(out/'audit.json'),'passed':result['passed'],'checks':len(checks),'failures':failures,'runtime_failures':result['runtime_failures'],'effects':[p for p in pairs if not p['strict']]},ensure_ascii=False,indent=2))
    return 0 if result['passed'] else 1

if __name__=='__main__':
    raise SystemExit(main())
