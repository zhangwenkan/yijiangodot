# Water/Ocean 原版路径与顶点大气接入（2026-11-29）

本轮确认原版游仙村的 Water 与 Ocean 彩色通道都使用旧 AtmosphericFog 顶点散射，并完成 Godot 接入副本的两图实跑。无名岛原版当前 draw 的分支尚无同等级抓帧证据；两图共用已恢复材质只是同步采用该路径的依据，不能写成无名岛也已被原版实测证明。

本轮已接入正式默认路径，并完成两图专项、默认切图/重载和恢复分支检查；暂存与正式运行分开记录，核心变更随本文提交。当前反射内容对照和新雾路径都不能单独解决近岸蓝亮，后续仍需核对反射乘色、BRDF、透明受光及其合成。

这里的原版资料来自用户本地游戏安装、cooked `.uexp` 资产、DXBC 字节码及原版运行帧捕获。**没有取得游戏开发工程或完整开发源码。** 反汇编和运行参数足以验证本轮渲染路径，不等于恢复全部编辑器数据、源代码或所有材质变体。

## 捕获与覆盖

同一原版游仙村捕获帧共有 1971 个 draw。三段枚举分别处理 1450、401、120 个 draw，索引 0–1970 连续，事件无重复；最后再对四个事件定点读取，不重复全帧扫描。

| 段 | draw 索引 | 首末事件 | 用途 |
| --- | --- | --- | --- |
| v1 | 0–1449 | 844–12867 | VS/PS 完整容器哈希 |
| v2 | 1450–1850 | 12879–18184 | 完整哈希及 DXBC 分块 |
| v3 | 1851–1970 | 18204–19774 | 找到水体颜色与折射通道 |
| v4 | 定点四个事件 | 18601、18651、18722、18916 | 导出实际 VS/PS、常量缓冲及绑定 cube |

捕获 SHA-256 为 `36ccf2e50fc8b7468d43586c1af31d0b096dcc900e72c6b2c3e3bb773b25bfeb`。v1 未保存分块哈希，因此不宣称所有 v1 独有资源也完成了 SHEX 比对；完整容器身份覆盖仍完整。此处“全帧覆盖”指 draw 的 VS/PS 枚举，不指每种 GPU 阶段、每个资源或每个像素都已复原。

## 水体实际路径

Ocean 事件 18601 及另八次 draw 同时匹配 cooked `M_Ocean` VS37513 和 PS86222 的完整 DXBC；VS37513 为旧 AtmosphericFog 变体。事件 18722 仅共用这个 VS，其 PS 尚未对应到具体 cooked 材质，不能仅凭共享 VS 把它命名为 Ocean。

事件 18916 同时匹配 cooked `Water_Material` VS120783 和 PS186027，是独立折射偏移通道。彩色事件 18651 的 VS/PS 不在现有 45 条 cooked 索引中，但与 18916 共用材质缓冲 `29074`、local vertex factory 缓冲 `21533`、顶点属性缓冲 `21524/21523` 及连续八张水体纹理。四处材质缓冲的完整 2048B 相同，据此将其归属 Water 彩色主通道；不伪称已找到未知 shader 的 cooked offset。

Water 和 Ocean 有效 AtmosphericFog 段在仅符号化输入世界坐标、重命名临时寄存器后，547 条指令逐行一致。两者共用 View 缓冲及三张大气 LUT。Water 多出的十条 sin/cos 指令先计算顶点波位移，再计算散射。

- Godot 世界坐标转原版坐标使用 `(x,z,y) × 100`；方向仅交换 y/z，不乘长度倍率。
- 雾以位移后的世界点和相机世界位置构成射线，不能用屏幕深度替代距离。
- 本帧颜色合成为 `C × T + A.rgb` 后再乘 pre-exposure；不能在已有 HeightFog 上额外叠加一份 A。
- 本帧 pre-exposure 为 1；VS 后续 volume 条件 `cb0[182].y=0`，PS volume 条件 `cb1[114].w=0`。这些值不能外推到全部地图或场景。

四个事件的 24 个常量缓冲均成功读取，并验证字节数、SHA 和物理资源边界。原先 descriptor 报 65536B、超出真实 buffer 导致跳过的问题已在定点读取中解决。

