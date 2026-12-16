# CHUNITHM 原版街机 3D 轨道倾角 / 相机透视考证与可调斜度数值规范

- **文档路径**：`specs/authentic_highway_tilt.md`
- **考证对象**：
  - 原版街机：`E:/Game/mate/`（CHUNITHM VERSE / X-VERSE / MATE `v2.50.0`，`chusanApp.exe` + `data/acroarts/nf_gamecamera.afb` + `data/svo/*.svo` + `data/A000/stage/*` + `data/db/*.bin`）
  - 当前工程：`lib/gameplay/renderer/highway_projection.dart`、`lib/core_types/models.dart`（`ChuniLayoutMath`）、`shaders/highway_3d.frag`、`specs/highway_3d_sync.md`
- **性质**：纯只读二进制逆向考证 + 数值校准与可调倾角架构规范（可直接作为 `HighwayProjection` / `GameplaySettings` 落地依据）

---

## 0. 核心结论速览（Executive Summary）

1. **已从原版街机二进制中直接提取出 100% 精确的 CHUNITHM 3D 轨道相机参数**（零估算、零猜测）：
   - 资产来源：`E:/Game/mate/data/acroarts/nf_gamecamera.afb`（内部源文件 `chu_nf_gamecamera_v10.afc`，由 `AcroartsTableRecord.bin` 条目 `ID=49: CAM_NF_Game` 加载），经 `chusanApp.exe` 内 `SpCameraMotion`（`0x01513e30`）与 `SpkCamera::buildPerspective`（`0x012724c0`）以及 `NotesManager@projView`（`0x00b41400..0x00b4158b`）逆向交叉验证。
   - **相机世界坐标（Eye）**：$\mathbf{E} = (0.0,\; 57.0,\; +44.0)$（右手坐标系，$+Y$ 向上，$-Z$ 向前）
   - **注视目标（LookAt Target）**：$\mathbf{T} = (0.0,\; 3.0,\; -146.5)$（略高于地面 $Y = 3.0$）
   - **相机光轴俯仰角（Pitch）**：$\theta_{\text{arc}} = \arctan\!\left(\frac{57 - 3}{44 - (-146.5)}\right) = \mathbf{15.8262^\circ}$
   - **垂直视场角（Vertical FOV）**：$\alpha_{y,\text{arc}} = \mathbf{27.50^\circ}$（长焦窄视角，$f_y = \cot 13.75^\circ = 4.08666$；`16:9` 下 $\text{FovX} = 47.02^\circ$，`Near = 1.0`，`Far = 1500.0`）
   - **16 轨世界几何**：16 轨 $X \in [-32, +32]$（单轨宽 `4.0`，外侧金边导轨 $X \in [-36, +36]$），判定线位于 **$Z_{\text{judge}} = -65.0$**，默认远端（Field Wall `ID_00`）位于 **$Z_{\text{far}} = -460.0$**（舞台甲板端 $-470.0$，音符生成端 $-550.0$，标线网格端 $-627.2$）。
   - **原版透视核心不变量（`Z = -65` 至 `Z = -460`）**：
     - 梯形收口比（顶边宽 / 判定线宽）：$\rho_{\text{taper,arc}} = \mathbf{0.2406}$（$24.06\%$，深度压缩比 $\gamma_{\text{arc}} = z_{c,\text{far}} / z_{c,\text{judge}} = \mathbf{4.1560}$）
     - 纵深透视加速比（判定线屏幕瞬时流速 / 远端屏幕瞬时流速 $= \gamma^2$）：**$\mathbf{17.27\times}$**
     - 时间中点 $s = 0.50$ 处屏幕高度进度（自判定线向上）：**$80.61\%$**

2. **当前 ChuniPort 实现（`lib/gameplay/renderer/highway_projection.dart`）的核心偏差诊断**：
   - **停靠模式（Classic Docked & Hidden Touchpad，现行默认路径）明显「偏立 / 顶边过宽 / 透视过平」**：
     - 代码第 624–627 行将远平面强行压缩为 `layoutZFarCam = 4.0`（注释误认为街机收口比约为 `0.356`），导致真实收口比 $\rho = \mathbf{0.3557}$（比街机原版 `0.2406` **宽了 `+47.8%`**！）。
     - 纵深加速比骤降至仅 **$7.90\times$**（不足原版 `17.27×` 的一半！），$s = 0.50$ 时音符仅位于 **$73.8\%$**（原版 `80.6%`），因此画面观感偏「立起来 / 像近俯视传送带」、缺乏 CHUNITHM 特有的深邃长焦跑道拉扯感。
     - 加上广角短焦（原代码 `fovY = 45.0°`, `pitch = 23.5°`）叠加 `botW = 98.75%` 全屏拉满，在 `1920×1080` 经典触控板停靠模式下梯形高宽比 $H/W_{\text{bot}} = 0.3386$（不及原版 `0.7030` 的一半），侧轨视觉倾角仅 `46.4°`（原版 `61.6°`）。
   - **非停靠旧路径（`_isLayoutDocked == false`，`zFar = 12.0`）则走向另一极端「过度窄顶 / 远端极度挤压」**：
     - 收口比仅 $\rho = \mathbf{0.1554}$（比原版窄 `-35.4%`），纵深加速比高达 **$41.38\times$**（原版的 `2.4 倍`），远端音符严重粘连。

