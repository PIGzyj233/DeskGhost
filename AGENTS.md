# DeskGhost — Agent 协作与工程指南

## 1. 项目定位与协作方式
- **目标**：Windows 轻量 3D `.vrm` 透明置顶桌面宠物，带全系统鼠标点击计数与本地按日持久化。
- **协作风格**：用户以纯 Vibe 方式推进，不手写代码。默认由 Agent 直接修改脚本、场景与配置，完成构建和实机验证，**避免要求用户手动打开 Godot 编辑器点击菜单**（仅在必须目视确认桌面透明合成或实手点击时提示用户）。
- **保持极简**：只在明确需求下新增功能或菜单项；不要向正式代码里塞测试专用 CLI 标志或冗余配置旋钮。

## 2. 本地工具链与常用命令
- **便携版 Godot 4.7.2-stable**：`..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64.exe`（控制台版 `Godot_v4.7.2-stable_win64_console.exe`）。本机未全局安装 Godot 或 `.NET SDK`，请勿假设 `godot` / `dotnet` 在 `PATH` 中。
- **原生编译工具**：使用 Windows 内置 `C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe` 编译全局点击钩子。**注意：该编译器仅支持 C# 5 语法**（禁止使用 `$"..."`、`?.`、`nameof`、模式匹配等新语法）。

```powershell
# 启动桌宠（用户平时可直接双击 run.bat）
.\run.ps1

# 前台启动并输出 Godot 控制台日志
.\run.ps1 -Console

# 修改 native/GlobalClickHook.cs 后重新编译（输出 /target:winexe，无闪窗）
.\native\build_hook.ps1

# 增删 class_name 脚本后刷新 .godot/global_script_class_cache.cfg
..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe --headless --path . --import --quit
```

## 3. 目录与职责
| 路径 | 职责 |
| :--- | :--- |
| `project.godot` | 引擎配置：`gl_compatibility` 渲染器、透明/无边框/置顶/非嵌入子窗口、全透明清屏色、`60 FPS` 上限 |
| `scenes/main.tscn` | 主场景：柔和双光源（MToon sRGB 友好）、相机、计数胶囊 HUD、右键 `PopupMenu`、原生 `FileDialog` |
| `scripts/main.gd` | 窗口初始化与位置恢复、模型挂载、动态 8 顶点鼠标穿透、拖拽/滚轮缩放、托盘图标、弹跳反馈 |
| `scripts/vrm_loader.gd` | 运行时加载 `.vrm`（0.0/1.0）、归一化缩放居中、入树后刷新骨骼全局姿态与自然下垂站姿 |
| `scripts/global_click_listener.gd` | 启动 `GlobalClickHook.exe`，在后台线程阻塞读取 `READY` / `L` / `R` / `M` 并转发信号 |
| `scripts/click_store.gd` | 状态管理与持久化（`%APPDATA%\Godot\app_userdata\DeskGhost\state.json`） |
| `scripts/placeholder_pet.gd` | 无 `.vrm` 或加载失败时的内置 Q 版 3D 占位宠与双爪交替点击反馈 |
| `native/GlobalClickHook.cs` | 独立消息循环 `WH_MOUSE_LL` 鼠标钩子源码（`build_hook.ps1` 编译至 `native/GlobalClickHook.exe`） |
| `models/` | 运行时自动扫描目录（按文件名加载首个 `.vrm`）；默认内置 CC-BY 示例 `Godette_vrm_v4.vrm` |
| `assets/reference/` | 2D 概念定妆、正交四视图、表情特写与卡通道具透明 PNG 参考资产包（含 `.gdignore` 与 `ASSET_MANIFEST.md`） |
| `docs/CARTOON_3D_ASSET_WORKFLOW.md` | 真实参考图 → 2D 正交/细节参考图 → 卡通 3D 建模数字资产的可重复工作流规范（视图、细节、提示词与质检 SOP） |
| `addons/vrm/`、`addons/Godot-MToon-Shader/` | 上游 `V-Sekai/godot-vrm`（`master`）插件源码 |

## 4. 硬性约束与已踩坑（改代码前必看）

### 渲染与 Windows 窗口
- **锁定 `gl_compatibility`（OpenGL 3.3）**：本机为 NVIDIA RTX 4070，切到 Vulkan 易出现透明窗口黑底；D3D12 叠加 Win32 穿透样式兼容性不佳。
- **保留透明与子窗口配置**：不要移除 `viewport/transparent_background=true`、`environment/defaults/default_clear_color=Color(0, 0, 0, 0)` 和 `window/subwindows/embed_subwindows=false`（后者防止右键菜单与文件选择框被 `360×440` 小窗口或穿透区域裁切）。
- **克制后期与光照**：透明窗口下慎用 HDR / Bloom 等会污染 Alpha 通道的全屏后处理；`Compatibility` 在 sRGB 空间计算 MToon，保持轻量双光源避免肤色过曝或触及单网格光源上限。
- **穿透区域由 `SetWindowRgn` 实现**：Windows 上 `DisplayServer.window_set_mouse_passthrough()` 会裁切多边形外像素，调整宠物缩放/弹跳幅度/HUD 尺寸时需保留足够 padding，且仅在边界变化时更新。

