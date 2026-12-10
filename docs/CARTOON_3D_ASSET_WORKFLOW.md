# 真实参考图 → 卡通 3D 建模数字资产标准工作流规范

本文档将 DeskGhost「小云（`models/00_ghost_pet.vrm`）及舞台乐器三件套（`models/props/*.glb`）」从真实照片到可运行 3D 资产的实证过程，固化为一套**确定性、可重复、反“抽卡”**的工程化标准作业程序（SOP）。后续新增角色、换装或配套场景道具时，直接按本规范替换参数槽位执行。

---

## 1. 核心设计原则：如何消除“抽卡随机性”

一次性“写长句盲抽”之所以不可控，是因为同时让模型猜测**画风比例、舞台去偏色、多视角几何一致性、左右非对称归属与透明抠图边界**。本工作流通过 5 条硬性工程约束将随机生成收敛为确定性管线：

| 失控根源（抽卡模式） | 确定性收敛机制（本工作流） |
| :--- | :--- |
| 多张实拍照片混入舞台紫红光、路人衣袖、背景纱幔与水印 | **图前标签隔离**：精选 `≤ 8` 张高信噪比照片，每张图片前绑定独立文本标签，显式声明“仅提取什么 + 严格忽略什么”，并预先锁定去偏色 Hex 固有色板 |
| 同时并发生成多视角或单图直出四视图，导致跨视角头身比漂移 | **级联锚点依赖图（Anchor Chaining DAG）**：先单点突破 `hero` 主形象定妆照（唯一主观审美门禁），再以定稿图锁死 `ortho_front`，其余正交视角全部以 `ortho_front` 为第一比例锁依次派生 |
| AI 默认镜像偷懒，导致发饰、胸牌等左右非对称细节反复颠倒 | **双坐标系强约束**：所有视角提示词同时标定 `WEARER'S LEFT/RIGHT`（穿戴者自身左右）与当前镜头下的 `VIEWER'S LEFT/RIGHT`（画面左右），右侧视图同时锚定正面与左侧剪影并显式指令互换配饰 |
| 白底生图后做阈值抠图，导致白毛绒、白翻领与半透白纱满是灰白锯齿 | **原生 RGBA 契约 + 程序化基线拼接**：强制 API 原生输出 `image/png` + `background: "transparent"`；仅用 4-连通边界 BFS 清除外框极微底噪，再用脚本按 Alpha 包围盒无损对齐拼接（基线误差 `0 px`） |
| 局部小瑕疵（如多画一枚发夹）就推倒重抽，破坏已对准的比例姿态 | **原图垫底增量纠偏**：将比例合格的 `v1` 初稿作为第一几何锚点连同局部特写照片喂回，仅下发增量修改指令，保持主体外框漂移 `≤ 1 px` |

### 端到端管线拓扑

```mermaid
flowchart LR
    P["真实照片筛选与 Albedo 色板标定"] --> H["阶段1: hero 定妆锚点 (3:4 2K RGBA)"]
    H --> G{"人工审美门禁: 比例/神态/穿搭"}
    G -- "微调槽位" --> H
    G -- "定稿锁死" --> OF["ortho_front 正交正面 (40度空手 A-pose)"]
    OF --> OB["ortho_back 正交背面 (180度盲区推演)"]
    OF --> OL["ortho_left 人物左侧 (脸朝右 90度)"]
    OF --> OR["ortho_right 人物右侧 (双锚定 front+left)"]
    OL --> OR
    OF --> ST["程序化 Alpha 质检与 0px 基线拼接"]
    OL --> ST
    OB --> ST
    OR --> ST
    H --> DE["detail_and_expressions 与独立表情图"]
    H --> PR["同世界观纯道具 3/4 图 (禁画人物与手)"]
    ST --> TR["Tripo 多视图/单图生 3D (归档 raw_3d)"]
    PR --> TR
    TR --> BL["Blender 5.2 轻量化 (<=30k面 / 1K贴图 / T-pose)"]
    BL --> GD["引擎交付 (PBR柔化 + 曲面眼片 + UV嘴型)"]
```

---

## 2. 输入清洗与固有色（Albedo）标定规范

在编写任何生图提示词前，必须先对原始真实照片做结构化拆解，建立单一事实源。

### 2.1 参考照片筛选准则（每轮调用 `≤ 8` 张）
1. **必选集合（5–7 张）**：1 张全身穿搭比例参考 + 1 张中性光正面胸领参考 + 2 张左右面部/发饰近景 + 1 张鞋靴/下装完整结构近景 + 1 张标志性元气神态参考（若涉及定制手持道具，单列 1–2 张道具特写，仅在生成该道具时喂入）。
2. **主输入剔除项（仅留作人工交叉核对，不喂给生图 API）**：
   - 强紫红/荧光蓝舞台染色泛光图（会污染全身白衣与肤色 Albedo）；
   - 身后紧贴伴舞羽毛翅膀、他人衣袖或大型近色道具（如白色云朵秋千白纱）的照片（极易被模型粘连长在角色身上）；
   - 手持大型杂物严重遮挡胸前领带、腰结或裙摆层次的照片。

### 2.2 照片级“提取事实 vs 显式排除”矩阵模板
向多模态接口传图时，**禁止连续裸传多张图片**。每张图片前必须紧邻注入一段文本说明，精确限定该图的采样职责：

