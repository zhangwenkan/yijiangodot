# Water sampler 核对工具

本目录保存可提交 Git 的小型文本工具。它们不在 Godot 项目默认启动链中，不安装自动加载节点；只有明确使用 `--script` 或 Python 命令才会执行。原版资产、截图、HDR/深度/UBO、完整 compositor 序列化、组装 Shader 和注入式捕获工具均不随包提交。大证据在本地归档 `workbench/reports/water-sampler-20261129/`。

**这是取样与状态核对工具，不是原版美术已完整复原或验收通过的证明。** 本次打包只做 CPU 检查；已实跑的冻结源码与路径适配版分别记账，详见 `package-provenance.json` 和 `package-validation.json`。

## 文件与边界

| 文件 | 用途 |
| --- | --- |
| `verify_water_sampler.gd` | 冻结的 A/B 检查器：两机位、五阶段、每阶段两次，分别量化 viewport cap 与 17 个 Water 贴图取样声明的影响；原源码字节保持。 |
| `audit_sampler_v2.py` | 严格复核完整归档：源文件/输入哈希、全幅 HDR/PNG/深度、UBO、材质、owner、恢复状态；路径适配版，只声明单独的 CPU 回放验证。 |
| `audit_production_samplers_v3.py` | 独立复核当前部署/guard receipt、历史捕获来源、24 个 raw face、cube/SH 同源及正式三地图访问的 9 个室内外阶段；路径适配版，只声明 CPU 验证。 |
| `analyze_compositor.py` | 独立说明 compositor 序列化差异。严格必需检查已经内嵌于 `audit_sampler_v2.py`，不是运行依赖。 |
| `verify_installed_samplers.gd` | 检查默认生产启动、无名岛→游仙村→无名岛重载、每图室外/室内/返回室外以及从室内 shutdown 的资源与取样策略。通过实际 `house.set_inside` 切换，不代表人物走过门口。 |
| `probe_default_viewport_cap.gd` | 创建空 SubViewport，记录构造、入树、下一帧的默认属性；不设置 cap，也不证明 GPU descriptor。 |
| `verify_shader_guard_policy.gd` | 冻结的 18 例 headless 换行保护策略检查器；解析完整指定 renderer，精确测试其 guard 前缀，不渲染场景。 |
| `source-evidence-summary.json` | 原版一次 Water draw 的小型来源摘要。 |
| `historical-runs.json` | 原运行判定与失败字符串、归档相对位置和 SHA。 |
| `failed-injected-capture.json` | 失败的注入捕获事实摘要，不提供该失败流程作为推荐方法。 |

Godot 工具针对已核对的 Godot 4.7.2 `ed1daf0bf` / Forward+ 与当前项目结构，不能视为任意项目通用检查器。冻结 A/B 工具依赖项目中已有 `scripts/verification/diagnostics/stage_readback.gd`；本包不另放一份该实现，其 SHA 见 provenance。完整本地资产仍需另行准备。

## CPU 复核归档

从仓库根目录设置路径，示例假定已把大归档放在工作台目录。Python 需要 `numpy` 与 `Pillow`；不要用 `python -O`，工具中的断言也承担严格核对职责。

```powershell
$toolRoot = (Resolve-Path "./tools/verification/water_samplers").Path
$projectRoot = (Resolve-Path "./project").Path
$evidenceRoot = (Resolve-Path "./workbench/reports/water-sampler-20261129").Path
$reviewRoot = Join-Path $evidenceRoot "local-core-review"

python -m pip install -r "$toolRoot/requirements.txt"
python "$toolRoot/audit_sampler_v2.py" --input "$evidenceRoot/wuming-ab-v1/data" --output "$reviewRoot/wuming" --project "$projectRoot" --source-map "$evidenceRoot/source-map.local.json"
# 检查 $LASTEXITCODE；游仙 Vulkan 归档的严格失败会返回 1。
python "$toolRoot/audit_sampler_v2.py" --input "$evidenceRoot/youxian-ab-v1/data" --output "$reviewRoot/youxian" --project "$projectRoot" --source-map "$evidenceRoot/source-map.local.json"
```

