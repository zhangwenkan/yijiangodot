# Water 反射隔离诊断 v2

本目录是可选诊断工具，默认不加载、不改变生产水体。它用于判断反射输入与 BRDF 对画面的影响，不能作为原版美术已还原的证明。玩法无须在此复制；原水波、泡沫、颜色、透明度、直接光、雾和后处理保留。

v2 沿用 v1 的两份 Shader 片段，数学和四种模式不变，只补强证据记录与可移植入口。v1 文件和已完成的无名岛结果保留。

| 模式 | 内容 | 可解释范围 |
|---|---|---|
| 0 | 生产原态 | 安装前后应逐像素相同 |
| 1 | 原始 128 cubemap，Godot DFG | 与模式0还存在卷积/预滤波差异 |
| 2 | 同一原始 cubemap，源 EnvBRDFApprox，保留 Godot 遮蔽 | 与模式1隔离 BRDF；未恢复原UE实时反射捕获 |
| 3 | 仅关闭环境镜面反射 | 用于确认诊断开关确实作用于可见水面 |

## 每次运行保留的证据

- 四份候选源码运行前后 SHA-256；固定 ROI 策略的原文与 SHA。
- 生产原 Shader 和实际组装后的 Shader 完整文本及 SHA。
- 原材质每个 uniform 的名称、类型、实际读取值、Shader 默认值、值来源；资源保存路径、类型、名称和可用尺寸，避免复制二进制资产。两个读取值均为空时明确标注尚未恢复的底层回退资源。
- 十张冻结 PNG、每张解码像素 SHA，以及生产重复、模式重复、禁用安装、最终恢复的严格相等检查。
- 必须恰好恢复一个 Water 材质，且旧参数、场景处理状态、时间倍率恢复。
- 模式0/1/2分别对比模式3，固定可见水面 ROI 并集必须有非零 RGB 像素变化。逐ROI计数单独保存。模式1与2允许相同。

ROI 来自预先选定的默认相机图，坐标固定在1280×720，禁止本次结果出炉后重新挑选。这是视觉矩形而非 GPU 材质ID遮罩；非零变化只证明开关有效。Display Y 是显示编码 RGB 的加权和，不是 HDR 能量或线性亮度。

## 可移植运行

将本目录核心文件放在独立复原项目的 `tools/verification/water_brdf/`，保持四份 GDScript/Shader 与 `roi-policy.json` 同目录。不要将本目录的最小 `project.godot` 复制进核心工具，它只用于此处语法检查。

以下为参数示例，`<checkout>` 是含 `project/` 和本地 `workbench/` 的复原项目；`<new-...>` 必须使用新的输出路径。

```text
python tools/verification/water_brdf/verify_water_brdf_cpu.py --project-root <checkout> --out <new-cpu-report.json>

godot --path <checkout>/project --script <checkout>/tools/verification/water_brdf/verify_water_brdf.gd -- --map=youxian --hide-ui --source-rendering --source-distortion --source-atmosphere --water-brdf-map=youxian --water-brdf-out=<new-gpu-output-directory>

python tools/verification/water_brdf/audit_water_brdf_gpu.py --project-root <checkout> --input <new-gpu-output-directory> --run-result <watchdog-run-result.json> --out <new-audit-directory>
```

GPU 命令由现有 watchdog 启动，并沿用已确认的 Godot、Forward+ 驱动和超时策略；不在 headless 下运行地图验收。无名岛把两个 map 参数都改为 `wuming`。CPU 与独立审阅工具也支持 `--candidate-dir`，可以核对不同目录中的同一候选版本。输出禁止写入运行时 `project/`，已有结果不覆盖。

CPU 工具需要本地 `workbench/reports/` 中已提取的原 Water DXBC 与 Godot Shader 参考文件；缺少时明确失败，不下载、不复制大文件。独立 PNG 审阅需要 numpy 和 Pillow，只读 GPU 结果，不启动游戏。watchdog JSON 应包含 `exit`、`timed_out`、`interrupted`、`runner_error`、`errors`、`warnings`。

独立审阅再次核对四份源码、Shader 和 uniform 证据的哈希，并从原 Shader 与候选片段重新拼接验证实际组装文本；同时重算 PNG 像素相等、每个水面ROI变化量和运行时正控制计数。不能只信 `passed=true`。

## 本轮验证与结论边界

两份 GDScript 已通过 Godot4.7.2 headless `--check-only`，显式日志无错误。新增证据序列化经过独立 headless 实际调用：空值/默认值区分、Vector3、Texture2D资源描述和落盘文本SHA均通过；没有渲染GPU帧。

CPU 2,541个源公式样本及210个恒等式样本通过，最大源公式绝对误差约1.45107e-7。实际 Godot DFG LUT 尚未提取，不能声称测得与原版相差多少百分比。深水 F0 蓝通道接近1时，两种公式都保留该通道，不支持把主要偏蓝偏亮归因于 BRDF。

独立审阅工具以真实 v1 无名岛图做了负向兼容检查：重复帧和水面非零变化仍通过，但缺少 v2 源码/Shader证据会明确拒绝通过。这是工具拒绝旧证据的验证，不是 v2 GPU 验证。

父流程已完成游仙村 v2 实机运行，watchdog exit0、28.485秒，无错误警告。本子任务随后只读审阅结果，352项全部通过：源码哈希、实际组装Shader重拼、96项原参数、精确重复与恢复、运行时/离线正控制计数全部匹配。三种开启状态对比关闭状态，远海20,350像素和近岸7,980像素均有变化。

游仙村模式1→2的远海平均RGB变化为 `[+22.30698, +0.49990, +0.72821]`，近岸为 `[+30.38910, +0.85526, +1.18810]`；平均display Y分别增加5.15257和7.15819（0..255）。观看全图与1:1水面裁切，主要是增红、稍降饱和且变亮，并非把蓝亮问题解决；关闭环境镜面则明显变成深海军蓝。无名岛v1同样以增红为主，两张地图共同不支持将候选BRDF直接当修复部署。详细输出留在本地审阅目录，不纳入核心Git。

原版实时反射内容、局部Probe/平面反射状态、TLV、完整动态和镜头位置覆盖仍有待分别恢复。室内检查仅切换适配器标志，未宣称走完进出屋路线。任何本轮技术通过都不表示用户已认可美术。

## 核心 Git 范围

`core-files.json` 给出可提交的小型源文件及 SHA。建议只提交四份候选源码、两份 Python 工具、ROI策略、本说明与清单。截图、日志、CPU/GPU结果、原版提取资源、Cubemap、原 Shader 证据及临时 smoke 脚本不属于核心提交。不修改主场景、不自动安装适配器、不默认启用模式1/2。
