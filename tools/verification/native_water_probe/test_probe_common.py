"""CPU-only contract tests; no RenderDoc import or GPU execution."""
import sys
sys.dont_write_bytecode = True
import copy
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import probe_common as common


class ConfigAndExitContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.capture = self.root / 'read-only.rdc'
        self.capture.write_bytes(b'fake capture used only by CPU validation')
        self.patch_file = self.root / 'probe.dxbc'
        self.patch_file.write_bytes(b'fake patch used only by CPU validation')
        self.config_path = self.root / 'config.json'
        self.config = {'capture': str(self.capture), 'capture_sha256': common.file_sha(self.capture),
                       'output_dir': str(self.root / 'new-output'), 'event_id': 18651,
                       'pixel_shader_sha256': 'a' * 64, 'points': [[30, 440]],
                       'patches': [{'name': 'native-water-rain-z', 'path': str(self.patch_file),
                                    'sha256': common.file_sha(self.patch_file)}]}

    def tearDown(self):
        self.temp.cleanup()

    def load(self, data=None):
        self.config_path.write_text(json.dumps(self.config if data is None else data), 'utf-8')
        return common.load_config(self.config_path)

    def passed_status(self):
        return {'status': 'evidence_collected', 'strict_validation_passed': True,
                'strict_validation_failures': [], 'inputs_unchanged': True}

    def test_absolute_inputs_and_fresh_output_accepted(self):
        result = self.load()
        self.assertEqual(result['capture'], str(self.capture.resolve()))
        self.assertFalse(Path(result['output_dir']).exists())

    def test_relative_input_or_output_rejected(self):
        for field in ('capture', 'output_dir'):
            with self.subTest(field=field):
                data = copy.deepcopy(self.config)
                data[field] = 'relative-name'
                with self.assertRaises(ValueError):
                    self.load(data)

    def test_existing_output_rejected_and_unchanged(self):
        output = Path(self.config['output_dir'])
        output.mkdir()
        marker = output / 'do-not-overwrite'
        marker.write_bytes(b'old evidence')
        with self.assertRaises(ValueError):
            self.load()
        self.assertEqual(marker.read_bytes(), b'old evidence')

    def test_unsafe_duplicate_and_reserved_patch_names_rejected(self):
        for name in ('../escape', 'baseline', 'identity-control', 'native-water-../x', 'native-water-测试'):
            data = copy.deepcopy(self.config)
            data['patches'][0]['name'] = name
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.load(data)
        data = copy.deepcopy(self.config)
        data['patches'].append(data['patches'][0].copy())
        with self.assertRaises(ValueError):
            self.load(data)

    def test_bounds_and_noninteger_points_rejected(self):
        for field, value in [('event_id', True), ('event_id', 0), ('event_id', 1000000),
                             ('points', [[-1, 2]]), ('points', [[1.2, 2]]), ('points', [[True, 2]]),
                             ('points', [[1, 2]] * 9), ('pixel_history', 'false')]:
            data = copy.deepcopy(self.config)
            data[field] = value
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                self.load(data)

    def test_derived_patch_filename_collision_rejected(self):
        data = copy.deepcopy(self.config)
        extra = data['patches'][0].copy()
        extra['name'] += '-repeat'
        data['patches'].append(extra)
        with self.assertRaises(ValueError):
            self.load(data)

    def test_input_cannot_be_inside_output_root(self):
        data = copy.deepcopy(self.config)
        data['output_dir'] = str(self.root)
        self.config_path.write_text(json.dumps(data), 'utf-8')
        with self.assertRaises(ValueError):
            common.load_config(self.config_path, require_fresh=False)

    def test_launcher_ownership_token_cannot_reuse_wrong_output(self):
        config = self.load()
        output = Path(config['output_dir'])
        output.mkdir()
        (output / 'launcher-ownership.json').write_text(json.dumps({'token': 'old', 'config_sha256': common.file_sha(self.config_path)}), 'utf-8')
        with patch.dict(os.environ, {common.TOKEN_ENV: 'new'}), self.assertRaises(ValueError):
            common.prepare_evidence(config, self.config_path)
        self.assertFalse((output / 'evidence').exists())

    def test_json_write_outside_root_rejected(self):
        output = self.root / 'output'
        output.mkdir()
        common.set_output_root(output)
        with self.assertRaises(ValueError):
            common.js(self.root / 'escape.json', {'bad': True})
        self.assertFalse((self.root / 'escape.json').exists())
        common.js(output / 'ok.json', {'ok': True})
        self.assertEqual(json.loads((output / 'ok.json').read_text()), {'ok': True})

    def test_completion_or_missing_flag_never_passes(self):
        for status in ({}, {'status': 'replayed_not_live'}, {'status': 'evidence_collected'},
                       {'status': 'complete', 'strict_validation_passed': True}):
            self.assertEqual(common.result_exit_code(status), 1)
            self.assertEqual(common.launcher_exit_code(0, status, True), 1)

    def test_strict_failure_nonzero_even_when_process_zero(self):
        status = self.passed_status()
        status.update(strict_validation_passed=False, strict_validation_failures=['identity: repeat mismatch'])
        self.assertEqual(common.result_exit_code(status), 1)
        self.assertEqual(common.launcher_exit_code(0, status, True), 1)
        status['strict_validation_passed'] = True
        self.assertEqual(common.launcher_exit_code(0, status, True), 1)

    def test_all_success_conditions_and_abort_paths(self):
        status = self.passed_status()
        self.assertEqual(common.result_exit_code(status), 0)
        self.assertEqual(common.launcher_exit_code(0, status, True), 0)
        for kwargs in ({'process_exit': 1}, {'process_exit': None}, {'inputs_unchanged': False},
                       {'errors': ['bad']}, {'timed_out': True}, {'terminated': True}):
            args = dict(process_exit=0, replay=status, inputs_unchanged=True)
            args.update(kwargs)
            self.assertEqual(common.launcher_exit_code(**args), 1)
        self.assertEqual(common.launcher_exit_code(0, status, True, interrupted=True), 130)

    def test_run_entry_returns_nonzero_but_preserves_collected_evidence(self):
        self.load()
        capture_before = self.capture.read_bytes()
        def fake_execute(config, output):
            common.js(output / 'status.json', {'status': 'evidence_collected',
                'strict_validation_passed': False, 'strict_validation_failures': ['repeat mismatch']})
        with patch.dict(os.environ, {common.CONFIG_ENV: str(self.config_path)}, clear=True):
            code = common.run_entry(fake_execute, __file__)
        result = json.loads((Path(self.config['output_dir']) / 'evidence/status.json').read_text())
        self.assertEqual(code, 1)
        self.assertEqual(result['status'], 'evidence_collected')
        self.assertEqual(result['strict_validation_failures'], ['repeat mismatch'])
        self.assertTrue(result['inputs_unchanged'])
        self.assertEqual(self.capture.read_bytes(), capture_before)

    def test_run_entry_catches_exception_and_preserves_failure_status(self):
        self.load()
        def fake_execute(config, output):
            raise RuntimeError('simulated replay failure')
        with patch.dict(os.environ, {common.CONFIG_ENV: str(self.config_path)}, clear=True):
            self.assertEqual(common.run_entry(fake_execute, __file__), 1)
        result = json.loads((Path(self.config['output_dir']) / 'evidence/status.json').read_text())
        self.assertEqual(result['status'], 'failed')
        self.assertFalse(result['strict_validation_passed'])
        self.assertIn('simulated replay failure', result['error'])

    def test_subprocess_strict_failure_has_nonzero_os_exit(self):
        self.load()
        program = '''import probe_common as common
def fake_execute(config, output):
    common.js(output / 'status.json', {'status': 'evidence_collected', 'strict_validation_passed': False, 'strict_validation_failures': ['repeat mismatch']})
raise SystemExit(common.run_entry(fake_execute, common.__file__))
'''
        environment = os.environ.copy()
        environment[common.CONFIG_ENV] = str(self.config_path)
        environment.pop(common.TOKEN_ENV, None)
        result = subprocess.run([sys.executable, '-B', '-c', program],
                                cwd=Path(__file__).resolve().parent, env=environment,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=10)
        self.assertEqual(result.returncode, 1, result.stderr.decode(errors='replace'))
        status = json.loads((Path(self.config['output_dir']) / 'evidence/status.json').read_text())
        self.assertEqual(status['status'], 'evidence_collected')
        self.assertFalse(status['strict_validation_passed'])


if __name__ == '__main__':
    unittest.main()