3. **可直接落地的校准与可调倾角方案（Physically-Framed Orbital Camera）**：
   - 新增配置字段 **`highwayTiltAngle`**（`double`，单位：度 `°`，表示 3D 相机光轴俯仰下倾角 $\theta$）：
     - **默认值**：**`15.8°`**（精确内部锚定 `15.8262°`，100% 还原 SEGA 街机原版 `taper = 0.2406`、`17.27×` 加速曲线与 `FovY = 27.5°` 长焦透视！）
     - **可调范围**：**`13.0° ~ 36.0°`**，步进 **`0.5°`**（涵盖 `13.5°` 极速低趴深纵深 ~ `15.8°` 街机原版 ~ `20.5°` 旧版 ChuniPort 宽顶兼容 ~ `26.0°` 平板高可读 ~ `35.0°` 近俯视准平面）
   - **数学铁律保障**：采用「围绕判定线 $Z=0$ 定半径轨旋（$z_{c,\text{judge}} \equiv 3.762924$ 恒定）+ 远端精确视锥解算 $L_{\text{cam}}(\theta)$」模型，在 **任意倾角（`13°..36°`）、任意屏幕比例（`16:9` / `16:10` / `4:3` / `20:9`）、任意模式（经典触控板 / 隐藏全屏触控板）** 下：
     - 16 轨底边判定线与触控板格线 **100% 亚像素对齐**（误差 `< 2.2e-16`）；
     - 隐藏触控板底边延展至 $v = 1.0$ 时 $z_{c,\text{bot}} \ge 2.41 \gg z_{\text{near}} = 0.35$，**绝无奇点或倒挂畸变**；
     - 3D 立体 `AIR` 音符（$Y = 0.30$）在远端 $v_{\text{air,far}} \ge +0.0275 > 0$，**绝不顶边裁切**，且 `trackCoverRatio` 保持精确解析逆投影。

---

## 1. 原版 CHUNITHM 街机 3D 轨道相机与几何逆向考证

### 1.1 二进制证据链（`E:/Game/mate/` 只读提取）

| 证据文件 / 二进制地址 | 提取到的精确原始数据 | 物理 / 渲染含义 |
| :--- | :--- | :--- |
| `data/db/AcroartsTableRecord.bin` (`0x101e`) | `ID = 49 (0x31)`, `CAM_NF_Game` $\to$ `nf_gamecamera.afb` | 游玩主场景唯一 3D 轨道相机资产 |
| `data/acroarts/nf_gamecamera.afb` (`0x0170..0x0178`) | `f32 = 27.5000`, `1.0000`, `1500.0000` | **垂直视场角 `FovY = 27.5°`**，`Near = 1.0`，`Far = 1500.0` |
| `data/acroarts/nf_gamecamera.afb` (`Track[0]`, `id=0`, `0x04d4..0x055c`) | `Pos = (0.0, 57.0, 44.0)`<br>`Target = (0.0, 3.0, -146.5)` | 默认居中相机位置与注视点（`Up = (0, 1, 0)`） |
| `data/acroarts/nf_gamecamera.afb` (`Track[1..7]`, `Track[8..14]`) | `id=1..7`: `Pos.x = -0.014..-0.100`, `Target.x = -0.186..-1.300`<br>`id=101..107`: `Pos.x = +0.014..+0.100`, `Target.x = +0.186..+1.300` | 左右击打时的微小动态镜头偏摆（$Y, Z$ 恒定不变） |
| `bin/chusanApp.exe` `SpCameraMotion` (`0x01513e30`) & `SpkCamera::buildPerspective` (`0x012724c0`) | `sar eax, 1`（半角 `FovY/2`）$\to$ `fy = 1/tan(FovY/2)`，`fx = fy / Aspect`（`0x0127221e` 计算 `Aspect = W / H = 1920/1080`），`M[2][3] = -1.0` | 100% 证实 `27.5°` 为**完整垂直 FOV**（非半角），右手系 `-Z` 前向 |
| `bin/chusanApp.exe` `NotesManager@projView` (`0x00b414d0`, `0x00b41400`, `0x00b414f0`) | `worldX = (lane - 8.0) * 4.0`<br>`worldZ = -65.0 - deltaFrames * speed`（常量表 `0x0190f258 = -65.0`, `0x0190f204 = -550.0`, `0x0190f23c = 485.0`） | 16 轨宽 $64.0$（`[-32, +32]`），**判定线 $Z_{\text{judge}} = -65.0$**，音符生成远端 $Z_{\text{spawn}} = -550.0$（跨度 $485.0$） |
| `data/svo/chu_notesfield_line_white_16_v10.svo` (VBO `36v`, stride `24`) | `X: [-32.0, +32.0]`, `Y: 0.0`, `Z: [-627.2, 0.0]` | 16 轨分轨线网格（步长 `4.0`），向远端延伸至 `-627.2` |
| `data/A000/stage/stage000001/nf_label_basic_0001_yellowring.afb` (内嵌 `notesfild.svo` / `side.svo`) | `X: [-36.0, +36.0]`, `Y: 0.0`, `Z: [-470.0, 0.0]` | 标准轨道底板（含左右各 `4.0` 宽发光金边导轨），`BgStageObject` 变换矩阵为单位阵 `Scale = (1,1,1)` |
| `data/db/PlayOptionFieldWallPositionTableRecord.bin` | `ID_00 = -460.0`（步进 `+23.0` 至 `ID_11 = -207.0`，后续 `-179.4, -151.8, -110.4, -64.4`，`ID_16 = -55.2`） | 轨道挡板 `FieldWall` 0 档即默认可见地平线 **`Z = -460.0`**；满档 `ID_16 = -55.2` 精确落于 1080p 屏幕最底边 `v = 1.012`（交叉验证 `FovY = 27.5°` 绝对无误！） |
| `data/svo/ntt_tap_01.svo` & `ntt_airup_01.svo` | TAP 单轨 `X: [-1.96, +1.96]`, `Y: 0.02`, `Z: [-4.4837, +5.6046]`（前后比 `44.4% / 55.6%`）<br>AIR-UP 高度 `Y: [0.00, 15.57]`（归一化 `15.57 / 32 = 0.4866`） | 与当前引擎 `Y_air <= 0.50` 及 TAP 前后厚度比 `43.3% / 56.7%` 高度吻合 |

### 1.2 原版街机 1920×1080 精确投影剖面

设相机原点 $\mathbf{E} = (0, 57, 44)$，光轴单位向量 $\mathbf{f} = (0, -\sin\theta_{\text{arc}}, -\cos\theta_{\text{arc}}) = (0, -0.27272, -0.96209)$（$\theta_{\text{arc}} = 15.8262^\circ$），相机上向 $\mathbf{u}_c = (0, \cos\theta_{\text{arc}}, -\sin\theta_{\text{arc}})$，$f_y = 4.08666$，$f_x = f_y / (16/9) = 2.29875$。对地面 $Y = 0$ 上各关键深度点投影结果如下：

