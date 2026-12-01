# 逸剑 Godot 独立复原工程

用户于 2026-11-26 要求与《孤屿霜尘》完全分离。本目录是后续复原、分析、测试与资产维护的唯一工作根。

- Godot 项目：`F:/逸剑godot/project/project.godot`。
- 同版本引擎：`tools/godot/`；统一启动器：`tools/launch_godot_world.ps1`。
- 当前工作资料：`workbench/`；发布及历史证据：`artifacts/`。`workbench/gpu` 只联接本目录内的工作报告，不指向孤岛。
- 禁止把产物、截图、日志、备份或新脚本写回 `F:/孤屿霜尘/Isle-Frostdust`。正式孤岛及保留的旧组合图不属于本工程的运行依赖。
- 原版发行版仍在 `E:/Wandering Sword/Wandering Sword`；原版入口仅作对照。Godot 试玩不需要运行原版 EXE。
- 迁移不代表完整复原已完成，也不是用户对美术或性能的验收；继续保留已知缺口与失败记录。
- 可见模型、UV、法线、切线或细分的制作仍必须通过 Blender MCP 操作 Blender。Godot 负责导入、装配、材质、灯光、镜头、动画与逻辑。
- 历史 JSON、日志和截图保留原始路径与哈希。需要使用历史输入时按迁移映射定位；不得把旧记录中的路径直接作为写入目标。
- 已封存的单次部署脚本不要重新执行，尤其不能把历史候选覆盖到 `project/`。以当前生产代码及完整复原记录的有效证据为准。

## 当前复原状态与约束（从原工程迁入）


记录文件及日志名称保留主机生成的时间，不据此改写用户可见日期。完整实施、失败历史、数值证据与待办统一见 `artifacts/wandering-godot-play-review/complete-restoration/`；本节只保留后续工作必须遵守的当前事实。

- 用户要求先完整复原原版无名岛、游仙村，再由原图的实际优点决定孤岛方向。独立工程为 `project/`。旧组合场景的空间不合理、可走入海、镜头不适和画面粗糙等反馈仍须保留，不回头擅自修旧组合或替换正式孤岛。用户只认可混合方向有突破，尚未接受完整视觉效果。
- 来源是用户安装版的 cooked PAK、编译 DXBC、冻结参数和原生 EXE，不是开发工程源码。当前导入501种模型、63613个摆放、无名70/游仙40个地形组件，保留原UV与碰撞。静态源可见primitive实例材质路由已无通用未处理fallback，但这种覆盖统计不能证明动态、光照、剧情或每个像素已与原版一致。
- 新建、修改或补全可见几何，含地形、竹林、岩石、建筑、桥、UV、法线、切线和细分，继续必须经 Blender MCP 操作 Blender，再导入Godot。不得用GDScript或其他脚本造几何绕过约定。Godot只负责资产装配、材质、Shader、灯光、镜头、动画和逻辑；MCP未连接时先处理连接，不能擅自换制作路线。
- 当前默认统一渲染已包含原modern Film、标准Bloom、太阳室外30/π与室内3/π、原局部灯单位/聚光锥/LightFunction、两层解析高度雾、AtmosphericFog LUT、SH9、原材质路径及FXAA。`-LegacyLighting`仅保留旧光照诊断，不是整套旧版本。原后期执行细节、BRDF、阴影与LightShaftMask仍有差异，不凭整体降亮度或额外补光掩盖。
- 原FLinearColor以Vector4保持源值，避免重复sRGB解码；海水排序已恢复默认0。SH9为未染色E/π，原天空颜色及1.1强度只乘一次。当前AtmosphericFog透射T=1由该图原参数和饱和运算所得，RGB散射仍有效，不得因观感猜测而任意压暗透射。现场HDR天空来源是重建场景，不是原引擎GPU采样。
- 透明天空现已默认以SH9替换IRRADIANCE，绑定无名27/游仙2个材质，保留原vertex、fragment和light逻辑；室内开关随原房屋状态联动。它只修天空漫反射，不替代直接光。不要叠加第二份ambient，也不要因为未加自定义light而将已恢复的天空项删掉或重复增益。
- 两图Water各1面恢复原roughness=0，原distortion加入共享RGBA8累积与单次apply，几何和主材质参数保持；不再同时启用第二次屏幕差分折射。RainScale=0时原异常隐式normal采样仍未证实，不能因为RainNormalPower=0便把法线Z直接当1，也不能填任意常量、UV0或epsilon冒称等价。完整透明排序和原切线仍有限制。
- 默认运行尚缺完整TLV；显式太阳候选已实现近远两级体积、太阳阴影/LF注入与滤波，限定验证及未完成项见后文。25个受光烟/水花的默认直接光仍为Godot Lambert适配；禁止套opaque的LF/cone light()并称复原。公开Compositor缺完整shadow数据，不可拿camera depth或无阴影常量体积充数；冻结太阳候选也不等于完整实时TLV。
- 默认反射按原捕获规则使用128²六面RGBA16F场景cube、原gain一次、下半球黑色，保留可见天空并停用1个错误适配probe；probe须在renderer.setup前创建，屋内反射关闭。2026-11-26已用当前材质重新捕获并更新两图SH9/cube：六面期间冻结Shader时间、清IRRADIANCE/RADIANCE反馈，并临时关闭SH开关含叶片背光EMISSION；保留真正自发光。capture-v2重复RAW/画面/材质恢复、真实1→0→1暂停恢复、compare-v2四机位及production-house-v2状态切换/退出通过。cube仍来自重建场景，Godot QUALITY卷积/BRDF非原UE逐像素等价。已审111/26非SH余项全unshaded，不为假想漫反射倍增再次压低环境能量。
- 景深当前为HDR DOF→三个源景深后发射器的独立层→Bloom→Film，固定室外32.2m/.08、室内14.7m/.4，按真实缓冲宽度计算原CoC。独立层仅无名两火焰和游仙萤火虫；Water/Ocean/瀑布/烟/水花显式false、落叶Masked保持原阶段。仍缺完整UE Diaphragm及动态独立层分辨率/重组/alpha语义，gather上限32px。镜头保持原方向和40°水平视场，不添加周期晃动。固定角度或停留稳定不代表行走高度舒适性已解决；前景FXAA相位0和原五值裁切须保留，不擅删原遮罩。
- 原瀑布两面、4处缸桶水面、游仙20只惊鸟及1组落叶材质已恢复。bagua实际是缸桶水；没有进入编译shader的实例细分/位移参数不强行补入。瀑布每面335顶点/598三角形，Godot导入已生成完整切线，原TX与运行切线平均角差.382755°、最大2.020010°；不能再称运行缺切线或据此解释整体粗糙。源PN自适应细分及完整TLV仍缺，Blender切线候选未执行。落叶独立透光阴影与完整BRDF亦未等价。
- 原Detour导航与动物树已接入；2026-11-26按原生MoveTo默认AllowPartialPath增设显式route_allow_partial，保留原目标、可达末端与target_reached=false，原route仍完整路径专用。生产20旧失败样本partial、100完整路径不变；真实猴子20次逐条回放均完成，未跨断区。游仙生产60秒36/36移动、4次partial均结束、path/surface失败0，但4次原支撑检查拒绝仍保留。此前首轮600秒超时无最终JSON、原因未定位，另一次诊断60秒通过但partial0，不能丢弃失败或声称历史83次全解决。原三维Actor逃离方向、Navigable随机查询、胶囊运动及随机序列仍有差异；不得扩大导航或补造源缺动作。
- 全图通行与海岸禁行尚未验完。2026-11-26连续输入已走通无名码头→演武场西侧原陆路、两主屋及游仙鸟院；两主屋生产往返68.69/43.91m、各2次室内外转换通过。游仙门口曾穿地19.5cm，逐调用确认平地重试多做20cm下扫且漏碰，已改为只收回自身1.2cm抬升，普通step/slide/snap保留；码头四向/台阶上下6项通过。演武场首轮稀疏路线逆序在岸边受阻，旧新控制器同样如此且该段未调用平地补偿；改为跟踪实际去程后完整306.18m往返通过，未删墙/放宽海域。18岸线样本均有碰撞/边缘阻止，其中6所选源墙、8边缘检查、4其他原墙；仅此范围，非全岸线或镜头舒适性验收。
- 主图IntoHouseTrigger6的物体/碰撞、人物.6缩放、室内外3/6m/s与灯光/Film/SH/雾/反射联动已接入；主图屋内Bloom仍为5，不能套独立游仙S5的.5。完整任务显示门控、无名27同伴和4交互代理尚未完成，未查明条件前不全放出。剧情子地图、特定任务状态和所选主图环境须分别核对，不能混装成同一状态。
- 所选两图是原晴天变体，雨参数0，未找到该场景自动昼夜天气控制器；其他剧情有雨对象，不擅自加进当前地图，也不推断原游戏没有天气。船、风、蝴蝶、惊鸟、火烟、水花、环境音等已接入部分原时序，但完整Cascade模拟、随机序列、全部触发阶段和SoundCue混音仍需原实机对照。材质与帧图绑定通过不等于全部微动态行为验收。
- 历史combined-v4完成无名→游仙→无名，动物30/36/30、Water/透明sky/反射与局部进出屋通过；27/27透明材质恢复原shader，26个应用纹理释放。7个Texture RID告警现已用不含游戏资产的最小测试定位到引擎ReflectionAtlas：同World多次capture仍7，3独立可见World为21，隐藏probe为0且节点弱引用均失效。未修引擎，不删除反射隐藏告警。原两个CMD实际窗口和真实退出通过；F7超时仍保留。历史16/17帧稀疏视频非全帧录像/FPS证据；新增改动另有各自回归，不能借历史哈希替新补丁验收。
- 当前默认全效果与动物开启的1280×720历史港口短测无名19.0462fps/游仙27.4128fps，非全图长期流畅。粒子缓存此前撤回；本轮LightFunction空项/宽筛候选也只留stage，三位置收益方向不一且游仙冻结基线自身变化，像素失败阈值未放宽，生产shader未改。另有用户其他Godot工程运行，不能严格归因；不以关闭原效果/动物、删灯或实例换取完整复原性能结论。
- 旧组合场景、原UE安装与存档、正式孤岛继续保留。最近保留审计中旧组合93/93、原Saved26/26基线哈希一致且无缺失，Saved整树无新增；不泛化为未建基线缓存树已核对。完整测试、失败与性能历史保留在报告中，不因精简本节而删除。测试通过、文件名final、路由覆盖和相对改善均不等于一比一完成或美术验收，不得把尚未还原的部分解释为原作缺点。后续仍由用户看原图体验决定孤岛方向。

