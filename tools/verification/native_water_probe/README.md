# Native Water probe tools

Portable source-only draft for offline RenderDoc 1.47 replay. It never starts the game or Godot, changes production files, or writes the input capture. No original DXBC, native assets, capture files, render targets, or disassembly are bundled. Keep generated evidence outside the core repository.

`native_pixel_debug.py` collects simulated shader traces and independent real replayed before/after targets. `native_gpu_instrument.py` applies identity and supplied DXBC diagnostic replacements one at a time, checks predraw/repeat/restore controls, then removes each replacement before freeing it. The shared module validates configuration and result semantics. `run_probe.py` starts one hidden qrenderdoc process and terminates only its owned process handle on timeout or interruption.

## Configure and run

Use absolute paths for configuration, capture, every diagnostic patch, qrenderdoc, and output. `output_dir` must not exist and its parent must exist. Patch names must begin `native-water-` and use lowercase ASCII letters, digits, underscore, or hyphen. Input hashes and bounds are checked. The original shader hash is required, so the tool refuses an unrelated draw.

```json
{
  "capture": "D:/local-evidence/original.rdc",
  "capture_sha256": "REPLACE_WITH_64_LOWERCASE_HEX_CHARACTERS",
  "output_dir": "D:/local-evidence/new-water-run",
  "event_id": 18651,
  "pixel_shader_sha256": "98fbebe9dc979ea1a0a50fd41055922683af85e5644dd222f1d377cf75aeb79f",
  "points": [[30, 440], [100, 660], [200, 620]],
  "pixel_history": false,
  "patches": [{
    "name": "native-water-env-radiance",
    "path": "D:/local-evidence/generated/native-water-env-radiance.dxbc",
    "sha256": "REPLACE_WITH_64_LOWERCASE_HEX_CHARACTERS"
  }]
}
```

```powershell
python -B run_probe.py --config D:/local-evidence/config.json --qrenderdoc D:/RenderDoc/qrenderdoc.exe --mode instrument
python -B run_probe.py --config D:/local-evidence/pixel-config.json --qrenderdoc D:/RenderDoc/qrenderdoc.exe --mode pixel
```

Every run needs a different fresh `output_dir`, including the pixel example. All tool-owned output, launcher state/log, and evidence go inside that directory. The tools disable Python bytecode writes. The launcher creates an ownership marker and the replay creates a fresh `evidence/` child. Direct `qrenderdoc --py` execution can use `YIJIANGODOT_RENDERDOC_REPLAY_CONFIG` without a launcher token, but has no external watchdog; use the wrapper for bounded runs.

## Read the result

`evidence/status.json` uses `status: evidence_collected` after collection completes. This status **does not mean validation passed**. Both scripts return nonzero unless `strict_validation_passed` is explicitly true, the failure list is empty, and inputs retain their hashes. The launcher also requires a zero process exit and no timeout, interruption, cleanup termination, or launcher error. A legacy `replayed_not_live` result alone cannot pass.

Full-target controls remain byte-exact. Failures outside the observed water-change proxy (which is not a material-ID mask) still fail. Small differences and selected-pixel agreement do not waive whole-target checks. Strict success proves only these replay controls; it establishes neither unchanged-shader intermediate values, live-game equivalence, Godot equivalence, nor visual acceptance. Prefix diagnostic shaders can affect driver optimization/liveness, and simulated debug sampling can differ from actual GPU sampling.

The observed replacement shader hash must also match its supplied diagnostic hash. If a RenderDoc version exposes the original reflection despite replacement, evidence is retained but the binding is unconfirmed and strict validation fails. Trace and capture cleanup use nested `finally` blocks so a failed evidence write or controller shutdown does not skip the remaining cleanup.

## Diagnostic patch generation

`patch-generation.json` records the recognized source shader and the generation method. Locally extract that matching original shader and its numbered disassembly from the user's capture. Preserve the complete container except for the specified SHEX edit and checksum; require exact container round-trip and checksum validation first. Prefix diagnostics retain original declarations and original instructions through the stated operation, append the stated register-to-RGB move, force output alpha to one, and return. Prove control-flow scopes are closed at the cut and verify output with `D3DDisassemble`. The separate rain-z-one diagnostic substitutes only two DWORDs at operation 185. No original shader bytes are included here; the manifest is not an executable generator.

Never treat successful disassembly as GPU validation. Supply generated patch paths and hashes through the run configuration. The capture and shader SHA guard prevent applying these operation offsets to a different version.

## CPU checks and draft status

```powershell
python -B -m unittest -v test_probe_common
```

Tests cover absolute/fresh path contracts, patch names and filename collisions, bounds, output containment, launcher ownership, explicit success conditions, nonzero strict-failure exits, exception recording, and preservation of read-only capture bytes during synthetic runs. These tests do not import RenderDoc or launch a GPU task. This portable draft has not itself been GPU replayed; historical v4/v6 scripts and evidence are preserved unchanged.
