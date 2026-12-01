# Film LUT production regression

`verify_runtime.gd` loads the real local maps, checks generated LUT default state, toggles F9 to analytic and back, switches indoor/outdoor state, makes short walk/stop/return segments, reloads the first map, and restores the renderer. It requires the separately installed game assets and Godot 4.7.2 Forward+.

Run with a fresh output directory on a drive with space:

```powershell
& 'F:/逸剑godot/tools/godot/Godot_v4.7.2-stable_win64_console.exe' --path 'F:/逸剑godot/project' --rendering-method forward_plus --rendering-driver vulkan --resolution 1280x720 --script 'F:/逸剑godot/tools/verification/film_lut/verify_runtime.gd' -- --out='C:/your-new-report-directory' --map=wuming --hide-ui
```

Exit 1 records strict failures; do not weaken image equality to make the existing Youxian drift pass. The 2026-12-01 run had correct switches/movement/cleanup but retained 12 Youxian restoration pixels differing by 1/255. Wuming restoration was exact. This is not a navigation or performance benchmark. The harness calls the game input handler for F9; it does not claim physical keyboard automation.

`evidence-summary.json` contains small metadata from the isolated GPU and scene CPU audits. `production-summary.json` retains the production failure and transition results. `display-summary.json` records independent single-sRGB/fallback checks. Full inputs/large outputs and original captured LUT remain in the local C: research directory documented in `docs/FILM_LUT_20261201.md`; no third-party texture data is embedded here.
