"""Portable CPU-only sampler production/capture/cache audit. Path adaptation has separate CPU validation; no inherited renderer-run claim. Fresh output; exact input hashes retained."""
from pathlib import Path
import argparse
import traceback
import hashlib
import json
import math
import re
import struct

import numpy as np
from PIL import Image

BASE = None
PROJECT = None
PRODUCTION_VERIFIER = None
SOURCE_MAP = {}
SOURCE_MAP_ROOT = None
OUT = None
INPUT_JSON_HASHES = {}
CAPTURE_ROOT = None
INTEGRATED_ROOT = None
INSTALLED_ROOT = None
FACES = ["px", "nx", "py", "ny", "pz", "nz"]
NORMALS = {"waves_2_normal": "Waves_2_Normal", "waves_1_normal": "Waves_1_Normal",
           **{f"water_{i}_normal": f"Water_{i}_Normal" for i in range(1, 5)}}
CHECKS, FAILURES = [], []


def check(ok, label):
    CHECKS.append({"check": label, "passed": bool(ok)})
    if not ok:
        FAILURES.append(label)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def path(value):
    if value in SOURCE_MAP:
        mapped=Path(SOURCE_MAP[value])
        return mapped if mapped.is_absolute() else SOURCE_MAP_ROOT/mapped
    return PROJECT / value[6:] if value.startswith("res://") else Path(value)


def read_json(p):
    raw=p.read_bytes()
    INPUT_JSON_HASHES[str(p.resolve())]=sha(raw)
    return json.loads(raw)


def errors_empty(value, prefix):
    if isinstance(value, dict):
        for key, child in value.items():
            if key == "errors":
                check(child == [], prefix + "/errors empty")
            elif key == "error":
                check(child == "", prefix + "/error empty")
            else:
                errors_empty(child, prefix + "/" + key)
    elif isinstance(value, list):
        for i, child in enumerate(value):
            errors_empty(child, prefix + f"/{i}")


def run_ok(directory):
    result = read_json(directory / "run-result.json")
    check(result["exit"] == 0 and not result["timed_out"] and not result["interrupted"]
          and result["runner_error"] is None and result["errors"] == [] and result["warnings"] == [],
          directory.name + " clean process result")
    return result


def scalar_sh(cube):
    # Independent scalar quadrature at 32px, no calls to the author's integrator.
    n = 32
    coeff = np.zeros((9, 3), dtype="f8")
    points = []
    for face in range(6):
        for iy in range(n):
            v = (iy + 0.5) * 2 / n - 1
            for ix in range(n):
                u = (ix + 0.5) * 2 / n - 1
                vectors = [(1, -v, -u), (-1, -v, u), (u, 1, v), (u, -1, -v), (u, -v, 1), (-u, -v, -1)]
                gx, gy, gz = vectors[face]
                magnitude = math.sqrt(gx*gx + gy*gy + gz*gz)
                x, y, z = gx / magnitude, gz / magnitude, gy / magnitude
                basis = [.282095, -.488603*y, .488603*z, -.488603*x, 1.092548*x*y,
                         -1.092548*y*z, .315392*(3*z*z-1), -1.092548*x*z, .546274*(x*x-y*y)]
                weight = 4 / (1 + u*u + v*v) ** 1.5
                color = cube[face, iy*4:(iy+1)*4, ix*4:(ix+1)*4, :3].astype("f8").mean(axis=(0, 1))
                points.append((weight, basis, color))
    normalization = 4 * math.pi / math.fsum(item[0] for item in points)
    for weight, basis, color in points:
        for k in range(9):
            coeff[k] += color * (weight * normalization * basis[k])
    return coeff



# v2: these sources independently define the lifecycle being audited.
CONTRACT_SOURCES = {
    "scripts/original_lightfunctions.gd": "e93d922ad0acc8c49ed5f738cfa65e8deb4051bd2143140d23b24e8a891dc2bc",
    "scripts/original_environment.gd": "57a77833031c44993394d912d83304707fd64cf91c106082b96ef2ba6abc4e5c",
    "scripts/worlds.gd": "9aa98fb81bd5fad690ed15f29b3dc910843ee351a4774bdfd342cde4e66d5f6c",
    "source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd": "b67119bcf38341972132a56f9e46af3cce69ed293900260fa8c06c88b3b5ed37",
    "source_lighting_candidate/source_height_fog_adapter.gd": "e7ece3864831c4db8494730653eecc2dae42fb597a81a31bb8b42dae25965a6d",
    "sh9_candidate/source_sh9_adapter.gd": "391d98c5387824a0375c477477a7c0ec9fa45b8d7db30db73364c22bca304c07",
}
INDOOR_DELTA = {
    "source_hf_sun_scale": {"before": "1.0", "now": "0.1"},
    "source_sh9_enabled": {"before": "true", "now": "false"},
    "source_vatm_atmo_sun_color": {"before": "Vector4(30, 30, 28.6792, 1)", "now": "Vector4(30, 30, 28.6792, 0.1)"},
}


# v3 allows exactly one subsequent deployment: the audited newline-only guard.
# Historical capture/code bytes are resolved through its pinned backup, never
# by mutating old report hashes or normalizing a general historical source.
GUARD_BASELINE={}