| 轨道关键位置 | 世界 $Z$ | 相机深度 $z_c$ | 屏幕 $v$ (`0`顶~`1`底) | 1080p $y$ (px) | 16 轨宽 $W_{16}$ (`%W` / px) | 含侧边栏宽 $W_{\text{rail}}$ |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **理论无穷远消失点** | $-\infty$ | $+\infty$ | `-0.0792` | `-85.5 px` | `0.00%` (0 px) | `0.00%` |
| **分轨线网格末端** | `-627.20` | `661.30` | `0.1038` | `112.2 px` | `11.12%` (213.6 px) | `12.51%` |
| **音符生成起点 (`NotesMgr`)** | `-550.00` | `587.03` | `0.1270` | `137.2 px` | `12.53%` (240.6 px) | `14.10%` |
| **舞台底板末端 (`notesfild`)** | `-470.00` | `510.06` | `0.1581` | `170.8 px` | `14.42%` (276.9 px) | `16.22%` |
| **默认远端 (`FieldWall ID_00`)** | **`-460.00`** | **`500.44`** | **`0.1627`** | **`175.7 px`** | **`14.70%` (282.2 px)** | **`16.54%`** |
| **FieldWall 中档 (`ID_10`)** | `-230.00` | `279.16` | `0.3544` | `382.8 px` | `26.35%` (505.9 px) | `29.64%` |
| **相机注视点正下方 (`Target`)** | `-146.50` | `198.82` | `0.5297` | `572.0 px` | `37.00%` (710.4 px) | `41.62%` |
| **判定线 (`GoalLine`)** | **`-65.00`** | **`120.41`** | **`0.9261`** | **`1000.2 px`** | **`61.09%` (1172.9 px)** | **`68.73%`** |
| **1080p 屏幕最底边 ($v=1.0$)** | `-56.44` | `112.17` | `1.0000` | `1080.0 px` | `65.58%` (1259.1 px) | `73.77%` |
| **FieldWall 满档 (`ID_16`)** | `-55.20` | `110.98` | `1.0116` | `1092.5 px` | `66.28%` (1272.6 px) | `74.56%` |

> **关键几何解读**：
> - 在原版 32 英寸 16:9 街机屏幕上，顶部 HUD 占约 `0..160 px`，轨道可见远端（$Z = -460$）恰好紧贴 HUD 下方 `y = 175.7 px`（`v = 0.1627`）展开；判定线位于底端上方 `80 px` 处（`y = 1000.2 px`，`v = 0.9261`），有效轨道纵跨 **`824.5 px`（占屏高 `76.3%`）**。
> - **原版核心透视特征（归一化至 $X \in [-1, +1]$，即所有 SEGA 世界单位 $\div 32.0$）**：
>   - 相机相对判定线的归一化坐标：$H_{\text{cam,arc}} = \frac{57}{32} = \mathbf{1.78125}$，$D_{\text{cam,arc}} = \frac{44 - (-65)}{32} = \frac{109}{32} = \mathbf{3.40625}$，径向距 $R_{\text{arc}} = \sqrt{H^2 + D^2} = \mathbf{3.84388}$。
>   - 相机至判定线的俯视射线倾角（Judge Elevation Angle）：$\phi_{\text{arc}} = \arctan(57/109) = \mathbf{27.6067^\circ}$；至远端 `FieldWall 0` 的射线倾角：$\beta_{F,\text{arc}} = \arctan(57/504) = \mathbf{6.4528^\circ}$。
>   - 归一化轨道可见纵深：$L_{\text{arc}} = \frac{460 - 65}{32} = \mathbf{12.34375}$。
>   - **梯形收口比**：$\rho_{\text{taper,arc}} = \frac{W_{\text{top}}}{W_{\text{judge}}} = \frac{z_{c,\text{judge}}}{z_{c,\text{far}}} = \frac{120.41}{500.44} = \mathbf{0.24061}$（若计入舞台底板 $-470$ 为 `0.2361`，音符生成线 $-550$ 为 `0.2051`）。
>   - **梯形屏幕高宽比与侧轨倾角**：$H_{\text{span}} / W_{\text{judge}} = 824.5 / 1172.9 = \mathbf{0.7030}$，左右侧轨相对水平线的屏幕倾角 = **$\mathbf{61.63^\circ}$**。

---

## 2. 当前 ChuniPort `HighwayProjection` 实现的定量对比与问题诊断

当前代码 `lib/gameplay/renderer/highway_projection.dart` 使用的底层相机常数为：
- `camHeight = 1.40`，`camBack = 1.60`，`pitch = 23.5°`，`fovY = 45.0°`（`fy = 2.41421`，`fx = 1.79808`），`zFar = 12.0`。
- 在停靠模式（`HighwayProjection.fromSettings`，含经典触控板停靠与隐藏全屏触控板两种实际运行模式）中，强行引入了 `layoutZFarCam = 4.0`（`_depthCompression = 4.0 / 12.0 = 0.3333`），并通过非等比缩放 `_xScale`、`_yScale` 映射到屏幕目标区间。

### 2.1 多分辨率与模式全面对比表