主要大气参数与候选吻合：Sun/Fog power 为 1.5/8，distance/altitude scale 为 3/1，Rayleigh height 为 3.375 km，start 为约 0.075 km。太阳 disk RGB 存在约 0.1789% 的小差异；先使用原版 float32 cosine 可将复算缩小到 1 ULP，仍不据此宣称证明了原生运算的全部舍入顺序。证据清单保存原版 UBO 值。

## 天空反射内容

原版 Water PS t4 使用 128×128×6、8 mip、RGBA16F cube；t5 为全零 1×1 cube array。Ocean t9 使用另一张 256×256×6、单 mip cube。Water t4 采样后还乘 `(1.100000024,0.779213369,0.600296915)`，不能默认倍率为白色。

此处反射内容比较使用新顶点大气接入之前的 `corrected-black` 捕获，其资源与当时生产 `.res` 的 SHA 完全一致；不把这些统计冒称为后续新捕获的对照结果。原版/Godot 方向关系固定为 `d_UE = d_Godot.xzy`，98304 个 texel 以整数置换一一对齐；没有搜索最相近方向、曝光拟合或调色。Godot 原始读回按现有实现 flipY 一次后清黑下半球；原版 mip0 保留引擎过滤结果。

| 方向区域 | Godot/native 线性亮度比 | B/R 比相对变化 |
| --- | ---: | ---: |
| 整个上半球 | 0.99838 | -0.11% |
| 0–15°仰角 | 1.00694 | +0.54% |
| 15–45°仰角 | 0.99118 | -0.54% |
| 45–90°仰角 | 1.00043 | +0.04% |

整体内容已接近，不支持继续整体去蓝。局部差异仍可见，主要在地平线几何、竹子轮廓、云块亮部及黑半球过滤边缘。用旧 Godot 水反射方向作固定 ROI 定位时，远海区域亮度约低 2.74%、B/R 低 1.93%；近岸约低 11.06%、B/R 高 8.26%。这是两套 cube 的假想 mip0 查询，**不是原版当前水像素误差**。

捕获时间、原点和卷积阶段并非完全一致；原版 mip0 与 Godot 原始捕获输入不能声称逐像素等价。三个大气 LUT 已核对绑定、尺寸及格式，本轮未读取其原始 GPU 字节，不能宣称与提取资产逐字节相同。

## 接入副本实现

只改水材质的顶点雾路径，不改模型、UV、法线、切线、WPO波浪、透明层数量或统一曝光。新owner在SH、HeightFog、transparent sky、reflection等既有管线安装完成后最后接管Water/Ocean shader，只在renderer的`enable_atmosphere=true`时安装。地图、源shader完整SHA、draw inventory与原HeightFog注入尾段共同限制目标；无名岛为1个Water draw、81个Ocean draw，游仙村为1和14，分别共享2个材质。

径向射线在原WPO之后计算；已确认原版本帧使用translated origin `(0,0,0)`。新A替代原水材质HeightFog，关闭分支仍保留HeightFog。Godot合成使用EMISSION补偿和FOG共同实现`T*C+A.rgb`，保留T=0/1边界语义；Godot FOG的half打包仍可能量化，不能宣称两个引擎逐位等价。

E来自匹配Godot 4.7.2 `ed1daf0bf`的CameraAttributes→storage→Scene UBO源码链。当前主相机（包括HDR DOF复制后的attributes）和捕获相机都显式使用Practical、physical units关闭、auto exposure关闭、multiplier=1，故E=1。接入检查实际CPU相机政策，并从实跑GPU UBO确认；不是把截图的亮度当曝光因子。运行中离开已审计政策则关闭新增A并保留HeightFog，不猜测其他物理相机或多视图不同E的用法。

室内外复用既有house signal，源sun强度30→3→30映射到scale 1→0.1→1。新owner独立恢复时保留下层owner当前合法更新的uniform，不把其倒退到安装时的室内/室外状态。完整shutdown先预检水shader所有权，再变更house/信号并按栈逆序恢复；后续owner未撤销时原子拒绝，允许撤回后重试。

