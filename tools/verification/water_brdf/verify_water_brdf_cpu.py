"""CPU source-formula verification. No Godot/GPU/network/production writes.

The actual Godot DFG LUT has NOT been recovered. Synthetic LUT values test
identities, never assert a measured engine discrepancy.
"""
from __future__ import annotations
import argparse
import hashlib
import itertools
import json
import math
from pathlib import Path
import re
import struct

HERE = Path(__file__).resolve().parent


def inferred_root():
    return next((p for p in HERE.parents if (p/'project/project.godot').is_file() and (p/'workbench').is_dir()),None)


def f32(value):
    return struct.unpack('<f', struct.pack('<f', value))[0]


def saturate(value):
    return max(0.0, min(1.0, value))


def native_formula(f0, roughness, nov):
    r = [roughness*a+b for a,b in zip((-1,-.0275,-.572,.022), (1,.0425,1.04,-.04))]
    a = min(r[0]*r[0], 2**(-9.28*nov))*r[0]+r[1]
    ab = (-1.04*a+r[2], 1.04*a+r[3])
    return [f*ab[0]+saturate(50*f0[1])*ab[1] for f in f0]


def split_arguments(line):
    return re.split(r',\s*(?![^()]*\))', line)


def run_block(lines, registers):
    """Interpret selected DXBC float-vector instructions and swizzles in f32."""
    registers = {k:list(map(f32,v)) for k,v in registers.items()}
    axis = dict(zip('xyzw', range(4)))

    def operand(token):
        if token.startswith('l('):
            values = [f32(float(x)) for x in token[2:-1].split(',')]
            return values*4 if len(values)==1 else values
        match = re.fullmatch(r'(r\d+|cb\d+\[\d+\])(?:\.([xyzw]+))?', token)
        if not match: raise AssertionError('Unsupported source token: '+token)
        value = registers.get(match[1], [0.0]*4)
        swizzle = match[2] or 'xyzw'
        if len(swizzle)==1: swizzle *= 4
        return [value[axis[c]] for c in swizzle]

    for raw in lines:
        opcode, text = raw.strip().split(None,1)
        dst,*args = split_arguments(text)
        values = [operand(arg) for arg in args]
        result=[]
        for i in range(4):
            if opcode=='mad': value=values[0][i]*values[1][i]+values[2][i]
            elif opcode=='mul': value=values[0][i]*values[1][i]
            elif opcode=='add': value=values[0][i]+values[1][i]
            elif opcode=='exp': value=2**values[0][i]
            elif opcode=='min': value=min(values[0][i],values[1][i])
            elif opcode=='max': value=max(values[0][i],values[1][i])
            elif opcode=='mov_sat': value=saturate(values[0][i])
            else: raise AssertionError('Unsupported instruction: '+opcode)
            result.append(f32(value))
        key,mask=dst.split('.') if '.' in dst else (dst,'xyzw')
        registers.setdefault(key,[0.0]*4)
        for i in mask: registers[key][axis[i]]=result[axis[i]]
    return registers


