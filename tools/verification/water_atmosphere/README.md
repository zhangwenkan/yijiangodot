# Water/Ocean 顶点大气复验

运行前补齐本地游戏资源，使用项目配套 Godot 4.7.2 ed1daf0bf / Forward+ / Vulkan，GPU串行。所有输出目录必须是新目录。

```powershell
& './tools/godot/Godot_v4.7.2-stable_win64_console.exe' --path './project' --rendering-driver vulkan --script './tools/verification/water_atmosphere/verify_production.gd' -- --hide-ui --vatm-production-out='C:/absolute/fresh-output'
```

验证器自行选择两图，勿传 `--map` 或 `--source-rendering`。可用 `--vatm-production-map=wuming` 或 `youxian` 限定；可选 `--vatm-production-capture` 每图重复六面捕获，该输出仅供诊断，不自动更新生产资源。

`verify_production.gd` 检查实际 renderer/house 状态、太阳/E、shader owner 和恢复，保存完整主相机 UBO；`verify_edges.gd` 以 `--vatm-edge-out=<新目录>` 检查关闭大气和室内冲突原子拒绝、解除冲突后恢复。`--vatm-edge-renderer=<绝对gd>`仅用于审查暂存副本。默认切图/重载复用 `tools/verification/sky_fog/verify_default.gd` 和 `--production-sky-out=<新目录>`。

直接 set_inside 不等于实际穿门，冻结/状态检查不等于原生像素或美术100%一致。已知游仙重复帧差异及完整来源见 docs/NATIVE_WATER_ATMOSPHERE_20261129.md。