天空捕获临时替换材质期间停用新owner的process，cleanup同步恢复shader、参数和process标志。IRRADIANCE/RADIANCE反馈关闭不清除新A散射的EMISSION。捕获还临时设置顶点A的`settings2.w=1`禁用日轮，与后期反射捕获政策一致，完成后恢复。由于透明捕获输入已变化，cube与从同一批面数据积分的SH9必须成对更新；生成新cube不等于已部署。

## 分层候选 v2：无名岛通过，游仙村保留四项失败

使用Godot 4.7.2 stable、Forward+；每图两机位、每机位7种状态各两次，共28份捕获。Water-only/Ocean-only表示只切换该family的雾，水层始终保留。

| 地图 | 实际运行 | 结果 |
| --- | --- | --- |
| 无名岛 | 98.594秒，exit 0，引擎错误/警告0 | 28捕获；严格重复、禁用及恢复通过 |
| 游仙村 | 55.437秒，exit 1，引擎错误/警告0 | 28捕获；4组HDR repeat仍失败，其余核对通过 |

独立CPU重读全部HDR/depth/UBO/PNG并核对SHA。每机位14份完整Scene UBO与完整depth一致；两个禁用阶段及最终恢复均与首baseline的HDR/UBO/depth逐字节一致。输入文件前后保持、两材质shader/uniform与controller/compositor/time/camera恢复均有记录；CPU复核没有重新执行运行时对象身份操作。GPU E全部为1。

游仙村失败不能被后续接入成功覆盖：

| 状态 | 像素数 | bbox `[left,top,right,bottom)` | 最大HDR RGB差 |
| --- | ---: | --- | ---: |
| 默认，Ocean-only repeat | 3 | `[578,172,583,176)` | 0.012939453125 |
| 默认，Both repeat | 3 | `[578,172,583,176)` | 0.012939453125 |
| 附近，baseline repeat | 9 | `[555,189,560,191)` | 0.006591796875 |
| 附近，Ocean-only repeat | 5 | `[204,444,246,448)` | 0.00048828125 |

保守远海/近岸ROI内四组差异均为0。PNG定位看起来在陆地，但没有GPU material-ID，不能把这当作完整水面coverage证明，不能删掉失败。旧生产路径也曾稀疏漂移，但跨run相机transform不同，只有部分坐标重合，不据此认定本次四组已由旧问题完全解释。诊断仍为严格失败，不放宽阈值。

## 暂存生产接入 v1：已实跑

`production-stage-run-v1`：114.093秒、exit 0、错误/警告0，报告`passed=true`。运行的是暂存renderer/adapter/capture副本，尚不能据此记作正式生产文件部署后通过。

- 两图实际world和house驱动，各执行outdoor→`set_inside(true)`→`set_inside(false)`；共6份主view UBO读回，E均为1。两family sun scale 1→0.1→1，shader owner和enabled状态符合预期。
- 室内独立撤owner、在已室内状态重装、显式HeightFog fallback、把实际相机multiplier临时改成2时拒绝/降级、恢复1后重启A，断言均通过。
- 后续shader owner冲突时，adapter恢复及renderer.shutdown均拒绝且不改house信号/状态；解除冲突后完整shutdown恢复成功。两图各恢复2个新水材质，全部下层owner退出报告没有错误。
- 每图两次6面128×128 HDR捕获，共24 raw faces；每图6对raw SHA一致。每次对2个新水材质临时关闭顶点日轮，捕获参数、owner身份、process标志及time scale恢复通过。此处不声称两个`.res`序列化容器全字节相同。

覆盖边界：本验证使用直接`set_inside`，没有实际步行跨触发、屋内机位构图、长时间运行或正常速度行走视频验收。GPU E核验为6个主view；capture E依赖其显式Practical政策及guard，没有在每个capture面另取Scene UBO。冻结6面重复也不意味着原版/Godot像素等价。

原staged验证器的`verify_state.policy`保存的是Dictionary引用，owner清理后部分旧policy行变为`{}`。各材质E/sun值、6份GPU UBO及另存源码政策仍完整；不能称所有policy行都是独立完整快照。正式checker已改为deep-copy并通过生产复验；原staged记录保留、不追写，实际结果见下节。

## 剩余画面问题与边界