| 照片编号 | 采样角色 | 提取的核心视觉事实（Extract） | 显式排除的干扰物（Ignore） |
| :---: | :--- | :--- | :--- |
| `Photo_A` | 全身比例 | 头肩腰腿比例、双层裙长、丝袜露肤区间与中筒靴高度关系 | 舞台大屏、身后桌椅、手持麦克风、双肩包、水印 |
| `Photo_B` | 中性光基准 | 真实暖白肤色与发色、空气齐刘海与公主切鬓角长度、麻花针织纹理 | 背景杂物、桌面文具、摄影贴字水印 |
| `Photo_C` | 左侧特写 | **穿戴者左侧**配饰形状/颜色/上下排列关系、领口水钻滚边与胸针 | 手持物、背景灯串 |
| `Photo_D` | 右侧特写 | **穿戴者右侧**配饰形状/颜色、特定表情口型 | 背景光斑、水印 |
| `Photo_E` | 鞋靴下装 | 靴口横向包边、外侧竖条纹、银钻搭扣、按扣位置、鞋头圆润度与粗跟厚度 | 座椅、地面投影、周围白纱装饰 |

### 2.3 去偏色固有色（Albedo）分层契约
为适配下游 3D 贴图烘焙与实时引擎（如 Godot `gl_compatibility` sRGB / MToon 双光源），色板标定须遵守三条铁律：
1. **剥离环境光**：将舞台暖黄/紫红投光还原为标准中性日光下的材质本色。
2. **禁用极值黑白**：禁止使用 `#FFFFFF`（受光即死白过曝，丢失褶皱法线感）与 `#000000`（暗部死黑吞没领带与靴边轮廓）；亮白上限控制在 `#FAFAFC`，深炭黑控制在 `#23242B`–`#25262D`。
3. **同色系近色材质分层**：当全身包含多件浅色/白色单品时，必须按材质反射率人为拉开明度与冷暖微差。例如已验证的「小云白系舞台装」分层基准：
   - 纯白尖翻领 `#FAFAFC`（最亮冷白）＞ 奶白毛绒帽 `#F6F2EA` ＞ 双层蓬蓬短裙 `#F5F1E8` ＞ 轻透奶白丝袜 `#F5E7E0` ＞ 竖向麻花毛衣 `#F3EFE6`（凹槽阴影 `#DCD4C6`）＞ 奶油皮质中筒靴 `#EFE9DA`（最暖象牙白）；辅以暖白肤色 `#FDE8DC` 与淡粉橘发色 `#F4B6A8`。

---

## 3. 视图工程体系（Views）

### 3.1 严禁“单图直出四视图”
不要让生图模型在一张画布内直接画四视图拼图：
1. 单张 2K 画布横排 4 人后，单人有效宽度不足 `500 px`，水钻袖口、胸针与鞋扣全部糊成噪点，无法满足图生 3D 与贴图投射精度；
2. 模型在同一张图内画多个人物时，头顶与脚底基线必然发生数像素至数十像素的梯形漂移；
3. 模型极易将左右侧视图画成简单水平镜像，导致左右非对称发饰/胸牌 100% 穿帮；
4. 任一视角出现瑕疵时无法独立重刷。

**标准做法**：每个正交视角均以 **`1:1` · `2048×2048` 独立生成**，质检通过后由脚本按非透明像素包围盒**零误差拼接**为 `turnaround_4view.png`。

### 3.2 标准视图清单与级联锚点矩阵

严格按以下表格顺序串行/分批生成（下游视图必须引用已落盘过检的上游成品图作为锚点）：

| 序号 | 资产标识与推荐路径 | 画幅 / 尺寸 | 视角与姿态硬性规格 | 必传参考锚点组合 | 下游用途 |
| :---: | :--- | :---: | :--- | :--- | :--- |
| **1** | `character/hero_<name>.png` | `3:4` · 2K | 微 `3/4` 全身（水平偏转 `10°–12°`），空手无包，最具生命力的招牌笑容与微动态站姿，双脚完整可见 | 精选实拍照片子集（5–7 张） | **全套视觉总锚点**（比例、五官、色板与材质渲染基准） |
| **2** | `character/ortho_front.png` | `1:1` · 2K | **严格正交平视 `0°` 正面**，零透视畸变；标准对称 **`40°` 空手 A-pose**，双腿髋宽平行不粘连，自然柔和微笑 | **`hero`（主锚点）** + 正面/细节实拍图 | 图生 3D `Front` 槽位、正面 UV 贴图基准、其余三视图比例锁 |
| **3** | `character/ortho_back.png` | `1:1` · 2K | **严格正交平视 `180°` 正背面**，严禁歪头回看；与正面像素级等高的 `40°` 空手 A-pose，手背朝向观者 | **`ortho_front`（第一比例锁）** + `hero` + 发质/靴子实拍图 | 图生 3D `Back` 槽位、未拍摄背面结构闭环 |
| **4** | `character/ortho_left.png` | `1:1` · 2K | **严格正交 `90°` 人物自身左侧面**（**脸、鼻尖、鞋尖严格朝画布右方**）；左臂沿体侧中线自然直垂不挡前后胸背剪影 | **`ortho_front`（第一比例锁）** + `hero` + 左侧配饰/靴子实拍图 | 图生 3D `Left` 槽位、左侧非对称配饰与侧面厚度基准 |
| **5** | `character/ortho_right.png` | `1:1` · 2K | **严格正交 `90°` 人物自身右侧面**（**脸、鼻尖、鞋尖严格朝画布左方**）；右臂沿体侧中线自然直垂 | **`ortho_front`（高度锁）** + **`ortho_left`（侧面剪影厚度锁）** + `hero` + 右侧配饰实拍图 | 图生 3D `Right` 槽位、右侧非对称配饰核对 |
| **6** | `character/turnaround_4view.png` | `~4:1` · 高 2K | **纯程序化合成（非 AI 生图）**：按 `front → left → back → right` 顺序统一上下 Alpha 基线无损拼合 | 上述 4 张过检正交单图 | 跨视角水平特征线（耳尖/肩/腰/裙/靴）对齐验收、Blender 垫图 |
| **7** | `character/detail_and_expressions.png` | `16:9` · 2K | 无框透明悬浮切图：上排 4 个核心表情头肩像（大笑眯眼、日常甜笑、俏皮 wink、惊讶圆嘴）+ 下排 4 组高精材质配饰特写 | **`hero`（主锚点）** + 对应局部高清实拍图 | 3D 局部贴图精修、面部表情设计总览 |
| **8** | `character/expr_<type>.png` / `pose_<action>.png` | `1:1` 或 `3:4` · 2K | 独立高精头肩表情（正面居中）或持物全身关键姿态（如手持麦克风闭眼唱歌，麦克风置于下巴侧下方不挡嘴型） | **`hero`** + `ortho_front`（或已定稿的 `prop_3q` 双锚定） | 运行时动态眼片/UV 嘴型绘制基准、骨骼程序化动作姿态对标 |
| **9** | `props/<prop_name>_3q.png` | `4:3` 或 `1:1` · 2K | **纯道具独立视图（严禁出现人物与手指）**；落地道具采用观众正面 `3/4` 微俯视角（水平 `22°–25°`、俯角 `16°–18°`），手持道具采用 `~38°` 对角悬浮展示 | **`hero`（仅作画风与色板参考）** +（第 2 件起追加首件定稿道具作 **同伴风格锁**）+ 道具实拍图 | 单图 AI 图生 3D 生成静态 `.glb` 场景/手持道具 |