def audit_guard_deployment():
    global GUARD_BASELINE
    directory=BASE/'deployment-guard-v1'
    candidate_dir=BASE/'shader-guard-lf-candidate-v2'
    receipt_path=directory/'receipt.json';receipt=read_json(receipt_path)
    check(receipt['status']=='deployed-hashes-verified' and len(receipt['files'])==1 and receipt['files'][0]['path']=='project/scripts/original_source_renderer.gd','v3 exact one-file guard deployment receipt')
    row=receipt['files'][0];backup=path(row['backup']).resolve()
    check(backup==directory/'original_source_renderer.gd','v3 exact guard backup path')
    before=backup.read_bytes();current=(PROJECT/'scripts/original_source_renderer.gd').read_bytes()
    check(sha(before)==row['before_sha256']=='cd9be052842c20328d094b2350e8d0d6e3a6dc2807bcd6a86920ffb0bf873672','v3 guard backup matches historical sampler renderer')
    check(sha(current)==row['after_sha256']=='23a7ffec86193c0e8242ce0a0ed26c17ce43ce37564c16ee2c64807d8f79a442' and len(current)==row['bytes']==18889,'v3 current renderer exact guard deployment bytes')
    check((candidate_dir/'original_source_renderer.before.gd').read_bytes()==before and (candidate_dir/'original_source_renderer.gd').read_bytes()==current,'v3 reviewed guard candidate and baseline byte identity')
    water=(PROJECT/'shaders/original_water_approx.gdshader').read_bytes()
    old_sha=sha(water).encode();canonical_sha=sha(water.replace(b'\r\n',b'\n')).encode()
    old=b'\t\tif FileAccess.get_sha256(path)!=source_shaders[path]: return {"error":"Recovered water shader changed; review vertex-atmosphere policy"}\n'
    new=(b'\t\tvar source_bytes := FileAccess.get_file_as_bytes(path)\n'
         b'\t\tvar source_text := source_bytes.get_string_from_utf8()\n'
         b'\t\tif source_text.to_utf8_buffer()!=source_bytes: return {"error":"Recovered water shader changed; review vertex-atmosphere policy"}\n'
         b'\t\tvar source_code := source_text.replace("\\r\\n","\\n")\n'
         b'\t\tif source_code.contains("\\r") or source_code.sha256_text()!=source_shaders[path]: return {"error":"Recovered water shader changed; review vertex-atmosphere policy"}\n')
    check(before.count(old_sha)==before.count(old)==1 and before.replace(old_sha,canonical_sha).replace(old,new)==current,'v3 only Water canonical hash and exact UTF8/CRLF guard changed')
    GUARD_BASELINE={'before':before,'current':current,'before_sha256':sha(before),'current_sha256':sha(current)}
    policy_path=candidate_dir/'policy-result.json';policy=read_json(policy_path)
    checker=(candidate_dir/'verify_shader_guard_policy.gd').read_bytes()
    check(sha(checker)=='47c1ad3a3ccac053e69d9a74459a86986204a5a340d6344f49862de594296358','v3 fixed reviewed eighteen-case guard checker SHA')
    start=current.index(b'func _vertex_atmosphere_targets(');end=current.index(b'\tvar materials: Array=[]',start);prefix=current[start:end]
    instrumented=(b'extends RefCounted\nvar fixture_bytes: Dictionary={}\nfunc read_fixture(path: String) -> PackedByteArray:\n\treturn fixture_bytes[path]\n'+prefix.replace(b'FileAccess.get_file_as_bytes(path)',b'read_fixture(path)')+b'\treturn {"accepted":true}\n')
    check(policy['schema']=='shader_guard_lf_crlf_policy_v1' and policy['passed'] is True and policy['failures']==[],'v3 guard policy success flags')
    check(policy['candidate_sha256']==sha(current) and policy['prefix_sha256']==sha(prefix) and policy['instrumented_sha256']==sha(instrumented),'v3 policy exact candidate/prefix/instrumented source identity')
    paths=['res://shaders/original_water_approx.gdshader','res://shaders/original_ocean_approx.gdshader']
    raw={name:path(name).read_bytes() for name in paths};canonical={name:blob.replace(b'\r\n',b'\n') for name,blob in raw.items()}
    hashes={name:sha(blob) for name,blob in raw.items()}
    check(policy['sources_before']==policy['sources_after']==hashes,'v3 guard policy real source hashes preserved')
    expected=[]
    def add(name,fixtures,accept,slug='wuming'):
        result={'accepted':True} if accept else {'error':'Recovered water shader changed; review vertex-atmosphere policy' if slug=='wuming' else 'Unaudited source map'}
        expected.append({'name':name,'expected_accept':accept,'fixture_sha256':{key:sha(value) for key,value in fixtures.items()},'result':result})
    add('actual-production-files',raw,True)
    for water_crlf in [False,True]:
        for ocean_crlf in [False,True]:
            variants={key:canonical[key].replace(b'\n',b'\r\n') if change else canonical[key] for key,change in zip(paths,[water_crlf,ocean_crlf])}
            add('newline-combination-water-'+('CRLF' if water_crlf else 'LF')+'-ocean-'+('CRLF' if ocean_crlf else 'LF'),variants,True)
    for name in paths:
        original=canonical[name]
        check(original.endswith(b'\n'),'v3 guard negative final-LF fixture valid '+name)
        changes={'content':original+b'// unexpected content\n','bare-CR':original+b'\r','trailing-space':original+b' ','BOM':b'\xef\xbb\xbf'+original,'missing-final-LF':original[:-1]}
        for mutation,blob in changes.items():
            fixtures=dict(canonical);fixtures[name]=blob
            add(Path(name).name+' '+mutation,fixtures,False)
    for name in paths:
        fixtures=dict(canonical);fixtures[name]+=b'\x00'
        add(Path(name).name+' appended-NUL',fixtures,False)
    add('unaudited-map',canonical,False,'other-map')
    check(len(policy['cases'])==len(expected)==18,'v3 exact eighteen guard policy cases')
    for actual,wanted in zip(policy['cases'],expected):
        check(actual==wanted,'v3 exact guard fixture bytes/result '+wanted['name'])
    check(policy['backend']=={'driver':'vulkan','method':'forward_plus'} and policy['executable_sha256']==sha(path(policy['executable']).read_bytes()),'v3 guard policy backend and executable identity')
    return {'receipt':str(receipt_path),'receipt_sha256':sha(receipt_path.read_bytes()),'before_sha256':sha(before),'after_sha256':sha(current),'policy_report':str(policy_path),'policy_report_sha256':sha(policy_path.read_bytes()),'cases':len(expected),'checker_sha256':sha(checker),'scope':'Exact single-file receipt chain; only canonical source-integrity guard changes. Old capture retains its actual historical renderer SHA; final runtime must use current source SHA. No GPU launch by this auditor.'}