| 场景 / 分辨率 | $v_{\text{far}} \to v_{\text{judge}}$ (`spanY`) | 底边宽 $W_{\text{judge}}$ | 顶边宽 $W_{\text{top}}$ | **梯形收口比 $\rho$** | **有效 $\text{FovY}_{\text{eff}}$ / 俯仰 $\theta$** | **近/远加速比 $\gamma^2$** | 梯形高宽比 $H/W_{\text{bot}}$ | 侧轨屏角 |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **★ 原版 CHUNITHM 街机 (`1920×1080`)** | `0.163 → 0.926` (`76.3%H`) | `61.1%` (`1173px`) | `14.7%` (`282px`) | **`0.2406`** | **`27.50°` / `15.83°`** | **`17.27×`** | **`0.703`** | **`61.6°`** |
| **现行停靠-经典 (`1920×1080` 16:9)** | `0.119 → 0.713` (`59.4%H`) | `98.8%` (`1896px`) | `35.1%` (`675px`) | `0.3557` (**+47.8%**) | `44.43°` / `23.50°` | `7.90×` (**-54%**) | `0.339` | `46.4°` |
| **现行停靠-经典 (`1920×1200` 16:10)** | `0.107 → 0.713` (`60.7%H`) | `98.8%` (`1896px`) | `35.1%` (`675px`) | `0.3557` (**+47.8%**) | `43.62°` / `23.50°` | `7.90×` (**-54%**) | `0.384` | `50.0°` |
| **现行停靠-经典 (`2048×1536` 4:3 iPad)** | `0.083 → 0.715` (`63.1%H`) | `98.8%` (`2024px`) | `35.2%` (`720px`) | `0.3557` (**+47.8%**) | `42.06°` / `23.50°` | `7.90×` (**-54%**) | `0.479` | `56.1°` |
| **现行停靠-经典 (`2400×1080` 20:9)** | `0.119 → 0.713` (`59.4%H`) | `99.0%` (`2376px`) | `35.2%` (`845px`) | `0.3557` (**+47.8%**) | `44.43°` / `23.50°` | `7.90×` (**-54%**) | `0.270` | `40.0°` |
| **现行隐藏触控板 (`1920×1080` 16:9)** | `0.119 → 0.880` (`76.1%H`) | `98.8%` (`1896px`) | `35.1%` (`675px`) | `0.3557` (**+47.8%**) | `35.37°` / `23.50°` | `7.90×` (**-54%**) | `0.434` | `53.4°` |
| **现行隐藏触控板 (`1920×1200` 16:10)** | `0.107 → 0.880` (`77.3%H`) | `98.8%` (`1896px`) | `35.1%` (`675px`) | `0.3557` (**+47.8%**) | `34.86°` / `23.50°` | `7.90×` (**-54%**) | `0.490` | `56.7°` |
| **现行隐藏触控板 (`2048×1536` 4:3 iPad)** | `0.083 → 0.880` (`79.7%H`) | `98.8%` (`2024px`) | `35.2%` (`720px`) | `0.3557` (**+47.8%**) | `33.90°` / `23.50°` | `7.90×` (**-54%**) | `0.605` | `62.0°` |
| *旧版非停靠模式 (`1920×1080`, `zFar=12`)* | `0.117 → 0.885` (`76.8%H`) | `88.8%` (`1704px`) | `13.8%` (`265px`) | `0.1554` (**-35.4%**) | `45.00°` / `23.50°` | `41.38×` (**+140%**) | `0.487` | `49.1°` |

### 2.2 $Z$ 轴非线性透视速率曲线对比

对归一化时间进度 $s = Z / Z_{\text{far}} \in [0, 1]$（$s = 0$ 在判定线，$s = 1$ 在远端生成线），定义自判定线向上推进的屏幕高度占比：
$$p(s) = \frac{v_{\text{judge}} - v(s)}{v_{\text{judge}} - v_{\text{far}}} = \frac{\gamma \cdot s}{1 + (\gamma - 1)\,s}, \qquad \gamma = \frac{z_{c,\text{far}}}{z_{c,\text{judge}}} = \frac{1}{\rho_{\text{taper}}}$$

| 归一化深度 $s$（距判定线剩余时间占比） | **★ 原版 CHUNITHM 街机** ($\gamma = 4.156$) | 现行停靠模式 ($\gamma = 2.811$) | 旧版非停靠模式 ($\gamma = 6.433$) | 体感差异解读 |
| :---: | :---: | :---: | :---: | :--- |
| `0.00` (判定线) | `0.0%` (`scale = 1.000`) | `0.0%` (`scale = 1.000`) | `0.0%` (`scale = 1.000`) | — |
| `0.10` | **`31.6%`** (`0.760`) | `23.8%` (`0.847`) | `41.7%` (`0.648`) | 现行版近端冲刺感偏弱 `-7.8%` |
| `0.25` | **`58.1%`** (`0.559`) | `48.4%` (`0.688`) | `68.2%` (`0.424`) | 现行版 1/4 时长处仍未过半屏 |
| `0.50` (中点) | **`80.6%`** (`0.388`) | `73.8%` (`0.525`) | `86.5%` (`0.269`) | **原版在 80.6% 高度处已是中点，现行仅 73.8%** |
| `0.75` | **`92.6%`** (`0.297`) | `89.4%` (`0.424`) | `95.1%` (`0.197`) | 现行远端压缩不足，顶边过于厚重 |
| `1.00` (远端) | `100.0%` (`0.241`) | `100.0%` (`0.356`) | `100.0%` (`0.155`) | 现行顶边比原版宽近 1.5 倍 |

### 2.3 三大核心失真归因

1. **核心病灶 #1：`layoutZFarCam = 4.0` 过度压扁深度，导致「偏陡（太立）+ 顶边太宽」**
   - 原本为修复旧版 `zFar = 12.0` 下顶边过窄（`0.155`）而硬编码 `layoutZFarCam = 4.0`，结果矫枉过正把收口比拉到了 `0.3557`（比原版 `0.2406` 宽了 `47.8%`），近远速度比从 `17.27×` 砍半至 `7.90×`。玩家肉眼直观感受就是**轨道“立得太直、顶边太肥”，中远段音符缺乏原版街机的深纵深加速感**。
2. **核心病灶 #2：广角短焦（`45° FOV` + `23.5° pitch`）与原版长焦低倾（`27.5° FOV` + `15.83° pitch`）物理特性不符**
   - 即使强行调 `_depthCompression`，宽视场 + 高俯仰角对立体 `AIR` 音符（$Y > 0$）产生的透视仰角畸变和边缘视差仍与原版长焦镜头不同。