本轮主要有效证据：`README.md`、`latest-check-ledger.json`、`remaining-work.md`；`gpu/source-water-distortion-v3/`、`gpu/source-transparent-sky-v4/`、`gpu/source-reflection-house-v2/`、`gpu/source-combined-v4/`、`gpu/source-performance-default-v1/`；`reports/launcher/20261125-water-sky-reflection/launcher-validation.json`、`reports/lighting/source-combined-v4-motion.json`、`reports/performance/default-runtime-after-cache-experiment.json`及原保留审计。以上相对路径均位于完整复原记录目录；详细边界与历史失败以该目录报告为准。

2026-11-26补充证据：`docs/RESTORATION_PROGRESS_20261126.md`；本地`workbench/reports/{navigation-20261126,routes-20261126,waterfall-20261126,stability-20261126,performance/lightfunction-20261126}/`。详细范围与失败保持在各目录，不写回正式孤岛。

2026-11-26继续推进：动物原四次支撑拒绝实际命中宝箱/木板陡面，不是射线漏地，不放宽坡度/支撑保护。生产新增原次命中诊断与初始化前可选`--source-animal-seed`；默认随机不变。两个30秒固定60Hz回归的36动物、166请求和状态完全一致，各仍有1次宝箱坡面拒绝；10次partial中9次结束、末次截止时仍moving，不记全解决。证据`workbench/reports/animal-support-20261126/`。

镜头专项`workbench/reports/camera-follow-20261126/`确认8/3适配平滑造成台阶停止后33–37cm追随（26–29px），原构造/BP默认lag关闭。去平滑候选虽消除人物漂移，同绘制时刻背景最大单帧位移10.33→16.29px，未部署；原运行时和正常速度体验仍待核。进出屋距离直接跳变有原BP依据，未新增缓动。

2026-11-26透明层落地：无名两火焰、游仙萤火虫按源默认AfterDOF独立合成，Torch→Flame同组件顺序保留。Node visible/layers及模拟不改，仅隐藏原RS实例；真实遮挡/逐发射器HDR诊断与`production-integration-v4`三访图回归通过。临时DOF enabled开关保留owner；真实失败或显式owner.restore才还原preDOF链。原v1/v2/v3覆盖失败全部保留，最终使用有界可见采样且空候选同样参与数值检查，不宣称每帧必有萤火虫。两火焰非零背景仍有已记录半精度差异，游仙重复画面少量背景变化未定因；完整UE分辨率/重组/alpha、TLV及Cascade随机序列仍缺。详情`docs/RESTORATION_PROGRESS_20261126.md`与`workbench/reports/transparency-order-20261126/`。

2026-11-26太阳TLV候选已打通真实Godot阴影/原LF→两级64³半浮点SH/滤波→六族透明材质接收，仅显式冻结诊断，默认生产未启用。`compute-v4`10组raw注入及隔离filter各≤1 half ULP；端到端累积差异另记，不声称逐位一致。`receiver-v3`10机位/20级体积数值和40卷上传回读通过，六族单目标有贡献，9机位冻结/旁路/恢复完全相同；游仙default仍有3项精确图像失败，整套未通过。室内保留3/π太阳并关闭LF/阴影，冻结测试显式同步original_lightfunctions；共享瀑布为2表面/1材质。实时双级原子更新、局部灯TLV及粒子原offset仍缺，不得将冻结快照直接接入默认行走。

时间证据更正：旧水折射/receiver诊断误将byte2832当TIME；当前5696B布局为2848×2，TIME/TAA/jitter应为2816/2820/2824/2828，2832是emissive exposure。旧TIME=1.0及仅16B切片的“实际时间已验证”撤回；原深度、CoC与独立层观察保留。两水折射GLSL的`preceding[177]`也实读曝光，已部署为`[176]`，诊断改存完整UBO并核对布局。水gpu-v1运行228.359秒、错误/警告0；两图真实TIME推进、源状态和冻结恢复通过，432B Water frame各自相同，累积变化无名94812px/192109B、游仙27112px/42521B。独立CPU的真实clock/dynamic、六组HDR有限及零区exact通过；float64/div在原bound通过，但recip仍有无名底行y719共566分量超界、内部0，因此CPU三模型综合false，不放宽或遮边。其他TIME材质也推进，不以累积变化单独证明水原生等价；本次游仙restore通过不取消历史漂移。

游仙漂移最新定位：stage-v2的66/66对最早在POST_OPAQUE变化，完整UBO/深度/折射累积相同，真实TIME=63.89590835571289。全部关闭阴影仍变；275材质unshaded四帧一致、恢复又变；LF四组各6/6对仍变，全LF关闭最大HDR差3.267333984375。LF运行48完整UBO/48depth/16accum分别exact，TIME=55.849998474121094、TAA/jitter0。只定位到受光相关路径，未确定根因；不把关灯/关LF/unshaded当修复，不放宽exact。LF原参数恢复检查通过但无逐材质GPU uniform回读，Scene UBO相同也不代表light/cluster/shadow输入相同。

主相机caster候选绑定Wind130、AmbientLitFixedY34、Hero1，unsupported0，保留fragment/discard及原材质恢复。wuming-v2近级4个阴影查询重复失败；v3加入同步UBO观察后两级各四次重复通过，可能改变时序，不证明v2根因已解。v3真TIME=94.98445892333984、TAA/jitter0；主视图完整UBO稳定，probe仅byte2660变化，不误记全probe字节一致。候选已入独立工程但默认未启用。游仙v1完成208绑定（Wind133/Ambient74/Hero1），unsupported0，两级各四次重复及baseline/disabled/postprobe exact；最终restore有7channel最大2/255差异，整套fail，状态恢复通过、owner.remaining0。先停probe再restore绑定、最后关闭renderer。下一步按变化像素/世界坐标定位受光实际输入并核实观察器/恢复画面，再推进实时双级和局部灯；水底行 CPU 算术模型差异保留，不先验认定生产缺陷或阻塞独立定位。详见`docs/TLV_SUN_PROGRESS_20261126.md`及`workbench/reports/{tlv-shadow-20261126,tlv-drift-20261126,tlv-caster-20261126,water-clock-20261126}/`；旧失败全部保留。


