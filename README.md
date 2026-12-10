# DeskGhost · 小云 3D 桌面宠物

> **写在前面**：本人是**黄霄雲**的粉丝，**DeskGhost（「小云」3D 桌面宠物）是为黄霄雲而作的同人向桌面陪伴作品**——把舞台上爱唱歌、弹键盘、打架子鼓的元气身影，变成一只透明置顶、会跟着你的每次点击与敲击一起律动的小小手办，陪在电脑桌面陪你工作、学习与听歌。
>
> *本项目为纯爱发电的非商业粉丝创作；原始真人参考照片已在本地通过 `.gitignore`（`ghostPhotoes/`）隔离，仓库仅保留自制 2D 概念设定图、自建 3D 资产及程序源码。*

<p align="center">
  <img src="assets/reference/character/hero_energetic.png" width="260" alt="小云 2D 概念定妆图" />
  <img src="assets/reference/character/pose_singing_eyes_closed.png" width="260" alt="小云闭眼唱歌概念图" />
</p>

---

## 项目亮点

- **根据黄霄雲「宇宙无敌号 2.0」厦门场小猫造型制作**：2.5 头身手办比例、双猫耳毛绒帽配不对称云朵/星星/花朵发饰、麻花针织毛衣与双层星钻纱裙，搭配麦克风、电子琴、架子鼓三套同世界观舞台道具。
- **Windows 透明置顶 + 精准鼠标穿透**：基于 Godot 4.7（`gl_compatibility` / OpenGL 3.3）实现无边框透明窗口，通过动态 Alpha 轮廓多边形穿透（`WindowHitRegion`），只有宠物本体与底部胶囊 HUD 接收操作，桌面其余区域完全穿透不挡工作。
- **全系统点击 & 键盘律动计数**：独立 Win32 原生低级钩子进程 `GlobalClickHook.exe`（`WH_MOUSE_LL` + `WH_KEYBOARD_LL`），零阻塞管道通信、不抢占窗口焦点，记录每日与累计点击次数并按日自动持久化。
- **4 种舞台演出模式**：**待机 / 手持唱歌 / 弹电子琴 / 打架子鼓**，每次全局鼠标点击或键盘敲击都会触发骨骼摆臂、指尖按压琴键（带高光变色）、鼓槌击打鼓面（带 BlendShape 形变）与漂浮音符粒子。
- **0 BlendShape 一体头模动态表情**：针对图生 3D 一体化脸部网格，运行时沿眼眶曲面采样生成贴面眼片（眨眼 / Wink / 开心弯月眼 `^ ^`），并在 1K 贴图嘴部 UV 区实时修补底色 + 超采样绘制多态嘴型（微笑 / 猫嘴 `ω` / 唱歌圆嘴）。
- **5 档每日里程碑与玻璃拟态控制台**：随着每日点击累积，依次解锁「晨雾微吟 → 微光开麦 (800) → 星河合弦 (2000) → 霓虹共鸣 (3800) → 安可星穹 (6000)」，同步切换主题色、徽章与音符特效；支持 3D 环绕视角记忆、缩放、托盘安静模式、开机自启，也支持拖入任意第三方 `.vrm` 模型换装。

---

## 完整创作工作流总结（真实照片 → 2D 概念 → Tripo 3D → Blender 改造 → Godot 构建）

很多 AI 3D 项目停留在“抽卡看个大概”，一旦放进桌面小窗就会出现**比例失调、白衣灰边、左右发饰颠倒、材质油亮塑料感、手臂穿模**等问题。本项目完整走通并固化了一套**确定性、可复现**的四段式工作流（完整 SOP 见 [`docs/CARTOON_3D_ASSET_WORKFLOW.md`](docs/CARTOON_3D_ASSET_WORKFLOW.md)）：

```mermaid
flowchart LR
    A["1. 真实照片筛选与色板去偏色"] --> B["2. Gemini 原生 RGBA 概念图与级联正交四视图"]
    B --> C["3. Tripo AI 多视图角色生 3D / 单图道具生 3D"]
    C --> D["4. Blender 5.2 LTS 减面、1K 烘焙、T-pose 与 VRM/GLB 标准化"]
    D --> E["5. Godot 4.7 运行时柔化、UV/曲面表情、乐器联动与打包"]
```

