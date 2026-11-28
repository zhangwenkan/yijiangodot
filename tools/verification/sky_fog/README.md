# 天空雾与反射验证

从独立工程根执行，引擎为 `tools/godot/Godot_v4.7.2-stable_win64_console.exe`，统一 `--path project`。报告参数必须指定可写新目录或文件。CPU测试使用 `--headless --rendering-method gl_compatibility --script <入口>`，GPU入口使用 `--rendering-driver vulkan --script <入口>`。所有入口在 `tools/verification/sky_fog/`。

- `test_policy.gd -- --test-report=<json>`：当前生产天空的15项分类、实际高度雾注入/恢复、未知输入拒绝。Compatibility下体积雾冲突负例的警告是预期行为。
- `test_capture_cleanup.gd -- --test-report=<json>`：提前失败时独立相机释放，以及正常视口拥有相机时的释放/场景标志/时间恢复。只调用清理方法，不运行capture或READER。
- `verify_default.gd -- --map=wuming --hide-ui --source-rendering --source-distortion --source-atmosphere --production-sky-out=<新目录>`：真实默认无名→游仙→无名重载，15个set_inside状态和退出清理，不代表实际穿门步行。
- `verify_capture.gd -- --map=wuming --hide-ui --source-rendering --source-distortion --source-atmosphere --capture-refresh-out=<新目录>`：实际生产捕获器两图各两次六面严格重复、主图恢复、额外无名1→0→1时间恢复。可用 `--capture-refresh-map=wuming|youxian` 限定单图，或显式 `--capture-refresh-skip-live` 跳过额外live测试；结果记录缩减范围。

GPU任务串行，建议通过 `tools/verification/run_source_separate_translucency.py` 的受管进程包装运行并设超时。不要用headless解析替代GPU验证，也不要放宽游仙历史重复像素差异。完整证据与残余问题见 `docs/SKY_FOG_RESTORATION_20261129.md`。