每次 `--output` 必须为新目录。仅有本包的小摘要不能代替完整输入；缺文件、SHA 不符或严格图像不一致必须保留失败，不要用摘要伪造捕获数据。

归档记录了运行时源文件路径。若文件已迁移或生产已更新，`--source-map` 是 JSON 对象：**键必须逐字复制归档 `source_hashes_before` 的键，值指向对应 SHA 的精确旧文件**。映射值可为绝对路径，或相对该 JSON 文件的路径。例：

```json
{
  "res://project.godot": "deployment-code-v1/before/project/project.godot",
  "res://scripts/original_source_renderer.gd": "deployment-code-v1/before/project/scripts/original_source_renderer.gd",
  "res://shaders/original_water_approx.gdshader": "deployment-code-v1/before/project/shaders/original_water_approx.gdshader"
}
```

外部冻结检查器等非 `res://` 记录若也移动，需按同样规则映射原键；未移动的来源可省略映射。映射只解决位置，**不豁免 SHA**，也不把旧基线冒充当前生产。

独立 compositor 说明：

```powershell
python "$toolRoot/analyze_compositor.py" --wuming "$evidenceRoot/wuming-ab-v1/data" --youxian "$evidenceRoot/youxian-ab-v1/data" --project "$projectRoot" --output "$reviewRoot/compositor"
```

该分析只允许已证明的四行变化、五个矩阵平移浮点与三个计数器 `30→291`，核对首尾实际 UBO。它对应冻结布局与运行时序；没有补采相机恢复后的新画面，不能豁免任何图像失败。

当前部署的 CPU 复核使用完整原归档及当前项目，不使用上述旧基线映射文件：

```powershell
python "$toolRoot/audit_production_samplers_v3.py" --phase deployed --installed-run "$evidenceRoot/installed-samplers-v2" --output "$reviewRoot/production" --project "$projectRoot" --evidence-root "$evidenceRoot" --production-verifier "./tools/verification/water_atmosphere/verify_production.gd" --source-map "$evidenceRoot/production-source-map.local.json"
```

生产 auditor 的 `--source-map` 同样是记录中精确路径键到文件/目录的显式映射；原位置仍可读时可省略。它还用于旧 receipt 的 backup、部署计划目标、原可执行文件及 SH 输入目录的精确迁移；不做模糊前缀替换，不修改归档 JSON，不豁免文件 SHA 或 backup 所属目录。`--production-verifier` 指向历史 capture 用过的已有验证脚本，仍校验原 SHA。必须保留完整 `deployment-code-v1`、`deployment-cache-v1`、`deployment-guard-v1`、`shader-guard-lf-candidate-v2`、`production-validation`、`sampler-capture-v1` 与 `sampler-integrated-v1` 证据；包内摘要不能代替这些目录。

输出目录必须与 project、这些证据输入子树、installed run 和工具目录分离。原冻结 v3 与适配版分别实跑 1518 项；适配版还以映射后的 checker 路径回放通过。它从 receipt 严格衔接旧 renderer SHA 与当前 guard 版本，不将当前 SHA 偷换进历史 capture。若检出失败或输入缺失则返回非零。

## 显式 Godot 检查

以下是手动入口说明，打包过程没有执行这些命令。将 `$engine` 设为本地 Godot 可执行文件绝对路径，`$manifest` 设为包含 11 张原始 BC1 mip 来源的已有 manifest。所有输出必须使用新的绝对目录。

生产检查应使用默认 Vulkan / Forward+，不添加后端切换：

```powershell
& $engine --path "$projectRoot" --script "$toolRoot/verify_installed_samplers.gd" -- --installed-samplers-out="$reviewRoot/installed" --installed-samplers-manifest="$manifest"
```

成功需要退出码 0、报告 `passed=true` **以及** `default_production_backend=true`。该冻结 GDScript 记录后端布尔值，但自身不会仅因后端不符而把 `passed` 改为 false；外层验收必须单独要求它。BC5 检查证明本次 DDS 与运行时完整 payload 一致，原版来源链依赖单独的来源审计。

空 viewport 默认值检查可以 headless 运行；它只记录属性：