2026-11-27地形专项：`landscape-drift-20261127/gpu-v1` 唯一定位原游仙地形的受光路径；原态/恢复各6/6对最早POST_OPAQUE漂移，union116/20px、最大HDR差0.0697021484375/0.00390625，仅该地形临时unshaded的四帧所有HDR/PNG exact。370材质含目标70uniform前后快照字节完全一致，但不是GPU内部输入回读，也不是生产修复。36上游完整UBO、12折射完整UBO分别exact；两阶段恒定byte2700值15/7，不写48份全同。TIME18.11944580078125、TAA/jitter0，36depth/12accum跨条件exact，综合冻结仍false。

同日独立权重A/B已证明`process/fix_alpha_border=true`改写八层数据纹理：无名/游仙1–4各19747/7257像素，5–8无变化；仅设false后四份导入RGBA均与源exact。生产四份`.import`已设false并重导入5.844秒exit0/错误警告0，PNG保持。生产验证4.734秒exit0，四份RGBA与源全字节一致；实际脚步选材278902+159580=438482次、误差0；旧导入全零权重点345/322归零，物理材质差异2018/1488、音组差异245/45。独立CPU复核全部计数与源权重期望一致，并核对四份旧baseline真实SHA与修改前manifest/run-v1，补齐本次基线来源；无声音播放或桥木行走验收。

验证器v2随后将四份baseline预存SHA纳入启动/结束快照并在实际读入再次严格核对。production-verify-v2正例6.312秒exit0、438482次选材通过；verifier-negative-v2等长改1字节负例0.672秒exit1，在地图统计前以baseline SHA mismatch拒绝，输入前后保持，两个run均错误/警告0。不能把v1只检查长度的局限继续当成当前工具行为；v1外部复核历史保留。

修正后capture-run-v1为99.860秒exit0/错误警告0，两图各六面重复raw、baseline重复、捕获前后主画面exact，状态/时钟恢复通过。integrated-v1两图SH9输入SHA与本次捕获一致，三项CPU投影测试通过。独立复核233+169项全通过，已归档`landscape-weights-20261127/cpu-production-review-v1`。compare-run-v1为122.656秒exit0，两图共四机位分别替换漫反射/反射再恢复，恢复画面exact，434/301shader材质恢复通过；四份SH9/cube资源已备份、部署、SHA核验。house-run-v1为171.469秒exit0，两图各五阶段实际set_inside及室内退出清理通过，不等于门口导航验证。两个default新画面人工未见明显缺材/破面，不是美术验收。

更新后的`post-weight-refresh-cpu-v1`证据true但整体false：原态/恢复最早POST_OPAQUE各6/6对漂移，union82/54px、最大HDR差0.032958984375/0.0184326171875；仅地形unshaded全阶段和PNG exact，材质恢复及36/12份UBO分组保持。权重数据修正后漂移仍在，不能把不同run的像素数减少当因果改善。

`specular-v1`正式wrapper实跑88.469秒exit0，引擎错误0/输入保持；唯一原地形最终shader只加false关闭直接镜面条件，独立diff一行。原/关镜面/恢复POST_OPAQUE分别5/6、6/6、6/6对漂移，union11/22/87px、最大HDR差0.0048828125/0.13427734375/0.050048828125；370材质/70uniform恢复、UBO分组、depth/accum保持，证据true但整体false。单独关镜面不足以消除漂移，不部署该关断；源DXBC的Fresnel缺口另为待测候选，不能当漂移修复。下一步继续局部cone/受光输入。四份小设置白名单提交，PNG/GLB/ctex和大报告不入Git。详见`docs/LANDSCAPE_PROGRESS_20261127.md`；旧失败全部保留，不宣称完整复原。


2026-11-27局部灯继续定位：cone旁路仍漂；direct-v1仅方向灯/无直接灯全5类HDR与PNG exact，仅局部灯仍6/6变。local-input-v1四种常数/灯色/衰减/Lambert均漂，常数受ALBEDO/SH/雾影响不能直接当次数。raw-count-v1唯一地形加fog_disabled+ambient_light_disabled、末尾中性输出及每局部灯1/16，两镜面累加false；12捕获31.734秒exit0/无错误，370材质70参数恢复exact，生产shader未改。原/计数/恢复union159/779/32，仍整体失败。

raw旧906跨run坐标复用失败必须保留：882符合数值编码、873深度exact；24数值invalid全在33跨run深度变化内。独立本run779点均四帧RGB相等且×16严格整数0–31（实0–8），最大变化6、depth/UBO相同；这只证实数值候选，不伪称GPU材质ID。源射线779首先命中源地形但LOD/压缩未重放，155保守内点仍非运行时归属证明。按源码推导tile32/zfar分组，存在同cluster、同源三角相邻像素序列不同，所以单纯整cluster列表变化不足以解释，后续查实际GPU buffer与执行路径。stock API无cluster RID，opaque为set1/binding9；未发现等价subgroup关闭配置，不裁灯。Probe创建不等于当前活跃，mode2 adapter已隐藏旧适配probe。详见docs/LANDSCAPE_PROGRESS_20261127.md及landscape-drift-20261127/{direct-cpu-v1,local-input-independent-v1,raw-count-cpu-v1,raw-count-independent-v1,raw-count-source-ownership-v1,cluster-access-review-v1}/。上游/折射UBO仍分组exact而非两组同值；旧失败与严格门槛保留。TLV/caster未默认启用，非完整复原或美术验收。


2026-11-27外部 GPU 捕获停止点：RenderDoc v1 wrapper 219.297 秒，未注册 Vulkan/未触发，gate 超时后完成12次 live 捕获；370材质/70参数与完整快照、scene/compositor/process_mode/time_scale恢复，输入SHA保持，但Godot因gate failure退出1。v2 qrenderdoc 3.813秒以0xC0000005崩溃，wrapper原子替换遇短锁，已从保留的`.writing`只读恢复失败终态（supervision_finished，96.813秒），旧waiting不代表仍运行。v3 wrapper 43.297秒，目标独享捕获环境后Vulkan注册成功，但地图加载前device lost、Godot 0xC0000005；无receiver，不能声称v3材质/状态恢复通过。三次RDC=0、未replay、未取得实际GPU cluster/light buffer；这三次抓帧阶段生产着色未改。同类GPU抓帧暂停，不将捕获崩溃归因原冻结漂移或断言驱动缺陷。详见docs/LANDSCAPE_PROGRESS_20261127.md；停止抓帧时Fresnel缺口仍为独立研究，后续限定地形部署另记，不能误报漂移修复完成。

本次RenderDoc v1 gate超时后的live CPU审计为`workbench/reports/landscape-drift-20261127/renderdoc-small-evidence-v1/renderdoc-v1-live-cpu-audit-20261127/summary.json`：当前raw-count并集767点，767/767四帧RGB相等且×16严格整数0–31（实0–7），39种序列、最大计数变化6、最大HDR差0.375；没有epsilon/rounding或剔除。36上游/12折射UBO各自组内exact而非48份全同，36depth exact。identity_proven=false；这些是live观测，不是RDC帧或live/RDC同帧证明，overall/capture仍false。旧779点/26序列/0–8与旧906跨run复用失败保持历史，不用本次767覆盖。完整复原及美术验收未完成。


2026-11-27后续有限地形Fresnel修正已部署：生产仅`project/scripts/original_lightfunctions.gd`和`project/shaders/original_lightfunction_receiving.gdshaderinc`两文件，按`source_landscape_compiled=true`在include前加`SOURCE_LF_NATIVE_F90`，缓存键含宏分组，仅地形采用F90=clamp(50*F0.g,0,1)，其它材质保持默认式。两图代表编译实例各8个原PS共16/16重反汇编及hash核对，numeric model1编译数据流支持有限范围；非原版实机RT/SRV/permutation全覆盖。源证据`workbench/reports/landscape-drift-20261127/native-fresnel-scope-v1/`；其中未实施建议为历史时间点，不是当前部署状态。