3. **核心病灶 #3：宽屏移动端触控区占用导致梯形高宽比缩水（可由隐藏触控板 + `highwayWidthRatio` + 倾角调节协同解决）**
   - 街机屏幕无需在画面内绘制实体触控板，因此轨道可占 `76.3%` 屏高且底宽仅占 `61.1%` 屏宽（高宽比 `0.703`）。而 ChuniPort 在移动触屏上为了保证手指触控精度，默认将 16 轨底边铺满至 `98.8%` 屏宽：
     - **隐藏触控板模式（`16:9`）**下，只要将相机校准为原版长焦模型（`taper = 0.2406`），有效垂直 FOV 立刻收敛至 **`27.57°`**（与原版 `27.50°` 仅差 `0.07°`！），纵深曲线与原版 **100% 重合**；若玩家在电脑大屏外接手台或想复刻 1:1 街机留白比例，还可叠加将 `highwayWidthRatio` 设为 `0.62~0.75`。
     - **4:3 iPad 等高屏设备**在原版 `15.8°` 倾角下本身已非常接近街机观感（隐藏模式下侧轨角 `57.9°`，接近街机 `61.6°`）；而偏好「更平坦读谱」的平板玩家则可通过调大倾角（如 `24°~30°`）获得更接近近俯视的读谱体验。

---

## 3. 可直接落地的「原版默认斜度校准 + 可调倾角」数学与工程规范

### 3.1 配置字段与 UI 交互规范（`GameplaySettings` & `ChuniLayoutMath`）

建议在 `GameplaySettings`（`lib/core_types/models.dart`）与 `ChuniLayoutMath` 中新增统一参数：

| 属性 | 推荐定义 | 说明 |
| :--- | :--- | :--- |
| **字段名** | `double highwayTiltAngle` | 相机光轴俯仰下倾角 $\theta$（单位：度 `°`）；越小越低趴深纵深，越大越陡峭近俯视 |
| **默认值** | `15.8`（内部映射：当 `abs(val - 15.8) < 0.05` 时使用精确原版值 `15.826154°`，或直接默认 `15.83` 显示保留 1 位小数 `15.8°`） | **CHUNITHM 原版街机标准（`nf_gamecamera.afb` 精确校准）** |
| **合法范围** | `[13.0, 36.0]`（`minHighwayTiltAngle = 13.0`, `maxHighwayTiltAngle = 36.0`） | 下限 `13.0°` 避免远端趋近消失点奇点；上限 `36.0°` 保证 3D `AIR` 箭永不顶边裁切且保有立体感 |
| **调节步进** | `0.5°`（46 档平滑调节） | 兼顾街机党精细微调与平板玩家大幅切换 |
| **UI 快捷预设档** | 见下表 5 档推荐预设 | 设置页滑块下方提供一键切换芯片（附「街机原版」高亮标记） |

### 3.2 精确 3D 针孔轨旋相机模型（Physically-Framed Orbital Camera）

为保证 **任意倾角 $\theta \in [13.0^\circ, 36.0^\circ]$** 下：
1. 判定线 $Z = 0$ 的 16 轨宽度与触控板 **100% 亚像素对齐**；
2. 轨道起止纵坐标精确停靠在 $[v_{\text{far,target}}, v_{\text{judge,target}}]$；
3. 逻辑世界深度 `zFar = 12.0`、`SoflanTimeline`、`noteSpeed`（$T_{\text{vis}} = 4500 / V$）及 `highway_3d_painter.dart` 全部调用契约 **零破坏兼容**；
4. `AIR` 音符（$Y > 0$）、`TrackCover`、隐藏触控板底边延展（`projectDeckGround`）全部保持真 3D 针孔透视无畸变无奇点：

#### 步骤 1：原版街机不变量基准常量（全部源自 `nf_gamecamera.afb` $\div 32.0$）

```dart
// Authentic SEGA CHUNITHM (nf_gamecamera.afb / chusanApp.exe) normalized invariants
static const double authenticFovYDeg = 27.5;
static const double authenticFovYRad = authenticFovYDeg * math.pi / 180.0;
static final double authenticFy = 1.0 / math.tan(authenticFovYRad * 0.5); // 4.0866627

// Exact camera-to-judge radius R_arc = sqrt(57^2 + 109^2) / 32 = 3.8438818
static const double _arcH = 57.0 / 32.0;    // 1.78125
static const double _arcD = 109.0 / 32.0;   // 3.40625
static final double _arcRadius = math.sqrt(_arcH * _arcH + _arcD * _arcD); // 3.8438818

// Exact arcade pitch & reference screen framing (Z_judge=-65 -> v=0.92612, Z_wall0=-460 -> v=0.16270)
static final double authenticPitchRad = math.atan2(54.0, 190.5);           // 0.2762185 rad (15.82615°)
static const double authenticPitchDeg = 15.826154;
static const double refVJudge = 0.9261188;
static const double refVFar = 0.1627049;

// Constant angular offsets of judge-ray & far-ray relative to optical axis (invariant across all tilt angles!)
static final double _angJudgeRel = math.atan((2.0 * refVJudge - 1.0) / authenticFy); // +0.2055946 rad (+11.7797°)
static final double _angFarRel = math.atan((2.0 * refVFar - 1.0) / authenticFy);     // -0.1635959 rad ( -9.3734°)

// Orbital invariant: zcJudge & ycJudge are STRICTLY CONSTANT for every tilt angle theta!
static final double zcJudgeOrbital = _arcRadius * math.cos(_angJudgeRel);  //  3.7629241
static final double ycJudgeOrbital = -_arcRadius * math.sin(_angJudgeRel); // -0.7847248
```

#### 步骤 2：由用户倾角 $\theta = \text{clamp}(\text{highwayTiltAngle}, 13.0, 36.0) \cdot \frac{\pi}{180}$ 解析求得真 3D 相机参数

