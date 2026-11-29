# 原版 Water 色彩 mip 提取与运行隔离验证

本目录包含只读源提取器 `recover_source_mips.py`、Godot 运行检查器
`verify_color_mips.gd`、DDS 加载小检查 `probe_dds_loader.gd` 和 CPU 独审
`audit_runtime.py`。提取成功、严格运行检查通过、视觉改善和美术验收是不同结论。

## 原始压缩 mip 提取

`recover_source_mips.py` 需要 Python 3.10+ 与 Pillow。它把已存在的原始 BC1
压缩块逐层装入新 DDS 容器，不生成 mip、不重采样、不解码后重编码、不翻转通道、
不调色；Pillow 仅用于独立解码首层并对照项目 PNG。六张法线 DDS 不在处理范围。

```powershell
python recover_source_mips.py `
  --source-root 'F:\逸剑godot\artifacts\wandering-full-scene-study-20261123' `
  --project-root 'F:\逸剑godot\project' `
  --output-dir 'C:\Review\water-color-mips-new'
```

所有根路径显式传入；输出必须全新，且不位于两个只读输入目录内部，也不能包含输入。
工具不覆盖或删除旧结果。`--textures Foam_1_Texture Foam_2_Texture` 可缩小范围。
默认首层 RGB 误差必须为 0；仅在明确核对解码器舍入差异后可显式设置
`--max-mip0-error 1` 或 `2`，该阈值会记录到 manifest。

```text
source-root/
  decoded/Wandering_Sword/Content/JH/MapEditor/Environment/Ocean/Textures/<name>.uasset.json
  extracted/Wandering_Sword/Content/JH/MapEditor/Environment/Ocean/Textures/<name>.ubulk
project-root/assets/environment/textures/<name>.png
```

当前仅解析已知 cooked 布局的 `PF_DXT1`，外部 bulk flags `0x10501` 与内置 `0x48`。
未知格式直接报错。每层核对尺寸、边界及 BC1 块长度，要求从 mip 0 到 1×1 的完整链。
所有输入先验证，再建立输出；磁盘失败可能留下不完整的新目录，下次也不会覆盖它。
输出 `assets/environment/textures/<name>_native.dds` 与 `manifest.json` 包含源 JSON、
UBULK、Extras、DDS、每层源与输出 SHA256、源偏移与 Pillow 首层对照；落盘后重新读回核验。

2026-11-29 核对的 11 张纹理均为 1024×1024、11 层，DDS 每张 699,192 字节，
首层与项目 PNG 的 RGB 误差全部为 0。它们是 `Coral_Reef_1_Texture`、`Foam_1..4_Texture`、
`Distortion_1..2_Texture`、`Water_1..4_Texture`。现有 PNG 未启用 mip；已有六张法线 DDS
已保留原始 BC5 全链。精确的 capture ResourceId→源资产等同仍须对捕获数据做字节核验，
这里的角色对应和 PNG 对照不能替代它。

## 官方 sampler 来源与实验边界

固定版本和源码 SHA、行号、原文片段见 `sampler-source-evidence.json`：

```text
https://raw.githubusercontent.com/godotengine/godot/4.7.2-stable/servers/rendering/renderer_rd/forward_clustered/scene_shader_forward_clustered.cpp
https://raw.githubusercontent.com/godotengine/godot/4.7.2-stable/servers/rendering/renderer_rd/storage_rd/material_storage.cpp
```

`scene_shader_forward_clustered.cpp:906` 指定 `FILTER_LINEAR_MIPMAP`。
`material_storage.cpp:2689` 的普通线性 mip 分支没有启用 `use_anisotropy`，只有后续
ANISOTROPIC 分支启用。`:2667` 的上限是 `1 << anisotropic_filtering_level`；项目值 4
表示已启用的各向异性 sampler 上限 16，不能理解成所有 sampler 自动启用。
当前 Water 的 17 个资产 sampler 均未显式指定 filter，因此源码推导是普通线性 mip。
本轮没有另行抓取 Godot 运行时 sampler，不能把源码推导扩大为运行绑定验证。

原版捕获 Water PS event 18651 的 s0 已按 reflection fixed binding 映射，wrap、
各向异性 8、mip bias 0。色彩 t21–t31 是 BC1 TYPELESS 资源，但所绑 SRV 是
UNormSRGB；色彩空间由 SRV 决定。现有 `source_color` 应保留，不能因纹理参与遮罩
运算就改为线性。本轮只替换 11 张纹理，保持现有非各向异性 sampler、Shader 数学、
法线、反射、灯光和相机。缺少 mip 是已确认差异，不等于已证明它导致偏色或所有质感问题。

正式加载器会优先 `<name>_native.dds`，因此不要未经候选审核直接复制到正式纹理目录。
包含 mip 不证明实际使用了与原版相同的 LOD，还需检查运行格式、层数、sampler、导数和 LOD。

## Water color-mip runtime isolation

`verify_color_mips.gd` runs against the existing source renderer. It never installs
or reinstalls a shader adapter. The existing vertex-atmosphere owner is explicitly
paused while its current shader, uniforms, enabled state and ownership remain in
place. Only the 11 Water color-texture references named in the manifest change.

Run one map per Godot process with a new output directory. Both map arguments
are required because `worlds.gd` parses `--map` itself:

```text
Godot --path <project> --script <absolute verify_color_mips.gd> --
  --map=youxian --color-mips-map=youxian
  --color-mips-manifest=<absolute manifest.json>
  --color-mips-out=<new output directory>