headless/cache0.406秒、parse0.437秒、两图maps80.343秒均exit0/错误警告空；独立CPU审核80项通过，归档`workbench/reports/landscape-drift-20261127/native-fresnel-runtime-cpu-v1/`。每图四轮全材质检查586/370、各70uniform恢复通过；非地形ShaderMaterial433/300，缓存带宏各1，CPU状态不称GPU回读。每图3张960×540 PNG：无名岛三张exact；游仙村旧式/候选73px87channel、候选/恢复16px18channel，最大均1/255（旧式/恢复80px93channel）。旧式是之前Godot公式而非UE原画，不认画质改善或漂移解决；不将所有差异归因本式。maps-v1中游仙村完整shutdown restored/errors空，无名岛只有四轮目标材料恢复核对，未独立保存全栈shutdown；后续house运行另有两图单独恢复证据。

有限修正后native-fresnel-capture-run-v1为105.5秒exit0/错误警告空；capture-v1两图各两组六面raw逐面SHA exact，baseline_repeat及before_after均0通道，controller_state_restored=true。无名岛另live_time_capture.time_scale_restored、live_time_test.outer_time_scale_restored/process_mode_restored均true；image_equality_asserted=false，不称活跃时间图像exact。两图integrated-v1已生成且原3项CPU投影测试通过，manifest/raw provenance已纳入最终独立审阅。六面重复性不是RenderDoc成功或主相机原漂移修复。

compare-run-v1为109.313秒exit0/错误警告空；两图共四机位分别替换漫反射/反射再恢复，恢复全图0channel，434/301 shader材质及323/275 SH9材质恢复errors空。native-fresnel-cache-deployment-v1记录两图共四份cubemap/SH9已备份部署并SHA核验，“两生产代码文件”不代表未更新派生缓存。house为159.64秒exit0/错误警告空；native-fresnel-production-house-v1两图各五阶段outdoor-initial→indoor-1→outdoor-1→indoor-2→outdoor-2，候选sky保持、室内缓存3/室外0，各阶段errors空；两图均额外从室内shutdown restored，house_outdoors=true，恢复reflection_source2/energy约0.099。这是实际set_inside与清理，不是穿门步行验收。

最终CPU复核`workbench/reports/landscape-drift-20261127/native-fresnel-refresh-cpu-v1/`为322项通过/失败0：30raw有限、冻结六面重复exact、两图各四组SH9系数重算误差0及3解析探针通过、34PNG解码、四机位restore0、四资源source/current/before SHA、house两图五阶段/室内关停记录通过。额外compare重复帧未保存，仅由运行报告支持；未单独序列化compare最终controller/sky身份，不扩展四机位exact。house只证状态记录与10PNG解码，无图像重复/穿门/全图稳定声明；当前积分器非原UE跨面GPU mip/FP16逐位一致。TLV/caster未默认启用，原漂移修复、完整复原及美术验收未完成。9文件本地提交6b78ced243b4ed174172d282d67ff67c8f9a7a2f已形成，文档封存时尚未push，不记作已同步。


2026-11-27 后端对照：原游仙地形隔离、最小 light、最小 fragment 在 Vulkan 均仍冻结漂移；同一 minimal-fragment 诊断显式 D3D12 的五组各四帧，全部 HDR/depth/accum/PNG 六对严格一致，独立 CPU evidence/overall 均 true。两后端实际 driver/method 各 64 次核对，原材质/参数/灯光/几何/控制器/Compositor 恢复通过。marker 只是诊断编码，不是 GPU cluster/material ID 回读，未确诊引擎/驱动根因或永久修复。D3D12 receiver 两图十机位二十 cascade 的 80 raw/isolated 门槛全通过、最大1 halfULP；40端到端另记max3，不放宽门槛。两图caster独立CPU通过，165/208材质及3701/2147几何运行时断言、各四个PNG严格对照与十二个enabled HDR配对全exact；仍为冻结诊断，不称完整实时TLV/UE等价。

可选启动器参数 -RenderingDriver vulkan|d3d12 已部署，两个真实CMD显式D3D12启动及1280×720截图独立16项通过，默认空字符串保留原后端。相同源码/路线/效果/原镜头的两后端四段正常速度实跑，所有move/hold均绘制、支撑通过、房屋各进出2次、time_scale始终1；无名三段D3D12仅6.06–6.44 draw/s、Vulkan16.60–17.20，游仙25.15/31.01，D3D无名模拟/墙钟仅0.806–0.844。保持默认，不部署默认D3D候选；单次带观测开销，不称生产benchmark或流畅。严格CPU各109/110，唯一失败是最终摘要后退出期多写一条空draw（583/584、896/897）；旧失败保留，四段有效证据独立使用。V2已封口，parse及单游仙Vulkan实跑exit0；独立48项通过，报告/原始流均131条，未重跑两后端四段或新增性能结论。细节与证据边界见 `docs/LANDSCAPE_BACKEND_PROGRESS_20261127.md`；完整复原、镜头舒适性和美术验收仍未完成。


实时太阳 TLV 阶段记录（2026-11-27启动，2026-11-28封存，目录/文件名保留启动日期）：新增独立主 RD 太阳体积生产器，未接 worlds/启动器/默认试玩，局部灯 TLV 未实现。无名 D3D12 V1 45.094秒exit0、17独立CPU正反测试；produced8/rejected2/published0/receiver=false，3代表192B ACK与2初始完整UBO核对，165材质恢复及closed通过，不称8份ACK逐核或新compute数值。V2 87.031秒exit0，11请求11完整ACK=8accepted+2house取消+1stop退休；actual snapshot1/frame42保存14完整文件，8 raw/isolated数值门槛全≤1 adjacent halfULP(max1/超1为0)，4端到端max3另列，13独立测试与24作者fixture通过。游仙V2 48.891秒exit0、12测试，11ACK逐核、208caster恢复及closed通过；set_inside状态切换非真实穿门，无新volume数值取样。两图旁路仍receiver=false/published0。

V3已部署14文件，原11仅retry probe恢复/closed状态修正，另3显式诊断；parse2.031秒、无名D3D12 frozen120.015秒/normal93.562秒exit0 clean，独立13测试、作者15fixture通过。frozen首组publication专用owner暂停年龄，6严格HDR/PNG重复及恢复对照均0，太阳贡献有实际差异，不等于画质优劣；27pre_draw×28材质共756CPU观测。normal使用原8帧政策、4不同publication、4提交×28材质共112CPU状态与实际main draw/UBO关联；main-probe TIME差约1.0500/4.7153/1.0082/1.1932秒，读回扰动，不称低延迟。CPU批次记录不称GPU每片元epoch原子性或同帧生产消费。

两图真实穿门Vulkan诊断与baseline均完成，wrapper291.750/186.437秒exit0 clean；各一次起点放置后按原角色/房屋连续输入，非人工操作或set_inside替代。599/575physics tick、9.983333/9.583333模拟秒、进出tick相同，支撑缺失/下穿0；receiver路线51.233074/36.128986秒，baseline14.496570/14.692523秒，单次顺序仪器观测比3.534151/2.459005，非隔离benchmark。83完整ACK，恢复165caster+28receiver/208caster+2receiver及closed通过，独立receiver/baseline审核与18正反例通过。最长fallback首pre_draw至下一active样本跨度14.467410/8.396972秒，包含阻塞和稀疏帧，不是连续光学证明。配对首稿无依据0.1mm轨迹门槛导致游仙0.14219045mm残差失败，原失败保留；修订稿另存并按同输入/时长/tick核对、报告残差，未放宽支撑/ACK/时钟/数值门槛。

V4仅两个计数Shader改为workgroup归约，保留每体素有限检查、计数、浮点公式及纹理写入，不改filter/cull/更新率；独立17静审正反例、作者23fixture重跑通过，首稿审核器新增空行处理失败另存，非Shader失败。全局atomic次数减64倍但shared计数仍在且增加barrier，不称64倍提速或已定位全部成本。新Vulkan pair61.531秒exit0 clean，8原raw/isolated门槛全≤1ULP(max1/超1为0)，4端到端max3独列；13独立+24作者fixture通过，11完整ACK、165恢复closed、receiver=false。两shader实际部署hash单独核对，不能仅凭未含它们的路线12项source snapshot推断保持。