def audit_restored_shader_contract():
    records=[]
    for relative, expected in CONTRACT_SOURCES.items():
        raw=(PROJECT/relative).read_bytes()
        check(sha(raw)==expected, 'v2 lifecycle source SHA '+relative)
        records.append({'path':str(PROJECT/relative),'sha256':sha(raw)})
    world=(PROJECT/'scripts/worlds.gd').read_text(encoding='utf8')
    check(world.index('environment_driver.setup(slug, world, camera)') < world.index('lightfunction_driver.setup(slug, world)') < world.index('source_renderer.setup(self, source_distortion, source_atmosphere)'), 'v2 environment then persistent lightfunction then renderer owner order')
    environment=(PROJECT/'scripts/original_environment.gd').read_text(encoding='utf8')
    water_setup=environment.split('func _setup_water()',1)[1].split('\nfunc ',1)[0]
    check('mat.shader = WATER_SHADER' in water_setup and 'source_landscape_compiled' not in water_setup, 'v2 Water starts from source shader without landscape native-F90 metadata')
    adapter=(PROJECT/'scripts/original_lightfunctions.gd').read_text(encoding='utf8')
    # Extract the literal fragment insertion and include from the pinned adapter,
    # then reproduce its pre-renderer Shader string without using a runtime hash.
    addition=json.loads(re.search(r'var addition: String=("(?:[^"\\]|\\.)*")',adapter).group(1))
    include=json.loads(re.search(r'const INCLUDE := ("(?:[^"\\]|\\.)*")',adapter).group(1))
    raw=(PROJECT/'shaders/original_water_approx.gdshader').read_bytes()
    code=raw.decode('utf8')  # Shader.code retains these CRLF bytes; do not normalize.
    check(code.count('void fragment()')==1 and 'void light()' not in code and re.search(r'render_mode[^;]*\bunshaded\b',code) is None, 'v2 Water meets lower lightfunction binding conditions')
    opening=code.index('{',code.index('void fragment()'))
    depth=1;cursor=opening+1
    while cursor<len(code) and depth:
        depth += (code[cursor]=='{')-(code[cursor]=='}')
        cursor+=1
    check(depth==0 and code.count('shader_type spatial;')==1, 'v2 unique balanced Water fragment for lower owner reconstruction')
    reconstructed=code[:cursor-1]+addition+code[cursor-1:]
    reconstructed=reconstructed.replace('shader_type spatial;','shader_type spatial;\n#include "'+include+'"\n')
    rebuilt=reconstructed.encode('utf8')
    target=OUT/'restored-water-lightfunction.gdshader';target.write_bytes(rebuilt)
    check(target.read_bytes()==rebuilt,'v2 restored lower-owner Shader artifact byte persistence')
    return {'source_files':records,'source_water_sha256':sha(raw),'restored_shader_sha256':sha(rebuilt),'restored_shader_bytes':len(rebuilt),'artifact':str(target),'fragment_addition':addition,'include':include,'scope':'Independent CPU reconstruction of persistent original_lightfunctions lower owner. Renderer shutdown restores this owner, not bare Water file. No GPU shader/descriptor replay.'}


def audit_viewport_default_probe():
    location=BASE/'production-validation/default-viewport-cap.json'
    probe=read_json(location)
    check(probe['schema']=='default_viewport_anisotropy_cap_probe_v1','v2 separate default viewport probe schema')
    keys=['enum8','project_cap','root_cap','root_cap_after','subviewport_before_tree_cap','subviewport_in_tree_cap','subviewport_after_frame_cap']
    check(all(probe[k]==3 for k in keys) and probe['all_caps_equal_project'] is True and probe['current_production_cap8_confirmed'] is True,'v2 separate root/SubViewport constructor/property caps all enum3')
    check(probe['cap_setters_called'] is False and probe['inputs_unchanged'] is True,'v2 separate viewport probe no setters and stable inputs')
    check(probe['project_sha256']==probe['project_sha256_after']==sha((PROJECT/'project.godot').read_bytes()),'v2 separate viewport probe same deployed project')
    check(probe['executable_sha256']==sha(path(probe['executable']).read_bytes()),'v2 separate viewport probe executable SHA')
    check(probe['script_sha256']==sha((BASE/'production-validation/probe_default_viewport_cap.gd').read_bytes()),'v2 separate viewport probe script SHA')
    check(probe['backend']=={'driver':'vulkan','method':'forward_plus'},'v2 separate viewport probe default Vulkan backend')
    return {'path':str(location),'sha256':sha(location.read_bytes()),'probe':probe,'scope':'Separate constructor/property default support only; not a readback during historical capture and not GPU sampler descriptors.'}