近岸鲜青蓝、过亮的观感尚未解决；远海新A路径的视觉改善不等于所有水面已与原版一致。反射采样后的源乘色、不同Water/Ocean BRDF与预滤波、透明直接/间接受光、完整实时TLV仍需继续按原版输入核对。默认实时TLV继续关闭。本轮不统一压暗或去饱和，不删水层、删光源或用固定倍率冒充原合成。

原版Water颜色VS/PS的cooked offset、无名岛当前原版运行permutation、原版capture完整show flags/时刻、GPU大气LUT原字节、日轮舍入顺序与LightShaftMask等仍有明确缺口。当前资料是cooked/编译/运行证据，不是原开发工程；完整美术还原与用户验收未完成，不据技术通过推算百分比。

## 正式部署、回归与交付

| 项目 | 实际状态/证据 |
| --- | --- |
| 生产备份、部署文件与SHA | 已按旧文件 SHA 前提备份并部署 11 文件，写后哈希全部一致；四份运行源码与暂存实跑字节一致。见本地 deployment-receipt.json 和 deployment-backup/。 |
| 两图同源cube+SH9积分及成对部署 | 两图 capture-0 cube 与同源 SH9 成对部署；每图 SH9 16 项独审通过。正式 JSON 仅 input 改为仓库本地证据相对路径，所有数值不变。 |
| 正式checker实际生产路径验证 | production-checker-v1：62.156 秒，exit0，错误/警告0，两图通过，六份完整 UBO 的 E=1。正式 checker 的 policy 深复制完整保存。 |
| 默认双图/重载/室内外/退出回归 | production-default-v1：119.032 秒，exit0 clean；无名→游仙→无名、15 个 set_inside 状态及室内 shutdown 通过。production-edges-v1：113.984 秒，exit0 clean；两图关闭大气及室内后续 owner 冲突/重试共4案例通过。 |
| 正常速度与静态实看 | 已查看两图正式默认静帧；离线页两图切换、第二机位、全看改动/对半及生产参考分栏已浏览器实测。无本轮新正常速度录像，不以直接 set_inside 代替穿门步行。 |
| 核心文件Git提交与推送 | 本次核心提交包含本文、运行源码、两图必要缓存及小型复验工具；实际提交号与远端同步结果以 Git 历史和交付回执为准。大证据继续被 .gitignore 排除。 |

核心提交只包含必要源码、验证工具和小型证据摘要。RDC、原始GPU缓冲、提取资产、大录像与本机分析报告留在本地；原失败记录不覆盖。用户美术认可未发生，文件名或测试通过不代表“100%复原”。


## 正式复验保留的问题

默认检查用于状态、绑定与退出，未把截图等价作为通过条件。独立复核发现游仙村 outdoor-initial → outdoor-1 有 781 个 PNG 像素变化，最大单通道差 6/255；其中 702 像素只差一级，最大区域在画面左下桥下/桥沿，仍有分散点。之后 outdoor-1→2 与 indoor-1→2 完全相同，无名两次序列各同状态重复相同。未独立取得这次差异的 HDR/材质归属，不把它直接归因于之前地形问题，也不声称全部像素恢复 exact。位置图及原值见 production-deployed-independent/png-observation.json。

两次同图 capture 的 `.res` 整文件 SHA 不同，但逐字节定位仅为7个 local 资源名（无名34字节、游仙35字节），六张图像 payload 和其他字节完全相同。报告保留原文件 SHA 不同事实，不以原始资源文件 exact 描述这项。

本地查看入口：`artifacts/native-water-atmosphere-20261129/index.html`。完整证据、所有旧失败、原生 RDC 和部署备份：`workbench/reports/native-water-atmosphere-20261129/`，按 `archive-index.json` 核验。两图正式截图各取默认机位；第二机位只有候选单项 A/B，不拿候选填作正式截图。

下一步先按实际 Water 像素的法线、反射采样后乘色和直接/间接受光逐项隔离近岸青蓝；随后核对景深与微动态。实时 TLV 继续关闭，完整美术与正常速度体验仍需原版对照。

Shader library保留已实跑的原始字节与许可证注释，包括继承的行尾空白；完整git diff --check为这些空白报错，逐条核实仅该文件，排除该已锁定文件后的其余提交检查通过。运行代码未为格式清理而改写。