V4两图连续穿门wrapper74.329/79.796秒exit0 clean，各17独立正反fixture过；599/575ticks、66active10fallback/92active7fallback，43/54完整ACK共97，恢复165+28/208+2及closed。无名路线wall22.972856秒(旧51.233074、baseline14.496570)，游仙15.790978(旧36.128986、baseline14.692523)；单次观测分别降55.1601%/56.2928%，仍为baseline1.58471/1.074763倍。max post-draw3.844976/2.722632秒，最长fallback样本跨度6.938066/3.327604秒，包含阻塞/稀疏采样而非连续光学证明。无名三次足点exact，游仙V4与baseline exact、与旧V3最大0.14219045mm残差照报。保留V4但门口停顿仍明显，默认继续关闭，不称生产benchmark、低延迟或流畅性通过。dispatch失败分支、完整局部灯、UE阴影/全图画面/GPU逐片元epoch及正常性能仍未完成。

完整CPU归档包括realtime-sidecar-cpu-v1、realtime-pair-cpu-v2、realtime-sidecar-youxian-cpu-v2、realtime-receiver-independent-cpu-v3、realtime-house-route-independent-cpu-v1、realtime-house-baseline-independent-cpu-v1，以及realtime-workgroup-independent-static-v4、realtime-pair-independent-cpu-v4、realtime-house-route-independent-cpu-v4、realtime-house-youxian-independent-cpu-v4。Git只取14实时源码+1穿门诊断+本AGENTS及进度文档共17小文件；封存时最近远端只读仍18b0c3b、push尚未发生。详见 docs/REALTIME_TLV_PROGRESS_20261127.md；不称完整复原或美术验收。


2026-11-28 CPU定位与优化续记：“CPU计时V1/V2/V3、CPU文本V4、CPU分析V5”与旧“GPU工作组归约V4”分开命名。显式 `--tlv-stage-timing` 才启用有界内存计时，结束统一导出；默认入口/worlds未接实时生产器，receiver缺省false，默认试玩继续关闭。计时为同步函数墙钟而非CPU核/GPU硬件时间；父子inclusive、scan/bind/build/comment重叠，house事件延迟也不得相加。

V1/V2实跑定位门口主要耗在caster/receiver重装与重复verify，builder只占安装的一部分，余量不称Shader编译。V3 comments占进/出caster安装47.01%/47.69%、receiver70.46%/77.69%；该次多个阶段同时变慢，系统负载未隔离，不确定归因埋点。V2首审calls==bound条件错误、游仙V4首审各代绑定数必须相同错误均保留；原控制流build后跳过fixed-Y=false，游仙实际208→205→208，修订按每代真实数核对。

CPU文本V4保持同一regex/Unicode位置/LF与旧字符串行为，用repeat/join代逐字符拼接；SHA仅单次verify按Shader实例ID复用，下次重读，owner/原新代码/pass/priority/四uniform及错误顺序不变。203fixture引擎stdout1147项通过，JSON1146因结果先于文件打开检查构造；缺return解析失败保留。scan旧初始化取path错误保留，deferred修订59项clean；memo61项clean。CPU分析V5仅一次同步install内按完整String缓存注释/风险、按family+实际模板文本+源码缓存成功构建；首读/变更/移除模板槽保持原语义，unknown/error不存、Dictionary存入/命中均deep-copy，返回前清空，不跨install。244引擎测试及110独审通过；nested只证memo owner，不支持嵌套计时。build/comment现为logical wrapper，不是纯super执行。未改数值Shader/公式/纹理写入，未因此重跑新voxel，不冒称旧报告是本轮实测。

V4无名verify中位35.992→4.284ms但路线33.597777秒高于计时V1/V2，游仙25.215411秒也高于旧GPU V4，局部改善不称整体加速。V5双图218.609秒exit0clean；路线无名28.320491/游仙19.626735秒、caster进出1.146753/1.364717与1.100708/1.149747秒，maxpost2.233761/2.066088秒，失效到fresh4.284907/4.205785与3.415195/4.335282秒。599/575tick及相对各自CPU V4足点/phase/state/sim exact，42/41完整ACK、165+28/208+2恢复closed。每代实际build miss5/6，保留逐材质扫描和owner检查。无名165caster完整标签exact；游仙134原路径相同、74自动名后缀按明确映射后完整208行一致，原raw路径失败保留，不声称raw identity/GPU归属exact；receiver无完整inventory，不扩成逐Shader跨run核对。

V5路线仍高于旧GPU V4的22.972856/15.790978秒，系统负载未隔离，不报稳定提速率；门口仍约2秒绘制间隔及3–4秒新组延迟，默认关闭。完整复原、美术和流畅性验收未完成。实际V1/V2修订/V3/V4两图/V5双图及旧失败独立保存，本地大分析/JSONL/ACK不进Git；Git提交与推送只按实际执行另记。详情见 `docs/REALTIME_TLV_PROGRESS_20261127.md`。


2026-11-28 房屋绑定 V7：仅房屋失效且 receiver/caster 原身份、完整源码/模板、可见材质集合和引用图均通过才保留安装 Shader；通用失效/真实集合变化仍按 receiver→caster 顺序恢复并重装。原粒子 visible_instance_count 例外必须由实际 original_particles.gd 的 _emitters、draw/multi、父节点和 source 身份证明，且 shadow OFF；未知/伪 metadata、owner/source/容量/mesh/槽位/shadow 变化仍拒绝。保持 mode0 等当前 generation 新鲜 pair，age8/ACK/数值门槛不改，默认 TLV 关闭。

V6 四次转换均未命中；V7 干净30+60 CPU测试、123源码独审通过，实际双图98.390秒exit0clean及142审核自测/40输入稳定性通过。无名两次reused且无中途restore/install，路线13.405222→10.858271秒、maxpost1.144497→0.605975秒、fresh2.124222/2.331069→0.752735/0.707447秒；游仙208→205→208两次保守重装，route11.793684→12.099668秒、maxpost0.958445→1.110353秒，未改善。两图V6→V7脚点/phase/state/ticks/sim exact，59/92完整ACK及恢复165+28/208+2 closed。游仙74条自动节点名差异保留，不称跨runidentity；shader_assignments=0本身不是独立测量。单次带诊断结果非稳定性能/流畅性结论；String/int七条旧错误和先前未命中历史全部保留。

正常速度对照已归档 `artifacts/scene-comparison-20261128/compare.html`（9段本地视频，默认1×、无音频、独立时间轴）。用户实际完成两图原版行走；旧gdigrab冻结录屏不作有效证据。游仙原版行走捕获很稀疏，不能评价原作流畅度；无此次原版房屋录像，Godot进出屋是独立演示。Godot录像time_scale1、默认TLV关闭，不当V7性能证据。脚本/引用/解码已查，浏览器UI检查被工具因无法确定当前URL而停止，未声称点击播放验收。水面偏亮青蓝、沙草亮部偏白、无名箱桶显隐和屋内窗面仍待来源核对；不默认统一降亮度/删物体补齐差异。完整复原仍未完成，参见 `docs/SCENE_COMPARISON_20261128.md` 和 TLV进度末节。证据精确归档索引为 `workbench/reports/landscape-drift-20261127/house-reuse-and-video-20261128/archive-index.json`；大录像/资产不进Git。

2026-11-28 画面差异续记（已归档）：无名 Actor 导入漏读 bHidden/bActorEnableCollision 已按源 cooked map 恢复，17 Actor/20视觉/18碰撞、19新隐藏；游仙0。两图 viewer 存档均9条早期任务，缺28967/28968，原生 GetQuestStep 缺失None0不等于 PreQuest Num4=EQuestStep::Finished4。20个VisibleComponent Actor已核对，仅17初态隐藏，另3原可见保留；不称实现剧情系统。实际actor-runtime-v1 Vulkan98.547秒exit0，1060独审；四次直接house_driver状态切换非真实穿门，同机位前后水/植被未锁相。小型323、全source节点12175 CPU回归过。

源Vignette约.65候选已接默认，单启用unbound全权重override策略，native基类/JH构造默认true/1，unsupported回0并留reason；原房屋BP不改此项。16B push offset12，0旁路，原Film函数/参数/清理保持。编译VS/PS证明包内有对应操作，但未采原作最终permutation/CB；centered单视口，不扩成偏心/立体等价。冻结light-ab-v1 154.656秒exit0，四机位repeat/restored字节exact、109独审；RGB/RGBA分母错误首审保留后修正审核器，不改图/门槛。独立核心124 policy+19静审过，不替代GPU默认验证。