def audit_installed():
    install_root = INSTALLED_ROOT
    install_path = install_root / "data/installed-samplers-report.json"
    installed = read_json(install_path)
    process = run_ok(install_root)
    check(installed["schema"] == "water_samplers_installed_v1" and installed["passed"] is True and installed["failures"] == [], "installed final strict flag")
    check(installed.get("backend")=={"driver":"vulkan","method":"forward_plus"} and installed.get("default_production_backend") is True,"installed default production Vulkan/Forward+ backend observed")
    before, after = installed["sources_before"], installed["sources_after"]
    check(bool(before) and before == after, "installed source hashes retained during run")
    source_snapshots = []
    for name, expected in before.items():
        actual = sha(path(name).read_bytes())
        check(actual == expected, "installed source current SHA " + name)
        source_snapshots.append({"path": name, "sha256": actual})
    manifest_path = next(path(name) for name in before if name.endswith("manifest.json"))
    manifest = read_json(manifest_path)
    textures = {row["parameter"]: row for row in manifest["textures"]}
    check(len(textures) == 11, "eleven unique source candidate parameters")
    file_records = {}
    for parameter, row in textures.items():
        target = PROJECT / row["candidate_relative_path"]
        raw = target.read_bytes()
        check(sha(raw) == row["sha256"] and len(raw) == row["bytes"], parameter + " installed DDS hash and bytes")
        check(raw[:4] == b"DDS " and raw[84:88] == b"DXT1" and struct.unpack_from("<I", raw, 28)[0] == 11, parameter + " BC1 container/full mip count")
        mips = []
        for mip in row["mips"]:
            block = raw[mip["dds_offset"]:mip["dds_offset"]+mip["bytes"]]
            expected = mip.get("source_sha256", mip.get("sha256"))
            check(sha(block) == expected, parameter + f" original mip {mip['level']} bytes")
            mips.append({"level": mip["level"], "sha256": sha(block), "bytes": len(block)})
        for key in ("source_json", "source_ubulk"):
            check(sha(path(row[key]).read_bytes()) == row[key + "_sha256"], parameter + " " + key + " SHA")
        file_records[parameter] = {"path": "res://" + row["candidate_relative_path"], "sha256": sha(raw), "payload_sha256": sha(raw[128:]), "mips": mips}
    normal_records = {}
    for name, expected in installed["normal_files"].items():
        actual = sha(path(name).read_bytes())
        check(actual == expected, "normal unchanged file " + name)
        normal_records[name] = actual
    check(len(normal_records) == 6, "six normal source files")
    restored_contract = audit_restored_shader_contract()
    entries = installed["checks"]
    check([e["map"] for e in entries] == ["wuming", "youxian", "wuming"], "installed map reload sequence")
    counts = {"visits": len(entries), "phases": 0, "phase_color_bindings": 0, "shutdown_color_bindings": 0,
              "phase_normal_bindings": 0, "shutdown_normal_bindings": 0, "pngs": 0}
    png_rows = []
    for entry in entries:
        label = entry["name"]
        original = entry["original_uniforms"]
        check([p["name"] for p in entry["phases"]] == ["outdoor-initial", "indoor", "outdoor-return"], label + " three house states")
        owner_ids = set()
        groups = [(p["name"], p["bindings"], p) for p in entry["phases"]]
        groups.append(("shutdown", entry["bindings_after_shutdown"], None))
        for name, binding, phase in groups:
            key = "shutdown" if phase is None else "phase"
            rows = binding["colors"]
            check(len(rows) == 11 and {r["parameter"] for r in rows} == set(textures), label + name + " 11 color parameters")
            for row in rows:
                counts[key + "_color_bindings"] += 1
                expected = file_records[row["parameter"]]
                check(row["path"] == expected["path"] and row["file_sha256"] == row["expected_sha256"] == expected["sha256"], label + name + row["parameter"] + " path/hash")
                check(row["format"] == 17 and row["compressed"] is True and row["dimensions"] == [1024, 1024]
                      and row["mip_count_including_base"] == 11 and row["payload_exact"] is True
                      and row["payload_sha256"] == expected["payload_sha256"], label + name + row["parameter"] + " runtime BC1/full payload")
                check(row["id"] == original[row["parameter"]]["id"], label + name + row["parameter"] + " object identity")
            check(set(binding["normals"]) == set(NORMALS), label + name + " normal parameters")
            for normal, row in binding["normals"].items():
                counts[key + "_normal_bindings"] += 1
                expected_path = "res://assets/environment/textures/" + NORMALS[normal] + "_native.dds"
                check(row["path"] == expected_path and row["sha256"] == normal_records[expected_path]
                      and row["id"] == original[normal]["id"], label + name + normal + " source/object retained")
                normal_raw=path(expected_path).read_bytes()
                payload_start=148 if normal_raw[84:88]==b"DX10" else 128
                check(row.get("format")==21 and row.get("compressed") is True and row.get("payload_exact") is True and row.get("payload_sha256")==sha(normal_raw[payload_start:]) and row.get("mip_levels")==struct.unpack_from("<I",normal_raw,28)[0],label+name+normal+" runtime BC5/full native payload")
            audit_sampler_policy(binding["sampler_policy"], label+name, entry["shader_sha256"] if phase is not None else restored_contract["restored_shader_sha256"],entry["map"])
            if phase is None:
                continue
            counts["phases"] += 1
            check(phase["inside"] == (name == "indoor"), label + name + " house state")
            delta = phase["uniform_changes_from_outdoor"]
            allowed = {"source_sh9_enabled", "source_hf_sun_scale", "source_vatm_atmo_sun_color", "source_lf_sun_enabled"}
            check(set(delta) <= allowed if phase["inside"] else delta == {}, label + name + " scoped uniform changes")
            owner = phase["owner"]
            check(delta == (INDOOR_DELTA if phase["inside"] else {}), label+name+" exact indoor lighting changes and outdoor restoration")
            expected_state = [{"family":family,"same_installed_shader":True,"enabled":True,
                               "original_uniforms_preserved":not phase["inside"],"emissive_normalization":1.0,
                               "sun_color":INDOOR_DELTA["source_vatm_atmo_sun_color"]["now" if phase["inside"] else "before"]}
                              for family in ["Ocean","Water"]]
            check(sorted(owner["state"],key=lambda s:s["family"]) == expected_state,
                  label+name+" exact owner state with install-time uniform comparison semantics")
            owner_ids.add(owner["id"])
            check(owner["errors"] == [] and len(owner["state"]) == 2, label + name + " owner state")
            check(all(s["same_installed_shader"] is True for s in owner["state"]), label + name + " shader identity")
            png_path = install_root / "data" / phase["png"]
            with Image.open(png_path) as image:
                pixels = image.tobytes()
                match = sha(pixels) == phase["png_pixels_sha256"]
                check(image.size == (1280, 720) and match, label + name + " PNG pixels SHA and dimensions")
                png_rows.append({"path": str(png_path), "file_sha256": sha(png_path.read_bytes()), "mode": image.mode, "pixels_sha256": sha(pixels)})
            counts["pngs"] += 1
        check(len(owner_ids) == 1, label + " owner identity through phases")
        check(entry.get("shutdown_from_inside") is True,label+" actual shutdown from inside")
        check(entry["shutdown"]["status"] == "restored", label + " renderer shutdown")
        errors_empty(entry["shutdown"], label + " final shutdown")
    installed_result = {"report_sha256": sha(install_path.read_bytes()), "process": process, "counts": counts,
                        "source_files": source_snapshots, "dds": file_records, "pngs": png_rows, "restored_shader_contract":restored_contract,
                        "scope": "State calls and observed bindings; not doorway walking, main-frame repeat equality, or art acceptance."}

    check(len({e["renderer_id"] for e in entries})==3,"three fresh production renderer identities")
    return installed_result