令判定线射线俯角 $\beta_J(\theta) = \theta + \alpha_{J,\text{rel}}$、远端射线俯角 $\beta_F(\theta) = \theta + \alpha_{F,\text{rel}}$（由于 $\theta \ge 13.0^\circ$ 且 $\alpha_{F,\text{rel}} = -9.3734^\circ$，恒有 $\beta_F \ge 3.6266^\circ > 0$，永不触碰地平线奇点）：

$$\begin{aligned}
H_{\text{cam}}(\theta) &= \frac{z_{c,\text{judge}} \cdot \sin\beta_J(\theta)}{\cos\alpha_{J,\text{rel}}} = R_{\text{arc}} \sin\beta_J(\theta) \\
D_{\text{cam}}(\theta) &= \frac{H_{\text{cam}}(\theta)}{\tan\beta_J(\theta)} = R_{\text{arc}} \cos\beta_J(\theta) \\
L_{\text{cam}}(\theta) &= \frac{H_{\text{cam}}(\theta)}{\tan\beta_F(\theta)} - D_{\text{cam}}(\theta) \\
\text{depthCompression}(\theta) &= \frac{L_{\text{cam}}(\theta)}{z_{\text{far}}} \qquad (z_{\text{far}} = 12.0) \\
z_{c,\text{far}}(\theta) &= H_{\text{cam}}(\theta)\sin\theta + \big(L_{\text{cam}}(\theta) + D_{\text{cam}}(\theta)\big)\cos\theta
\end{aligned}$$

> **恒等验证（可直接写进单元测试）**：
> 1. 代入 $\theta = \theta_{\text{arc}} = 15.826154^\circ$：精确还原 $H_{\text{cam}} = 1.78125$、$D_{\text{cam}} = 3.40625$、$L_{\text{cam}} = 12.34375$、$z_{c,\text{far}} / z_{c,\text{judge}} = 4.1560$、$\rho_{\text{taper}} = \mathbf{0.24061}$！
> 2. 对 **任意** $\theta \in [13.0^\circ, 36.0^\circ]$：
>    - 判定线处相机深度 $z_c(0, 0, 0) = H_{\text{cam}}\sin\theta + D_{\text{cam}}\cos\theta \equiv z_{c,\text{judge}} = 3.7629241$（严格常数）；
>    - 原始参考纵坐标 $v_{\text{raw}}(0, 0, 0) \equiv 0.9261188$ 且 $v_{\text{raw}}(0, 0, L_{\text{cam}}) \equiv 0.1627049$（严格常数，因此 `_yScale = (_vJudgeTarget - _vFarTarget) / (refVJudge - refVFar)` 完全平滑无抖动！）；
>    - 梯形收口比闭式解：
>      $$\rho_{\text{taper}}(\theta) = \frac{z_{c,\text{judge}}}{z_{c,\text{far}}(\theta)} = \frac{\sin(\theta - 9.3734^\circ)}{\sin(\theta + 11.7797^\circ)} \cdot \frac{\cos(11.7797^\circ)}{\cos(9.3734^\circ)}$$

#### 步骤 3：判定线 16 轨 100% 精确对齐公式（适用所有倾角与宽高比）

对任意由 `ChuniLayoutMath.resolveHorizontalTrackBounds` 计算出的目标 16 轨底边宽占比 `bottomWidthRatio = bounds.trackWidth / safeW`：
$$f_{x,\text{eff}} = \text{bottomWidthRatio} \cdot z_{c,\text{judge}}$$
对任意世界点 $(X, Y, Z)$（其中 $X = (\ell - 8)/8 \in [-1, +1]$，逻辑 $Z \in [Z_{\text{bot}}, 12.0]$，相机深度 $z_{\text{cam}} = Z \cdot \text{depthCompression}(\theta)$）：
$$\begin{aligned}
y_c &= (Y - H_{\text{cam}}(\theta))\cos\theta + (z_{\text{cam}} + D_{\text{cam}}(\theta))\sin\theta \\
z_c &= \max\!\Big((H_{\text{cam}}(\theta) - Y)\sin\theta + (z_{\text{cam}} + D_{\text{cam}}(\theta))\cos\theta,\; z_{\text{near}}\Big) \\
u &= 0.5 + 0.5 \cdot f_{x,\text{eff}} \cdot \frac{X}{z_c} \\
v_{\text{raw}} &= 0.5 - 0.5 \cdot f_{y,\text{arc}} \cdot \frac{y_c}{z_c} \\
v &= v_{\text{judge,target}} - y_{\text{scale}} \cdot (v_{\text{judge,ref}} - v_{\text{raw}})
\end{aligned}$$

**零接缝对齐证明**：在判定线 $Y = 0, Z = 0$ 处，$z_c = z_{c,\text{judge}}$，故：
$$u(\ell, 0, 0) = 0.5 + 0.5 \cdot \frac{\text{bottomWidthRatio} \cdot z_{c,\text{judge}}}{z_{c,\text{judge}}} \cdot \frac{\ell - 8}{8} = 0.5 + \text{bottomWidthRatio} \cdot \left(\frac{\ell}{16} - 0.5\right)$$
可见 $u(\ell, 0, 0)$ **完全消去了 $\theta$ 与画面纵横比的影响**，在任意倾角与屏幕下 17 条分轨线 $\ell = 0..16$ 与触控板格线误差恒为 **0 px（浮点机器精度 $< 2.2 \times 10^{-16}$）**。

#### 步骤 4：逆投影 `worldZFromV`、`zFromScreenY`、`TrackCover` 与近平面安全边界

- 逆投影解析公式（直接替换 `HighwayProjection.worldZFromV` 为实例方法或传入当前 $(\theta, H_{\text{cam}}, D_{\text{cam}})$）：
  $$\eta(v_{\text{raw}}) = \frac{1 - 2 v_{\text{raw}}}{f_{y,\text{arc}}}, \qquad z_{\text{cam}}(v_{\text{raw}}) = H_{\text{cam}}(\theta)\,\frac{\cos\theta + \eta\sin\theta}{\max(10^{-4},\; \sin\theta - \eta\cos\theta)} - D_{\text{cam}}(\theta)$$
  $$z_{\text{norm}} = \frac{z_{\text{cam}}(v_{\text{raw}})}{L_{\text{cam}}(\theta)}$$