```powershell
& $engine --headless --path "$projectRoot" --script "$toolRoot/probe_default_viewport_cap.gd" -- --viewport-cap-out="$reviewRoot/default-viewport-cap.json"
```

Git 换行保护检查同样为显式 headless 入口：

```powershell
& $engine --headless --path "$projectRoot" --script "$toolRoot/verify_shader_guard_policy.gd" -- --guard-candidate="$projectRoot/scripts/original_source_renderer.gd" --guard-policy-out="$reviewRoot/guard-policy.json"
```

它锁定已审阅 renderer SHA `23a7ffec86193c0e8242ce0a0ed26c17ce43ce37564c16ee2c64807d8f79a442`，读取真实 Water/Ocean Shader 生成 LF/CRLF 组合与内容变更、裸 CR、BOM、空格、末尾 LF/NUL 等拒绝用例。已冻结源码的原 18 例运行通过；打包方没有重跑。只有文件读表达式被替换为测试 fixture，不以此证明其余 renderer 行为；生产重载检查须另做。任何未来源码修改都会触发严格失败，需要重新审阅，不能直接更新常量让检查变绿。本包不再复制一整份 candidate renderer。

冻结 A/B 检查器只接受**未加 anisotropic hint 的精确旧基线**，它现在会拒绝已部署的生产 Shader。这是预期的保护；不要为了让旧检查器通过而删掉生产 hint 或运行旧部署脚本。需要重新做该历史实验时，应由操作者提供单独的完整基线项目 `$baselineRoot`，一次只运行一个地图进程：

```powershell
& $engine --path "$baselineRoot" --script "$toolRoot/verify_water_sampler.gd" -- --water-sampler-map=wuming --water-sampler-out="$reviewRoot/fresh-wuming-data"
```

`--water-sampler-map` 只接受 `wuming` 或 `youxian`。检查器只在该独立进程中临时替换 Water Shader 与 viewport cap，冻结时钟并恢复；不写生产源码或安装 owner。输出写入失败、重复/恢复全幅字节不等或其他严格失败返回非零。

## 已有证据如何解释

- 无名岛 Vulkan 归档：CPU 严格复核 660 项通过。
- 游仙村 Vulkan 归档：保留 **16 条 runtime strict failure**；CPU 合并为 11 个图像检查失败，退出码 1。差异很小也不能改记通过。
- 游仙村 D3D12 是单独归档：原进程约 53.047 秒完成，CPU 660 项通过；不能覆盖默认 Vulkan 的失败，亦不证明唯一根因。
- 首轮正式默认启动检查 v1 约 127.437 秒完成，后续独立 CPU v2 复核 1483 项通过；这是换行 guard 更新前的一轮。更新后的正式 v2 约 120.125 秒完成，独立 CPU v3 1518 项通过，两轮分别记账。
- 原版取样来源：17 个生产资产槽对应 19 次普通隐式 `sample_indexable(texture2d)` 调用，6 个 BC5 normal 和 11 个 BC1 sRGB color；捕获的 s0 为 Wrap、各向异性 min/mag/mip、上限 8。原 t19/t20 雨纹理不在生产绑定中；RainScale=0 是否完全中性仍未闭环。
- 当前代码声明与 viewport 属性核对不等于已读到 Godot 的有效 GPU sampler descriptor。
- 已尝试的注入捕获未产生 READY 或 RDC，发生 Vulkan device loss / signal 4。控制器宿主退出 0 不等于成功。本包仅保留失败说明，不携带九文件注入流程作为推荐或默认操作。

路径适配的 Python 工具是另一个版本：其 CPU 回放结果见 `package-validation.json`，不能继承原冻结 GDScript 的 GPU 实跑结论。技术核对通过也不等于美术验收、全图完全一致或完整复原完成。

本目录 `.gitattributes` 固定 LF；四个冻结 GDScript 本来就是 LF，Git checkout 不应再改变其字节。`package-provenance.json` 记录来源与包内哈希，`files.sha256.json` 记录包内交付文件哈希（清单自身除外）。若工具内容变化，应重做对应核对并更新版本记录，不能沿用这次实跑结论。
