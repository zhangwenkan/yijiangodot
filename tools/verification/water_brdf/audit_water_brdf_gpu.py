"""Independently audit completed PNGs and wrapper result; no Godot invocation.

Requires Pillow/numpy. Writes only a fresh output directory.
Does not trust the GPU verifier's passed boolean as proof the switch was visible.
"""
from __future__ import annotations
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import re
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE=Path(__file__).resolve().parent
CANDIDATE_FILES=['source_water_brdf_adapter.gd','source_water_brdf.gdshaderinc','water_brdf_tail.gdshaderinc','verify_water_brdf.gd']
NAMES=['00-production','00-production-repeat','01-installed-mode0',
       '02-raw-godot-dfg','02-raw-godot-dfg-repeat','03-raw-native-brdf',
       '03-raw-native-brdf-repeat','04-no-env-specular','04-no-env-specular-repeat','05-restored-production']
MODES={'mode0':'01-installed-mode0','mode1':'02-raw-godot-dfg',
       'mode2':'03-raw-native-brdf','mode3':'04-no-env-specular'}
WEIGHTS=np.array([.2126,.7152,.0722],dtype=np.float64)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def inferred_root():
    return next((p for p in HERE.parents if (p/'project/project.godot').is_file() and (p/'workbench').is_dir()),None)


def assemble_shader(original,library,tail):
    # Preserve string offsets while ignoring braces and fake functions in comments.
    clean=re.sub(r'/\*.*?\*/|//[^\n]*',lambda m: ''.join('\n' if c=='\n' else ' ' for c in m[0]),original,flags=re.S)
    function=re.search(r'void\s+fragment\s*\(\s*\)\s*\{',clean)
    if function is None: raise ValueError('Evidence shader has no ordinary fragment function')
    depth=1
    cursor=function.end()
    while cursor<len(clean) and depth:
        depth+=(clean[cursor]=='{')-(clean[cursor]=='}')
        cursor+=1
    if depth: raise ValueError('Evidence shader has unbalanced fragment braces')
    end=cursor-1
    return original[:function.start()]+library+'\n'+original[function.start():end]+tail+original[end:]