### VRM 运行时加载（Godot 4.7 + `godot-vrm`）
- **勿修改或重命名 `addons/vrm/` 与 `addons/Godot-MToon-Shader/`**：插件生成的元脚本与材质硬编码了这两个路径；保持上游原样便于后续升级。
- **导出安全的导入标志**：`VrmLoader.load_vrm()` 必须保留硬编码 `8 | 16`（`IMPORT_GENERATE_TANGENT_ARRAYS | IMPORT_USE_NAMED_SKIN_BINDS`），不要直接引用导出运行时不存在的 `EditorSceneFormatImporter`；成功与失败分支都要调用 `unregister_gltf_document_extension()`。
- **入树后必须刷新骨骼全局姿态**：Godot 4.7 在节点进入场景树前修改 `rest`/`pose` 不会自动刷新 `bone_global_pose` 缓存。**挂载任何 `.vrm` 节点到 `_model_root.add_child(model)` 之后，必须调用 `VrmLoader.refresh_skeleton_pose(model)`**，否则四肢关节会严重扭曲。
- **骨骼旋转用世界轴反投影**：对 `SkeletonProfileHumanoid` 调整姿态时，先通过 `skeleton.get_bone_global_rest(idx).basis.inverse()` 将世界轴变换到骨骼局部空间（参考 `_rotate_bone_world_z()`），不要直接猜测局部轴。
- **保留 `.gdignore`**：`models/.gdignore` 与 `native/.gdignore` 用于跳过编辑器冗余导入，不要删除。

### 全局点击钩子与持久化
- **管道必须阻塞读取**：`OS.execute_with_pipe(exe_path, args, true)` 需保持 `blocking = true`（且只在后台 `_reader_loop` 线程读）；设为 `false` 会在子进程冷启动尚未输出 `READY` 时立即误判断开。
- **钩子回调零阻塞**：`GlobalClickHook.cs` 的 `HookCallback` 中禁止同步写控制台、文件或复杂逻辑，仅入有界队列并立即调用 `CallNextHookEx`，避免拖慢系统鼠标或触发 `LowLevelHooksTimeout` 静默脱钩。
- **不要过滤 `LLMHF_INJECTED`**：当前环境存在 GameViewer 远程桌面虚拟显示，过滤注入点击会导致远程操作漏计。
- **防残留与权限边界**：保留父进程 PID `WaitForSingleObject` 监视与 stdout 断管退出逻辑；受 Windows UIPI 限制，普通权限进程无法捕获管理员权限前台窗口的点击（属预期边界，勿私自要求 UAC 提权）；未经用户明确要求，勿扩展为全局键盘钩子。
- **原子落盘**：保持 `ClickStore` 2 秒防抖 + 退出时写 `.tmp` 再替换，不要每次点击同步写盘。
- **后续导出注意**：导出独立 Windows `.exe` 时，需将 `native/GlobalClickHook.exe` 复制到导出目录同级的 `native/` 下。

## 5. 改动后的验证规范
1. **脚本与类缓存**：新增或重命名 `class_name` 后运行 `--headless --path . --import --quit`，确认退出码为 `0` 且无报错。
2. **渲染与透明通道检查**：涉及 3D、模型、骨骼、光照或 HUD 的改动，在系统临时目录编写一次性 `SceneTree` 脚本（**用完即删，勿留在仓库内**），实例化 `res://scenes/main.tscn` 并通过 `root.get_texture().get_image().save_png(...)` 导出 RGBA 截图亲自查看；同时校验角落像素 `alpha == 0.0` 与 `ClickListener.is_hook_ready == true`。（注：部分远程/非交互会话下 `CopyFromScreen` 会失败、`PrintWindow` 读不到硬件 OpenGL 表面，以视口帧缓冲截图为准。）
3. **资源与状态清理**：每次运行验证结束后，检查 `Get-Process GlobalClickHook -ErrorAction SilentlyContinue` 为空；若测试写入了假计数，请清理或恢复 `state.json`。
4. **勿操控真实鼠标**：不要未经用户同意用 `SendInput` 模拟系统点击。

## 6. 美术替换与待扩展方向（当前 intentionally omitted）
- **正式 `.vrm` 建议（Mac / Blender / VRoid）**：单文件 `.vrm` 放入 `models/` 或直接拖入窗口即可；桌宠显示尺寸小，建议控制面数 5k–30k、贴图 1K，Blender 程序化 Shader 节点需烘焙为贴图，骨骼/文件名使用英文 ASCII。
- **暂未实现的可选扩展**：眼球/头部跟随鼠标（待实现时需做角度钳制与阻尼，并注意多屏 DPI 映射）、自动眨眼/点击切换表情（可复用 `godot-vrm` 生成的 `AnimationPlayer` 表情轨道）、开机自启、独立单文件导出打包。