---

## 4. 细节控制规范（Details）

### 4.1 头身比与目标视窗适配
- 针对桌面小窗（如 `360×440` 或 `480×440`）及 Q 版卡通角色，默认锁定 **2.5 头身手办比例**（类似黏土人 / 精致盲盒手办）：既保证小尺寸下五官与眼神高可读，又为领带胸针、双层裙摆、花纹丝袜与中筒靴保留充足的纵向建模空间（2 头身会过度压缩腿靴结构，3.5+ 头身在小窗内脸部过小）。

### 4.2 非对称元素双坐标系防翻转法则
AI 模型极易混淆“人物的左边”和“画面的左边”。凡涉及不对称设计（左右异款帽饰、单侧胸牌、偏分刘海、单边腿环），必须在提示词中**同时钉死两个坐标系**，并在四个正交视角按以下映射表显式展开，绝不留给模型自行推理：

| 正交视角 | 镜头朝向 | 角色自身左侧（`WEARER'S LEFT`）在画面中的位置 | 角色自身右侧（`WEARER'S RIGHT`）在画面中的位置 |
| :--- | :--- | :--- | :--- |
| **`ortho_front`（正面）** | 迎面 `0°` | **画面右侧（`VIEWER'S RIGHT`）** | **画面左侧（`VIEWER'S LEFT`）** |
| **`ortho_back`（背面）** | 背后 `180°` | **画面左侧（`VIEWER'S LEFT`）** | **画面右侧（`VIEWER'S RIGHT`）** |
| **`ortho_left`（左视图）** | 角色左外侧 `90°`（**脸朝画面右**） | **正对镜头完全可见**（严禁混入右侧专属配饰） | 被头部/躯干完全遮挡（不可见） |
| **`ortho_right`（右视图）** | 角色右外侧 `90°`（**脸朝画面左**） | 被头部/躯干完全遮挡（不可见） | **正对镜头完全可见**（严禁混入左侧专属配饰） |

### 4.3 3D 建模与绑骨拓扑友好性约束（防粘连契约）
正交四视图直接决定图生 3D 网格分割与自动绑骨权重质量，必须强制执行以下物理隔离：
1. **肩腋分离**：正交正面/背面统一采用双臂自然斜下外展约 **`40°` 的直臂 A-pose**，袖管与腰裙之间必须留出清晰的纯透明通道（`alpha == 0`），严禁叉腰、抱胸或手臂贴腿导致腋下网格粘连。
2. **长发让位**：正面将低马尾/长发顺滑收拢于胸廓外沿偏后，侧视图将马尾微向肩线后方撇开，确保衣领滚边、领结胸针、左胸铭牌、袖口与侧腰剪影 **100% 无遮挡**。
3. **下肢平行留隙**：双腿直立与髋同宽平行分开，大腿内侧丝袜与左右两只中筒靴内侧边缘**严禁接触**；鞋尖正朝前，双鞋底落于同一隐形水平基线（**严禁绘制地面横线、圆盘底座或投地阴影**）。
4. **剥离活动穿模源**：实拍中偶发出现的双肩包（肩带在 3D 中极易与针织毛衣/马尾穿模）、手持麦克风/荧光棒等，在角色本体正交建模图中**一律清空（空手无包）**；确需使用的物品全部独立拆分为 `props/*_3q.png` 纯道具资产，进入引擎后通过骨骼挂点（`BoneAttachment3D`）动态装配。