- **Track Cover 3D 反演**：将 $v_{\text{cov,raw}} = v_{\text{far,ref}} + c \cdot (v_{\text{judge,ref}} - v_{\text{far,ref}})$ 代入上式即得精确 $z_{\text{cover,norm}}(c)$，立体 `AIR` 音符随倾角变化仍严格同步于挡板唇线浮现、永不削顶。
- **隐藏触控板底边延展（`deckBottomZNorm`）**：将屏幕最底边 $v_{\text{screen}} = 1.0$ 映射至 $v_{\text{bot,raw}} = v_{\text{judge,ref}} - (v_{\text{judge,target}} - 1.0) / y_{\text{scale}}$ 并反演 $z_{\text{cam,bot}}$。即使在最极端组合（`judgeLineBottomRatio = 0.35`, `vJudge = 0.65`, `theta = 13.0°`）下，实测 $z_{c,\text{bot}} = \mathbf{2.412} \gg z_{\text{near}} = 0.35$，安全余量高达 **6.9 倍**！
- **着色器同步（`shaders/highway_3d.frag`）**：若未来启用 GLSL Shader 路径，只需将当前实例的 `(H_cam(θ), D_cam(θ), sinθ, cosθ)` 填入 `u_camParams`，将 `(fx_eff, fy_arc * yScale, L_cam(θ), zCover_cam)` 填入 `u_projParams`（并在 Shader 内对齐 `judgeV` 偏移），无需改动透视反演核心数学。

---

### 3.3 全倾角区间精确标定数值表（实测验证）

下表列出 `highwayTiltAngle` 在 `[13.0°, 36.0°]` 区间内的全部关键几何与安全校验指标（含 5 个推荐 UI 快捷预设）：

| 倾角 `highwayTiltAngle` ($\theta$) | 推荐预设档名 | $H_{\text{cam}}$ | $D_{\text{cam}}$ | $L_{\text{cam}}$ (`comp`) | **收口比 $\rho$** | 深度比 $\gamma$ | **加速比 $\gamma^2$** | $Z$ 进度 $p(0.25 / 0.50 / 0.75)$ | `TrackCover` $z_{\text{norm}}$ (`c=0.50 / 0.65`) | 隐藏模式远端 AIR 顶 $v$ (`Y=0.30`) | 极端隐藏底边 $z_{c,\text{bot}}$ (`vJ=0.65`) |
| :---: | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `13.0°` | *(可调下限)* | `1.6111` | `3.4900` | `21.929` (`1.827`) | `0.1497` | `6.678` | `44.60×` | `69.0% / 87.0% / 95.2%` | `0.130 / 0.075` | `+0.0938` ✅ | `2.412` ✅ |
| **`13.5°`** | **极速低趴（深纵深）** | `1.6415` | `3.4758` | `19.276` (`1.606`) | `0.1672` | `5.981` | `35.77×` | `66.6% / 85.7% / 94.7%` | `0.143 / 0.083` | `+0.0909` ✅ | `2.430` ✅ |
| `14.5°` | — | `1.7019` | `3.4466` | `15.523` (`1.294`) | `0.2002` | `4.994` | `24.94×` | `62.5% / 83.3% / 93.7%` | `0.167 / 0.097` | `+0.0855` ✅ | `2.465` ✅ |
| **`15.8°`** (`15.83°`) | **★ 街机原版（默认）** | **`1.7812`** | **`3.4063`** | **`12.342` (`1.029`)** | **`0.2406`** | **`4.156`** | **`17.27×`** | **`58.1% / 80.6% / 92.6%`** | **`0.194 / 0.115`** | **`+0.0789` ✅** | **`2.509` ✅** |
| `18.0°` | — | `1.9091` | `3.3363` | `9.248` (`0.771`) | `0.2996` | `3.337` | `11.14×` | `52.7% / 76.9% / 90.9%` | `0.231 / 0.139` | `+0.0693` ✅ | `2.575` ✅ |
| **`20.5°`** | **经典加宽（旧版兼容）** | `2.0528` | `3.2498` | `7.188` (`0.599`) | `0.3585` | `2.789` | `7.78×` | `48.2% / 73.6% / 89.3%` | `0.264 / 0.162` | `+0.0600` ✅ | `2.645` ✅ |
| `23.0°` | — | `2.1926` | `3.1572` | `5.888` (`0.491`) | `0.4098` | `2.440` | `5.95×` | `44.9% / 70.9% / 88.0%` | `0.291 / 0.181` | `+0.0521` ✅ | `2.708` ✅ |
| **`26.0°`** | **平板陡倾（高可读）** | `2.3549` | `3.0381` | `4.848` (`0.404`) | `0.4634` | `2.158` | `4.66×` | `41.8% / 68.3% / 86.6%` | `0.317 / 0.200` | `+0.0442` ✅ | `2.781` ✅ |
| `30.0°` | — | `2.5611` | `2.8664` | `3.938` (`0.328`) | `0.5246` | `1.906` | `3.63×` | `38.9% / 65.6% / 85.1%` | `0.344 / 0.220` | `+0.0359` ✅ | `2.866` ✅ |
| **`35.0°`** | **近俯视角（准平面）** | `2.8011` | `2.6323` | `3.207` (`0.267`) | `0.5889` | `1.698` | `2.88×` | `36.1% / 62.9% / 83.6%` | `0.371 / 0.241` | `+0.0286` ✅ | `2.961` ✅ |
| `36.0°` | *(可调上限)* | `2.8466` | `2.5830` | `3.095` (`0.258`) | `0.6005` | `1.665` | `2.77×` | `35.7% / 62.5% / 83.3%` | `0.375 / 0.244` | `+0.0275` ✅ | `2.980` ✅ |

### 3.4 原版默认倾角（`15.8°`）在不同屏幕比例下的表现校验