def audit_capture():
    capture_root = CAPTURE_ROOT
    capture_path = capture_root / "data/report.json"
    capture = read_json(capture_path)
    capture_process = run_ok(capture_root)
    check(capture["passed"] is True and capture["failures"] == [], "capture report successful")
    source_names = {"adapter": PROJECT / "source_vertex_atmosphere_candidate/source_vertex_atmosphere_adapter.gd",
                    "renderer": PROJECT / "scripts/original_source_renderer.gd",
                    "verifier": PRODUCTION_VERIFIER}
    for name, p in source_names.items():
        if name == "renderer":
            check(p.read_bytes()==GUARD_BASELINE["current"] and capture["sources"][name]==GUARD_BASELINE["before_sha256"], "capture source renderer via exact unchanged-rendering guard receipt chain")
        else:
            check(sha(p.read_bytes()) == capture["sources"][name], "capture source " + name)
    check([m["map"] for m in capture["maps"]] == ["wuming", "youxian"], "capture both map order")
    capture_rows = []
    raw_count = 0
    for entry in capture["maps"]:
        slug = entry["map"]
        audit_capture_states(entry,capture_root/"data")
        check(entry["shutdown"]["status"] == "restored", slug + " final capture shutdown")
        errors_empty(entry["shutdown"], slug + " final capture shutdown")
        check(entry["indoor_restore"] == {"errors": [], "restored": 2}, slug + " indoor restore")
        check(entry["later_owner_restore"]["restored"] == 0 and entry["later_owner_restore"]["errors"] == ["later shader owner must restore first"], slug + " expected later-owner negative case")
        check(entry["renderer_later_owner_shutdown"]["status"] == "restore_blocked", slug + " expected shutdown blocking")
        check(bool(entry["unsupported_exposure"]["errors"]), slug + " expected unsupported-exposure rejection")
        check(all(c["readback"] is True and c["gpu_emissive_normalization"] == 1 for c in entry["captures"]), slug + " available GPU normalization observations")
        refresh = entry["capture_refresh"]
        check(len(refresh["captures"]) == 2, slug + " repeated six-face captures")
        raw_hashes, cubes = [], []
        for run, inner in enumerate(refresh["captures"]):
            directory = capture_root / "data" / f"{slug}-capture-{run}"
            manifest = read_json(directory / "capture-manifest.json")
            check(manifest == inner, slug + str(run) + " embedded capture report equals saved manifest")
            check(inner["status"] == "captured" and inner["error"] == "" and inner["face_order"] == FACES and inner["resolution"] == 128, slug + str(run) + " capture contract")
            check(inner["restored_scene_state"] is True and inner["time_scale_restored"] is True and inner["restoration"]["errors"] == [], slug + str(run) + " full capture restoration")
            check(all(inner[k] == 0 for k in ("time_scale_before_capture", "time_scale_during_capture", "time_scale_before_restore", "time_scale_after_capture")), slug + str(run) + " frozen time")
            check(inner["vertex_atmosphere_capture_overrides"] == 2 and inner["vertex_atmosphere_capture_errors"] == [] and inner["sh9_feedback_disable_errors"] == [], slug + str(run) + " capture feedback disabled")
            check(inner["sh9_feedback_overrides"] == inner["restored_sh9_feedback_overrides"] and inner["sh9_emission_feedback_overrides"] == inner["restored_sh9_emission_feedback_overrides"], slug + str(run) + " feedback restore counts")
            cube_path = directory / "source_scene_capture.res"
            cube_blob = cube_path.read_bytes()
            check(cube_blob.startswith(b"RSRC"), slug + str(run) + " binary resource container")
            hashes, arrays, block_offsets = {}, [], []
            for index, face in enumerate(FACES):
                raw_path = directory / f"face_{face}_raw.rgba16f"
                raw = raw_path.read_bytes()
                hashes[face] = sha(raw)
                raw_count += 1
                data = np.frombuffer(raw, dtype="<f2").reshape(128, 128, 4)
                check(len(raw) == 131072 and np.isfinite(data).all(), slug + str(run) + face + " raw dimensions/finite")
                flipped = data[::-1].copy()
                if index == 3:
                    flipped[:, :, :3] = 0
                    flipped[:, :, 3] = 1
                elif index != 2:
                    flipped[64:, :, :3] = 0
                    flipped[64:, :, 3] = 1
                block = flipped.tobytes()
                offset = cube_blob.find(block)
                check(offset >= 0, slug + str(run) + face + " exact oriented/masked bytes embedded in cube")
                block_offsets.append(offset)
                arrays.append(flipped)
            check(all(b >= a + 131072 for a, b in zip(block_offsets, block_offsets[1:])), slug + str(run) + " cube six face byte blocks ordered/nonoverlapping")
            raw_hashes.append(hashes)
            cubes.append(np.stack(arrays))
            capture_rows.append({"map": slug, "run": run, "manifest_sha256": sha((directory / "capture-manifest.json").read_bytes()),
                                 "cube_sha256": sha(cube_blob), "cube_path": str(cube_path), "raw_sha256": hashes,
                                 "cube_exact_face_block_offsets": block_offsets})
        check(raw_hashes[0] == raw_hashes[1], slug + " all six raw faces repeat exactly")
        for face in FACES:
            repeat = refresh["raw_repeat"][face]
            check(repeat["same"] is True and repeat["first"] == repeat["second"] == raw_hashes[0][face], slug + face + " repeat report hashes")
        sh_path = INTEGRATED_ROOT / slug / "source-sh9.json"
        sh = read_json(sh_path)
        check(sh["schema"] == "source_sh9_v1" and sh["raw_sha256"] == raw_hashes[0]
              and sh["capture_manifest_sha256"] == capture_rows[-2]["manifest_sha256"], slug + " SH same six-face capture provenance")
        check(path(sh["input"]).resolve() == (capture_root / "data" / f"{slug}-capture-0").resolve(), slug + " SH source directory")
        expected = scalar_sh(cubes[0])
        radiance = np.array(sh["radiance_coefficients"], dtype="f8")
        epi = np.array(sh["e_over_pi_coefficients"], dtype="f8")
        bands = np.array([1] + [2/3]*3 + [1/4]*5)
        error = float(np.max(np.abs(expected-radiance)))
        check(radiance.shape == (9, 3) and epi.shape == (9, 3) and np.isfinite(radiance).all()
              and np.isfinite(epi).all() and error < 1e-11, slug + " independent scalar radiance SH integration")
        check(np.max(np.abs(epi - expected * bands[:, None])) < 1e-11, slug + " E/pi band weighting")
        check(sh["capture_resolution"]==128 and sh["projection_resolution"]==32,slug+" SH capture/projection resolution")
        lambert=np.array(sh["lambert_irradiance_coefficients"],dtype="f8")
        check(lambert.shape==(9,3) and np.isfinite(lambert).all() and np.max(np.abs(lambert-expected*bands[:,None]*math.pi))<1e-11,slug+" Lambert irradiance band weighting")
        check(sh["gain_applied_to_coefficients"] is False and all(sh["cpu_validation"][key] is True for key in ("constant_pass", "hemisphere_pass", "directional_rgb_ramp_pass")), slug + " SH gain domain and author probes")
        capture_rows[-2]["paired_sh_path"] = str(sh_path)
        capture_rows[-2]["paired_sh_sha256"] = sha(sh_path.read_bytes())
        capture_rows[-2]["independent_radiance_max_error"] = error
    check(raw_count == 24, "twenty-four raw face files audited")
    return {"report_sha256":sha(capture_path.read_bytes()),"process":capture_process,"raw_files":raw_count,"sets":capture_rows}