```

Repeat with `wuming`. The caller must serialize GPU processes. This checker is a
visual/state isolation check, not a performance benchmark.

The manifest must contain the exact 11 audited color textures and their source
JSON, ubulk, baseline PNG and DDS hashes. DDS resources are loaded through
`ResourceLoader.load(path, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE)` and
inspected via `get_image()`; source BC1 bytes and all 11 mip levels are checked,
without import-generated mips. `Image.load_from_file` did not support DDS through
the tested image-loader path. Original loaded
PNG textures must have no mip levels after their base image.

Each map uses `harbor-default` and `harbor-route-nearby`. Every view performs:

1. `00-baseline`, `00-baseline-repeat`.
2. `01-candidate`, `01-candidate-repeat`.
3. `02-restored`, `02-restored-repeat`.

Clock time is frozen across stages and views. Each capture writes RGBA16F HDR,
display PNG, float depth, the full 5696-byte Scene UBO, all current material
uniforms, the assembled Water shader and existing owner state. The HDR boundary
is the first POST_TRANSPARENT callback, before source DOF/Bloom/Film. The PNG
represents the later display output.

`color-mips-report.json` is final; `.partial.json` is interim. `passed` and
`strict_validation_passed` reflect all failures, including entire-image repeat
or restore mismatches. Selected-region agreement cannot override these failures.

Original texture object references, camera, process modes, time scale and
compositor effects are restored and checked before the normal renderer shutdown.
Shader identity and all non-candidate uniforms are checked throughout, including
the six normal textures and Ocean materials owned by the same adapter.

`probe_dds_loader.gd` uses `--color-mips-manifest=<absolute manifest.json>` and
`--color-mips-loader-out=<new absolute JSON file>` for a small loader check before
the render run. It does not prove rendering or restoration. Do not modify tracked
source scripts or assets while a runtime verification process is active.

部署后另用 `verify_installed_mips.gd` 核对实际加载，参数
`--installed-mips-manifest=<绝对 manifest 路径>` 与
`--installed-mips-out=<全新绝对输出目录>`。它按无名岛→游仙村→无名岛重载，
每图调用 `house.set_inside(false/true/false)` 并记录 PNG、BC1/11 mip、源哈希、
全部 uniform 引用、六张法线及正常 shutdown 状态。这是程序调用的状态检查，
不等于角色实走穿门、实际水域遮罩核验或美术验收。

## CPU 独审

```powershell
python audit_runtime.py --input 'C:\Review\water-runtime' --output 'C:\Review\water-runtime-audit-new'
```

需要 NumPy 与 Pillow。输入目录只读，输出必须全新且与输入分离。工具重新读取捕获文件
核对 SHA、尺寸、有限值、HDR/PNG 重复与恢复、depth/完整 UBO；同时要求非空源哈希、完整
owner 还原证据，以及 11 个唯一色彩参数、BC1 格式、完整 mip 与逐层哈希一致。
运行报告已有失败时不会升级为通过。退出码 0 表示检查范围内全部严格项目通过，
不代表原版等效或美术验收；变化像素和包围框仅为观测，不是水域 material-ID mask。

运行 A/B 检查器要求仍为原 PNG 绑定的候选审核副本；正式工程已部署 DDS 后会保守拒绝这一前提。部署后使用 `verify_installed_mips.gd`，不要为运行 A/B 而在正式工程删除 DDS。