### 4.4 商标几何脱敏与小尺度高频结构简化
1. **文字与商标几何化脱敏**：真实衣物胸牌、领带尾标、乐器面板上的英文品牌名，生图模型极易渲染成扭曲伪字母并在 3D 贴图上变成脏斑。提示词中必须显式指令将其替换为**无字极简几何图形**（如“黑底加一道极简细白横线”或“光滑银框黑底空白金属牌，`NO text, NO brand lettering, NO gibberish`”）。
2. **高频细碎结构手办化概括**：
   - **键盘类**：放弃写实 88 键（小窗下会糊成摩尔纹条码），概括为 **32–37 颗加厚圆角琴键**，但必须保持音乐上正确的 **`2-3-2-3-2` 黑键分组规律**；
   - **鼓组/支架类**：显式禁止写实细铁丝三脚架与繁琐蝶形螺母，统一改为**加粗圆润哑光银管径 + 敦实圆头橡胶脚**；锁定**观众正面视角**，将踩锤隐藏于底鼓背面，确保底鼓正面主题徽标（如猫耳星星标）100% 无遮挡，圆鼓凳后置半露；
   - **网罩/蕾丝类**：麦克风金属网头指令为“干净简化的风格化编织网格”，裙摆下层白纱蕾丝指令为“层次分明的半透荷叶边 + 清晰银色亮边”，避免杂乱雾状噪点。

### 4.5 未拍摄盲区（`ortho_back` 180° 背面）确定性推演规则
真实生活/舞台照通常没有 180° 正背面，切忌留白不写任由 AI 发挥（常会凭空画出背包、蝴蝶结翅膀或回头脸）。必须单独提供 `BACK_CONTRACT` 显式规定：
- **环形闭合延续项**：帽子后脑包覆与双猫耳水平对齐、衬衫翻领银钻边绕颈一周闭合、双层散钻蓬蓬裙与半透蕾丝整圈延续、丝袜后侧同等密度小花簇、中筒靴口炭黑横条整圈闭合、双靴**外侧**黑竖条仅出现在左靴左外缘与右靴右外缘；
- **背面收敛不重复项**：正面腰部的缎面大蝴蝶结在背面收敛为**平整光滑的同色缎面腰封**（不在后腰重复堆叠大蝴蝶结）；针织毛衣背片保持干净竖向麻花纹；双低马尾在后颈清晰分缝并以简约素色发圈束起，自然垂落且避开腋下通道。

---

## 5. 模块化提示词工程（Prompts）

拒绝每次从零手写提示词。将所有资产的 Prompt 拆分为 **Layer 0（图前标签）+ Layer 1（全局风格渲染契约）+ Layer 2（角色穿搭圣经）+ Layer 3（背面推演契约）+ Layer 4（单视角/单道具增量指令）** 五个代码化积木块拼装。

### 5.1 Layer 0：多模态参考图前置标签模板（API `input` 图文交替组装）
在请求体中，按 `[文本标签 1, 图像 1, 文本标签 2, 图像 2, ..., 最终合成 Prompt]` 顺序排列：

```text
# 喂入原始实拍照片时：
[Reference photo <ID>] <该照片负责提供的精确局部事实>. Ignore <该照片中必须剔除的灯光/背景/手持物/水印>.

# 喂入上游已定稿生成资产作为锚点时：
[Anchor asset <asset_name>] PRIMARY LOCKED <CHARACTER / PROPORTION / STYLE> ANCHOR: strictly match this exact <头身比/五官/垂直高度特征线/色板与材质质感>.
```

### 5.2 Layer 1：`STYLE_BIBLE`（全局画风、平光与原生透明硬契约 — 跨项目通用）
所有角色与道具资产**原封不动共用**此底层渲染契约，保证整套数字资产处于同一光照与材质世界：

```text
ART STYLE & RENDERING CONTRACT:
- High-end stylized 3D chibi cartoon asset (<HEAD_RATIO, e.g. 2.5-head-tall> Nendoroid / deluxe anime collectible vinyl figure proportion): big adorable rounded expressive head, soft full cheeks, compact cute torso, sturdy cute chibi limbs and rounded chamfered edges.
- Polished smooth stylized 3D rendering tailored for downstream 3D modeling, humanoid rigging, and soft MToon / PBR desktop-pet textures (crisp silhouette separation, cohesive matte knit / satin / soft leather / clean plush / bright crystal or brushed metal material reads).
- True neutral, soft, even daylight studio illumination ONLY. Show true albedo local colors with gentle soft occlusion shading so surface reliefs and folds stay readable. NO colored stage lighting wash, NO harsh directional shadows, NO cast floor shadow, NO pedestal, NO dramatic neon rim lights, NO bloom glare.
- Isolated subject on a 100% pure transparent empty background (true RGBA alpha = 0 outside the subject). NEVER paint a fake grey-and-white checkerboard grid, NEVER paint a solid white backdrop, NO floating sparkles/notes, NO text, NO borders, NO frames, NO watermarks.
- Keep the entire subject fully inside the canvas with generous uniform transparent padding (~7-10% empty margin on top, bottom, left, and right) so no ear tip, hair tip, fingertip, hem edge, or sole/foot is ever cropped.
```

### 5.3 Layer 2：`OUTFIT_BIBLE`（角色结构、色值与双坐标非对称圣经模板）
在单个角色生命周期内只编写一次，被 `hero`、`ortho_front`、`ortho_left`、`ortho_right` 及表情图完整复用：