COLORS = ['coral_mask', *['foam_'+str(i) for i in range(1,5)], 'distortion_1', 'distortion_2', *['water_'+str(i) for i in range(1,5)]]


def audit_sampler_policy(policy, label, assembled_sha, slug):
    check(policy['source_shader_sha256']==sha((PROJECT/'shaders/original_water_approx.gdshader').read_bytes()),label+' current Water source SHA')
    check(policy['assembled_shader_sha256']==assembled_sha,label+' assembled shader identity hash')
    check(policy['project_cap']==policy['viewport_cap']==policy['cap_8_enum']==3,label+' actual project/viewport 8x cap')
    check(policy['gpu_descriptor_validated'] is False,label+' no GPU descriptor proof overclaim')
    check(slug in ['wuming','youxian'] and policy['source_guard']=={'error':'','counts':{'Ocean':81 if slug=='wuming' else 14,'Water':1}},label+' actual source guard inventory')
    rows=policy['declarations']
    check(len(rows)==17 and {r['parameter'] for r in rows}==set(COLORS)|set(NORMALS),label+' 17 unique sampler declarations')
    for row in rows:
        key=row['parameter'];hint='hint_normal' if key in NORMALS else 'source_color'
        expected=f'uniform sampler2D {key} : {hint}, repeat_enable, filter_linear_mipmap_anisotropic;'
        check(row['expected']==expected and row['source_count']==row['assembled_count']==1,label+' exact source/assembled declaration '+key)


def audit_capture_states(entry,directory):
    slug=entry['map']
    expected=[('outdoor',False,True,1.0),('indoor',True,True,.1),('initially-inside',True,True,.1),('exit',False,True,1.0),('explicit-height-fog-fallback',False,False,1.0),('unsupported-E-fallback',False,False,1.0),('supported-E-restored',False,True,1.0)]
    check(entry['install'].get('status')=='installed',slug+' real production renderer install')
    check([s['label'] for s in entry['states']]==[e[0] for e in expected],slug+' complete production state sequence')
    ids={}
    for state,(label,inside,enabled,scale) in zip(entry['states'],expected):
        check(state['inside'] is inside,slug+label+' real house state')
        materials=state['materials']
        check(len(materials)==2 and {m['family'] for m in materials}=={'Ocean','Water'},slug+label+' two owner families')
        for material in materials:
            family=material['family'];ids.setdefault(family,material['id'])
            check(material['id']==ids[family] and material['shader_owner'] is True and material['enabled'] is enabled and material['E']==1.0,slug+label+family+' owner identity/enabled/E')
            sun=material['sun']
            match=re.fullmatch(r'Vector4\(([^)]*)\)',sun)
            values=[float(v) for v in match.group(1).split(',')] if match else []
            check(len(values)==4 and all(math.isfinite(v) for v in values) and values[3]==scale,slug+label+family+' sun scale')
        policy=state['policy']
        if label=='unsupported-E-fallback':
            check(policy.get('error')=='Shared main/capture material policy requires finite exposure multiplier 1',slug+label+' exact expected negative exposure case')
        else:
            check(policy.get('status')=='supported' and policy.get('auto_exposure') is False and policy.get('physical_light_units') is False and policy.get('exposure_multiplier')==policy.get('emissive_normalization')==1.0,slug+label+' supported fixed exposure policy')
    check([c['label'] for c in entry['captures']]==['outdoor','indoor','exit'],slug+' three GPU state observations')
    for capture in entry['captures']:
        label=capture['label'];ubo=(directory/f'{slug}-{label}.ubo').read_bytes()
        check(len(ubo)==5696 and struct.unpack_from('<f',ubo,2832)[0]==1.0 and capture['readback'] is True and capture['gpu_emissive_normalization']==1.0,slug+label+' actual GPU UBO E/length')
        with Image.open(directory/f'{slug}-{label}.png') as image:
            check(image.size==(1280,720),slug+label+' actual PNG dimensions')