| 目标设备与模式 | 视口分辨率 | $v_{\text{far}} \to v_{\text{judge}}$ (`spanY`) | 16 轨底宽 $\to$ 顶宽 | 收口比 $\rho$ | 有效 $\text{FovY}_{\text{eff}}$ | 侧轨屏角 | 对齐误差 |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| 经典停靠 16:9 桌面/横屏 | `1920×1080` | `0.119 → 0.713` (`642 px`) | `1896 → 456 px` | **`0.2406`** | `34.89°` | `41.7°` | **`0.0 px`** |
| 经典停靠 16:10 笔记本/平板 | `1920×1200` | `0.107 → 0.713` (`728 px`) | `1896 → 456 px` | **`0.2406`** | `34.23°` | `45.3°` | **`0.0 px`** |
| 经典停靠 4:3 iPad | `2048×1536` | `0.083 → 0.715` (`970 px`) | `2024 → 487 px` | **`0.2406`** | `32.96°` | `51.6°` | **`0.0 px`** |
| 经典停靠 20:9 宽屏手机 | `2400×1080` | `0.119 → 0.713` (`642 px`) | `2376 → 572 px` | **`0.2406`** | `34.89°` | `35.4°` | **`0.0 px`** |
| **隐藏触控板 16:9（最接近街机）** | `1920×1080` | `0.119 → 0.880` (`822 px`) | `1896 → 456 px` | **`0.2406`** | **`27.57°`** *(原版 `27.50°`)* | `48.8°` | **`0.0 px`** |
| 隐藏触控板 16:10 | `1920×1200` | `0.107 → 0.880` (`928 px`) | `1896 → 456 px` | **`0.2406`** | `27.16°` | `52.2°` | **`0.0 px`** |
| 隐藏触控板 4:3 iPad | `2048×1536` | `0.083 → 0.880` (`1224 px`) | `2024 → 487 px` | **`0.2406`** | `26.39°` | `57.9°` | **`0.0 px`** |

---

## 4. 工程落地注意事项（供后续实施成员直接参考）

1. **只改投影层，零侵入判定与谱面层**：
   - `HighwayProjection` 新增可选构造参数 `double? highwayTiltAngle`（默认 `ChuniLayoutMath.defaultHighwayTiltAngle = 15.8`，内部 `clamp(13.0, 36.0)`，且当 `abs(angle - 15.8) < 0.05` 时对齐精确 `15.826154°` 以保证单测精确命中 `0.24061`）。
   - 将 `camHeight` / `camBack` / `sinTheta` / `cosTheta` / `fy` 变为实例字段（同时保留原 `static` 别名或迁移 `worldToCamera` / `worldZFromV` 为实例方法；注意搜索 `lib/` 下仅有 `highway_projection.dart` 自身引用了 `camHeight`/`camBack`/`pitchRad`/`fovYRad`/`layoutZFarCam`，`highway_3d_painter.dart` 仅引用了 `HighwayProjection.zFar`、`zBot`、`laneCount`、`normToWorldZ`、`laneToWorldX`、`laneMask16FromSlider32`）。
2. **`zBot` 与安全近裁切（`safeNearClip`）适配**：
   - 在新相机下，默认停靠判定线 $v_{\text{judge,ref}} = 0.92612$ 到视口底边 $v = 1.0$ 对应的规范化底边世界深度为 $Z_{\text{bot,arc}} = -(65.0 - 56.44) / 32.0 = \mathbf{-0.2675}$（占 `zFar = 12.0` 的 `-2.23%`，与现行 `zBot = -0.2480` 高度一致）；随倾角 $\theta$ 变化时，只需保持 `zBot` 为固定逻辑容差 `-0.2675`（或保留 `-0.2480` 以维持现有单测与滑出淡出节奏完全兼容），而隐藏触控板模式的 `_deckBottomZNorm` 已通过实例化的 `worldZFromV` 自动精确反演。
3. **`highway_3d_painter.dart` 音符近远细分与厚度**：
   - `perspectiveSubdivisions(zNorm0, zNorm1)` 与 `scaleAtZ(zNorm)` 自动使用实例化的 `(H_cam(θ), D_cam(θ), sinθ, cosθ, L_cam(θ))`，在低趴角（`13°`, $\gamma = 6.68$）自动触发更细的透视微四边形细分，保证长条滑轨纹理 UV 误差仍 $< 0.08\%$。
   - **关于高倾角下极高 `AIR` 箭尖（$Y = 0.50$）**：当 $\theta \in [13^\circ, 24^\circ]$ 时，即使 `Y = 0.50` 在远端 $Z = Z_{\text{far}}$ 处也完全处于屏内（$v > 0$）；当 $\theta \in [25^\circ, 36^\circ]$ 且处于隐藏触控板高 `spanY` 模式时，`Y = 0.30`（`heightUnits = 1.0` 标准 `projectAir` 高度）依然保持 $v \ge +0.0275 > 0$，仅极少数叠加高度的装饰尖端可能在 $z_{\text{norm}} \in [0.95, 1.00]$ 处略高于 $v = 0$，而 `highway_3d_painter.dart` 在远端地平线处已有自然淡入，且绝不会引发近平面奇点。
4. **必测回归清单**：
   - 断言默认 `highwayTiltAngle = 15.8` 时：`perspectiveRatio`（`topWidth / judgeWidth`）在 `0.2406 ± 0.0005` 范围内，且 `s = 0.5` 处屏幕进度为 `80.6% ± 0.2%`；
   - 断言 `theta ∈ {13.0, 15.8, 20.5, 26.0, 36.0}` × 4 种宽高比（`16:9`, `16:10`, `4:3`, `20:9`）× 两种触控板模式下，`laneLeftX(k, zNorm: 0.0)` 与 `ChuniLayoutMath.resolveHorizontalTrackBounds` 全部 17 条轨线对齐误差 `< 1e-6 px`；
   - 断言 `zFromScreenY(screenYAtZ(z)) ≈ z` 往返逆投影误差 `< 1e-6`；
   - 断言隐藏触控板模式下 `deckBottomZNorm` 对应 `cameraZ >= 2.0 >> zNearCamera (0.35)`。
