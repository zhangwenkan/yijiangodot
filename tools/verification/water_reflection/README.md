# 水面反射试玩验证

这里保留本轮实际使用的两份小型验证源码，不保存截图、日志和逆向分析数据。

- `verify_controls.gd`：通过引擎 InputEventKey 实际派发 F8、Tab、D/A，检查候选模式、界面隐藏、正常速度短程往返和卸载。与 C 盘本轮 `playable-candidate/verify_playable_controls.gd` 字节一致。
- `audit_water_lod_policy.gd`：对已加载的 `world` 调用 `audit(world, slug)`；读取原始 PackedScene 基线，确认指定 Water 的偏置为128、mesh引用不变及基础索引数25350，其他导入网格的偏置保持原值。它不实例化第二张地图，也不声称读取GPU实际选中LOD。

在仓库根目录运行实际 Vulkan 检查；输出必须是一个尚不存在的绝对路径，有足够空间。示例：

```powershell
& '.\tools\godot\Godot_v4.7.2-stable_win64_console.exe' --path '.\project' --script "$PWD/tools/verification/water_reflection/verify_controls.gd" --rendering-driver vulkan --resolution 1280x720 -- --map=youxian --source-rendering --source-distortion --source-atmosphere --source-water-brdf --water-controls-out=C:/water-review-controls
```

完整图资源须按仓库本地资源说明补齐。`--headless --check-only`只能检查语法，不能代替GPU验证。测试会自行截图、释放按键并退出；不要同时运行其他GPU测试。默认地图重载、缓存生成与独立数值复核的冻结脚本/结果位置见 `docs/WATER_REFLECTION_20261201.md`。
