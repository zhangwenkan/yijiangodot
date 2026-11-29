"""Read original evidence; write this review only. No engine or GPU execution."""
import argparse
import hashlib
import json
import re
import struct
from pathlib import Path

OUT = None
PRODUCTION = None


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def frame(text):
    matches = re.findall(r'"last_frame":PackedByteArray\(([^)]*)\)', text)
    assert len(matches) == 1
    value = bytes(map(int, matches[0].split(',')))
    assert len(value) == 432
    return value


def counters(text):
    result = []
    for match in re.finditer(r'"frames": (\d+)', text):
        scripts = list(re.finditer(r'"script":Resource\([^\n]*?"(res://[^\"]+)"\)', text[:match.start()]))
        result.append({'effect_script': scripts[-1].group(1), 'frames': int(match.group(1))})
    assert len(result) == 3
    return result


def normalized(text):
    text = re.sub(r'"last_frame":PackedByteArray\([^)]*\)', '"last_frame":<reviewed separately>', text)
    return re.sub(r'"frames": \d+', '"frames":<reviewed separately>', text)


def matrix_matches(cached_frame, scene_ubo):
    # The scene UBO contains compact row-major 3x4 transforms at 128/176,
    # and a full column-major view-to-world at 512. Record exact bytes.
    def compact(offset):
        values = struct.unpack_from('<16f', cached_frame, offset)
        return struct.pack('<12f', *(values[i] for i in [0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14]))
    result = {
        'projection_equals_scene_bytes_0_64': cached_frame[0:64] == scene_ubo[0:64],
        'inverse_projection_equals_scene_bytes_64_128': cached_frame[64:128] == scene_ubo[64:128],
        'view_to_world_compact_equals_scene_bytes_128_176': compact(192) == scene_ubo[128:176],
        'world_to_view_compact_equals_scene_bytes_176_224': compact(128) == scene_ubo[176:224],
        'view_to_world_full_equals_scene_bytes_512_576': cached_frame[192:256] == scene_ubo[512:576],
    }
    assert all(result.values()), result
    return result


def review(slug, directory):
    source = directory / 'water-sampler-report.json'
    document = read_json(source)
    before = document['camera_before']['compositor']
    after = document['camera_after_restore']['compositor']
    a, b = before['value'], after['value']
    al, bl = a.splitlines(), b.splitlines()
    assert len(al) == len(bl)
    changed_lines = [i + 1 for i, pair in enumerate(zip(al, bl)) if pair[0] != pair[1]]
    assert len(changed_lines) == 4
    assert normalized(a) == normalized(b)
    assert {k: v for k, v in before.items() if k != 'value'} == {k: v for k, v in after.items() if k != 'value'}
    assert {k: v for k, v in document['camera_before'].items() if k != 'compositor'} == {k: v for k, v in document['camera_after_restore'].items() if k != 'compositor'}
    af, bf = frame(a), frame(b)
    changed_bytes = [i for i, pair in enumerate(zip(af, bf)) if pair[0] != pair[1]]
    expected_bytes = [176, 177, 178, 180, 181, 182, 184, 185, 186, 240, 241, 242, 248, 249, 250]
    assert changed_bytes == expected_bytes
    fields = {176: 'world_to_view.translation.x', 180: 'world_to_view.translation.y', 184: 'world_to_view.translation.z', 240: 'view_to_world.translation.x', 248: 'view_to_world.translation.z'}
    changed_floats = [{'byte_offset': offset, 'field': fields[offset], 'before': struct.unpack_from('<f', af, offset)[0], 'after': struct.unpack_from('<f', bf, offset)[0]} for offset in range(0, 432, 4) if af[offset:offset + 4] != bf[offset:offset + 4]]
    assert len(changed_floats) == 5
    count_before, count_after = counters(a), counters(b)
    assert [r['effect_script'] for r in count_before] == [r['effect_script'] for r in count_after]
    assert all(r['frames'] == 30 for r in count_before)
    assert all(r['frames'] == 291 for r in count_after)
    capture_checks = []
    for label, capture, expected in [('first', document['captures'][0], af), ('last', document['captures'][-1], bf)]:
        state_path = directory / capture['state']['file']
        ubo_path = directory / capture['ubo_file']
        state_bytes, ubo = state_path.read_bytes(), ubo_path.read_bytes()
        assert digest(state_bytes) == capture['state']['sha256']
        assert digest(ubo) == capture['ubo_sha256']
        state = json.loads(state_bytes)
        observed = frame(state['camera']['compositor']['value'])
        assert observed == expected
        capture_checks.append({'position': label, 'label': capture['label'], 'state_file': str(state_path), 'state_sha256': digest(state_bytes), 'scene_ubo_file': str(ubo_path), 'scene_ubo_sha256': digest(ubo), 'camera_transform': state['camera_transform'], 'cached_frame_sha256': digest(observed), 'full_432_bytes_equal_camera_snapshot': True, 'matrix_scene_ubo_exact_matches': matrix_matches(expected, ubo)})
    return {
        'map': slug, 'report_path': str(source), 'report_sha256': digest(source.read_bytes()),
        'original_status': document['status'], 'original_strict_validation_passed': document['strict_validation_passed'], 'original_failure_count': len(document['failures']),
        'compositor_instance_id_before': before['instance_id'], 'compositor_instance_id_after': after['instance_id'],
        'compositor_text_length_before': len(a), 'compositor_text_length_after': len(b), 'compositor_text_sha256_before': digest(a.encode()), 'compositor_text_sha256_after': digest(b.encode()),
        'line_count': len(al), 'changed_lines_1_based': changed_lines,
        'other_camera_fields_exact': True, 'compositor_resource_identity_and_type_exact': True,
        'normalized_remaining_compositor_text_exact': True,
        'normalized_remaining_compositor_text_sha256': digest(normalized(a).encode()),
        'counters': [{'effect_script': x['effect_script'], 'before': x['frames'], 'after': y['frames'], 'delta': y['frames'] - x['frames']} for x, y in zip(count_before, count_after)],
        'water_pass_last_frame': {'bytes': 432, 'changed_byte_offsets': changed_bytes, 'changed_float_count': len(changed_floats), 'changed_floats': changed_floats, 'other_417_bytes_exact': True, 'before_sha256': digest(af), 'after_sha256': digest(bf), 'before_camera_origin': list(struct.unpack_from('<3f', af, 240)), 'after_camera_origin': list(struct.unpack_from('<3f', bf, 240))},
        'capture_correspondence': capture_checks,
        'conclusion': 'Exactly three report frame counters and the Water accumulation last-rendered camera translation cache differ. The complete 432-byte cached before/after frames equal the first/last capture states, respectively, and their projection/view matrices match corresponding captured GPU Scene UBO bytes exactly. No other serialized compositor content differs. Camera restoration was followed by serialization without a render, so the last-rendered cache still describes the nearby view. This review does not observe a refreshed post-restore render or modify any original failure verdict.',
    }