默认Vulkan两轮均失败，不能记默认GPU成功：v1无名5状态/强度.65/time_scale1后，游仙首绘制device lost；wrapper315.312秒超时exit null，sandbox taskkill Access denied且原记录owned_process_stopped=false；提权后仅终止本任务PID28700及child8264。v2相同验证脚本正常desktop提权，AMD Radeon780M，首次无名load即device lost，栈original_footsteps/select_map→place_at_source_actor_position→worlds168，在renderer.setup/Film之前；主任务仅停owned PID8260，wrapper exit1/180.391秒。不是图间重复shutdown的证明，仍未确诊GPU根因。D3D12 v3 main command queue初始化失败，两ERROR/一回落Vulkan WARNING，未进地图、无截图；持续AMD TDR下主任务仅结束owned console34700/child9552，wrapper exit1/211.625秒。三次default失败全部保留，不能声称D3D成功或实际验证了新功能，默认Vulkan不改。已停止GPU测试，不录新视频；正常速度及两图默认/重载验证待下次启动。无名片段/CPU/A/B通过都不得扩称整轮默认稳定、美术验收或完整复原。

v1 invocation误传重复exe/--path保留，v2已修正仍失败，不能当device lost根因。系统截至07:43:44的18条WER队列/归档记录去重为9个AMD LiveKernelEvent141，首次06:46:32早于v1，但06:54 actor、06:57 AB、07:15 sky仍成功，不能泛化永久失效。WER时间不等于精确挂起时刻，未读dump，未确诊驱动/应用/硬件根因。

显隐后仅无名cube/SH9刷新，旧缓存/哈希保留；游仙capture-v2恢复主图25通道max1失败保持，未部署游仙新缓存。早期整图统计与后续实际水域ROI分别记录，无名water-center遮挡剔除。正确ROI中.65暗角使无名左下Y-83.88/船右-2.02，游仙中心-0.81/左高亮-26.87/右下-36.08；0–255显示编码Y不是HDR能量，证实边缘影响强、中心水亮仍未解决，完整来源见SOURCE_VIGNETTE文档。水BRDF/卷积/透明受光差异与完整实时TLV仍未完成，默认TLV关闭；不统一压暗、删光层或用常量代替。归档已完成：workbench/reports/visual-restoration-20261128，review为artifacts/visual-restoration-20261128/index.html，完整hash索引、原日志及旧失败保留。本轮没有新正常速度录像，旧九段入口在review中单独标记。完整复原仍未完成，下一次启动先验证GPU稳定及两图默认/重载，再补录运动。核心代码版本以Git历史和远端为准。详见docs/VISUAL_RESTORATION_PROGRESS_20261128.md。


## 美术还原优先、玩法缩减（用户明确要求，2026-11-29）

- 用户最新明确“玩法不用完全复刻，主要是美术要尽可能100%还原”。后续工作优先还原无名岛、游仙村的构图/相机、资产与摆放、材质、光照/阴影、水体/大气、微动态和后期，不再把完整战斗、任务流程、成长/交互奖励及UI系统作为本轮完成条件。
- 保留行走、碰撞和进出屋，用于体验画面与空间。会影响画面的原状态仍须核对，包括角色/物体显隐、屋顶遮挡、室内外灯光/雾/反射、动画/粒子触发与天气；不得因不复刻玩法而全放出原隐藏NPC、混用不同剧情地图状态或删掉美术动态。
- “尽可能100%”是复原目标，不是已完成声明。导入数量、路由覆盖、源参数匹配和技术检查通过均不能替代实机视觉验收；不据此推算未测量的完成百分比。静态及正常速度行走/停留/回头应分别与原版对照。
- 唯一生产根继续为 `F:/逸剑godot`，不写回孤岛工程或旧组合。来源仍是cooked PAK、编译DXBC、原生EXE及实机记录，不称为原开发源码。可见几何/UV/法线/切线/细分继续经Blender MCP，Godot只做装配、材质/Shader、灯光、相机、动画和体验逻辑。
- 2026-11-29默认 `default-v4` Vulkan/Forward+短程回归147.547秒exit0，10PNG、两图各5状态、无名重载及退出通过；独立CPU77项通过且四份源码SHA匹配。它使用实际 `set_inside()` 切换标志，inside截图仍在室外，不是穿门/屋内构图/长期稳定性或完整美术验收。旧device-lost失败记录保留。
- 本轮详细范围、按美术划分的验收标准、证据与剩余边界见 `docs/ART_FIDELITY_PROGRESS_20261129.md`。默认TLV、反射/BRDF、景深及微动态仍按真实证据逐项推进，不用统一降亮/去色、删灯或固定倍率冒称原效果。
- 本轮两图水反射隔离完成，无名55.875秒/游仙28.485秒均exit0，冻结重复与恢复exact；独审99/352项通过。原公式主要增红稍提亮，未解决主要蓝亮，不接默认试玩。小型可复用工具在`tools/verification/water_brdf/`，默认不加载；后续优先查实际反射cube内容和Water/Ocean分层贡献，不重复把公式替换当预定答案。原版云影强变化，沙草单帧亮白不能直接归为曝光错误。
- 新正常速度录像含无名连续往返及游仙实际穿门返回，默认效果/time_scale1/TLV关闭。无名无损母版去掉开头1.7秒桌面取景等待，后续1148帧/38.3秒逐帧YUV与原片后缀一致；页面使用同时间戳/帧时长的H264压缩预览，不继承逐像素一致结论，无变速/调色；游仙30秒原片。两片已在浏览器实际播放，暂停和归零正常。30fps是采集设置，不能记作游戏帧率；旧取景失败/等待超时保留。阶段对照入口`artifacts/art-fidelity-20261129/index.html`、证据`workbench/reports/art-fidelity-20261129/`，不把本次定位/录制完成记为美术验收。


## 天空高度雾与反射输入修正（2026-11-29）

- 原height-fog先注入旧sky，reflection随后替换为无FOG sky，AtmosphericFog计算却假定输入已带H；已用实际Environment策略修正仅depth0未带H的天空合成，几何原式保持。BG_COLOR黑底替代误作全局天空的Ocean cube，原天空卡/大气/材质内Ocean cube保留。两图corrected-black反射与SH9同源成对更新，不用只改反射或未补雾黑底版本。
- 新策略只接受明确清色或审核过完整Shader指纹；未知返回unsupported并清理/回滚。320B UBO原hf_layer0.w padding为输入标志，默认true保留旧调用语义，实际main/capture传false。捕获提前拒绝的未挂载Camera已补释放，正常路径归viewport释放。
- 实际生产默认124.672秒exit0clean，无名→游仙→无名重载/15个set_inside状态/室内shutdown通过；非实际穿门或屋内构图验收。生产capture103.844秒exit0clean，两图各2次六面raw重复与冻结主图恢复exact，额外无名1→0→1运行恢复通过。独立CPU v2 258项通过；首稿status误判/路径错误保留，未改图像或阈值。
- 无名组合651/651过；游仙638/651，11组repeat每组3–28像素max1，旧态也变，固定水ROI相同，另2为派生失败。guarded候选两图等价图exact，但游仙v1 480.578秒timeout，v2有2repeat失败；全保留，不称长期稳定。天空float32验证支持遗漏修正，不是原UE GPU逐像素证据。
- 实看后水仍偏鲜青蓝，游仙远海仍较深。完整美术还原未完成，不按参数覆盖虚报百分比。默认实时TLV继续关闭。下一步核对原运行时反射内容/捕获时刻、远海层次与动态相位；不统一降亮/去饱和、删水层或删灯。无名旧water-center被遮挡无效，不可用来证明水不敏感。
- 本轮入口artifacts/sky-fog-restoration-20261129/index.html；证据workbench/reports/sky-fog-restoration-20261129/evidence/，旧生产备份同级deployment/。页面两图/机位/滑块已实测，原版单独未锁相展示。没有新运动录像，不拿旧视频充本轮。详见docs/SKY_FOG_RESTORATION_20261129.md；核心工具tools/verification/sky_fog/，原38个未跟踪uid保持。

## Water/Ocean 原生大气路径与接入（2026-11-29）