```text
EXACT CHARACTER & OUTFIT DESIGN (preserve subtle tone separation across same-family colors; avoid blown-out #FFFFFF or crushed #000000):
- SKIN & FACE: <肤色 Hex>, <腮红与唇色>, <瞳色与眼型高光特征>, <核心气质关键词>.
- HAIR: <发色主色/高光/暗部 Hex — 显式声明 NOT 某偏色>, <刘海结构>, <鬓角结构>, <后发/马尾位置与长度>.
- HEADWEAR & ASYMMETRIC ACCESSORIES: <帽型与主材质 Hex>.
  * Center / Front detail: <正中装饰与色值>.
  * ASYMMETRIC — WEARER'S LEFT side (viewer's RIGHT when facing front): <精确列举左侧配饰形状、数量、上下顺序与 Hex>.
  * ASYMMETRIC — WEARER'S RIGHT side (viewer's LEFT when facing front): <精确列举右侧配饰形状、数量、上下顺序与 Hex>.
- TOP & COLLAR & CUFFS: <上衣版型、织纹与 Hex>, <衣领滚边细节>, <单侧胸牌位置与无字几何脱敏描述 (NO readable text, NO gibberish)>, <袖口细节>.
- NECKWEAR / BROOCH: <领带/领结长度触达位置、材质 Hex 与胸针吊坠结构>.
- BOTTOM / SKIRT: <腰封结构 + 正面腰结>, <裙摆层数、表面点缀与下摆半透蕾丝/滚边细节>.
- LEGWEAR: <丝袜/袜子透明度、色值与表面花纹分布区间>.
- FOOTWEAR: <鞋靴筒高、主色 Hex、靴口包边、外侧（OUTER lateral side）竖条与搭扣位置、鞋头圆润度与鞋底粗跟色值>.
- STRICT EXCLUSIONS: NO backpack or straps. Completely EMPTY hands (NO microphone, NO wand). NO wings/feathers, NO chair, NO floor disc, NO watermarks.
```

### 5.4 Layer 3：`BACK_CONTRACT`（180° 背面盲区推演模板 — 专供 `ortho_back`）

```text
CONSISTENT SYMMETRICAL BACK VIEW DETAILS (extrapolate cleanly from front/side design):
- Rear of <帽型/头饰 Hex> wrapping cleanly over crown; asymmetric edge accents strictly stay on their true anatomical sides (WEARER'S LEFT = VIEWER'S LEFT from behind; WEARER'S RIGHT = VIEWER'S RIGHT from behind).
- <发色 Hex> cleanly parted/tied at nape, hanging downward clear of armpits so torso back silhouette remains unobstructed.
- Clean <上衣材质 Hex> back panel with collar wrapping neatly around back of neck. NO backpack, NO straps, NO rear torso bow, NO wings.
- Continuous flat <腰封材质> across back waist (NO oversized rear bow), continuing exact <裙摆/下装> layers and trims evenly around.
- Matching rear view of <腿袜> and <鞋靴>: top cuff trim continues evenly all around; outer lateral stripes/buckles visible strictly along outer silhouettes (left boot's left edge, right boot's right edge).
```

### 5.5 Layer 4：各标准视图与道具的增量指令模板（View / Prop Deltas）

#### A. 主形象定妆锚点（`hero_*` · `3:4`）
```text
Create the flagship full-body hero concept render of this adorable chibi 3D character faithfully inspired by the hairstyle, accessories, and outfit in the reference photos.
[拼入 STYLE_BIBLE]
[拼入 OUTFIT_BIBLE]
HERO POSE & EXPRESSION:
- Full-body slight three-quarter front angle (turned ~10-12 degrees so silhouette, headwear depth, and outfit layers read clearly head-to-toe, both feet fully visible).
- Lively energetic pose: bright joyful smile with sparkling expressive eyes, slight cute head tilt (~6 degrees), one open empty hand giving a friendly wave near shoulder height, other empty hand relaxed outward clear of waist, bouncy stance.
- Crisp silhouette separation between head, side locks, pigtails, sleeves, skirt/pants, legs, and footwear.
```

#### B. 正交建模四视图（`ortho_front` / `ortho_back` / `ortho_left` / `ortho_right` · `1:1`）
- **`ortho_front` 增量块**：
  ```text
  Generate a STRICTLY ORTHOGRAPHIC, dead-center FRONT VIEW 3D character modeling turnaround plate of the EXACT chibi character from the hero anchor image.
  [拼入 STYLE_BIBLE + OUTFIT_BIBLE]
  ORTHOGRAPHIC FRONT RIGGING POSE:
  - Flat orthographic camera at mid-body level, 0-degree yaw, 0-degree pitch, zero perspective distortion.
  - Symmetrical upright standing A-POSE: head level looking straight forward, shoulders horizontal, both arms straight angled downward-outward at ~40 degrees from torso with wide transparent gap between sleeves and waist/skirt; elbows unbent, empty open cute hands with relaxed separated fingers.
  - Long hair/pigtails draped neatly behind chest contours so shoulders, armpits, collar, chest badge, and necktie stay 100% unobstructed.
  - Both legs straight and parallel spaced hip-width apart (inner edges of legs and boots NEVER touching), toes pointing straight forward, soles on the exact same imaginary horizontal baseline (draw NO floor line or shadow).
  - Gentle upbeat neutral-happy closed/soft-parted smile suitable for 3D base mesh sculpting. Double-check asymmetric left/right details.
  ```