def receipt_files(directory,expected_paths):
    receipt_path=directory/'receipt.json';receipt=read_json(receipt_path)
    rows=receipt['files']
    check(receipt['status']=='deployed-hashes-verified' and len(rows)==len(expected_paths) and {r['path'].replace('\\','/') for r in rows}==set(expected_paths),directory.name+' exact deployment receipt file set')
    result={}
    for row in rows:
        relative=row['path'].replace('\\','/')
        if not relative.startswith('project/') or '..' in Path(relative).parts: raise ValueError('Invalid recorded project-relative receipt target')
        target=PROJECT/relative[len('project/'):]
        check(target.resolve().is_relative_to(PROJECT.resolve()),directory.name+' target inside project '+relative)
        current=target.read_bytes();backup=path(row['backup']).resolve()
        if directory==BASE/'deployment-code-v1' and relative=='project/scripts/original_source_renderer.gd':
            check(current==GUARD_BASELINE['current'] and row['after_sha256']==GUARD_BASELINE['before_sha256'], 'v3 original sampler code receipt joins exact guard deployment chain')
            current=GUARD_BASELINE['before']  # Historical deployment version, not final source bytes.

        check(backup.is_relative_to(directory.resolve()),directory.name+' backup contained '+relative)
        old=backup.read_bytes()
        check(sha(current)==row['after_sha256'] and len(current)==row['bytes'],directory.name+' deployed hash/bytes '+relative)
        check(sha(old)==row['before_sha256'],directory.name+' original backup hash '+relative)
        result[relative]={'row':row,'current':current,'before':old,'target':target}
    return receipt_path,result


def audit_code():
    expected=['project/shaders/original_water_approx.gdshader','project/project.godot','project/scripts/original_source_renderer.gd']
    receipt,files=receipt_files(BASE/'deployment-code-v1',expected)
    plan_path=BASE/'production-validation/deployment-plan.json';plan=read_json(plan_path)
    planned={str(path(r['path']).resolve()):r for r in plan['code_changes']}
    check(len(planned)==3,'three planned code changes')
    for row in files.values():
        proposal=planned[str(row['target'].resolve())]
        check(sha(row['before'])==proposal['before_sha256'] and sha(row['current'])==proposal['expected_after_sha256'] and len(row['before'])==proposal['bytes_before'] and len(row['current'])==proposal['bytes_after'],'exact planned bytes '+str(row['target']))
    water=files[expected[0]];proposed=water['before']
    for key in list(NORMALS)+COLORS:
        hint='hint_normal' if key in NORMALS else 'source_color'
        old=f'uniform sampler2D {key} : {hint}, repeat_enable;'.encode()
        new=f'uniform sampler2D {key} : {hint}, repeat_enable, filter_linear_mipmap_anisotropic;'.encode()
        check(proposed.count(old)==1,'original single unfiltered declaration '+key)
        proposed=proposed.replace(old,new)
    check(proposed==water['current'],'only 17 Water sampler declaration changes')
    project=files[expected[1]];old=b'textures/default_filters/anisotropic_filtering_level=4';new=b'textures/default_filters/anisotropic_filtering_level=3'
    check(project['before'].count(old)==1 and project['before'].replace(old,new)==project['current'],'only global anisotropy cap enum4 to enum3')
    renderer=files[expected[2]];oldhash=sha(water['before']).encode();newhash=sha(water['current']).encode()
    check(renderer['before'].count(oldhash)==1 and renderer['before'].replace(oldhash,newhash)==renderer['current'],'only Water guard SHA changes; Ocean/other code byte exact')
    return {'receipt':str(receipt),'receipt_sha256':sha(receipt.read_bytes()),'plan_sha256':sha(plan_path.read_bytes()),'files':[{'path':str(v['target']),'before_sha256':sha(v['before']),'after_sha256':sha(v['current'])} for v in files.values()]}


def audit_cache(capture):
    paths=[f'project/{kind}/{slug}-{suffix}' for slug in ['wuming','youxian'] for kind,suffix in [('source_reflection_candidate','source-scene-capture.res'),('sh9_candidate','source-sh9.json')]]
    receipt,files=receipt_files(BASE/'deployment-cache-v1',paths)
    rows=[]
    for slug in ['wuming','youxian']:
        audited=next(r for r in capture['sets'] if r['map']==slug and r['run']==0)
        cube=files[f'project/source_reflection_candidate/{slug}-source-scene-capture.res']
        source_cube=Path(audited['cube_path']).read_bytes()
        check(cube['current']==source_cube and sha(source_cube)==audited['cube_sha256'],slug+' deployed cube exact same independently audited capture')
        sh=files[f'project/sh9_candidate/{slug}-source-sh9.json'];source_path=Path(audited['paired_sh_path']);source_raw=source_path.read_bytes();source=read_json(source_path)
        check(sha(source_raw)==audited['paired_sh_sha256'],slug+' same independently integrated SH source')
        check(path(source['input']).resolve()==(CAPTURE_ROOT/'data'/f'{slug}-capture-0').resolve(),slug+' SH source absolute capture provenance')
        portable=f'workbench/reports/water-sampler-20261129/sampler-capture-v1/data/{slug}-capture-0'
        deployed=json.loads(sh['current']);source['input']=portable
        check(deployed==source and deployed['input']==portable,slug+' only exact portable SH input relocation')
        expected=(json.dumps(source,ensure_ascii=False,indent=2)+'\n').encode('utf8')
        check(sh['current']==expected,slug+' exact relocated SH bytes/LF serialization')
        check(deployed['raw_sha256']==audited['raw_sha256'] and deployed['capture_manifest_sha256']==audited['manifest_sha256'],slug+' cube and SH one six-face provenance')
        rows.append({'map':slug,'cube_sha256':sha(cube['current']),'sh_sha256':sha(sh['current']),'source_sh_sha256':sha(source_raw),'allowed_sh_transform':'input relocation and exact LF JSON serialization only'})
    return {'receipt':str(receipt),'receipt_sha256':sha(receipt.read_bytes()),'pairs':rows}