### 第一步：根据真实照片生成 2D 概念图与正交四视图

为了消除一次性“长句盲抽四视图”带来的跨视角漂移与左右镜像错乱，2D 阶段使用官方 Gemini API（`gemini-nano-banana-3`，`v1beta/interactions`）并施加了 5 条硬约束：

1. **参考照片清洗与去偏色 Albedo 色板**：
   - 精选 `≤ 8` 张无强紫红舞台染色光、无他人/杂物粘连的高信噪比实拍图，在多模态请求中为每张图注入独立的前置标签，显式声明**“仅提取什么 + 严格忽略什么”**。
   - 剥离环境光，禁用 `#FFFFFF` 与 `#000000` 极值防止高光死白与暗部死黑，并人为拉开浅色同系材质明度差（如纯白尖翻领 `#FAFAFC` ＞ 猫耳帽 `#F6F2EA` ＞ 蓬蓬短裙 `#F5F1E8` ＞ 奶白丝袜 `#F5E7E0` ＞ 麻花毛衣 `#F3EFE6` ＞ 奶油中筒靴 `#EFE9DA`）。
   - 胸牌与领带尾标上的商标文字统一做无字几何化脱敏，避免 AI 贴图生成扭曲伪字母脏斑。
2. **级联锚点依赖（Anchor Chaining）而非单图硬拼四视图**：
   - 先单点打磨 `hero_energetic.png`（`3:4` · 2K · 2.5 头身手办比例）作为唯一审美门禁。
   - 定稿后，以 `hero` 为锚点生成严格平视 `0°` 的 `ortho_front.png`（`1:1` · 2K · 双臂外展 `40°` 空手 A-pose），并将其锁定为**第一比例锁**。
   - 依次派生 `ortho_back.png`（按背面推演契约补全 180° 盲区：平整后腰带、无背包翅膀、双低马尾避开腋下）、`ortho_left.png` 与 `ortho_right.png`（双锚定 `front + left` 保持侧面剪影厚度一致）。
3. **双坐标系防翻转 & 绑骨拓扑留隙**：
   - 提示词中同时标定 `WEARER'S LEFT/RIGHT`（穿戴者左右）与 `VIEWER'S LEFT/RIGHT`（画面左右），确保帽子左侧的浅蓝云朵发夹/三星夹与右侧的浅粉小花/薄荷串珠环绝不互串。
   - A-pose 腋下、双腿内侧保留纯透明通道防止 3D 网格粘连；所有手持物与背包在人物正交图中一律清空，单独拆分为同世界观的纯道具 3/4 视图（`microphone_3q.png`、`keyboard_3q.png`、`drum_kit_3q.png`）。
4. **原生透明 RGBA + 边界 BFS 清噪 + 0px 拼接**：
   - 接口强制 `image/png` + `background: "transparent"`（禁止白底抠图产生锯齿）。
   - 仅对贴近画布边缘且 `alpha ≤ 12~18` 的外围解码底噪执行 4-连通 BFS 清零，完整保留半透白纱与毛绒抗锯齿过渡；通过 6 项自动断言后，按 Alpha 包围盒等高无损拼接为 `turnaround_4view.png`，同时产出表情材质板 `detail_and_expressions.png` 与独立表情图 `expr_wink.png`。

<p align="center">
  <img src="assets/reference/character/turnaround_4view.png" width="88%" alt="2048px 高四视图正交拼接（front / left / back / right）" />
</p>

<p align="center">
  <img src="assets/reference/props/microphone_3q.png" width="22%" alt="粉色闪钻麦克风概念图" />
  <img src="assets/reference/props/keyboard_3q.png" width="33%" alt="卡通电子琴概念图" />
  <img src="assets/reference/props/drum_kit_3q.png" width="33%" alt="猫耳星星架子鼓概念图" />
</p>

> 更多细节与完整 Prompt 模板可查阅 [`docs/CARTOON_3D_ASSET_WORKFLOW.md`](docs/CARTOON_3D_ASSET_WORKFLOW.md) 与 [`assets/reference/ASSET_MANIFEST.md`](assets/reference/ASSET_MANIFEST.md)。