- **`ortho_back` 增量块**（必传 `ortho_front` 作第一比例锁）：
  ```text
  Generate a STRICTLY ORTHOGRAPHIC, dead-center 180-DEGREE BACK VIEW turnaround plate matching ortho_front's exact vertical proportions and 40-degree A-pose pixel-for-pixel horizontally.
  [拼入 STYLE_BIBLE + BACK_CONTRACT]
  - Flat orthographic camera 180 degrees behind character, zero perspective distortion, zero head turn (NO peeking over shoulder).
  - Exact matching 40-degree A-pose with wide transparent armpit/waist gap, backs of empty open hands facing viewer, parallel hip-width legs never touching, identical 7-10% top/bottom margins as ortho_front.
  ```
- **`ortho_left` / `ortho_right` 增量块**（右视图必同时传 `ortho_front` + `ortho_left`）：
  ```text
  Generate a STRICTLY ORTHOGRAPHIC true 90-DEGREE <LEFT / RIGHT> SIDE PROFILE VIEW (showing the CHARACTER'S OWN <LEFT / RIGHT> SIDE, so face, nose, front bow, and boot toes point straight toward the <RIGHT / LEFT> edge of the canvas).
  [拼入 STYLE_BIBLE + OUTFIT_BIBLE]
  - Flat orthographic camera at 90 degrees, zero 3/4 twist.
  - Prominently and exclusively showcase CHARACTER'S <LEFT / RIGHT> headwear accessories (<明确列出该侧专属配饰，并写明 Do NOT place 另一侧配饰 here>).
  - Pigtail/long hair angled gently behind shoulder line so front collar/tie thickness and back spine/skirt flare profiles remain unobstructed.
  - Straight <left / right> arm hanging smoothly along side midline (empty hand, full cuff visible); straight upright leg showing OUTER <LEFT / RIGHT> lateral boot stripe and buckle, sole flat on the exact same baseline height as ortho_front.
  ```

#### C. 贴图特写与多表情参考板（`detail_and_expressions` · `16:9`）
```text
Create a spacious production-grade 3D texture callout & facial expression sprite reference board on a 100% PURE TRANSPARENT RGBA background for the EXACT character in the hero anchor image.
[拼入 STYLE_BIBLE]
LAYOUT — 2 clean horizontal rows of floating isolated cutouts with generous transparent gaps (NO boxes, NO panel frames, NO leader lines, NO printed text/labels):
- TOP ROW — 4 floating chibi head-and-collar portraits (preserving exact asymmetric headwear clips):
  1. Joyful squeezed-shut crescent-eye laugh (^ ^) with wide cheerful open smile;
  2. Sweet daily bright round-eye gentle closed smile;
  3. Playful bouncy single-eye wink;
  4. Cute surprised wide-eyed small 'o' gasp.
- BOTTOM ROW — 4 zoomed-in high-resolution 3D material & accessory swatches (neutral flat lighting):
  1. <领结胸针与滚边翻领特写>; 2. <针织纹路与水钻袖口特写>; 3. <多层裙摆蕾丝与丝袜花纹并排特写>; 4. <鞋靴外侧黑条、银扣与鞋跟特写>.
```

#### D. 同世界观纯道具（`props/<prop>_3q` · `4:3` 或 `1:1`）
传入 `hero`（标签注明 `ART STYLE & COLOR PALETTE REFERENCE ONLY — DO NOT DRAW THE CHARACTER OR ANY PERSON!`），第 2 件道具起同步传入第 1 件定稿道具作 `COMPANION PROP STYLE LOCK`：

```text
Create a standalone cute chibi cartoon 3D stylized <PROP TYPE> visually designed to belong to the exact same miniature desktop-pet world as the style reference.
CRITICAL: PROP ONLY — DO NOT INCLUDE ANY CHARACTER, GIRL, FINGERS, OR HANDS.
[拼入 STYLE_BIBLE]
DESIGN & DETAILS:
- Proportion: Chunky, rounded Nendoroid / blind-box miniature scale with smooth chamfered bevels and thickened structural tubes/keys so every part reads crisply inside a small 360-480px desktop window (NEVER spindly photorealistic thin wires or tiny tangled hardware).
- Color harmony: <主色 Hex + 点缀色 Hex + 五金银/金/炭黑 Hex，呼应角色主色板且零乱码品牌字>.
- Functional & camera framing: <例如架子鼓锁定 TRUE AUDIENCE-SIDE FRONT 3/4 VIEW，清空底鼓正面踩锤遮挡并后置鼓凳；电子琴锁定 2-3-2-3-2 黑键分组与微俯 3/4 视角；麦克风锁定 ~38° 对角无手悬浮展示>.
```

### 5.6 局部瑕疵的确定性增量纠偏（严禁推倒重抽）
当某张图头身比、站姿、光照均已对齐，仅出现局部串扰（例如实战中 `ortho_left` 初稿耳边误混入右侧的薄荷串珠环）时：
1. 将该初稿重命名为 `<asset>_v1.png` 移入临时目录备份；
2. 将 `<asset>_v1.png` 作为**第一输入锚点**（标签注明：`Keep 99% of this exact image, pose, silhouette, and pixel bounding box identical`），辅以该部位的高清实拍特写图；
3. 追加增量修正段落：`ADDITIONAL ADJUSTMENT: Strictly replace ONLY <错误局部> with <正确局部结构与 Hex>, keeping head height, arm angle, boot baseline, and lighting completely unchanged.`

---

## 6. 原生透明 API 契约与程序化质检门禁

