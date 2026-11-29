"""Launch one owned, hidden qrenderdoc process; strict failure returns nonzero."""
from __future__ import annotations

import sys
sys.dont_write_bytecode = True
import argparse
import json
import os
from pathlib import Path
import secrets
import subprocess
import time

from probe_common import (CONFIG_ENV, TOKEN_ENV, absolute_path, file_sha, input_hashes,
                          js, launcher_exit_code, load_config, set_output_root)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', required=True)
    parser.add_argument('--qrenderdoc', required=True)
    parser.add_argument('--mode', choices=('instrument', 'pixel'), default='instrument')
    parser.add_argument('--timeout', type=float, default=180.0)
    args = parser.parse_args(argv)
    try:
        config_path = absolute_path(args.config, 'config', True)
        config = load_config(config_path)
        qrenderdoc = absolute_path(args.qrenderdoc, 'qrenderdoc', True)
        if os.name != 'nt':
            raise ValueError('this launcher requires Windows')
        if not 1.0 <= args.timeout <= 600.0:
            raise ValueError('timeout must be from 1 through 600 seconds')
        package = Path(__file__).resolve().parent
        script = package / ('native_gpu_instrument.py' if args.mode == 'instrument' else 'native_pixel_debug.py')
        sources = list(package.glob('*.py')) + [qrenderdoc]
        before = input_hashes(config, config_path, sources)
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.error(str(exc))

    root = Path(config['output_dir'])
    root.mkdir(exist_ok=False)
    set_output_root(root)
    token = secrets.token_hex(32)
    js(root / 'launcher-ownership.json', {'token': token, 'config_sha256': file_sha(config_path)})
    state_path = root / 'launcher-status.json'
    state = {'schema_version': 1, 'status': 'starting', 'mode': args.mode,
             'process_exit': None, 'strict_validation_passed': False,
             'timed_out': False, 'interrupted': False, 'termination_requested': False,
             'inputs_unchanged': False, 'errors': [], 'input_sha256': before,
             'scope': 'RDC replay evidence only; no live or Godot visual parity is established.'}
    js(state_path, state)
    environment = os.environ.copy()
    environment[CONFIG_ENV] = str(config_path)
    environment[TOKEN_ENV] = token
    environment['PYTHONDONTWRITEBYTECODE'] = '1'
    startup = subprocess.STARTUPINFO()
    startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startup.wShowWindow = subprocess.SW_HIDE
    process = None
    started = time.monotonic()
    try:
        with (root / 'launcher.log').open('xb') as log:
            process = subprocess.Popen([str(qrenderdoc), '--py', str(script)],
                cwd=package, env=environment, stdin=subprocess.DEVNULL,
                stdout=log, stderr=subprocess.STDOUT, startupinfo=startup,
                creationflags=subprocess.CREATE_NO_WINDOW | subprocess.CREATE_NEW_PROCESS_GROUP)
            state.update(status='running', pid=process.pid)
            js(state_path, state)
            while process.poll() is None:
                elapsed = time.monotonic() - started
                if elapsed >= args.timeout:
                    state['timed_out'] = True
                    break
                try:
                    process.wait(timeout=min(2.0, args.timeout - elapsed))
                except subprocess.TimeoutExpired:
                    pass
    except KeyboardInterrupt:
        state['interrupted'] = True
    except Exception as exc:
        state['errors'].append(type(exc).__name__ + ': ' + str(exc))
    finally:
        if process is not None and process.poll() is None:
            try:
                # The owned Popen handle is retained. No process-name/PID-tree searches.
                process.terminate()
                state['termination_requested'] = True
                process.wait(timeout=10.0)
            except Exception as exc:
                state['errors'].append('owned process cleanup: ' + str(exc))
        state['process_exit'] = process.poll() if process is not None else None
        state['elapsed_seconds'] = round(time.monotonic() - started, 3)
    replay_path = root / 'evidence/status.json'
    try:
        replay = json.loads(replay_path.read_text('utf-8'))
        state.update(replay_status_path=str(replay_path), replay_status_sha256=file_sha(replay_path),
                     replay_status=replay.get('status'),
                     strict_validation_failures=replay.get('strict_validation_failures'))
    except (ValueError, OSError, AttributeError) as exc:
        replay = {}
        state['errors'].append('replay status: ' + str(exc))
    try:
        after = input_hashes(config, config_path, sources)
        state.update(input_sha256_after=after, inputs_unchanged=before == after)
    except OSError as exc:
        state['errors'].append('input hash: ' + str(exc))
    code = launcher_exit_code(state['process_exit'], replay, state['inputs_unchanged'],
        state['errors'], state['timed_out'], state['interrupted'], state['termination_requested'])
    state['strict_validation_passed'] = code == 0
    state['status'] = 'strict_checks_passed' if code == 0 else 'failed'
    js(state_path, state)
    print(json.dumps(state, ensure_ascii=False, indent=2), flush=True)
    return code


if __name__ == '__main__':
    raise SystemExit(main())
