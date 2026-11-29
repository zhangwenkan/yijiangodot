"""CPU-only configuration, output ownership, and strict replay result contract."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import re
import traceback

CONFIG_ENV = 'YIJIANGODOT_RENDERDOC_REPLAY_CONFIG'
TOKEN_ENV = 'YIJIANGODOT_RENDERDOC_RUN_TOKEN'
_OUTPUT_ROOT = None


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def file_sha(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as handle:
        for chunk in iter(lambda: handle.read(8 * 1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def absolute_path(value, label='path', must_exist=False):
    if not isinstance(value, (str, os.PathLike)) or not str(value):
        raise ValueError(label + ' must be an absolute path')
    path = Path(value)
    if not path.is_absolute():
        raise ValueError(label + ' must be absolute')
    path = path.resolve()
    if must_exist and not path.is_file():
        raise ValueError(label + ' must be an existing file')
    return path


def require_hash(value, label):
    if not isinstance(value, str) or re.fullmatch(r'[0-9a-f]{64}', value) is None:
        raise ValueError(label + ' must be a lowercase SHA-256')


def load_config(config_path, require_fresh=True):
    path = absolute_path(config_path, 'config', True)
    config = json.loads(path.read_text('utf-8-sig'))
    if not isinstance(config, dict):
        raise ValueError('config must be an object')
    capture = absolute_path(config['capture'], 'capture', True)
    output = absolute_path(config['output_dir'], 'output_dir')
    if not output.parent.is_dir() or (require_fresh and output.exists()):
        raise ValueError('output_dir must be new with an existing parent')
    for label in ('capture_sha256', 'pixel_shader_sha256'):
        require_hash(config[label], label)
    event = config['event_id']
    if type(event) is not int or not 0 < event < 1000000:
        raise ValueError('event_id must be an integer from 1 through 999999')
    points = config.get('points', [])
    if not isinstance(points, list) or len(points) > 8:
        raise ValueError('points must contain at most eight pixel pairs')
    for point in points:
        if not isinstance(point, list) or len(point) != 2 or any(type(v) is not int or v < 0 for v in point):
            raise ValueError('each point must contain two nonnegative integers')
    if type(config.get('pixel_history', False)) is not bool:
        raise ValueError('pixel_history must be boolean')
    if config.get('pixel_history') and not points:
        raise ValueError('pixel_history needs at least one point')
    patches = config.get('patches', [])
    if not isinstance(patches, list) or len(patches) > 10:
        raise ValueError('patches must contain at most ten variants')
    names = set()
    output_names = set()
    inputs = [path, capture]
    for patch in patches:
        if not isinstance(patch, dict):
            raise ValueError('each patch must be an object')
        name = patch['name']
        # Prefix prevents collisions with baseline, status, identity, and logs.
        if not isinstance(name, str) or re.fullmatch(r'native-water-[a-z0-9][a-z0-9_-]{0,63}', name) is None:
            raise ValueError('patch name must start native-water- and contain safe ASCII characters')
        if name in names:
            raise ValueError('duplicate patch name: ' + name)
        names.add(name)
        generated = {name + suffix for suffix in ('.bin', '-predraw.bin', '-repeat.bin', '-restored.bin', '-observed.asm')}
        if generated & output_names:
            raise ValueError('patch output filenames collide: ' + name)
        output_names.update(generated)
        require_hash(patch['sha256'], 'patch.sha256')
        patch_path = absolute_path(patch['path'], 'patch.path', True)
        inputs.append(patch_path)
        patch['path'] = str(patch_path)
    for source in inputs:
        if source == output or output in source.parents:
            raise ValueError('inputs must be outside output_dir')
    config['capture'] = str(capture)
    config['output_dir'] = str(output)
    config['points'] = points
    config['patches'] = patches
    return config


def set_output_root(root):
    global _OUTPUT_ROOT
    _OUTPUT_ROOT = absolute_path(root, 'output root')


def output_path(path):
    if _OUTPUT_ROOT is None:
        raise RuntimeError('output root is not initialized')
    path = absolute_path(path, 'output file')
    if path == _OUTPUT_ROOT or _OUTPUT_ROOT not in path.parents:
        raise ValueError('write must stay inside output_dir')
    return path


def js(path, value):
    path = output_path(path)
    temporary = output_path(path.with_name(path.name + '.writing'))
    with temporary.open('w', encoding='utf-8', newline='\n') as handle:
        json.dump(value, handle, ensure_ascii=False, indent=2, allow_nan=False)
        handle.write('\n')
        handle.flush()
        os.fsync(handle.fileno())
    temporary.replace(path)


def input_hashes(config, config_path, scripts=()):
    paths = [Path(config_path).resolve(), Path(config['capture'])]
    paths.extend(Path(patch['path']) for patch in config['patches'])
    paths.extend(Path(script).resolve() for script in scripts)
    return {str(path): file_sha(path) for path in paths}


def strict_success(status):
    """Collection, strict validation, and restored inputs must all be explicit."""
    return (isinstance(status, dict)
            and status.get('status') == 'evidence_collected'
            and status.get('strict_validation_passed') is True
            and status.get('strict_validation_failures') == []
            and status.get('inputs_unchanged') is True)


def result_exit_code(status):
    return 0 if strict_success(status) else 1


def launcher_exit_code(process_exit, replay, inputs_unchanged, errors=(),
                       timed_out=False, interrupted=False, terminated=False):
    if interrupted:
        return 130
    if (process_exit == 0 and strict_success(replay) and inputs_unchanged is True
            and not errors and not timed_out and not terminated):
        return 0
    return 1


def prepare_evidence(config, config_path):
    root = Path(config['output_dir'])
    token = os.environ.get(TOKEN_ENV)
    if token:
        marker = json.loads((root / 'launcher-ownership.json').read_text('utf-8'))
        if marker != {'token': token, 'config_sha256': file_sha(config_path)}:
            raise ValueError('launcher output ownership mismatch')
    else:
        root.mkdir(exist_ok=False)
    set_output_root(root)
    evidence = root / 'evidence'
    evidence.mkdir(exist_ok=False)
    return evidence


def run_entry(execute, script_path):
    """Invoked inside qrenderdoc; no RenderDoc dependency for CPU contract tests."""
    out = None
    try:
        config_path = absolute_path(os.environ[CONFIG_ENV], 'config', True)
        config = load_config(config_path, require_fresh=not bool(os.environ.get(TOKEN_ENV)))
        out = prepare_evidence(config, config_path)
        source_files = list(Path(script_path).resolve().parent.glob('*.py'))
        before = input_hashes(config, config_path, source_files)
        execute(config, out)
        status = json.loads((out / 'status.json').read_text('utf-8'))
        after = input_hashes(config, config_path, source_files)
        status.update(input_sha256=before, input_sha256_after=after, inputs_unchanged=before == after)
        failures = status.setdefault('strict_validation_failures', [])
        if before != after:
            failures.append('input hash changed')
        status['strict_validation_passed'] = status.get('strict_validation_passed') is True and not failures
        status['status'] = 'evidence_collected'
        js(out / 'status.json', status)
        return result_exit_code(status)
    except BaseException as exc:
        if out is not None:
            path = out / 'status.json'
            try:
                status = json.loads(path.read_text('utf-8')) if path.exists() else {}
            except (ValueError, OSError):
                status = {}
            status.update(status='failed', strict_validation_passed=False,
                          error=type(exc).__name__ + ': ' + str(exc), traceback=traceback.format_exc())
            js(path, status)
        else:
            print(type(exc).__name__ + ': ' + str(exc), flush=True)
        return 1