### 6.1 生图接口调用硬契约
以官方 Gemini API `POST /v1beta/interactions`（模型 `gemini-nano-banana-3`）为例：
- **输出格式强制锁定**：
  ```json
  "response_format": [{
    "type": "image",
    "mime_type": "image/png",
    "aspect_ratio": "1:1",
    "image_size": "2K",
    "background": "transparent"
  }]
  ```
- **零降级原则**：若接口返回非 `image/png` 或 `RGB` 三通道无透明图层，脚本必须**立即抛错中止**，严禁静默回退到白底色度抠图。
- **单资产幂等可重入**：生成脚本必须支持按资产名单独执行（如 `python generate_assets.py ortho_left`），并向 `generation_log.jsonl` 追加记录每次调用耗时、参考图列表与响应元数据。

### 6.2 外围解码底噪无损清零（4-连通边界 BFS）
原生透明生成模型的边缘背景偶发带有肉眼难辨的极微弱解码底噪（`alpha ∈ [1, 18]`），虽不影响观感，但会导致自动裁切包围盒（Bounding Box）误贴画布边缘。
- **标准清洗算法**：仅以画布最外一圈四边上 `alpha ≤ 12`（必要时放宽至 `≤ 18`）的像素为种子，执行 **4-连通广度优先搜索（BFS）** 将连通外围背景的 Alpha 置为 `0`。
- **安全性保证**：因为不触碰任何 `alpha > 阈值` 的轮廓屏障，角色内部的**半透白纱蕾丝、微透丝袜与毛绒帽檐抗锯齿渐变像素 100% 原样保留**。

### 6.3 自动化质检六项门禁与基线拼接标准
每张 PNG 落盘后必须跑过以下自动断言（任一 `FAIL` 即拦截修复，不得流入下游 3D 环节）：

| 检查项 | 自动化通过阈值 | 拦截的问题类型 |
| :--- | :--- | :--- |
| **1. 容器与通道** | `format == "PNG"` 且 `mode == "RGBA"` | 伪透明 JPG 或丢失 Alpha 通道的 RGB 图 |
| **2. 分辨率档位** | `max(width, height) ≥ 1500 px` | 接口回退到低清缩略图档位 |
| **3. 四角纯透明** | 画布四角 `16×16` 区域最大 `alpha == 0` | 整幅实心底色或烤死在像素里的伪灰白棋盘格 |
| **4. 四边防裁切** | 上/下/左/右最外 `1 px` 边线最大 `alpha ≤ 12`，且有效主体四周边距 `≥ 1.5%` | 猫耳尖、发尾、裙边、镲片或鞋底被画布截断 |
| **5. Alpha 分布健康度** | 全透占比 `15%–90%`，全不透占比 `≥ 5%`，半透过渡占比 `0.05%–25%` | 全空图、二值硬锯齿抠图（`<0.05%`）或大面积半透脏雾（`>25%`） |
| **6. 四视图基线零漂移** | `ortho_front/left/back/right` 按 `alpha > 8` 包围盒裁切并等比缩放至统一主体高度后无损粘贴（`Image.paste` 直接写入 RGBA，避免二次预乘混色），四列上下边界极差 `dy_top ≤ 2 px`、`dy_bot ≤ 2 px`（标准实现为 **`0 px`**） | 四视图跨视角忽高忽低，导致垫图建模错位 |

> **双底色目视终检**：自动断言通过后，脚本自动输出一张将透明 PNG 分别叠合在**深灰棋盘格、中性蓝灰纯底、浅灰白棋盘格**上的三联预览图，人工重点确认白色毛绒帽檐与半透白纱蕾丝在深色桌面上无灰白亮边、在浅色桌面上层次分明。

---

## 7. 下游 3D 建模转化与实时引擎交付闭环

2D 参考资产过检落盘至 `assets/reference/`（同目录放置 `.gdignore` 跳过引擎冗余导入）后，按以下固定工序转化为轻量运行时 3D 数字资产：

### 7.1 AI 多视图 / 单图生 3D（Tripo AI）槽位投喂契约
1. **角色多视图生成**：使用 4 张独立 `2048×2048` 正交单图（不要直接塞长条拼接图），严格按视图朝向对号入座：
   - `Front` ← `ortho_front.png`
   - `Back` ← `ortho_back.png`
   - `Left` ← `ortho_left.png`（确认槽位示例朝向：人物左侧面，**鼻尖朝右**）
   - `Right` ← `ortho_right.png`（人物右侧面，**鼻尖朝左**）
   - 开启人形自动绑骨（优先 VRM / 标准双足人形骨架）。
2. **道具单图生成**：分别投喂 `microphone_3q.png`、`keyboard_3q.png`、`drum_kit_3q.png` 独立生成**无骨骼静态网格**。
3. **原始高模隔离归档**：直出原始高模统一存入 `assets/raw_3d/` 并加入 `.gitignore`，避免数十 MB 的未减面高模撑爆代码仓库。

### 7.2 Blender 5.2 LTS 轻量化与标准化验收表
使用 Blender 5.2 LTS + `VRM format`（`saturday06/VRM-Addon-for-Blender`）完成减面、烘焙与骨骼/原点标准化后导出至 `models/`：