---

### 第二步：利用 Tripo AI 将概念图转为 3D 模型

2D 正交图与纯道具图质检落盘至 `assets/reference/` 后，进入 Tripo AI 图生 3D：

1. **角色多视图建模**：不使用横排拼接长图，而是将 4 张独立的 `2048×2048` 正交单图严格按朝向投喂对应槽位：
   - `Front` ← `ortho_front.png`
   - `Back` ← `ortho_back.png`
   - `Left` ← `ortho_left.png`（人物左侧面，鼻尖朝画面右侧）
   - `Right` ← `ortho_right.png`（人物右侧面，鼻尖朝画面左侧）
   - 开启**人形自动绑骨**，获取初始带骨架的 3D 高模。
2. **道具单图建模**：分别上传 `microphone_3q.png`、`keyboard_3q.png`、`drum_kit_3q.png` 生成**无骨骼静态网格**。
3. **原始高模隔离**：Tripo 直出原始 `.glb` 统一暂存于本地 `assets/raw_3d/`（已在 `.gitignore` 中忽略，不膨胀 Git 仓库体积）。

---

### 第三步：Blender 5.2 LTS 渲染调优与标准化改造

Tripo 直出的高模通常面数过高、贴图偏大、人物停留在 A-pose、部分道具轴向与细节不利于实时演奏动画，因此使用 **Blender 5.2 LTS** + [`VRM-Addon-for-Blender`](https://github.com/saturday06/VRM-Addon-for-Blender) 进行标准化工程改造：

| 资产 | 输出路径与格式 | 减面后三角面数 | 贴图规格 | Blender 关键改造内容 |
| :--- | :--- | :---: | :---: | :--- |
| **小云主角色** | `models/00_ghost_pet.vrm`（VRM 1.0） | `29,999` | `1024×1024`（1K） | 1. 拓扑减面与 1K 贴图烘焙；<br>2. 对齐正面朝 **`+Z`**、标准 **55 根 Humanoid 骨骼**；<br>3. 将建模 `40°` A-pose 规整为**标准水平 T-pose** 休息姿态以适配 VRM 规范；<br>4. 排查末梢权重分布（拇指末端存在向裙摆延伸的权重，引擎侧对应跳过手指驱动以免拉扯裙摆） |
| **舞台麦克风** | `models/props/microphone.glb` | `10,000` | `1024×1024`（1K） | 无骨骼静态网格，减面烘焙 1K 贴图，校准握持中心偏移，记录网格内置 `18.5°` Z 轴倾角供引擎手部挂点精确补偿 |
| **卡通电子琴** | `models/props/keyboard.glb` | `18,000` | `1024×1024`（1K） | 底面严格对齐 `y = 0`；校准琴键与猫耳谱架正面朝向演奏角色；拆出独立可动琴键节点（`Key*`），支持引擎按指尖落点实时下压与变色反馈 |
| **卡通架子鼓** | `models/props/drum_kit.glb` | `24,000` | `1024×1024`（1K） | 底面对齐 `y = 0`，确保底鼓正面猫耳星星徽标面向镜头；为各鼓面制作 **BlendShape 形变目标**，供引擎在鼓槌敲击瞬间驱动鼓皮回弹震动 |

---

### 第四步：Godot 4.7.2 实际构建与引擎侧打磨

改造后的 `.vrm` 与 `.glb` 进入 **Godot 4.7.2-stable** 完成桌面宠交互与视觉终调：

1. **透明窗口与显卡兼容架构**（`project.godot`、`scripts/main.gd`、`scripts/window_hit_region.gd`）
   - 锁定 `gl_compatibility`（OpenGL 3.3）渲染器并关闭嵌入子窗口（`embed_subwindows=false`），规避 Windows 独立显卡下透明窗口黑底与弹窗被 `360×440` 小窗裁切的问题。
   - `WindowHitRegion` 以 20 Hz 对窗口渲染帧 Alpha 通道降采样，构造 even-odd 扫描线多边形调用 `DisplayServer.window_set_mouse_passthrough()`，实现平滑、低开销的像素级边缘鼠标穿透。
2. **VRM 运行时加载与塑料感柔化**（`scripts/vrm_loader.gd`）
   - 集成上游 `godot-vrm`（`addons/vrm/`、`addons/Godot-MToon-Shader/`），使用导出安全的导入标志加载 VRM 0.0/1.0 并自动归一化身高居中。
   - **Godot 4.7 骨骼刷新坑修复**：在节点入树后调用 `refresh_skeleton_pose()`，用世界轴反投影到骨骼局部空间，再让双臂自然下垂 `±65°` 并强制刷新全局姿态缓存，避免四肢扭曲。
   - **运行时 PBR 材质柔化**：在内存副本中将角色 `StandardMaterial3D` 的 `roughness_texture` 绿通道重映射抬升至 `[0.78, 1.0]`，并将 `metallic_specular` 降至 `0.16`、`normal_scale` 降至 `0.50`，配合柔和双方向光（`KeyLight` + `FillLight`），彻底消除 AI 模型的油亮塑料感，还原针织毛衣与手办哑光质感。
3. **无 BlendShape 一体网格的双轨动态表情**（`scripts/pet_animator.gd`）
   - **眼部曲面贴片**：绑定到 `Head` 骨骼 `BoneAttachment3D` 下，按眼眶局部椭圆区域投影生成贴合曲面的微凸 `ArrayMesh`，运行时用程序绘制带软羽化肤底与深咖睫毛的 `ImageTexture`，自然呈现随机眨眼、双眨、Wink 与点击开心眯眼（`^ ^`），转头跟随（`±24°` 偏航 / `±15°` 俯仰）也不穿帮。
   - **嘴部贴图 UV 修补与超采样绘制**：针对一体头模无嘴部 BlendShape 的限制，直接在 1K 贴图嘴部区域（`MOUTH_UV_RECT`）执行 **Coons 双线性边界插值**抹除原静态嘴巴并展平该区法线，随后以 `4×4` 超采样实时切换微笑、猫嘴 `ω`、轻启与唱歌圆嘴状态，配合最短停留防抖防止高频输入鬼畜闪烁。
4. **多模式舞台演出与乐器物理联动**（`scripts/pet_stage.gd`、`scripts/instrument_performance.gd`）
   - 待机、手持麦克风唱歌、弹电子琴、打架子鼓 4 种状态一键切换，道具通过 `BoneAttachment3D` 或地面舞台锚点自动挂载。
   - 每次点击或按键都会驱动手臂节拍动作：电子琴模式下指尖定位对应琴键下压并泛起暖橘余晖；架子鼓模式下左右鼓槌交替击打不同鼓面并触发 BlendShape 回弹。
5. **原生全局计数、HUD 与跨平台打包**
   - `native/GlobalClickHook.cs`（用 Windows 内置 `csc.exe` C# 5 编译器编译为无窗口 `GlobalClickHook.exe`）监听全系统鼠标与键盘事件，通过无阻塞队列 + 阻塞管道通信，自带父进程退出自毁与 Windows 开机自启注册表写入。
   - `ClickStore` 采用 2 秒防抖 + `.tmp` 原子替换落盘到 `%APPDATA%\Godot\app_userdata\DeskGhost\state.json`，并按“模型 × 舞台模式”分别记忆右键拖拽的 3D 观察视角。
   - 提供 Windows 便携版 + Inno Setup 安装包构建脚本（`build_release.ps1`、`installer/DeskGhost.iss`）及 Android 独立触控查看器打包脚本（`build_android.ps1`）。

---

## 操作指南（Windows 桌面版）

| 操作 | 功能说明 |
| :--- | :--- |
| **左键拖拽宠物** | 在屏幕任意位置自由移动桌宠（设置面板内可开启“贴近屏幕底边”或锁定拖拽） |
| **右键拖拽宠物** | 3D 环绕旋转观察角度，并按当前模型与演出模式自动保存视角 |
| **鼠标滚轮** | 实时缩放宠物尺寸（`0.5× – 2.0×`） |
| **右键单击 / 点击齿轮按钮** | 打开主题毛玻璃「演出台与设置」面板（切换演出模式、帧率 `30/45/60`、置顶、音效粒子、自启、载入其他 `.vrm` 等） |
| **直接拖入 `.vrm` 文件** | 即时切换展示其他 VRM 0.0 / 1.0 二次元模型（也可放入 `models/` 目录自动扫描首个加载） |
| **系统托盘图标** | 左键切回显隐（安静模式：隐藏桌宠窗口但保持后台计数），右键呼出快捷菜单 |

---

## 本地运行与构建

### 环境要求

- **Godot 4.7.2-stable**（脚本默认读取上级目录 `..\tools\godot-4.7.2\`，或通过环境变量 `GODOT_EXE` 指定）
- **Windows .NET Framework 4.x 内置编译器**（`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`，用于编译 `GlobalClickHook.cs`）
- **可选发布打包依赖**：`rcedit-x64.exe`、Inno Setup 6（`ISCC.exe`）以及 Godot 4.7.2 对应导出模板（Windows / Android）

### 常用命令

```powershell
# 直接启动桌宠（或双击根目录 run.bat）
.\run.ps1

# 前台启动并查看 Godot 控制台日志
.\run.ps1 -Console

# 重新编译原生全局鼠标/键盘钩子
.\native\build_hook.ps1

# 打包 Windows 便携版与安装程序 (输出至 dist/DeskGhost-Setup-1.0.0.exe)
.\build_release.ps1

# 打包 Android 独立触摸查看器 (输出至 dist/DeskGhost-android.apk)
.\build_android.ps1
```

---

## 目录结构

```text
DeskGhost/
├── assets/
│   ├── branding/          # 应用图标与 Windows ICO
│   ├── fonts/             # 打包内嵌思源黑体 / 思源宋体 (OFL-1.1)
│   ├── reference/         # 2D 概念定妆、正交四视图、表情板与道具参考图
│   └── ui/                # 里程碑徽章、模式图标、音符粒子切图
├── docs/
│   └── CARTOON_3D_ASSET_WORKFLOW.md  # 真实图 → 2D → Tripo → Blender → Godot 完整 SOP
├── installer/             # Inno Setup 安装脚本与简体中文语言包
├── models/
│   ├── 00_ghost_pet.vrm   # 小云主角色模型（VRM 1.0，29,999 面）
│   ├── Godette_vrm_v4.vrm # 备用 CC-BY 示例模型
│   └── props/             # microphone.glb / keyboard.glb / drum_kit.glb
├── native/
│   ├── GlobalClickHook.cs # Win32 WH_MOUSE_LL / WH_KEYBOARD_LL 全局钩子源码
│   └── build_hook.ps1     # C# 5 无闪窗编译脚本
├── scenes/main.tscn       # 主场景（双光源、相机、HUD、设置面板）
├── scripts/               # 核心 GDScript（VRM 加载、表情动画、舞台演奏、穿透、计数存储）
├── addons/                # 上游 V-Sekai/godot-vrm 与 Godot-MToon-Shader 插件
├── run.bat / run.ps1      # 一键启动脚本
├── build_release.ps1      # Windows 便携包与安装包一键构建
└── build_android.ps1      # Android APK 导出脚本
```

---

## 致谢与版权声明

- **灵感与献礼**：谨以此项目献给歌手 **黄霄雲**，感谢她的歌声与舞台能量带来的陪伴。
- **内置模型与插件**：
  - 主角色「小云」（`models/00_ghost_pet.vrm`）及配套 2D/3D 舞台道具资产由作者基于粉丝创作流程自制。
  - `models/Godette_vrm_v4.vrm` 依据 Creative Commons Attribution 3.0 Unported (CC-BY) 协议附带，版权归原作者 SirRichard94 与 VRM 适配作者 Lyuma 所有（详见 [`models/LICENSE.txt`](models/LICENSE.txt)）。
  - VRM 加载与着色器基于开源项目 [`V-Sekai/godot-vrm`](https://github.com/V-Sekai/godot-vrm) 与 `Godot-MToon-Shader`。
  - 界面字体使用 Noto Sans SC / Noto Serif SC（详见 [`assets/fonts/LICENSE.txt`](assets/fonts/LICENSE.txt)）。