def main():
    global OUT,INSTALLED_ROOT,BASE,PROJECT,CAPTURE_ROOT,INTEGRATED_ROOT,PRODUCTION_VERIFIER,SOURCE_MAP,SOURCE_MAP_ROOT
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--phase',choices=['capture','deployed'],required=True)
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--installed-run',type=Path)
    parser.add_argument('--project',type=Path,required=True)
    parser.add_argument('--evidence-root',type=Path,required=True,help='Unmodified archived sampler workspace')
    parser.add_argument('--production-verifier',type=Path,required=True,help='Exact existing water_atmosphere/verify_production.gd from capture source chain')
    parser.add_argument('--source-map',type=Path,help='Exact recorded path keys to relocated files/directories; no SHA bypass')
    args=parser.parse_args();OUT=args.output.resolve()
    BASE=args.evidence_root.resolve(strict=True);PROJECT=args.project.resolve(strict=True)
    PRODUCTION_VERIFIER=args.production_verifier.resolve(strict=True)
    CAPTURE_ROOT=BASE/'sampler-capture-v1';INTEGRATED_ROOT=BASE/'sampler-integrated-v1'
    if args.phase=='deployed' and args.installed_run is None: parser.error('--installed-run required for deployed phase')
    INSTALLED_ROOT=args.installed_run.resolve(strict=True) if args.installed_run else None
    SOURCE_MAP=json.loads(args.source_map.read_text(encoding='utf-8-sig')) if args.source_map else {}
    SOURCE_MAP_ROOT=args.source_map.resolve().parent if args.source_map else None
    if not isinstance(SOURCE_MAP,dict) or not all(isinstance(k,str) and isinstance(v,str) for k,v in SOURCE_MAP.items()):
        parser.error('--source-map must be a JSON object of recorded keys to path strings')
    inputs=[PROJECT,CAPTURE_ROOT,INTEGRATED_ROOT,BASE/'production-validation',BASE/'deployment-code-v1',BASE/'deployment-cache-v1',BASE/'deployment-guard-v1',BASE/'shader-guard-lf-candidate-v2',Path(__file__).resolve().parent]
    if INSTALLED_ROOT is not None: inputs.append(INSTALLED_ROOT)
    if OUT.exists() or any(OUT.is_relative_to(p.resolve()) or p.resolve().is_relative_to(OUT) for p in inputs):
        parser.error('Output must be fresh and disjoint from project, evidence input trees and tools')
    OUT.mkdir(parents=True,exist_ok=False)
    result={'schema':'production_samplers_independent_cpu_v3','phase':args.phase,'checks':CHECKS,'failures':FAILURES,'gpu_used':False,'project_writes':False,'input_json_sha256':INPUT_JSON_HASHES,'limits':['State methods do not establish character doorway walking or main-view repeat equality.','No effective GPU sampler descriptor proof or native visual/art acceptance.','Cubemap audit finds exact oriented/masked image blocks in RSRC; no GPU texture binding replay.','Capture SubViewport anisotropy cap is not recorded by this evidence; main viewport cap must not be assumed to prove capture cap.','BC5 checks establish current DDS/runtime full payload identity; original provenance is outside this auditor.','SH is independently recomputed from the same six faces; no claim of bit-exact UE convolution.','Known explicit owner-conflict/exposure negative tests are checked exactly; unexpected failures are retained.']}
    phases=[('guard',audit_guard_deployment),('code',audit_code),('capture',audit_capture)]
    if args.phase=='deployed': phases.extend([('cache',lambda:audit_cache(result['capture'])),('installed',audit_installed),('viewport_defaults',audit_viewport_default_probe)])
    for name,action in phases:
        try: result[name]=action()
        except Exception as exc:
            check(False,name+' evidence processing: '+type(exc).__name__+': '+str(exc))
            result[name]={'exception':type(exc).__name__,'message':str(exc),'traceback':traceback.format_exc()}
    # All JSON evidence read during the audit must remain unchanged.
    for name,expected in list(INPUT_JSON_HASHES.items()):
        check(sha(Path(name).read_bytes())==expected,'input JSON preserved '+name)
    result['passed']=not FAILURES
    result['tool_sha256']=sha(Path(__file__).read_bytes())
    result['portable_validation_scope']='Path-adapted CPU audit only; no renderer invocation or inherited GPU-run claim. Recorded source hashes and strict failures are unchanged.'
    output=(json.dumps(result,ensure_ascii=False,indent=2)+'\n').encode('utf8')
    target=OUT/'audit.json';target.write_bytes(output)
    if target.read_bytes()!=output: raise IOError('Final CPU audit persistence mismatch')
    print(json.dumps({'output':str(target),'phase':args.phase,'passed':result['passed'],'checks':len(CHECKS),'failures':FAILURES,'capture_raw_files':result.get('capture',{}).get('raw_files'),'installed_counts':result.get('installed',{}).get('counts'),'sha256':sha(output)},ensure_ascii=False,indent=2))
    return 0 if result['passed'] else 1


if __name__=='__main__':
    raise SystemExit(main())