- 原版游仙村RDC帧1987确认Ocean九个颜色draw完整匹配VS37513/PS86222；Water颜色18651通过与折射18916共用Material/Factory/属性buffer及八张纹理定位，颜色VS/PS的cooked offset未知。两family有效旧AtmosphericFog 547条指令归一化逐行一致。无名岛运行permutation仍是相同材质依据的推断，不称已原生抓帧证明；资料仍为cooked/DXBC/shipping/运行证据，不称原开发源码。
- 新路径在WPO后使用径向射线与原translated origin0，以旧A替换水材质顶点HeightFog；不叠加两份雾。保留HeightFog fallback与原水层/几何。renderer只在enable_atmosphere时最后安装新owner，shutdown在house状态/信号变更前预检所有权；后续owner必须先撤销。原cube固定方向比较整体内容已接近，不能因近岸蓝亮就统一降曝光、去蓝或删灯/删水层。
- 源码链支持当前Godot4.7.2 ed1daf0bf主/capture显式Practical、physical=false、AE=false、multiplier1→E1；guard拒绝超出此共享E政策。室内sun30→3以scale1→.1同步，退出恢复。capture临时禁用顶点日轮但保留散射EMISSION，完整恢复shader/uniform/process；改捕获输入后cube与同源SH9须成对更新。
- v2分层候选无名98.594秒exit0，28捕获严格重复/禁用/恢复通过；游仙55.437秒exit1，28捕获有4组repeat失败：默认Ocean/Both各3px maxHDR.012939453125，附近baseline9px .006591796875、Ocean5px .00048828125。保守水ROI差异0，但无GPU material-ID，不扩大成全水面稳定或把陆地观感当归属证据；旧失败/阈值保留，不认定全部同根因。
- staged生产接入114.093秒exit0clean，两图实际set_inside、6主view UBO E1、室内重装、sun1→.1→1、E异常fallback、owner冲突原子拒绝及完整恢复通过。两图各2次6面capture，共24 raw faces，12对raw SHA一致，日轮覆写2材质/次、恢复通过；不称`.res`序列化全字节相同。原staged部分policy日志因Dictionary引用清理变空，材质E/sun及GPU UBO保留；正式checker改deep-copy，原报告不回写。
- 暂存副本实跑和正式生产复验分开保存；直接set_inside不等于穿门/屋内构图，冻结捕获不等于原版像素一致。生产部署/成对缓存/正式checker/默认重载/Git实际结果：已备份部署11文件，cube/SH9成对更新；checker62.156秒、default119.032秒、edges113.984秒均exit0clean。默认无名→游仙→无名15状态/室内shutdown过，边界4案例过。四份运行源码SHA与暂存一致，小型复验工具在tools/verification/water_atmosphere/；具体Git提交号按历史核对。详细事实与留项见`docs/NATIVE_WATER_ATMOSPHERE_20261129.md`，大型本地证据不进核心Git。
- 近岸鲜青蓝与亮度、反射乘色/BRDF/预滤波/透明受光及完整实时TLV仍待核对，默认TLV关闭；原运行show flags、GPU LUT内容及无名原生分支等缺口保留。美术尽可能100%是目标，尚未完成或验收，不按参数/测试覆盖推算进度百分比。

- 正式default另有游仙首次室外恢复781px max6/255差异，702px只差1级，之后同状态repeat exact；未确定根因，不能把状态检查通过写成整图exact或旧4项HDR失败已解。两图当前静态实看/浏览器滑块通过，本轮没有新正常速度录像。页面artifacts/native-water-atmosphere-20261129/index.html，证据workbench/reports/native-water-atmosphere-20261129/。


## 原版水纹理 mip 与 GPU 取证（2026-11-29）

- Water 的 11 张色彩/遮罩 PNG 原无 mip，已恢复源 BC1 每张 11 层共 121 层、7,691,112 字节；源压缩块逐字节保持，mip0 与原 PNG RGB 全相等。原 PNG 和六张法线保留，不调曝光/饱和度/参数，不改几何或默认后端。后续原始采样各向异性及 LOD 仍需核对。
- 无名 Vulkan v2 严格对照通过，游仙 Vulkan v2 12项图像差异失败保持；游仙 D3D12 严格对照通过，不改默认后端。各自 CPU 652项；Vulkan候选变化与观测漂移可区分但不豁免失败，不能称修复旧漂移。首次Image DDS加载失败及运行期间脚本SHA变化也保留；后续冻结副本使用ResourceLoader加载。
- 正式两图→无名重载/9态资源验真、反射capture24 raw/同源SH、缓存成对部署后复验通过。前置生产+capture独审887项；直接set_inside不是穿门，未验主图重复或长期性能。详见docs/WATER_SHADING_PROGRESS_20261129.md及同名evidence.json；大证据/备份在workbench/reports/water-shading-20261129，对照页artifacts/water-shading-20261129/index.html。
- 缓存部署后的最终独审472项通过；SH仅input记录路径迁移及LF序列化改变，其余字段和限定转换后的完整字节一致，v1原始两项字节差异失败保留。对照页已实际检查地图/机位切换、25%滑块及居中，候选前后与正式截图分别说明。
- 原GPU雨Z置1只量化其贡献，未部署固定Z/epsilon。原DebugPixel环境采样与真实GPU显著不一致，原cube mip0按模拟方向重算接近硬件，但失真原因仍未知，不据此认定Godot或原版LOD错误。portable取证工具只做CPU/退出码测试、未GPU复跑，历史v4/v6 strictfalse保留。
- 水面偏鲜青蓝/亮度仍未解决，环境BRDF/透明受光/景深及微动态继续核对。默认实时TLV关闭，未新增正常速度视频，未达到100%或美术验收。核心Git排除原始资产和大分析，38个旧未跟踪uid保持。



## Water各向异性采样与Git换行保护（2026-11-29）

- 当前17张Water资产（6法线+11颜色）显式各向异性，project cap16→8是单独全局变更。原游仙frame1987/event18651 s0为wrap/aniso8/bias0/LOD0至FLT_MAX，19次当前资产采样使用隐式导数；原t19/t20雨输入未完整复原。两运行日志共6次cap8支持全局选择，但不冒称全部材质descriptor或无名原生同帧已验。
- 两机位五阶段分离cap-only与Water-only。无名Vulkan89.297秒/660CPU过；游仙Vulkan54.406秒exit1保留16图像失败（CPU11组），默认控制PNG2px/附近HDR43px与PNG21px。游仙D3D诊断53.047秒/660过，不替代Vulkan失败、不改默认。相机首审失败经四行缓存/计数精确核验后修审核器，原报告保留；camera恢复后未额外render。
- 三代码文件与两图四缓存已部署。反射92.875秒exit0clean、24raw重复exact/304CPU过；同源SH重算。默认Vulkan127.437秒及最终120.125秒均exit0clean，两图→无名重载/9set_inside/室内shutdown。不是穿门步行、全图重复或长期性能。最终CPU1518过；首审6项错误室内/下层Shader预期失败保留，v2按精确规则修复后1483过。
- 水源码本机CRLF但Git LF原会破坏字节guard；renderer现仅对已知Water/Ocean做UTF8字节往返及CRLF→LF规范后SHA，真实内容、裸CR等继续拒绝。18case同引擎测试过，最终renderer23a7ffec86193c0e8242ce0a0ed26c17ce43ce37564c16ee2c64807d8f79a442。Water canonical LF6f546a49...、本机CRLF a2c7e662...；不按Git正常换行当内容损坏，也不删guard。
- sameexe SubViewport探针root/project/newSub均enum3且不赋值，只证明属性，未直接回读capture sampler。RenderDoc额外单帧21.828秒READY前device-lost/signal4、RDC0；natural_exit仅未强杀，非exit0/恢复，停止同类路径。未取得Godot GPU descriptor，不把源码/API推导充运行GPU证据。
- 对照页artifacts/water-sampler-20261129/index.html（Vulkan分离A/B+最终生产截图），大型证据压缩在workbench/reports/water-sampler-20261129，不进核心Git；小工具tools/verification/water_samplers，详细docs/WATER_SAMPLERS_20261129.md。旧38uid不提交。水偏鲜蓝/亮度、BRDF/透明受光、景深与微动态仍待核对，TLV默认关闭，无新正常速度视频，技术通过非美术验收。

## Water 副切线方向修正（2026-12-01）