| 资产类型 | 目标格式与路径 | 三角面数预算（已验证基准） | 贴图规格 | 几何原点、朝向与骨骼硬性标准 |
| :--- | :--- | :---: | :---: | :--- |
| **主角色** | `models/<id>_<name>.vrm`（VRM 1.0） | `5,000 – 30,000`（小云实测 **`29,999`**） | `1024×1024`（1K） | 正面朝 **`+Z`**；55 根标准 Humanoid 骨骼；休息姿态由建模 A-pose 规整为**标准水平 T-pose**；检查手指/拇指末端权重是否渗漏至裙摆（若有渗漏须清理权重或在引擎侧锁死手指骨骼） |
| **手持道具** | `models/props/<prop>.glb` | `5,000 – 12,000`（麦克风实测 **`10,000`**） | `1024×1024`（1K） | 无骨骼静态网格；记录握持轴中心偏移与网格内置倾角（如麦克风 `-18.5°` Z 轴倾角），在 `RightHand`/`LeftHand` 的 `BoneAttachment3D` 下做一次性补偿 |
| **落地乐器/家具** | `models/props/<prop>.glb` | `12,000 – 25,000`（电子琴 **`18,000`**，架子鼓 **`24,000`**） | `1024×1024`（1K） | 无骨骼静态网格；**底面严格对齐 `y = 0`**；核实交互正面与观众正面朝向（如电子琴琴键与谱架旋转 `180°` 面向演奏角色，架子鼓底鼓徽标面向镜头），并留出胸前领带防穿模安全纵深 |

### 7.3 实时引擎（Godot Compatibility）质感还原与一体网格表情方案
图生 3D 产出的角色为**眼嘴画在贴图上的一体化头部网格（0 BlendShape）**且默认 PBR 粗糙度偏低，接入引擎时采用以下两项零破坏运行时技术即可达到手办级生动表现：
1. **运行时 PBR 塑料反光柔化**：仅在内存副本中将角色 `StandardMaterial3D` 的 `roughness_texture` 绿通道线性重映射抬升至 **`[0.78, 1.0]`**，同步压低 `metallic_specular = 0.16`、`normal_scale = 0.50`（不动第三方 MToon `ShaderMaterial`，保留乐器金属原有光泽），即可彻底消除脸颊与毛衣的油亮塑料感。
2. **无 BlendShape 动态表情双轨方案**（直接对标 `detail_and_expressions` / `expr_wink` / `pose_singing` 参考图）：
   - **眼部（眨眼 / 陶醉闭眼 / 单眼 wink / 开心弯月眼）**：在 `Head` 骨骼 `BoneAttachment3D` 下，沿眼部原始网格曲面射线采样生成贴面微凸 `ArrayMesh` 眼片，配合软羽化肤色底衬 + 抗锯齿深咖睫毛弧线 `ImageTexture`（`DEPTH_DRAW_DISABLED`），在正面及 `±24°` 转头跟随范围内自然贴合且不污染窗口透明通道；
   - **嘴部（微笑 / 猫嘴 `ω` / 轻启 / 唱歌圆嘴）**：避免使用易在顶光下产生浮边阴影的悬浮嘴片；直接定位 1K 贴图上的平坦嘴部 UV 矩形区，用 **Coons 双线性边界插值**从唇周真实像素无缝修补干净肤底并展平对应法线贴图，再以 `4×4` 超采样直接写入多态嘴型贴图，辅以最短停留时长（`0.30–0.65 s`）防止高频打字/点击下表情鬼畜频闪。

---

## 8. 新资产开发十步速查清单（Execution Checklist）

每次开启新角色或新系列道具制作时，按顺序逐项打勾推进：

- [ ] **1. 照片清洗**：从实拍集中筛出 `≤ 8` 张无强彩光、无紧贴遮挡的主参考图，填好每张图的 `Extract / Ignore` 标签。
- [ ] **2. 色板标定**：定下无 `#FFFFFF` / `#000000` 的去偏色 Albedo Hex 表，将同色系相邻材质拉开明度/冷暖梯度。
- [ ] **3. 模块填槽**：填写 `OUTFIT_BIBLE`（锁死穿戴者/观者双坐标非对称特征 + 商标无字几何化 + 空手无包排除项）与 `BACK_CONTRACT`。
- [ ] **4. 定妆门禁**：单跑 `hero`（`3:4` · 2K 原生 RGBA），通过三底色预览人工确认头身比、神态与穿搭还原度，锁死为总锚点。
- [ ] **5. 正交级联**：按 `ortho_front` → `ortho_back` / `ortho_left` → `ortho_right`（双锚定 `front + left`）顺序生成 4 张 `1:1` 2K 正交单图；局部小错一律用 `v1` 垫底做增量替换。
- [ ] **6. 对齐质检**：运行边界 4-连通 BFS 底噪清理、6 项 RGBA 自动断言与 Alpha 包围盒基线拼接，产出 `0 px` 误差的 `turnaround_4view.png`。
- [ ] **7. 表情与道具**：锚定 `hero` 产出 `detail_and_expressions.png`（及所需独立表情/交互姿态图）与无人物/无手的 `props/*_3q.png`。
- [ ] **8. 图生 3D**：4 张正交单图按槽位朝向喂入 Tripo 生成绑骨角色，道具单图生成无骨静态网格，原始高模归档 `assets/raw_3d/`。
- [ ] **9. 轻量化标准化**：Blender 5.2 减面（角色 `≤ 30k`、道具 `10k–24k`）、烘焙 `1K` 贴图、角色转标准水平 **T-pose**（`+Z` 正面）导出 `.vrm`，道具校准底面 `y = 0` 或握点倾角导出 `.glb`。
- [ ] **10. 引擎实跑验收**：放入 `models/` 导出视口 RGBA 帧缓冲截图，确认四角 `alpha == 0.0`、PBR 哑光柔化自然、各视角旋转与动作无穿模及手指权重拉扯。