def delta(a,b):
    d=b[...,:3].astype(np.int16)-a[...,:3].astype(np.int16)
    y=d.astype(np.float64)@WEIGHTS
    ay=a[...,:3].astype(np.float64)@WEIGHTS
    by=b[...,:3].astype(np.float64)@WEIGHTS
    changed=np.any(d!=0,axis=2)
    yy,xx=np.nonzero(changed)
    return {'pixels':int(changed.size),'changed_pixels':int(changed.sum()),
        'changed_channels':int(np.count_nonzero(d)),
        'max_abs_rgb_delta':int(np.abs(d).max()),
        'mean_signed_rgb_delta':d.mean(axis=(0,1)).tolist(),
        'mean_display_y_before':float(ay.mean()),'mean_display_y_after':float(by.mean()),
        'mean_signed_display_y_delta':float(y.mean()),
        'mean_abs_display_y_delta':float(np.abs(y).mean()),
        'p95_abs_display_y_delta':float(np.percentile(np.abs(y),95)),
        'max_abs_display_y_delta':float(np.abs(y).max()),
        'changed_bbox_ltrb':None if not len(xx) else [int(xx.min()),int(yy.min()),int(xx.max()+1),int(yy.max()+1)],
        'alpha_changed_channels':int(np.count_nonzero(b[...,3]-a[...,3])) if a.shape[2]==4 else None}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input',type=Path,required=True)
    parser.add_argument('--run-result',type=Path,required=True)
    parser.add_argument('--out',type=Path,required=True)
    parser.add_argument('--project-root',type=Path,default=inferred_root(),help='Optional checkout root, used to prohibit output inside runtime project/')
    parser.add_argument('--candidate-dir',type=Path,default=HERE,help='Four diagnostic sources and fixed roi-policy.json used by the run')
    args=parser.parse_args()
    source=args.input.resolve()
    run=args.run_result.resolve()
    out=args.out.resolve()
    candidate=args.candidate_dir.resolve()
    if args.project_root and out.is_relative_to(args.project_root.resolve()/'project'):
        parser.error('--out must not write into the runtime project/')
    if out.exists(): parser.error('Refusing to overwrite existing audit output')
    out.mkdir(parents=True)
    checks=[]
    def check(name,value,detail=None):
        checks.append({'name':name,'passed':bool(value),'detail':detail})
    report_file=source/'water-brdf-report.json'
    policy_file=candidate/'roi-policy.json'
    inputs={str(p):digest(p) for p in [report_file,run,policy_file]+[source/(name+'.png') for name in NAMES]}
    report=json.loads(report_file.read_text(encoding='utf-8-sig'))
    wrapper=json.loads(run.read_text(encoding='utf-8-sig'))
    policy=json.loads(policy_file.read_text(encoding='utf-8'))
    slug=report.get('map')
    if slug not in policy['maps']: raise ValueError('Unexpected map: '+str(slug))
    rois=policy['maps'][slug]['rois']
    check('gpu_verifier_v2',report.get('schema')=='water_brdf_gpu_v2',report.get('schema'))
    before=report.get('candidate',{}).get('before_sha256',{})
    after=report.get('candidate',{}).get('after_sha256',{})
    check('exact_candidate_file_set',set(before)==set(CANDIDATE_FILES) and set(after)==set(CANDIDATE_FILES))
    for name in CANDIDATE_FILES:
        path=candidate/name
        actual=digest(path)
        inputs[str(path)]=actual
        check('candidate_before_'+name,before.get(name)==actual,actual)
        check('candidate_after_'+name,after.get(name)==actual,actual)
    check('recorded_roi_policy_sha256',report.get('roi_policy',{}).get('sha256')==inputs[str(policy_file)])
    check('recorded_roi_policy',report.get('roi_policy',{}).get('policy')==policy)
    evidence=report.get('shader_evidence',{})
    check('shader_evidence_schema',evidence.get('schema')=='water_brdf_shader_evidence_v2')
    artifacts=evidence.get('artifacts',{})
    check('shader_evidence_artifact_set',set(artifacts)=={'original_shader','assembled_shader','original_uniforms'})
    texts={}
    for key in ['original_shader','assembled_shader','original_uniforms']:
        entry=artifacts.get(key,{})
        path=Path(entry.get('path','')).resolve()
        contained=path.is_relative_to(source) and path.is_file()
        check(key+'_evidence_path',contained,str(path))
        if not contained: continue
        data=path.read_bytes()
        actual=hashlib.sha256(data).hexdigest()
        inputs[str(path)]=actual
        check(key+'_evidence_sha256',entry.get('sha256')==actual,actual)
        check(key+'_evidence_bytes',entry.get('bytes')==len(data),len(data))
        texts[key]=data.decode('utf-8')
    install=report.get('install',{})
    for key,field in [('original_shader','before_shader_sha256'),('assembled_shader','after_shader_sha256')]:
        actual=hashlib.sha256(texts.get(key,'').encode('utf-8')).hexdigest()
        check(key+'_install_sha256',actual==install.get(field),actual)
    if 'original_shader' in texts and 'assembled_shader' in texts:
        library=(candidate/'source_water_brdf.gdshaderinc').read_bytes().decode('utf-8')
        tail=(candidate/'water_brdf_tail.gdshaderinc').read_bytes().decode('utf-8')
        check('assembled_shader_matches_original_and_candidates',texts['assembled_shader']==assemble_shader(texts['original_shader'],library,tail))
    uniforms=json.loads(texts.get('original_uniforms','{}'))
    uniform_rows=uniforms.get('parameters',[])
    check('original_uniforms_schema',uniforms.get('schema')=='water_brdf_original_uniforms_v2')
    check('original_uniform_count',len(uniform_rows)==uniforms.get('count')==evidence.get('original_uniform_count')==install.get('parameters_preserved') and len(uniform_rows)>0)
    check('original_uniform_names_unique',len({row.get('name') for row in uniform_rows})==len(uniform_rows))
    check('original_uniform_shader_hash',uniforms.get('original_shader',{}).get('code_sha256')==install.get('before_shader_sha256'))
    for row in uniform_rows:
        name=row.get('name','missing')
        required={'name','uniform_metadata','material_get_shader_parameter','declared_shader_default','summary_value','summary_source','null_default_limit'}
        check('uniform_summary_fields_'+name,required<=row.keys())
        observed=row.get('material_get_shader_parameter',{})
        declared=row.get('declared_shader_default',{})
        is_nil=observed.get('variant_type')=='Nil'
        expected=declared if is_nil else observed
        check('uniform_summary_origin_'+name,row.get('summary_value')==expected and row.get('summary_source')==('declared_shader_default' if is_nil else 'material_get_shader_parameter'))
        for kind,value in [('observed',observed),('default',declared)]:
            if value.get('variant_type')=='Object':
                check('uniform_resource_path_'+name+'_'+kind,'resource_path' in value and 'class' in value and 'resource_name' in value)
    check('wrapper_exit',wrapper.get('exit')==0,wrapper.get('exit'))
    for key in ['timed_out','interrupted']: check('wrapper_'+key,wrapper.get(key) is False,wrapper.get(key))
    check('wrapper_runner_error',wrapper.get('runner_error') is None,wrapper.get('runner_error'))
    for key in ['errors','warnings']: check('wrapper_'+key,wrapper.get(key)==[],wrapper.get(key))
    check('gpu_verifier_pass',report.get('passed') is True,report.get('passed'))
    check('gpu_verifier_failures',report.get('failures')==[],report.get('failures'))
    check('forward_plus',report.get('method')=='forward_plus',report.get('method'))
    check('bound_one_water',report.get('install',{}).get('bound')==1,report.get('install',{}).get('bound'))
    check('geometry_unchanged',report.get('install',{}).get('geometry_changed') is False)
    check('shader_restored',report.get('restore',{}).get('restored')==1)
    check('restore_errors',report.get('restore',{}).get('errors')==[])
    check('controller_restored',report.get('controller_restored') is True)
    labels=[entry.get('label') for entry in report.get('captures',[])]
    check('exact_capture_labels',len(labels)==len(NAMES) and sorted(labels)==sorted(NAMES),labels)
    captured={entry['label']:entry for entry in report.get('captures',[])}
    arrays={}
    image_rows=[]
    for name in NAMES:
        path=source/(name+'.png')
        with Image.open(path) as image:
            image.load()
            check(name+'_format',image.mode in ['RGB','RGBA'],image.mode)
            check(name+'_size',list(image.size)==policy['reference_size'],list(image.size))
            pixels=hashlib.sha256(image.tobytes()).hexdigest()
            entry=captured.get(name,{})
            check(name+'_pixel_sha256',pixels==entry.get('pixels_sha256'),pixels)
            check(name+'_reported_dimensions',image.width==entry.get('width') and image.height==entry.get('height'))
            check(name+'_reported_path',Path(entry.get('png','')).resolve()==path.resolve())
            image_rows.append({'name':name,'mode':image.mode,'size':list(image.size),'pixel_sha256':pixels,'file_sha256':inputs[str(path)]})
            arrays[name]=np.array(image,copy=True)
    equality=[('00-production','00-production-repeat'),('00-production','01-installed-mode0'),
        ('02-raw-godot-dfg','02-raw-godot-dfg-repeat'),('03-raw-native-brdf','03-raw-native-brdf-repeat'),
        ('04-no-env-specular','04-no-env-specular-repeat'),('00-production','05-restored-production')]
    for a,b in equality: check(a+'_exact_'+b,np.array_equal(arrays[a],arrays[b]))
    comparisons={}
    for a,b in itertools.combinations(MODES,2):
        aa,bb=arrays[MODES[a]],arrays[MODES[b]]
        row={'direction':f'{b} minus {a}','full_image':delta(aa,bb),'rois':{}}
        for name,(left,top,right,bottom) in rois.items():
            check('roi_bounds_'+name,0<=left<right<=aa.shape[1] and 0<=top<bottom<=aa.shape[0])
            row['rois'][name]=delta(aa[top:bottom,left:right],bb[top:bottom,left:right])
        comparisons[a+'_to_'+b]=row
    controls={}
    for mode in ['mode0','mode1','mode2']:
        pair=comparisons[mode+'_to_mode3']
        total=sum(r['changed_pixels'] for r in pair['rois'].values())
        mask=np.zeros(arrays[MODES[mode]].shape[:2],dtype=bool)
        difference=np.any(arrays[MODES[mode]][...,:3]!=arrays[MODES['mode3']][...,:3],axis=2)
        for left,top,right,bottom in rois.values(): mask[top:bottom,left:right]|=difference[top:bottom,left:right]
        union=int(mask.sum())
        controls[mode]={'water_roi_changed_pixels_union':union,'water_roi_changed_pixels_sum':total,'per_roi':{k:v['changed_pixels'] for k,v in pair['rois'].items()}}
        check(mode+'_visible_reflection_positive_control',union>0,controls[mode])
        check(mode+'_runtime_visible_control_matches',report.get('visible_reflection_controls',{}).get(mode)==controls[mode],report.get('visible_reflection_controls',{}).get(mode))
    original=Image.fromarray(arrays['00-production']).convert('RGB')
    overlay=original.copy()
    draw=ImageDraw.Draw(overlay)
    for index,(name,box) in enumerate(rois.items()):
        color=['#ffeb3b','#ff7bd5'][index%2]
        draw.rectangle(box,outline=color,width=3)
        draw.text((box[0]+4,box[1]+4),name,fill=color,stroke_width=1,stroke_fill='black')
    overlay.save(out/'roi-overlay.png')
    thumb_width=640
    sheet=Image.new('RGB',(thumb_width*2,390*2),'#222222')
    canvas=ImageDraw.Draw(sheet)
    for i,(mode,name) in enumerate(MODES.items()):
        x=(i%2)*thumb_width;y=(i//2)*390
        view=Image.fromarray(arrays[name]).convert('RGB')
        view.thumbnail((640,360),Image.Resampling.LANCZOS)
        sheet.paste(view,(x,y+30))
        canvas.text((x+8,y+8),mode+' '+name,fill='white')
    sheet.save(out/'mode-contact-sheet.png')
    # One-to-one ROI strips preserve local pixels and avoid a visually misleading rescale.
    strips=[]
    for roi,box in rois.items():
        w,h=box[2]-box[0],box[3]-box[1]
        strip=Image.new('RGB',(w*4,h+44),'#222222')
        d=ImageDraw.Draw(strip)
        d.text((2,4),roi,fill='white')
        for i,(mode,name) in enumerate(MODES.items()):
            strip.paste(Image.fromarray(arrays[name]).convert('RGB').crop(box),(i*w,44))
            d.text((i*w+2,24),mode,fill='white')
        strip.save(out/(roi+'-1to1.png'))
        strips.append(str(out/(roi+'-1to1.png')))
    for path,sha in inputs.items(): check('input_unchanged_'+Path(path).name,digest(Path(path))==sha)
    failures=[row for row in checks if not row['passed']]
    summary={'schema':'water_brdf_gpu_cpu_audit_v2','passed':not failures,'map':slug,
        'check_count':len(checks),'failure_count':len(failures),'failures':failures,
        'metric_domain':policy['metric_domain'],'positive_controls':controls,
        'roi_policy':policy,'comparisons':comparisons,'images':image_rows,'checks':checks,
        'input_sha256':inputs,'limitations':[
            'Screen ROIs are selected from an independent default-camera PNG, not an actual GPU material ID mask.',
            'Visible reflection control proves nonzero water-region image effect, not source UE equivalence.',
            'Mode0/1 includes different radiance prefilter paths. Mode1/2 matches raw capture and preserves existing occlusion.',
            'Display Y difference is not HDR/linear radiance. No numerical threshold converts this into art acceptance.',
            'Finite images and exact repeats do not prove dynamic appearance or all camera viewpoints.'],
        'art_acceptance':False,'gpu_rerun':False}
    (out/'summary.json').write_text(json.dumps(summary,indent=2,ensure_ascii=False),encoding='utf-8')
    lines=[f'# Water {slug} PNG independent audit',f'Passed: {not failures}; checks: {len(checks)}; failures: {len(failures)}.',
        '',policy['metric_domain'],'','| Pair | ROI | Changed pixels | Mean signed display Y | Mean absolute display Y | Max RGB delta |',
        '|---|---|---:|---:|---:|---:|']
    for pair,row in comparisons.items():
        for roi,v in row['rois'].items():
            lines.append(f"| {pair} | {roi} | {v['changed_pixels']} | {v['mean_signed_display_y_delta']:.6f} | {v['mean_abs_display_y_delta']:.6f} | {v['max_abs_rgb_delta']} |")
    lines.extend(['','Mode0/1 also includes reflection filtering. Mode1/2 is the matched-raw-cube BRDF diagnostic. This does not compare either candidate to native UE artwork.','',
        'Positive controls: '+json.dumps(controls,ensure_ascii=False)])
    (out/'README.md').write_text('\n'.join(lines)+'\n',encoding='utf-8')
    print(json.dumps({'passed':not failures,'map':slug,'checks':len(checks),'failures':failures,'positive_controls':controls,
        'matched_cube_brdf_rois':comparisons['mode1_to_mode2']['rois']},ensure_ascii=False))
    return 0 if not failures else 1


if __name__=='__main__':
    sys.exit(main())