- 两图 Water 原 GLB 无 TANGENT accessor，但实际 Godot 导入生成切线。源 UV 导数及原 DXBC 期望 B≈−X，实际 GPU 导入 B≈+X，相差179.972°；当前主 Water 仅在输入处 `binormal_basis=-BINORMAL`，不改资产。UV 导数 fallback 和独立折射 water_accumulate 路径本来正确，必须保留原式，不得一起翻；六张法线 DDS 与源哈希吻合，不默认翻绿色通道。
- renderer Water canonical LF guard 更新为8a3910a8c3555298e3bb7defb6ae2f270868b5b5678b2c47fe447de4706f1aa0；仍严格校验真实内容。两处原反射方向偏差3.744°/17.248°降到0.529°/0.155°，另近零法线点0.544°→0.716°残差保留。仅说明方向修正，不是水色、亮度或整个画面复原完成。
- v5首次0capture、13readback timeout保留；v5b收齐13capture，80.297秒exit1，候选repeat仍21 HDR像素不同，PNG和三点/两局部重复一致，不能豁免全图strict失败。原态control及restore通过。不得跨run套用旧Ocean后层A/T，原版Water event与Godot POST_TRANSPARENT也不能直接当同一阶段比色。
- 已重新捕获并成对部署两图cube/SH9：85.953秒exit0clean、24raw/12重复对exact，三项SH积分验证通过。默认Vulkan无名→游仙→无名114.938秒exit0clean，共15phase及3室内shutdown；独立CPU323项通过。未做新增穿门步行或长期性能验收，TLV仍默认关闭，未改灯光/曝光/底色/BRDF或Ocean。
- 大证据与备份留C盘water-contribution-20261129目录（本轮启动日），小摘要见docs/WATER_BASIS_20261201.md；正式孤岛未写入，38旧uid保留不提交。下一步重点是同run分离反射辐射输入/BRDF/后续Ocean；不得统一去蓝压暗冒充源码复原。


## Water细节等级与显式反射候选（2026-12-01）

- 默认仅两图准确主Water实例设置lod_bias128，优先已有完整网格，修正自动LOD改变UV/反光位置的问题；不改Ocean、其他LOD或几何/UV。游仙原draw25350索引有直接证据，无名为同源资产推断，128不等于任意距离强制base。局部正确击中亮云可能更亮，不称降亮修复。
- LOD后两图cube/SH9成对刷新：capture83.828秒exit0，24raw的12对重复exact；默认无名→游仙→无名121.375秒exit0，15状态/3次室内shutdown通过。逐个导入基线核对3378/1784个非Water偏置不变，Water资源引用保持。独立432项通过不等于美术验收。
- 新水面对照CMD/--source-water-brdf显式加载候选，F8切0/2、Tab隐藏提示。普通入口不加载。顺序transparent_sky→BRDF→vertex_atmosphere，反序恢复；capture必须明确抑制并恢复EMISSION反射，不能只清RADIANCE。
- 同raw cube模式1/2才隔离BRDF；模式0/2也包含Godot过滤与raw差异。同输入三点反射红×1.46–1.48、绿基本不变、蓝+1–2%，不是全图提亮47%。整体青蓝/偏亮仍未解决。透明pass实际UBO flags偏移2700、limiter位8；勿用项目全局roughness limiter值误判，E仍1。
- 候选历史游仙capture前后147px/227channels仅+1/255，右上背景虚焦交界，水域exact；仍保留全图严格失败。v8/v9/v10少量整图差异也未豁免。Rain Z、压缩/WPO、过滤/水层/景深和TLV仍有缺口。无新正常连续录像。详见docs/WATER_REFLECTION_20261201.md及C盘water-contribution-20261129/final-crosscheck。38旧未跟踪UID继续保留、不提交。

## 水层、景深与有限调色 LUT 研究（2026-12-01）

- 本轮仅研究，生产视觉与默认入口未改。Godot23capture有13条全图严格失败，三17×17水域各阶段重复/恢复一致不能豁免。Water/Ocean均覆写33.2740974秒，而Scene UBO/折射仍19.6984329秒；这是诊断混杂，不是已证明生产运行时钟分裂，不据第二点折射大差直接判公式错。
- Ocean为覆盖合成，三点下层透射约.685/.574/0，不能加法拆光或删层。EdgeFoam fix_alpha_border改5670像素RGB确为输入问题，源11级BC3已恢复但未部署；隔离恢复RGB对三个水域扭曲前后无影响，不能当大块水色主因。
- 原frame1987事件18936偏移/18948模板回写、18957景深准备、19122景深重组加末尾透明层、19448生成32³LUT、19473Tonemap、19488FXAA已按绑定/反汇编确证。资源ID复用须带事件解释；原Tonemap shader为编码sRGB，GodotT5为display-linear，不能直接相减。RTV srgbCorrected未保存，末端编码仍需验。
- 原版实际exposure1、vignette.65、居中视口与生产吻合；Film解析核心所有使用常量逐位相同。原景深3220cm、全分辨率无穷远CoC23.069568634px，与Godot32.2m/23.069551468px吻合，未发现倍数错误，但完整景深算法仍缺。
- **真实差异是解析Film替代有限32³LUT。** 原LUT生成.952381与采样1.05成对，不能单独补亮。真实Godot T4×暗角的第一中心解析R=0、LUT理想插值R=.04412，17×17平均少红约.03682；第二处方向相反。初用preDOF水色作任意函数输入的小差不能排除此因。已量化局部偏青蓝贡献，尚非全场主因或修复完成；下一轮优先同HDR输入GPU LUT隔离A/B，避免二次gamma，再同步诊断水材质/折射时间。
- 原回放v1长路径错误/冷读失败、v3三个全图稳定失败、v4四个全图/局部失败保留。v4折射后三ROI6读exact，景深前两ROI最多差.000977/.001953，第三exact；只限定局部重复量级，不认全图稳定。LUT/CB/曝光各重复一致。CPU预览两侧来自Godot数据，不是原版截图、未部署、preFXAA。大证据留C盘layer-dof-20261201，摘要docs/WATER_LAYER_DOF_20261201.md；正式孤岛不写，38旧UID不提交，无新正常速度录像。

## 有限Film LUT默认落地（2026-12-01后续）

- 两图现在默认分别按室外/室内CB生成32³、10bit量化的LUT（RGBA32F保码值），原log寻址/三线性/.952381与1.05配对，采样后解码回display-linear交Godot。原解析核心、曝光1、暗角.65未改。F9切旧解析/新表；`--source-film-analytic`选旧路径。F8/BRDF仍另案默认未加载，不混称本轮改反射。
- 原捕获户外表仅诊断，不入生产/核心Git、室内禁止复用；真实生成户外98,304RGB码对原表90,242exact/8,062差1且原表均低1，原因未定。不能声称原表位精确或偷偷floor/减码补齐。
- 同输入GPU理想三线性严格53/57、加alpha56/60，保留4fail；最近1/256权重解释全部1939有效输入至max4.491e-7，half与同次float RTZ全7936通道exact，非所有设备保证。末端实际PNG单次sRGB max1/255，漏/双编码模型max74码；fallback handler的实际输出与旧解析逐位一致。display-v1无COPY_FROM失败保留，v2自有纹理复制通过，恰1条故障注入预期warning。
- staged无名9capture71.782s exit0；游仙49.828s exit1保留5严格失败，上游51px及重复PNG20px差1码，三水ROI同输入/重复一致。CPU两图各155项文件核对通过不豁免严格fail。实景CPU预测half仍.0361%/.0321%分量不同，权重边界敏感性解释不当全图oracle通过。
- 默认生产三访图/F9/室内外/短行走/清理有效，122.203s源文件保持、ERROR/WARNING0；唯一严格fail游仙F9恢复12px差1/255，无名exact。不是全套通过或长时性能/全通行验收，无新连续录像。初始化失败显示失败；可回退LUT失败显示实际旧解析模式，不以无Film的HDR充当回退。
- 游仙水域2223个原截零红像素恢复，平均亮度仅−.000053；无名样区−.000123。属于局部小幅颜色改善，整体偏蓝偏亮仍未解决，不是美术验收。下一步先统一诊断Water/Ocean/折射时钟再比较，保留原s3 sampler/RTV末端取证及1码差、景深/反射/TLV缺口。
- 证据C盘film-lut-gpu-20261201，概要`docs/FILM_LUT_20261201.md`与`tools/verification/film_lut/`；大raw/原LUT不入Git，38旧UID不动，正式孤岛不写。