def main():
    global OUT, PRODUCTION
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--wuming',type=Path,required=True,help='Archived Wuming capture data directory')
    parser.add_argument('--youxian',type=Path,required=True,help='Archived Youxian capture data directory')
    parser.add_argument('--project',type=Path,required=True)
    parser.add_argument('--checker',type=Path,default=Path(__file__).with_name('verify_water_sampler.gd'))
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    OUT=args.output.resolve();PRODUCTION=args.project.resolve(strict=True)
    if OUT.exists() or any(OUT.is_relative_to(p.resolve()) or p.resolve().is_relative_to(OUT) for p in [args.wuming,args.youxian,PRODUCTION]):
        parser.error('Output must be fresh and disjoint from input/project trees')
    OUT.mkdir(parents=True,exist_ok=False)
    sources = [
        (PRODUCTION / 'source_water_distortion_candidate/water_accumulation_pass.gd', [(117, 128)]),
        (PRODUCTION / 'source_hdr_dof_candidate/source_hdr_dof_effect.gd', [(236, 241)]),
        (PRODUCTION / 'source_separate_translucency/separate_effect.gd', [(306, 311)]),
        (PRODUCTION / 'source_atmosphere_candidate/source_atmosphere_effect.gd', [(308, 313)]),
        (args.checker.resolve(strict=True), []),
    ]
    evidence = []
    for path, spans in sources:
        lines = path.read_text(encoding='utf-8-sig').splitlines()
        if not spans:
            start = next(i for i, line in enumerate(lines) if line.startswith('func restore_frozen_state'))
            end = next(i for i, line in enumerate(lines[start + 1:], start + 1) if line.startswith('func shutdown_errors'))
            spans = [(start + 1, end)]
        evidence.append({'path': str(path), 'sha256': digest(path.read_bytes()), 'excerpts': [{'start_line': start, 'end_line': end, 'text': '\n'.join(lines[start - 1:end])} for start, end in spans]})

    result = {'schema': 'compositor_postrestore_serialization_review_v1', 'date': '2026-11-29', 'cpu_only': True, 'source_evidence': evidence, 'maps': [review('wuming', args.wuming.resolve(strict=True)), review('youxian', args.youxian.resolve(strict=True))], 'all_structural_checks_passed': True, 'original_evidence_modified': False}
    (OUT / 'analysis.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'all_structural_checks_passed': True, 'maps': [{'map': r['map'], 'changed_lines': r['changed_lines_1_based'], 'changed_ubo_floats': r['water_pass_last_frame']['changed_float_count'], 'counter_changes': len(r['counters']), 'captured_gpu_matrices_exact': True} for r in result['maps']]}, ensure_ascii=False))

if __name__=='__main__':
    main()