def godot_factor(f0, metallic, dfg):
    x,y=dfg
    f90=max(metallic,min(1.0,50*f0[1]))
    return [(1+f*(1/y-1))*((f90-f)*x+f*y) for f in f0]


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project-root',type=Path,default=inferred_root(),help='Checkout containing project/ and local workbench/ source evidence')
    parser.add_argument('--candidate-dir',type=Path,default=HERE,help='Directory containing the four diagnostic sources')
    parser.add_argument('--out',type=Path,required=True,help='New JSON report path; existing files are never overwritten')
    args=parser.parse_args()
    if args.project_root is None: parser.error('--project-root is required when the checkout cannot be inferred')
    root=args.project_root.resolve()
    candidate=args.candidate_dir.resolve()
    out=args.out.resolve()
    if out.exists(): parser.error('Refusing to overwrite existing CPU report')
    if out.is_relative_to(root/'project'): parser.error('--out must not write into the runtime project/')
    asm_path=root/'workbench/reports/water/compiled/Water_Material-43996-ps_5_0.asm.txt'
    godot_path=root/'workbench/reports/lighting/sky-diffuse/godot-scene_forward_clustered.glsl'
    helper_path=root/'workbench/reports/landscape-drift-20261127/cluster-pipeline-review-v2/scene_forward_clustered_inc.glsl'
    f0_path=root/'workbench/reports/lighting/sky-diffuse/godot-scene_forward_lights_inc.glsl'
    for source in (asm_path,godot_path,helper_path,f0_path):
        if not source.is_file(): parser.error('Required local source evidence is missing: '+str(source))
    asm=asm_path.read_text(encoding='utf-8-sig').splitlines()
    block=asm[601:612]
    post=asm[676:681]
    assert len(block)==11 and block[0].startswith('mad r7.xyzw, cb0[139]')
    assert block[-1]=='mad r7.xyz, r1.xyzx, r7.xxxx, r0.wwww'
    assert post[-1].startswith('max r7.xyz')
    native_rows=[]
    colors=[(0,0,0),(.04,.04,.04),(.001,.001,.001),(.05951124,.50888133,1),(.16513219,1,.9734453),(.046665,.73791,.62396),(1,1,1)]
    max_error=0
    post_error=0
    count=0
    for roughness,nov,f0 in itertools.product([i/10 for i in range(11)],[i/32 for i in range(33)],colors):
        got=run_block(block,{'cb0[139]':[roughness]*4,'r1':[*f0,0],'r2':[0,0,0,nov]})['r7'][:3]
        expected=native_formula(f0,roughness,nov)
        error=max(abs(a-b) for a,b in zip(got,expected))
        assert error<2e-6, (roughness,nov,f0,got,expected,error)
        max_error=max(max_error,error)
        count+=1
    for f0 in colors:
        got=run_block(post,{'r1':[*f0,0]})['r7'][:3]
        expected=[max(1,.9996+.0005*v) for v in f0]
        error=max(abs(a-b) for a,b in zip(got,expected))
        assert error<5e-7
        post_error=max(post_error,error)
    helper=helper_path.read_text(encoding='utf-8-sig')
    forward=godot_path.read_text(encoding='utf-8-sig')
    f0_source=f0_path.read_text(encoding='utf-8-sig')
    assert 'vec2(NoV, 1.0 - lod)' in helper
    assert 'return 1.0 + f0 * (1.0 / env - 1.0);' in helper
    assert 'energy_compensation * ((f90 - f0) * envBRDF.x + f0 * envBRDF.y)' in forward
    assert 'half dielectric = half(0.16) * specular * specular;' in f0_source
    identity_cases=0
    for nov,dfg_x,dfg_y in itertools.product([0,.0001,.1,.3,.5,.8,1],[0,.01,.3,.9,1],[.01,.1,.5,.9,.99,1]):
        # At F0=1 and metallic1, Godot's compensation cancels DFG.y exactly.
        assert abs(godot_factor((1,1,1),1,(dfg_x,dfg_y))[2]-1)<3e-14
        assert abs(native_formula((1,1,1),0,nov)[2]-1)<3e-14
        # Actual deep-water blue1 also satisfies native green-F90 saturation.
        assert abs(godot_factor(colors[3],1,(dfg_x,dfg_y))[2]-1)<3e-14
        assert abs(native_formula(colors[3],0,nov)[2]-1)<3e-14
        identity_cases+=1
    for nov in [0,.1,.3,.5,.7,1]:
        native_rows.append({'nov':nov,'f0_deep_water':colors[3],'source_rough0_factor':native_formula(colors[3],0,nov)})
    tail=(candidate/'water_brdf_tail.gdshaderinc').read_text(encoding='utf-8')
    assert not re.search(r'\b(ALBEDO|NORMAL|ROUGHNESS|METALLIC|SPECULAR|ALPHA|FOG|DIFFUSE_LIGHT|SPECULAR_LIGHT)\s*=',tail)
    assert 'EMISSION +=' in tail and 'RADIANCE = vec4(0.0, 0.0, 0.0, 1.0)' in tail
    assert 'water_brdf_mode != 0 && audit_view == 0' in tail
    assert 'source_sh9_enabled ? source_sh9_evaluate' in tail
    result={'schema':'water_brdf_cpu_v2','passed':True,'project_root':str(root),'candidate_directory':str(candidate),
        'source_cases':count,'max_abs_source_formula_vs_f32_assembly':max_error,
        'source_post_multiplier_range_f0_0_1':[1,1.0001],'post_multiplier_max_abs_error':post_error,
        'saturated_metal_channel_identity_cases':identity_cases,'native_deep_water_examples':native_rows,
        'godot_actual_lut_recovered':False,'measured_engine_difference_percent':None,
        'conclusion':'At roughness0, F0 channel1, metallic1 and source F90=1 (green F0>=0.02, satisfied by deep Water), both BRDF paths return1 regardless of the valid Godot DFG.y. This cannot explain large overbrightness in that channel. Raw captured radiance, prefiltering, source lighting paths and postprocess remain separate hypotheses.',
        'scope':'CPU float32 selected DXBC blocks and exact algebra; not a GPU visual/fidelity pass.',
        'sources':[]}
    f0_line=next(i for i,line in enumerate(f0_source.splitlines(),1) if 'hvec3 F0(' in line)
    for path,start,end in [(asm_path,602,612),(asm_path,677,681),(asm_path,734,734),(godot_path,2246,2260),(helper_path,494,504),(f0_path,f0_line,f0_line+4)]:
        result['sources'].append({'path':str(path),'sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'lines':[start,end]})
    for name in ['source_water_brdf_adapter.gd','source_water_brdf.gdshaderinc','water_brdf_tail.gdshaderinc','verify_water_brdf.gd']:
        path=candidate/name
        result.setdefault('candidate_sha256',{})[name]=hashlib.sha256(path.read_bytes()).hexdigest()
    out.parent.mkdir(parents=True,exist_ok=True)
    with out.open('x',encoding='utf-8') as handle:
        json.dump(result,handle,indent=2,ensure_ascii=False)
    print(json.dumps({key:value for key,value in result.items() if key not in ['sources','candidate_sha256','native_deep_water_examples']},ensure_ascii=False))


if __name__=='__main__':
    main()
