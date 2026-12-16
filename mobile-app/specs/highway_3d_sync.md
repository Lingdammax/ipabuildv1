# 120fps 16轨 3D 透视投影、变速 Soflan 裁剪与零漂移音画时钟同步技术规范

- **文档路径**：`specs/highway_3d_sync.md`
- **适用工程**：`chuniport_mobile`（纯自研洁净室跨平台 16 轨触控 + 立体 Air 音游引擎）
- **目标平台**：Android（Impeller Vulkan/OpenGLES）、iOS（Impeller Metal）、Windows（Skia D3D11/OpenGL）
- **核心契约依赖**：
  - 数据模型：`lib/core_types/models.dart`（`CompiledChart`, `ChartNote`, `NoteType`, `AirDirection`, `SpeedEvent`, `SlideControlPoint`, `GameplaySettings`, `SessionSnapshot`, `JudgeEvent`）
  - 抽象接口：`lib/core_types/interfaces.dart`（`ChuniAudioController`, `ChuniJudgeSession`, `InputFrameState`）
  - 视觉色板：`lib/core_types/theme.dart`（`ChuniColors`）
  - 着色器资产：`shaders/highway_3d.frag`（已声明于 `pubspec.yaml`）

---

## 0. 全局性能指标与管线总览

在 120fps 刷新率下，单帧总预算为 **$8.333\text{ ms}$**。本规范通过 **谱面加载期几何预烘焙（Load-Time Pre-Bake）+ 帧内零 GC 定长 TypedData 批处理 + GPU 解析透视着色器** 将渲染与时钟同步开销严格锁定在预算的 $25\%$ 以内：

| 管线阶段 | 执行频率 | CPU 预算 | GPU 预算 | 帧内堆分配（GC） |
| :--- | :---: | :---: | :---: | :---: |
| **PLL 音画时钟采样与单调插值** | 120 Hz / 音频回调驱动 | $< 0.03\text{ ms}$ | — | **0 Bytes** |
| **Soflan 窗口剔除与单调切片裁剪** | 120 Hz | $< 0.18\text{ ms}$ | — | **0 Bytes** |
| **3D 投影、16-bit 基数排序与顶点写入** | 120 Hz | $< 0.24\text{ ms}$ | — | **0 Bytes** |
| **Pass 1：3D 轨道/挡板/按键光束 (`highway_3d.frag`)** | 120 Hz (1 `drawRect`) | $< 0.05\text{ ms}$ | $< 0.45\text{ ms}$ | **0 Bytes** |
| **Pass 2：全音符单批次几何 (`Canvas.drawVertices`)** | 120 Hz (1 `drawVertices`) | $< 0.15\text{ ms}$ | $< 0.75\text{ ms}$ | **0 Bytes** *(仅轻量 TypedData 视图头)* |
| **Pass 3：判定爆裂与 Air 激光叠加 (`highway_3d.frag`)** | 120 Hz (1 `drawRect`) | $< 0.05\text{ ms}$ | $< 0.25\text{ ms}$ | **0 Bytes** |
| **总计（同屏 400 音符/曲面切片极限压力）** | **120 Hz** | **$< 0.70\text{ ms}$** *(目标 $< 2.0\text{ ms}$)* | **$< 1.45\text{ ms}$** | **0 临时业务对象** |

```mermaid
flowchart LR
    subgraph AudioPLL["跨端零漂移 PLL 时钟源"]
        RAW["OS 音频硬件位置回调"] --> MED["5点滑动中位数 + MAD去毛刺"]
        MED --> AB["临界阻尼 α-β 锁相环"]
        AB --> SLEW["120Hz 限斜率单调插值器 t_vis / t_judge"]
    end

    subgraph PreBake["谱面加载期预烘焙 (O(N))"]
        CHART["CompiledChart"] --> PHI["按 hiSpeedGroup 构建分段二次积分表 Φ_g(t)"]
        PHI --> SLICE["注入 SpeedEvent 节点 + 驻点 s=0 + 贝塞尔细分 -> 单调切片池"]
    end

    subgraph FrameLoop["120fps 零 GC 渲染帧循环 (< 2ms CPU)"]
        SLEW --> CULL["后缀最小值 Φ_min 窗口剔除 + 1D单调区间裁剪 (Z_min..Z_cover)"]
        SLICE --> CULL
        CULL --> PROJ["3D 相机投影 + 近平面抗畸变细分 + 7层基数排序"]
        PROJ --> P1["Pass 1: drawRect + highway_3d.frag (Mode 0 轨道/挡板/按键光柱)"]
        P1 --> P2["Pass 2: drawVertices + SDF发光材质图集 (全15类音符单批提交)"]
        P2 --> P3["Pass 3: drawRect + highway_3d.frag (Mode 2 判定爆裂/Air光效)"]
    end
```

---

## 1. 16 轨（Lane 0..15）3D 透视投影数学模型

### 1.1 世界坐标系与 16 轨横向映射

定义三维世界空间 $(X, Y, Z)$，以 **判定线中心点** 为世界原点 $(0, 0, 0)$：

1. **横向轴 $X \in [-1.0, +1.0]$（轨道轴，右向为正）**：
   - 轨道全宽归一化为 $2.0$ 世界单位（半宽 $W_{\text{half}} = 1.0$），共 16 条等宽轨道（`lane` $\in \{0, 1, \dots, 15\}$），单轨世界宽度 $\Delta X_{\text{lane}} = \frac{2.0}{16} = 0.125$。
   - 对任意连续轨道坐标 $\ell \in [0.0, 16.0]$（支持 `SlideControlPoint.lane` 的浮点亚轨道插值）：
     $$X(\ell) = \frac{\ell - 8.0}{8.0} = 0.125\,\ell - 1.0$$
   - 对起始轨为 $\ell_0$、轨宽为 $w \in [1.0, 16.0]$ 的音符，其世界左右边界与中心为：
     $$X_L = \frac{\ell_0 - 8.0}{8.0}, \qquad X_R = \frac{\ell_0 + w - 8.0}{8.0}, \qquad X_C = \frac{\ell_0 + 0.5w - 8.0}{8.0}$$
   - **镜像模式（`GameplaySettings.mirrorChart == true`）**：若 `CompiledChart` 未在 `loadChart(..., mirror: true)` 阶段翻转，则渲染层执行幂等镜像变换 $\ell' = 16.0 - (\ell_0 + w)$（等价于 $X'_L = -X_R,\; X'_R = -X_L$，且 `airUpLeft <-> airUpRight`、`airDownLeft <-> airDownRight` 互换；严禁加载期与渲染期双重镜像）。

2. **高度轴 $Y \ge 0$（垂直于轨道平面向上为正）**：
   - $Y = 0.0$：地面轨道平面（承载轨道网格、判定线、Track Cover 挡板及 `tap`, `exTap`, `flick`, `hold`, `slide`, `slideCurve`, `damage`）。
   - $Y > 0.0$：立体空间层（承载立体 `AIR` 方向箭 $Y \in [0.06, 0.50]$、`airHold` 悬浮全息光带 $Y_{\text{ah}} = 0.30$、`airAction` 悬浮棱柱 $Y_{\text{aa}} = 0.30 \pm 0.04$）。真实非零 $Y$ 坐标经同一透视矩阵投影后，天然产生随轨道偏心变化的 3D 立体视差与近大远小纵深感。

3. **纵深轴 $Z$（沿跑道向远端延伸为正）**：
   - $Z_{\text{judge}} = 0.0$：**判定线（Judgment Line）**。
   - $Z_{\text{far}} = 12.0$：**远端音符生成地平线（Far Spawn Horizon）**。
   - $Z_{\text{bot}} = -0.2480$：**跑道视口底边交界线**（对应屏幕轨道视口底边 $v = 1.0$，紧接下方 16 格 Touch Slider 顶边）。

---

### 1.2 摄像机视锥参数与底部 16 格 Slider 零接缝对齐定理

屏幕布局划分为上方 **3D 跑道视口** $R_{\text{hw}} = (X_{\text{vp}}, Y_{\text{vp}}, W_{\text{vp}}, H_{\text{vp}})$（高度占比 $1 - \text{sliderHeightRatio}$，默认 `1 - 0.32 = 0.68`）与下方 **16×2 触控手台区**（高度占比 `sliderHeightRatio` $\in [0.20, 0.48]$）。跑道视口内归一化坐标定义为 $(u, v) \in [0, 1]^2$（左上角 $(0, 0)$，右下角 $(1, 1)$）：
$$x_{\text{px}} = X_{\text{vp}} + u \cdot W_{\text{vp}}, \qquad y_{\text{px}} = Y_{\text{vp}} + v \cdot H_{\text{vp}}$$

针孔摄像机置于世界坐标 $\mathbf{C} = (0,\; H_{\text{cam}},\; -D_{\text{cam}})$，光轴向 $+Z$ 前方并向下俯仰角 $\theta > 0$。标准标定参数如下表：

| 参数符号 | 标准取值 | 物理/几何含义 |
| :--- | :---: | :--- |
| $H_{\text{cam}}$ | $1.4000$ | 摄像机距轨道平面垂直高度（世界单位） |
| $D_{\text{cam}}$ | $1.6000$ | 摄像机在判定线（$Z=0$）后方的退距（世界单位） |
| $\theta$ | $23.5^\circ$ ($0.4101524\text{ rad}$) | 摄像机俯仰下倾角（$\sin\theta = 0.3987491,\; \cos\theta = 0.9170601$） |
| $\alpha_y$ | $45.0^\circ$ ($0.7853982\text{ rad}$) | 垂直视场角（Vertical FOV），垂直焦距 $f_y = \cot(\alpha_y / 2) = \sqrt{2} + 1 = 2.4142136$ |
| $f_x$ | $1.798120$ | 水平归一化焦距（由 **Slider 零接缝对齐定理** 精确锁定，$f_x = z_c(0, Z_{\text{bot}})$） |
| $Z_{\text{judge}}$ | $0.0000$ | 判定线深度，投影至 $v_{\text{judge}} = 0.88491$，水平跨度 $u \in [0.05614, 0.94386]$（宽 $88.77\%$） |
| $Z_{\text{far}}$ | $12.0000$ | 远端生成线深度，投影至 $v_{\text{far}} = 0.11656$，水平跨度 $u \in [0.43100, 0.56900]$（宽 $13.80\%$） |
| $v_\infty$ | $-0.02487$ | 理论无穷远消失点 $Z \to +\infty$ 纵坐标 $v_\infty = 0.5 - 0.5 f_y \tan\theta$（留出远端 3D Air 箭顶部余量） |
| $z_{\text{near}}$ | $0.3500$ | 相机空间抗畸变近裁剪平面（$z_c \ge z_{\text{near}}$，限制最大透视放大率 $\le 2.857\times$） |

> **定理 1.1（底部 16 轨与 Touch Slider 零像素接缝对齐）**：
> 在地面 $Y = 0$ 上，令视口底边 $v(0, Z_{\text{bot}}) = 1.0$，解得跑道底边世界深度：
> $$Z_{\text{bot}} = \frac{H_{\text{cam}}}{\tan(\theta + \alpha_y / 2)} - D_{\text{cam}} = \frac{1.40}{\tan 46.0^\circ} - 1.60 = -0.248035$$
> 此时相机深度 $z_c(0, Z_{\text{bot}}) = H_{\text{cam}}\sin\theta + (Z_{\text{bot}} + D_{\text{cam}})\cos\theta = 1.798120$。取水平归一化焦距 $f_x = z_c(0, Z_{\text{bot}}) = 1.798120$，则在 $v = 1.0$ 交界处，全部 17 条轨道分割线 $X_k = \frac{k}{8} - 1$（$k = 0..16$）精确映射至：
> $$u(X_k, 0, Z_{\text{bot}}) = 0.5 + \frac{0.5 f_x X_k}{z_c(0, Z_{\text{bot}})} = 0.5 + 0.5 X_k = \frac{k}{16}$$
> **无论设备屏幕是 4:3 平板、16:9 桌面窗口还是 20:9 超宽手机，3D 跑道底部的 16 条轨道边界与下方 16 列 Touch Slider 感应格边界实现 100% 像素级无缝衔接**。（超宽带鱼屏 $W/H > 2.15$ 时，外层主舞台容器居中限宽至 $A_{\max} = 2.15$，两侧渲染深空霓虹边框。）

---

### 1.3 正向透视投影与 GPU 地面逆投影闭式公式

#### (1) 世界空间 $\to$ 相机空间 $(x_c, y_c, z_c)$
相机基底向量为右向 $\mathbf{r} = (1, 0, 0)$、屏幕上向 $\mathbf{u}_c = (0, \cos\theta, \sin\theta)$、光轴前向 $\mathbf{f} = (0, -\sin\theta, \cos\theta)$。对任意世界点 $\mathbf{P} = (X, Y, Z)$：
$$\begin{aligned}
x_c &= X \\
y_c &= (Y - H_{\text{cam}})\cos\theta + (Z + D_{\text{cam}})\sin\theta \\
z_c &= (H_{\text{cam}} - Y)\sin\theta + (Z + D_{\text{cam}})\cos\theta
\end{aligned}$$

#### (2) 相机空间 $\to$ 视口归一化坐标 $(u, v)$（仅对 $z_c \ge z_{\text{near}}$ 执行）
令透视倒数 $q = 1.0 / z_c$：
$$\begin{aligned}
u(X, Y, Z) &= 0.5 + 0.5 f_x \cdot x_c \cdot q \\
v(X, Y, Z) &= 0.5 - 0.5 f_y \cdot y_c \cdot q
\end{aligned}$$

验证立体高度余量：在远端生成线 $Z = 12.0$ 处，立体 Air 箭最高点 $Y = 0.50$ 投影至 $v(0.50, 12.0) = 0.0675 > 0$（绝不触顶裁切）；在判定线 $Z = 0.0$ 处，立体 Air 箭底座 $Y = 0.06$ 位于 $v = 0.855$，箭顶 $Y = 0.50$ 位于 $v = 0.623$，在屏幕上自然呈现约 $23.2\%$ 视口高度的立体耸立效果。

#### (3) 视口归一化坐标 $(u, v) \to$ 地面世界坐标 $(X, Z)$（供 `highway_3d.frag` 逐像素反演）
当 $Y = 0$ 时，定义垂直视线斜率参量 $\eta(v) = \frac{1.0 - 2.0 v}{f_y}$。只要 $\sin\theta - \eta(v)\cos\theta > 10^{-4}$（即像素位于消失点 $v_\infty = -0.02487$ 以下）：
$$\begin{aligned}
Z(v) &= H_{\text{cam}} \frac{\cos\theta + \eta(v)\sin\theta}{\sin\theta - \eta(v)\cos\theta} - D_{\text{cam}} \\
z_c(v) &= H_{\text{cam}}\sin\theta + \big(Z(v) + D_{\text{cam}}\big)\cos\theta = \frac{H_{\text{cam}}}{\sin\theta - \eta(v)\cos\theta} \\
X(u, v) &= \frac{(2.0 u - 1.0)\, z_c(v)}{f_x}
\end{aligned}$$
注意 $z_c(v)$ 化简为极简闭合式 $\frac{H_{\text{cam}}}{\sin\theta - \eta(v)\cos\theta}$，在 GLSL Fragment Shader 中仅需 **4 条标量乘加 + 1 次除法** 即可求得精确地面 $(X, Z)$ 与像素足迹导数 $\frac{\partial X}{\partial u} = \frac{2 z_c(v)}{f_x}$，无需 `dFdx/dFdy` 即可实现零锯齿解析抗锯齿网格线。

---

### 1.4 抗畸变近平面裁剪（$z_c < z_{\text{near}}$ 三维相机空间裁剪）

**严禁将 $z_c < z_{\text{near}}$ 的顶点直接代入 $1/z_c$ 投影后再做 2D 裁剪**（当 $z_c \to 0^+$ 时顶点坐标发散至 $\pm\infty$ 击穿光栅化器 Guard-Band；当 $z_c < 0$ 时符号翻转导致多边形倒挂横跨全屏）。

所有跨越近场的三维线段或四边形边 $\overline{\mathbf{V}_a \mathbf{V}_b}$（相机坐标 $\mathbf{V}_i = (x_{c,i}, y_{c,i}, z_{c,i})$，附带属性向量 $\mathbf{A}_i = (s_i, t_i, \alpha_i)$）严格执行以下二级抗畸变裁剪：

1. **跑道底边世界裁剪（地面图元 $Y = 0$）**：
   - **正处于按住激活态（`activeNoteIds.contains(note.id)` 且 $t_{\text{start}} \le t_{\text{vis}} \le t_{\text{end}}$）**：HOLD / SLIDE / AIR-HOLD 的头部时间动态钳位至 $t_{\text{head}} = \max(t_{\text{start}}, t_{\text{vis}})$，使其头部死死吸附在判定线 $Z = 0$ 上并触发判定线持续火花，绝不向 $Z < 0$ 穿出。
   - **未按住 / 漏判滑过判定线的图元**：在世界空间先按 $Z \ge Z_{\text{bot}} = -0.248035$ 裁剪，使其平滑滑出跑道底边进入 Slider 遮挡边缘。
2. **三维相机近平面 Sutherland-Hodgman 精确裁剪（兜底立体图元 $Y > 0$ 与极端负向位移）**：
   - 若 $z_{c,a} < z_{\text{near}}$ 且 $z_{c,b} < z_{\text{near}}$：整段直接剔除（Trivial Reject）。
   - 若 $(z_{c,a} - z_{\text{near}})(z_{c,b} - z_{\text{near}}) < 0$：在 **3D 相机空间** 线性求交后再执行透视除法：
     $$\tau = \frac{z_{\text{near}} - z_{c,a}}{z_{c,b} - z_{c,a}} \in (0, 1), \qquad \mathbf{V}_{\text{clip}} = \mathbf{V}_a + \tau(\mathbf{V}_b - \mathbf{V}_a), \qquad \mathbf{A}_{\text{clip}} = \mathbf{A}_a + \tau(\mathbf{A}_b - \mathbf{A}_a)$$

---

## 2. Track Cover 挡板裁剪与变速 Soflan 严格防撕裂算法

### 2.1 Track Cover 挡板精确三维深度反演公式（`coverRatio` $0.00 \sim 0.65$）

玩家在 `GameplaySettings.trackCoverRatio` 中调节 $c \in [0.00, 0.65]$ 时，直觉预期是挡板在屏幕上从远端生成线 $v_{\text{far}}$ 向判定线 $v_{\text{judge}}$ **按屏幕视觉比例线性下压**：
$$v_{\text{cover}}(c) = v_{\text{far}} + c \cdot (v_{\text{judge}} - v_{\text{far}}), \qquad c \in [0.00, 0.65]$$

代入 1.3(3) 逆投影公式，令 $\eta_{\text{cover}}(c) = \frac{1.0 - 2.0\, v_{\text{cover}}(c)}{f_y}$，得到 **Track Cover 对应的精确三维世界裁剪平面深度 $Z_{\text{cover}}(c)$**：
$$Z_{\text{cover}}(c) = H_{\text{cam}} \frac{\cos\theta + \eta_{\text{cover}}(c)\sin\theta}{\sin\theta - \eta_{\text{cover}}(c)\cos\theta} - D_{\text{cam}}$$

关键标定点数值校核：
- $c = 0.00 \implies v_{\text{cover}} = 0.11656 \implies Z_{\text{cover}}(0.00) = 12.0000 = Z_{\text{far}}$（无遮挡，全跑道可见）；
- $c = 0.35 \implies v_{\text{cover}} = 0.38548 \implies Z_{\text{cover}}(0.35) = 2.6685$；
- $c = 0.50 \implies v_{\text{cover}} = 0.50074 \implies Z_{\text{cover}}(0.50) = 1.6152$；
- $c = 0.65 \implies v_{\text{cover}} = 0.61599 \implies Z_{\text{cover}}(0.65) = 0.9268 > 0$。

> **核心防削顶铁律（3D 世界平面裁剪 vs 2D 屏幕矩形裁剪）**：
> **严禁使用 2D `Canvas.clipRect(Rect.fromLTRB(0, y_cover, w, h))` 实现 Track Cover！**
> **几何证明**：当 $c = 0.65$ 时，$v_{\text{cover}}(0.65) = 0.6160$；而一个已到达判定线 $Z = 0$ 的立体 `AIR` 箭，其箭顶（$Y = 0.50$）投影在 $v(0.50, 0) = 0.623$，在 $Z = 0.05$ 处即有 $v(0.50, 0.05) = 0.611 < v_{\text{cover}}(0.65)$！若用 2D 屏幕裁剪，立体 `AIR` 箭在直到判定线前的全程都会被“削掉箭头”！
> **正确做法**：所有音符与长条切片一律在 **三维世界纵深空间按有效可见区间 $Z \in [Z_{\text{bot}},\, Z_{\text{cover}}(c)]$ 裁剪**，且挡板本身作为位于地面 $Y = 0,\; Z \in [Z_{\text{cover}}(c), Z_{\text{far}}]$ 的半透明装甲板在 Layer 0 绘制。如此：
> 1. 同一时刻 $t$ 的地面底座音符与附属立体 `AIR` 箭拥有完全相同的 $Z$，在跨越 $Z = Z_{\text{cover}}(c)$ 的**同一微秒**同步浮现；
> 2. 一旦 $Z \le Z_{\text{cover}}(c)$，立体 `AIR` 箭完整耸立于挡板唇线前方，绝不发生削顶畸变。

---

### 2.2 多变速组（`hiSpeedGroup`）`SpeedEvent` 解析积分模型

`CompiledChart` 中的 `SpeedEvent(timeMs, durationMs, speedMultiplier, hiSpeedGroup)` 与 `ChartNote.hiSpeedGroup` 支持多图层独立变速（Gimmick 谱面）。

在谱面加载期，按 `hiSpeedGroup` 分组构建 **分段二次精确解析积分表 $\Phi_g(t)$**（单位：视觉毫秒 $\text{vms}$，零数值累积误差）：

1. 将组 $g$ 的 `SpeedEvent` 按 `timeMs` 升序规范化为无重叠时间区间序列 $\{[\tau_k, \tau_{k+1})\}_{k=0}^{M_g-1}$（首事件前默认速率 $s = 1.0$）：
   - 若事件 `durationMs` $d > 0$ 表示速率从前值 $s_{\text{prev}}$ 在 $[\tau_k, \tau_k + d]$ 内线性过渡至目标 `speedMultiplier` $s_{\text{target}}$，拆分为斜坡段 $[\tau_k, \min(\tau_{k+1}, \tau_k + d))$（斜率 $a_k = \frac{s_{\text{target}} - s_{\text{prev}}}{d}$）与后续恒速保持段（$a = 0,\; s = s_{\text{target}}$）；
   - 若 `durationMs == 0`（阶跃变速），则 $s_k = \text{speedMultiplier},\; a_k = 0$。
2. 在区间 $t \in [\tau_k, \tau_{k+1}]$ 上，瞬时倍率 $s_g(t) = s_k + a_k(t - \tau_k)$，其精确原函数为：
   $$\Phi_g(t) = \int_0^t s_g(u)\,du = \Phi_g(\tau_k) + s_k (t - \tau_k) + \frac{1}{2} a_k (t - \tau_k)^2$$
   预存结构体节点 `(tau_k, phi_k, s_k, halfA_k)` 于扁平 `Float64List` 中，单次查询 $\Phi_g(t)$ 通过二分查找（或帧间游标热缓存）在 $O(1)\sim O(\log M_g)$ 完成。
3. **三维世界深度映射公式**：
   根据玩家流速 `GameplaySettings.noteSpeed` $V_{\text{user}} \in [1.0, 16.0]$（默认 `7.5` 时基准可见时长 $T_{\text{vis}} = 600\text{ ms}$，即 $T_{\text{vis}}(V_{\text{user}}) = \frac{4500.0}{V_{\text{user}}}\text{ ms}$），定义深度比例系数：
   $$K_Z(V_{\text{user}}) = \frac{Z_{\text{far}}}{T_{\text{vis}}(V_{\text{user}})} = \frac{V_{\text{user}}}{375.0} \;\text{world-units/ms}$$
   在当前视觉渲染时钟 $t_{\text{vis}}$ 下，组 $g$ 内任意谱面时刻 $t$ 的三维世界深度为：
   $$Z_g(t;\, t_{\text{vis}}) = K_Z(V_{\text{user}}) \cdot \Big(\Phi_g(t) - \Phi_g(t_{\text{vis}})\Big)$$
   **恒等性质**：无论此前经历何种静止（$s = 0$）、瞬移高倍（$s = 20$）或倒退（$s < 0$），当 $t = t_{\text{vis}}$ 时恒有 $Z_g(t_{\text{vis}}; t_{\text{vis}}) \equiv 0$，确保**所有音符在精确判定时刻必位于判定线 $Z = 0$**。

---

### 2.3 倒退 / 静止段下的非单调后缀下界窗口剔除算法

当存在倒退变速（$s_g(u) < 0$）时，$\Phi_g(t)$ 关于时间 $t$ **非单调**：较晚的音符 $t_2 > t_1$ 可能满足 $\Phi_g(t_2) < \Phi_g(t_1)$。若沿时间顺序扫描并在首次遇到 $Z(t_1) > Z_{\text{cover}}(c)$ 时提前 `break`，会导致后续折返进入视野的 $t_2$ 音符被**错误漏裁（突然凭空闪现）**！

**完备无漏裁窗口剔除算法（Load-Time 预计算 + Frame-Time $O(K_{\text{vis}})$ 扫描）**：

1. **单音符精确视觉包络 $[\Phi_{\min,i}, \Phi_{\max,i}]$**：
   在加载期，对音符 $i$ 的时间跨度 $[t_{\text{start},i}, t_{\text{end},i}]$，收集区间两端点、落入区间内的全部 `SpeedEvent` 节点 $\tau_k$，以及斜坡段内令 $s_g(t^*) = 0$ 的驻点 $t^* = \tau_k - s_k / a_k \in (\tau_k, \tau_{k+1})$。分段二次函数的极值必取自上述有限点集，精确求得 $\Phi_{\min,i}$ 与 $\Phi_{\max,i}$。
2. **后缀下界数组 $\underline{\Phi}_i$**：
   将同组音符按 $t_{\text{start},i}$ 升序排列后，逆序一遍 $O(N)$ 预计算后缀最小视觉位置与前缀最大结束时间：
   $$\underline{\Phi}_i = \min_{j \ge i} \Phi_{\min,j}$$
3. **帧内扫描准则**：
   令当前可见视觉窗口为 $[\Phi_{\text{low}},\, \Phi_{\text{high}}] = \big[\Phi_g(t_{\text{vis}}) + \frac{Z_{\text{bot}}}{K_Z},\; \Phi_g(t_{\text{vis}}) + \frac{Z_{\text{cover}}(c)}{K_Z}\big]$：
   - 维护游标 `firstActiveIdx`：仅当音符已判定完结或 $t_{\text{end},i} < t_{\text{vis}} - T_{\text{miss,max}}$ 时推进游标；
   - 从 $i = \text{firstActiveIdx}$ 向后扫描：
     - **安全提前终止条件**：当且仅当 **$\underline{\Phi}_i > \Phi_{\text{high}}$** 时 `break` 循环！（此时 $\forall j \ge i,\; \Phi_{\min,j} \ge \underline{\Phi}_i > \Phi_{\text{high}}$，数学保证后续绝无任何折返音符落入可见区）；
     - **单音符快速剔除**：若 $\Phi_{\max,i} < \Phi_{\text{low}}$ 或 $\Phi_{\min,i} > \Phi_{\text{high}}$，直接 `continue` 跳过该音符。

---

### 2.4 HOLD / SLIDE 曲面带分段贝塞尔参数化

对 `hold`, `slide`, `slideCurve`, `airHold` 长条，设控制点序列为 $P_0, P_1, \dots, P_L$（若 `slidePoints` 首点时间 $> \text{note.timeMs}$，自动前置起点锚点 $P_0 = (\text{timeMs}, \text{lane}, \text{width}, \text{isCurve}=\text{false})$）：

1. **锚点分跨与 B-Spline 中点分解**：
   两个相邻非曲线锚点（`isCurve == false`，首尾强制视为锚点）之间的控制点子列 $[P_{m_0}, \dots, P_{m_1}]$ 按内部曲线控制点个数 $k = m_1 - m_0 - 1$ 处理：
   - $k = 0$（直线段）：参数 $s \in [0, 1]$，$(t(s), \ell(s), w(s))$ 线性插值；
   - $k = 1$（二次贝塞尔）：
     $$B_2(s;\, q_0, q_1, q_2) = (1 - s)^2 q_0 + 2(1 - s)s\, q_1 + s^2 q_2, \qquad s \in [0, 1]$$
     其中控制点时间钳位 $t_{m_0+1} \leftarrow \text{clamp}(t_{m_0+1},\, t_{m_0},\, t_{m_0+2})$ 以保证 $\frac{dt}{ds} \ge 0$ 单调无时间倒流；
   - $k = 2$（三次贝塞尔）：
     $$B_3(s;\, q_0, q_1, q_2, q_3) = (1 - s)^3 q_0 + 3(1 - s)^2 s\, q_1 + 3(1 - s)s^2 q_2 + s^3 q_3, \qquad s \in [0, 1]$$
   - $k \ge 3$（多控制点二次 B-Spline 链）：在连续 `isCurve == true` 的控制点 $P_j, P_{j+1}$ 之间插入隐式在轨中点 $M_j = \frac{1}{2}(P_j + P_{j+1})$，无损分解为 $k$ 段 $C^1$ 连续的二次贝塞尔曲线（零堆分配）。
2. **曲率自适应采样步数 $N_{\text{bez}}$**：
   对每段二次贝塞尔 $(P_A, P_C, P_B)$，由二阶差分弦高误差度量 $\kappa = |\ell_A - 2\ell_C + \ell_B| + 0.5|w_A - 2w_C + w_B|$ 决定细分段数：
   $$N_{\text{bez}} = \text{clamp}\!\left(\lceil 6 \sqrt{\kappa} \rceil,\; 4,\; 24\right)$$
   保证任意弯曲滑条在轨道空间的几何弓高误差 $< 0.008$ 轨宽。

---

### 2.5 单调切片不变量（Monotone Slice Invariant）严格防撕裂裁剪算法

为彻底根除变速折返、静止突变及 2D 仿射纹理泳动导致的长条撕裂，在加载期将每根长条预切分为扁平连续的 **原子单调切片（Atomic Monotone Slices）**：

#### 步骤 A：加载期强制节点注入（保证切片内 $\Phi_g(t)$ 严格单调）
对每根长条，归并排序以下三类时间戳作为切片边界 $\{t_r\}_{r=0}^{R}$：
1. 全部锚点与 2.4 节贝塞尔细分采样点；
2. 该长条 `hiSpeedGroup` 在 $(t_{\text{start}}, t_{\text{end}})$ 内的 **全部 `SpeedEvent` 跳变节点 $\tau_k$** 及 **全部速率过零驻点 $t^*$（$s_g(t^*) = 0$）**；
3. 视觉跨度加密点：若相邻点 $|\Phi_g(t_{r+1}) - \Phi_g(t_r)| > \Delta\Phi_{\max} = 25.0\text{ vms}$，均匀插入时间中点直至 $|\Delta\Phi| \le 25.0\text{ vms}$。

> **单调切片不变量定理**：经步骤 A 注入全部 $\tau_k$ 与过零点 $t^*$ 后，在任意单个原子切片 $[t_r, t_{r+1}]$ 内部，瞬时速度 $s_g(t)$ **绝不变号**，故深度函数 $Z_g(t; t_{\text{vis}})$ 在切片内**必严格单调递增、严格单调递减或恒为常数**，内部绝不出现极值折返点！

每个原子切片预存于全局紧凑 `Float32List _ribbonSlicePool`（每切片 8 个 float：`t0, t1, phi0, phi1, xL0, xR0, xL1, xR1`）。

#### 步骤 B：帧内 1D 区间求交防撕裂裁剪与近场透视细分
在渲染帧 $t_{\text{vis}}$ 处理切片 $[t_0, t_1]$ 时：

1. **按住态头部时间修剪**：
   若该长条正处于按住激活态（`isHeld`）：
   - 若 $t_1 \le t_{\text{vis}}$：整片已被消耗，跳过；
   - 若 $t_0 < t_{\text{vis}} < t_1$：令 $\sigma_{\text{head}} = \frac{t_{\text{vis}} - t_0}{t_1 - t_0}$，将切片起点精确推进至 $t'_0 = t_{\text{vis}}$，$\Phi'_0 = \Phi_g(t_{\text{vis}})$（即 $Z'_0 \equiv 0.0$，紧贴判定线无任何缝隙！），横向边界同步插值 $X'_{L0} = \text{lerp}(X_{L0}, X_{L1}, \sigma_{\text{head}})$。
2. **静止段退化防护（Stop Degeneracy Guard）**：
   计算切片两端世界深度 $Z_0 = K_Z(\Phi_0 - \Phi_{\text{now}}),\; Z_1 = K_Z(\Phi_1 - \Phi_{\text{now}})$：
   - 若 $|Z_1 - Z_0| < 10^{-5}$：
     - 若横向亦无位移（$|X_{L1} - X_{L0}| + |X_{R1} - X_{R0}| < 10^{-4}$）：属纯静止零面积退化片，**直接跳过**（防止零法线 `NaN` 与重叠半透明过曝闪烁）；
     - 若横向存在瞬移横拉（Gimmick 横向阶跃滑条）：当 $Z_0 \in [Z_{\text{bot}}, Z_{\text{cover}}(c)]$ 时，赋予最小视觉厚度 $[Z_0,\, \min(Z_{\text{cover}}(c), Z_0 + 0.025)]$ 绘制横向连接带。
3. **单调区间精确裁剪（Track Cover $Z_{\text{cover}}(c)$ + 底边 $Z_{\text{bot}}$）**：
   因切片内 $Z$ 单调（支持正向 $Z_0 \le Z_1$ 与 **倒退段 $Z_0 > Z_1$**）：
   - 令 $Z_{\min} = \min(Z_0, Z_1),\; Z_{\max} = \max(Z_0, Z_1)$；
   - 若 $Z_{\max} \le Z_{\text{bot}}$ 或 $Z_{\min} \ge Z_{\text{cover}}(c)$：整片在可见视锥外，剔除；
   - 否则，在单调深度段上求可见参数子区间 $[\lambda_a, \lambda_b] \subseteq [0, 1]$：
     - 当 $Z_1 > Z_0$（正向段）：$\lambda_a = \max\!\big(0, \frac{Z_{\text{bot}} - Z_0}{Z_1 - Z_0}\big),\; \lambda_b = \min\!\big(1, \frac{Z_{\text{cover}}(c) - Z_0}{Z_1 - Z_0}\big)$；
     - 当 $Z_1 < Z_0$（倒退段）：$\lambda_a = \max\!\big(0, \frac{Z_{\text{cover}}(c) - Z_0}{Z_1 - Z_0}\big),\; \lambda_b = \min\!\big(1, \frac{Z_{\text{bot}} - Z_0}{Z_1 - Z_0}\big)$，并在发射四边形时翻转前后顶点绕序以保持一致的正面绕向与连续边缘导轨！
4. **近场抗仿射纹理畸变微细分（Perspective-Affine Error Bound）**：
   Flutter 的 `Canvas.drawVertices` 在 2D 屏幕空间做仿射三角形插值（无硬件 $1/w$ 透视校正插值）。对裁剪后的可见子切片 $[Z_a, Z_b]$，检查相机深度比 $\rho = \frac{\max(z_{c,a}, z_{c,b})}{\min(z_{c,a}, z_{c,b})}$：
   - 若 $\rho > 1.12$（仅发生在距摄像机极近的 $Z \in [-0.25, 2.0]$ 且高流速区间），在栈寄存器中均匀二分为 $m = 2$ 或 $4$ 个微四边形后再投影写入顶点缓冲。
   - **误差上界证明**：当相邻横截面相机深度比 $\rho \le 1.12$ 时，2D 仿射 UV 插值相对于真实三维透视插值 $\frac{\tau / z_{c,b}}{(1-\tau)/z_{c,a} + \tau/z_{c,b}}$ 的最大偏差为：
     $$\epsilon_{\text{UV}} = \max_{\tau \in [0,1]} \left|\tau - \frac{\tau}{\rho(1-\tau) + \tau}\right| = \frac{(\sqrt{\rho} - 1)^2}{\rho - 1} \le \frac{(\sqrt{1.12} - 1)^2}{0.12} \approx 0.000704 < 0.08\%$$
     在 2560px 分辨率屏幕上纹理偏移 **$< 0.35\text{ px}$（亚像素级无畸变）**，彻底消除斜滑条对角线折痕！

---

## 3. 零 GC 批量渲染管线设计（`CustomPainter` + `shaders/highway_3d.frag` + `Canvas.drawVertices`）

### 3.1 跨后端（Impeller / Skia）零冲突三通道渲染架构

> **关键跨端工程陷阱规避**：
> 在 Flutter 中，若直接将 `FragmentShader` 赋给 `Paint.shader` 并调用 `Canvas.drawVertices`，**Skia 后端（Windows）** 会用 `textureCoordinates` 重映射 `FlutterFragCoord()`，而 **Impeller 后端（Android Vulkan/GLES、iOS Metal）** 的 `RuntimeEffectContents` 会忽略 `textureCoordinates` 直接向 `FlutterFragCoord()` 传入屏幕像素坐标，导致跨端 UV 完全错乱！
>
> **标准自洽解法**：采用 **`highway_3d.frag` 多模式驱动 + 启动期 GPU 烘焙 SDF 发光图集 `ImageShader` + 帧内单次 `Canvas.drawVertices`** 三通道协同架构，在 Impeller 与 Skia 上获得 **100% 像素级一致** 的硬件加速表现：

1. **初始化阶段（一次性，`< 2 ms`，含可选 `.dds` 贴图优先与无头测试优雅降级）**：
   加载 `FragmentProgram.fromAsset('shaders/highway_3d.frag')`，以 `u_renderMode = 1.0` 在 `PictureRecorder` 上渲染一张 `1024 × 1024`（4×4 格，每格 `256 × 256`，内留 `8 px` 防溢出血边）的高动态 SDF 霓虹材质与辉光图集 `ui.Image`（若 `ChuniEngineBridge.decodeImage` 可异步加载外部 `data/dds/chu_notes_*.dds` 原版音符纹理，可热替换/合成至相同 4×4 UV 槽位而无需改动帧内顶点管线；若在无 GPU 的 `flutter test` 环境 Shader 不可用，则无缝回退至 `PictureRecorder` Canvas 矢量烘焙同尺寸图集，绝不黑屏或抛异常），创建常驻 `ImageShader`（`TileMode.clamp`, 双线性采样）绑定于常驻 `_noteBatchPaint`（`BlendMode.modulate`）。
2. **帧内 Pass 1（`u_renderMode = 0.0`：`canvas.drawRect(viewportRect, _highwayShaderPaint)`）**：
   由 `shaders/highway_3d.frag` 逐像素利用 1.3(3) 逆投影公式直接渲染：深空透视跑道底板、16 轨分割线与 4 轨主拍导轨、随音乐滚动的小节横线、**16 轨实时触控按压光柱（直接由 `sliderMask32` 位掩码 Uniform 驱动，0 顶点开销）**、$Z=0$ 霓虹判定线，以及 $Z > Z_{\text{cover}}(c)$ 的赛博装甲 Track Cover 挡板与发光底唇。
3. **帧内 Pass 2（单次 `canvas.drawVertices(vertices, BlendMode.modulate, _noteBatchPaint)`）**：
   将本帧可见的全部 15 类音符、长条切片、中继节点、同押连接线与立体 3D Air 箭一次性写入预分配 `Float32List` / `Int32List` / `Uint16List`，经 16-bit 双趟基数排序生成严格后到前索引后，**单次 Draw Call** 提交 GPU！
4. **帧内 Pass 3（`u_renderMode = 2.0`：`canvas.drawRect(viewportRect, _fxShaderPaint)`，`BlendMode.plus` 加法混色）**：
   由 `shaders/highway_3d.frag` 渲染最多 4 组并发判定线命中冲击波光环（`JUSTICE CRITICAL` 金色星芒、`JUSTICE` 橙色光环、`ATTACK` 青色电弧）及 `airMotion != 0` 时的全屏上划/下劈立体红外激光扫掠特效。

---

### 3.2 预分配定长内存池与零 GC 编码戒律

在 `Highway3dRenderer`（持存于 `State` 生命周期，传入 `CustomPainter`）构造时一次性预分配以下定长 TypedData 缓冲（设定最大同屏四边形容量 `kMaxQuads = 4096`，即 `16,384` 顶点、`24,576` 索引，完全满足 `Uint16List` `0..65535` 索引上限）：

| 预分配缓冲区字段 | 类型与容量 | 内存占用 | 用途 |
| :--- | :--- | :---: | :--- |
| `_posBuf` | `Float32List(kMaxQuads * 8)` | $128\text{ KB}$ | 4 顶点 $\times (x_{\text{px}}, y_{\text{px}})$ 屏幕像素坐标 |
| `_uvBuf` | `Float32List(kMaxQuads * 8)` | $128\text{ KB}$ | 4 顶点 $\times (u_{\text{tex}}, v_{\text{tex}})$ 图集像素坐标 (`0..1024`) |
| `_colBuf` | `Int32List(kMaxQuads * 4)` | $64\text{ KB}$ | 4 顶点 $\times$ `0xAARRGGBB` 调制顶点色（含距离雾与闪烁亮度） |
| `_idxBuf` | `Uint16List(kMaxQuads * 6)` | $48\text{ KB}$ | 按 Painter's Algorithm 排序后的三角形索引 `(v0,v1,v2, v0,v2,v3)` |
| `_sortKeysA` / `_sortKeysB` | `Uint32List(kMaxQuads)` $\times 2$ | $32\text{ KB}$ | 高 16 位为排序键 `key16`，低 16 位为原始 `quadIdx` |
| `_radixHist` | `Int32List(256)` | $1\text{ KB}$ | 双趟 8-bit 基数排序桶计数表（每趟 `.fillRange(0, 256, 0)`） |

**120fps `paint(Canvas canvas, Size size)` 零 GC 铁律**：
1. **严禁** 在 `paint()` 及其调用的任何子函数中使用 `Offset(...)`、`Rect.fromLTRB(...)`（视口矩形缓存复用）、`Path()`、`Paint()`、`Color(...)`、`List.generate`、`.map()`、`.where()`、`for-in` 迭代器（对可迭代集合一律用 `for (int i = 0; i < len; i++)` 下标循环）或闭包捕获；
2. 帧末仅通过 `Float32List.sublistView(_posBuf, 0, quadCount * 8)` 等零拷贝视图构造单个 `ui.Vertices.raw(VertexMode.triangles, posView, textureCoordinates: uvView, colors: colView, indices: idxView)` 提交（底层 `ByteBuffer` 零复制）；
3. `CustomPainter.shouldRepaint` 由单一 `ValueNotifier<int> frameTick`（`repaint: frameTick` 传给 `super(repaint: frameTick)`）驱动，**跳过整个 Flutter Widget Tree `build/layout` 阶段**，仅触发 RenderObject `paint`！

---

### 3.3 全部 15 类 `NoteType` 几何拓扑、色板契约与 4×4 SDF 图集映射

所有颜色严格对齐 `lib/core_types/theme.dart`（`ChuniColors`），4×4 图集每格尺寸 `256 × 256 px`（采样内缩至 `[8..248]` 防边缘渗色）：

| 图集格 `(col, row)` | 覆盖 `NoteType` / 子部件 | 基准调制色 (`ChuniColors`) | 3D 世界几何与投影拓扑规范 |
| :---: | :--- | :---: | :--- |
| `(0, 0)` | `NoteType.tap` | `noteTap` (`0xFFFF4D6D`) | $Y=0$，前后厚 $\Delta Z_{\text{note}} = 0.20$，横向缩进 $\delta X = 0.008$，1 Quad（中心亮白横芯 + 玫红霓虹外发光边） |
| `(1, 0)` | `NoteType.exTap`（及 `note.isEx == true`） | `noteExTap` (`0xFFFFD700`) | $Y=0$，$\Delta Z_{\text{note}} = 0.24$（外扩辉光圈），顶点色叠加高频金色呼吸脉冲 `0.90 + 0.10*sin(0.018*t)` |
| `(2, 0)` | `NoteType.flick` | `noteFlick` (`0xFF80ED99`) | 底座 1 Quad（$Y=0$ 翠绿胶囊）+ 顶部微浮向心箭头徽章 1 Quad（$Y=0.03$ 银白亮芯） |
| `(3, 0)` | `NoteType.damage` | `noteDamage` (`0xFF3A445C`) + 警示暗红边 | $Y=0$，$\Delta Z_{\text{note}} = 0.22$，黑紫斜纹危险地雷块，带六角蜂窝警示边框 |
| `(0, 1)` | `NoteType.hold` 带体 | `noteHold` (`0xFFFF9F1C`) | $Y=0$，按 2.5 节单调切片发射连续 Quad；按住态（`isHeld`）整体亮度提升 $+25\%$ |
| `(1, 1)` | `NoteType.slide` / `NoteType.slideCurve` 带体 | `noteSlide` (`0xFF00B4D8`) | $Y=0$，按 2.5 节贝塞尔单调切片发射连续 Quad（双侧高光青轨 + 半透明能量流芯 + 中轴引导线） |
| `(2, 1)` | `tickTimesMs` 判定点 / 可见 `SlideControlPoint` / 同押线 | 对应母长条色 / 纯白青 `0xCCFFFFFF` | `tickTimesMs`：$Y=0.005$ 菱形闪光点；`isVisible` 中继点：横跨当时轨宽的亮青横杠；同押（$|\Delta t| \le 1\text{ ms}$）：地面连接细线 |
| `(3, 1)` | `NoteType.airHold` 悬浮光柱带 | `limeAccent` (`0xFF69F0AE`) | 悬浮光带位于 $Y_{\text{ah}} = 0.30$（轨宽缩聚 $70\%$）+ 两侧半透明垂直投影光幕连接 $Y \in [0, 0.30]$ 指示地面轨道归属 |
| `(0, 2)` | 立体 `AIR` 箭：**正面发光箭体** | 上系 `noteAirUp` (`0xFF39FF14`) / 下系 `noteAirDown` (`0xFFFF2A85`) | 见下方 **立体 3D 挤压视差网格规范**（支持 `airUp`, `airDown`, `airUpLeft`, `airUpRight`, `airDownLeft`, `airDownRight` 共 6 类） |
| `(1, 2)` | 立体 `AIR` 箭：**侧面/背面 3D 挤压体** | 正面色乘暗系数 `0xFF999999` / `0xFF666666` | 位于 $Z + \Delta Z_{\text{air}}$ 的背面轮廓与侧壁连接面，利用真实 3D 透视自动展现左右轨道侧壁厚度 |
| `(2, 2)` | 独立 `AIR` 地面时间锚座（`parentNoteId == null`） | `cyanAccent` (`0xFF00E5FF`) | 当立体 Air 音符未附着于地面 Tap/Hold 尾端时，在 $Y=0, Z=Z_{\text{note}}$ 绘制薄型地面发光基准线辅助目押 |
| `(3, 2)` | `NoteType.airAction` 悬浮三维棱柱 | `noteAirAction` (`0xFFB5179E`) | 位于 $Y_{\text{aa}} = 0.30$ 的三维水平紫晶棱柱（发射底面、正面、顶面 3 个 3D Quad + 2 条连向 $Y=0$ 的垂直激光准星线） |
| `(0..3, 3)` | 近判定线高亮冲击环 / Fast-Late 尾焰备用贴图 | `judgeJCrit` / `judgeJustice` / `judgeAttack` | 供活跃长条在 $Z=0$ 处的持续锁定火花 Quad 采样 |

#### 立体 `AIR` 方向箭（6 方向）真 3D 挤压视差拓扑
每个立体 `AIR` 音符占用 **3 个 3D Quad（12 顶点，18 索引）**，高度跨度 $[Y_0, Y_1] = [0.06, 0.50]$，纵深挤压厚度 $\Delta Z_{\text{air}} = 0.22$：
- **方向倾斜剪切量 $\tau_{\text{dir}}$**：
  - `airUp`, `airDown`：$\tau_{\text{dir}} = 0.0$；
  - `airUpLeft`, `airDownLeft`：$\tau_{\text{dir}} = -0.55$（顶端向左偏移 $\Delta X = \tau_{\text{dir}}(Y_1 - Y_0) = -0.242$ 世界单位，约 $1.94$ 轨）；
  - `airUpRight`, `airDownRight`：$\tau_{\text{dir}} = +0.55$（顶端向右偏移 $+0.242$ 世界单位）；
  - 下劈系（`airDown*`）垂直翻转 UV 的 $v_{\text{tex}}$（箭头朝下），上挑系（`airUp*`）箭头朝上。
- **三面立体发射顺序**（同一排序层内天然从后向前）：
  1. **背面挤压层** $(X + \Delta X,\, Y,\, Z + \Delta Z_{\text{air}})$（亮度 $60\%$）；
  2. **外侧立体侧壁面**：当音符中心 $X_C < 0$（左半场 0..7 轨）时摄像机可见其**右侧壁**，连接右边缘 $(Z + \Delta Z_{\text{air}} \to Z)$；当 $X_C \ge 0$（右半场 8..15 轨）时可见其**左侧壁**，连接左边缘（亮度 $80\%$）；
  3. **正面高亮霓虹箭体** $(X + \Delta X,\, Y,\, Z)$（亮度 $100\%$）。

---

### 3.4 7 层 Painter's Algorithm 层级与零 GC 基数排序契约

因 Flutter `Canvas` 无硬件深度缓冲（Z-Buffer），所有 Pass 2 图元通过 **16-bit 复合排序键** 严格保证跨层遮挡与层内远近覆盖正确：

$$\text{key16} = (\text{layerId} \ll 13) \;\big|\; \text{invZ13}$$

其中 $\text{invZ13} = \text{clamp}\!\left(8191 - \left\lfloor \frac{Z_{\text{mid}} - Z_{\text{bot}}}{Z_{\text{far}} - Z_{\text{bot}}} \times 8191 \right\rfloor,\; 0,\; 8191\right)$（$Z_{\text{mid}}$ 越大即越远，$\text{invZ13}$ 越小，**越先绘制**，实现严格从远端向近端后到前覆盖）：

| `layerId` | 渲染通道 / 层级名称 | 包含图元 | 设计依据 |
| :---: | :--- | :--- | :--- |
| *(Pass 1)* | **地面跑道与 Track Cover 装甲层** | 3D 跑道底板、16 轨线、小节线、触控按键光柱、判定线、$Z > Z_{\text{cover}}(c)$ 挡板 | 垫底背景，挡板位于 $Y=0$ 平面，绝不遮挡已越过 $Z_{\text{cover}}$ 的立体 Air 箭顶 |
| `0` | **地面长条曲面层（Ribbons）** | `hold`, `slide`, `slideCurve` 切片（同深度下 `hold` 排在 `slide` 前） | 交叉滑条扫过按住的 Hold 时青色滑条清晰浮于橙色 Hold 之上；逆向折返段亦按 $Z_{\text{mid}}$ 稳定叠合 |
| `1` | **地面长条节点与同押线层** | 同押连接横线、`tickTimesMs` 菱形点、可见 `SlideControlPoint` 中继杠、长条尾盖 | 浮于长条带体之上，确保变速密集滑条中继判定点清晰可辨 |
| `2` | **地面离散音符层（Ground Notes）** | `damage` $\to$ 长条起音头 $\to$ 独立 Air 锚座 $\to$ `tap` $\to$ `exTap` $\to$ `flick` | 严格后到前（远 $\to$ 近），纵连高密交互中近处音符立体边缘自然压盖远处音符 |
| `3` | **立体空中光幕与引导准星层** | `airHold` 悬浮带体与垂直投影光幕、`airAction` 垂直落地激光准星线 | 半透明空中光幕位于所有地面音符之上、实体立体箭头之下 |
| `4` | **立体三维实体层（Volumetric Air）** | `airAction` 三维紫晶棱柱、6 向立体 `AIR` 方向箭（背面 $\to$ 侧壁 $\to$ 正面） | 最高几何高度 $Y \in [0.06, 0.50]$，绝不被任何地面音符或地面 Track Cover 挡板反遮挡 |
| `5` | **判定线锁定持续火花层** | 处于 `activeNoteIds` 按住态的 `hold`/`slide`/`airHold` 在 $Z=0$ 处的锁定光斑 | 贴合判定线最前端反馈 |
| *(Pass 3)* | **全屏加法辉光冲击波层** | `highway_3d.frag` (`u_renderMode = 2`) 命中爆裂光环与上划 Air 红外激光 | `BlendMode.plus` 纯光学过曝辉光叠加 |

**双趟 8-bit LSB 基数排序流程**：
1. 打包 `_sortKeysA[q] = (key16 << 16) | q`（$0 \le q < \text{quadCount}$）；
2. Pass A 对 `(val >> 16) & 0xFF`（低 8 位）计数分桶排入 `_sortKeysB`；
3. Pass B 对 `(val >> 24) & 0xFF`（高 8 位）稳定计数分桶排回 `_sortKeysA`（同键保持发射先后次序，确保同一立体 Air 箭的“背面 $\to$ 侧壁 $\to$ 正面”顺序严格保留！）；
4. 顺序遍历 `_sortKeysA[0..quadCount-1]`，取 `q = val & 0xFFFF`，将 `(4q, 4q+1, 4q+2, 4q, 4q+2, 4q+3)` 写入 `_idxBuf`。耗时 $\approx 0.003\text{ ms}$，**0 字节堆分配**。

---

### 3.5 `shaders/highway_3d.frag` 发光 Shader Uniform 契约协议

为确保在 Android Vulkan、iOS Metal 与 Windows SkSL 下 **零 std140 对齐偏移错误** 并兼容 Flutter `impellerc` 编译器规范：**禁止使用 `int`/`bool` Uniform 或裸 `float[]` 数组**，全部 Uniform 严格按 **`vec4`（4 floats = 16 Bytes）对齐** 声明为 8 个 `vec4`（共 **32 个 `float` 槽位，`setFloat(0..31)`**）：

| `setFloat` 索引 | GLSL `vec4` Uniform 名称 | 分量 `.x` | 分量 `.y` | 分量 `.z` | 分量 `.w` |
| :---: | :--- | :--- | :--- | :--- | :--- |
| `0 .. 3` | `u_viewport` | `vpOriginX` (px) | `vpOriginY` (px) | `vpWidth` (px) | `vpHeight` (px) |
| `4 .. 7` | `u_camParams` | `H_cam` (`1.40`) | `D_cam` (`1.60`) | `sinTheta` (`0.398749`) | `cosTheta` (`0.917060`) |
| `8 .. 11` | `u_projParams` | `f_x` (`1.798120`) | `f_y` (`2.414214`) | `z_far` (`12.0`) | `z_cover` ($Z_{\text{cover}}(c)$) |
| `12 .. 15` | `u_timeScroll` | `renderMode` (`0`=轨道, `1`=烘焙图集, `2`=命中特效) | `timeSec` (全局动效秒) | `beatPhase` (`0..1` 节拍呼吸相位) | `measureScrollZ` (小节线基准相位) |
| `16 .. 19` | `u_inputState` | `laneMaskLo` (`0..255` 对应轨 `0..7` 按下位) | `laneMaskHi` (`0..255` 对应轨 `8..15` 按下位) | `airMask6` (`0..63` 6段红外掩码) | `airMotionPulse` (`-1..+1` 上划/下劈激光衰减强度) |
| `20 .. 23` | `u_styleParams` | `glowIntensity` (`1.0` 辉光倍率) | `coverAlpha` (`0.92` 挡板不透明度) | `measureIntervalZ` (小节线世界间距) | `gaugeFever` (`0..1` 满槽流光加成) |
| `24 .. 27` | `u_hitBurst01` | `b0_laneCenter` (`0..16`, `<0` 无效) | `b0_ageAndKind` (`整数位=JudgeKind, 小数=age 0..0.99`) | `b1_laneCenter` (`0..16`, `<0` 无效) | `b1_ageAndKind` (`kind + age`) |
| `28 .. 31` | `u_hitBurst23` | `b2_laneCenter` (`0..16`, `<0` 无效) | `b2_ageAndKind` (`kind + age`) | `b3_laneCenter` (`0..16`, `<0` 无效) | `b3_ageAndKind` (`kind + age`) |

> **位掩码精确编解码约定（严格对齐 `specs/touch_air_controller.md` 列主序交织拓扑）**：
> `InputFrameState.sliderMask32` 采用列主序交织 `k = 2 * lane + row`（`lane` $\in 0..15$ 左 $\to$ 右，`row` $\in \{0, 1\}$ 上/下排），第 `lane` 轨按下条件为 `((sliderMask32 >> (2 * lane)) & 0x3) != 0`。在 CPU 侧 $O(1)$ 位压缩为 16-bit 轨道掩码：`even = sliderMask32 | (sliderMask32 >> 1)`，提取偶数位合成 `lane16`（`0..65535`），再拆分为两个无精度损失的 8-bit 精确整数浮点 `laneMaskLo = (lane16 & 0xFF).toDouble()` 与 `laneMaskHi = ((lane16 >> 8) & 0xFF).toDouble()`。在 GLSL IEEE-754 `highp float` 下，`floor(mod(floor(mask / exp2(bitIdx)), 2.0))` 对 `bitIdx` $\in \{0..7\}$ 精确无误。

#### `shaders/highway_3d.frag` 核心 GLSL 解析骨架契约
```glsl
#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec4 u_viewport;     // [0..3]  originX, originY, width, height
uniform vec4 u_camParams;    // [4..7]  H_cam, D_cam, sinTheta, cosTheta
uniform vec4 u_projParams;   // [8..11] f_x, f_y, z_far, z_cover
uniform vec4 u_timeScroll;   // [12..15] renderMode, timeSec, beatPhase, measureScrollZ
uniform vec4 u_inputState;   // [16..19] laneMaskLo, laneMaskHi, airMask6, airMotionPulse
uniform vec4 u_styleParams;  // [20..23] glowIntensity, coverAlpha, measureIntervalZ, gaugeFever
uniform vec4 u_hitBurst01;   // [24..27] (lane0, kindAge0, lane1, kindAge1)
uniform vec4 u_hitBurst23;   // [28..31] (lane2, kindAge2, lane3, kindAge3)

out vec4 fragColor;

float lanePressed(int lane) {
    float mask = (lane < 8) ? u_inputState.x : u_inputState.y;
    float bitIdx = float(lane < 8 ? lane : (lane - 8));
    return floor(mod(floor(mask / exp2(bitIdx)), 2.0));
}

void main() {
    vec2 fragPx = FlutterFragCoord().xy;
    float mode = u_timeScroll.x;

    // Mode 1.0: 1024x1024 4x4 SDF 霓虹音符与辉光材质图集一次性烘焙
    if (mode > 0.5 && mode < 1.5) {
        // 按 floor(fragPx / 256.0) 分发 16 个 Tile 的解析 SDF 胶囊/光轨/立体箭头/菱形辉光
        // 输出预乘 Alpha (Premultiplied Alpha): fragColor = vec4(rgb * alpha, alpha);
        ...
        return;
    }

    vec2 uv = (fragPx - u_viewport.xy) / max(u_viewport.zw, vec2(1.0));

    // Mode 2.0: 判定线命中冲击波光环与 Air 上划激光叠加 (BlendMode.plus)
    if (mode >= 1.5) {
        ...
        return;
    }

    // Mode 0.0: 3D 透视跑道、16 轨抗锯齿分割线、按键光柱、判定线与 Track Cover 装甲挡板
    float eta = (1.0 - 2.0 * uv.y) / u_projParams.y;
    float denom = u_camParams.z - eta * u_camParams.w;
    if (denom <= 0.0005) {
        fragColor = vec4(0.027, 0.039, 0.078, 1.0); // ChuniColors.bgDeep 天际区
        return;
    }
    float zc = u_camParams.x / denom;
    float worldZ = u_camParams.x * (u_camParams.w + eta * u_camParams.z) / denom - u_camParams.y;
    float worldX = (2.0 * uv.x - 1.0) * zc / u_projParams.x;
    float pxWorldDx = (2.0 * zc) / (u_projParams.x * max(u_viewport.z, 1.0));
    // 基于 worldX in [-1, 1], worldZ in [-0.25, z_far] 及解析线宽 pxWorldDx 合成跑道、按键光束与 worldZ > u_projParams.w 的 Track Cover 挡板
    ...
}
```

---

## 4. Android / iOS / Windows 跨端零漂移音画时钟同步 PLL 规范

### 4.1 跨平台时钟抖动与频偏问题建模

1. **查询抖动（Jitter）**：`audioplayers` 及各平台音频 API（Android `AudioTrack`/MediaPlayer、iOS `AVPlayer`/`CMTime`、Windows MediaFoundation/WASAPI）通过平台通道或混音缓冲回调上报位置时，存在 **$10 \sim 45\text{ ms}$ 的阶梯量化周期** 与 **$-5 \sim +15\text{ ms}$ 的线程调度抖动**。若直接驱动 120fps（帧距 $8.333\text{ ms}$）渲染，会导致连续 2~4 帧音符静止后突然前跳的严重微卡顿（Micro-Stutter）。
2. **晶振与重采样频偏（Clock Drift）**：CPU 单调时钟（`Stopwatch`）与声卡 DAC 采样时钟存在 $\pm 20 \sim 150\text{ ppm}$ 硬件频偏，且在 `0.5x ~ 1.5x` 变速重采样 DSP 下存在微小数率入误差。纯自由运行 `Stopwatch` 在 3 分钟曲目内会累积 **$15 \sim 40\text{ ms}$ 漂移**，足以穿透 `JUSTICE CRITICAL` 的 Fast/Late 半窗（`models.dart` 中 `16.67 ms`）。

为此设计 **“双级去抖中值预滤波 + 临界阻尼二阶 Type-II $\alpha$-$\beta$ 锁相环 + 120Hz 限斜率严格单调视觉积分器”** 跨端统一时钟引擎，实现 `ChuniAudioController.getSynchronizedClockMs()`。

---

### 4.2 第一级：音频硬件回调采样跳变检测与中值去抖滤波

设高分辨率单调时钟 $t_{\text{mono}} = \text{Stopwatch.elapsedMicroseconds} / 1000.0$（单位：$\text{ms}$）。当在单调时刻 $t_{\text{obs},m}$ 收到底层音频原始上报位置 $p_{\text{raw},m}$（单位：曲目 $\text{ms}$）时：

1. **世代栅栏校验（Epoch Fencing）**：若回调携带的世代号 $\text{epoch} \neq \text{currentClockEpoch}$，或处于跳转保护窗 $t_{\text{obs},m} < t_{\text{seekFence}}$ 且 $|p_{\text{raw},m} - x_{\text{seekTarget}}| > 250\text{ ms}$，**立即丢弃该过时异步采样**。
2. **重复缓冲阶梯剔除（Edge-Only Trigger）**：若 $|p_{\text{raw},m} - p_{\text{raw},m-1}| < 0.05\text{ ms}$（同一混音缓冲周期内的重复读数）：
   - 若距上次有效跳变 $t_{\text{obs},m} - t_{\text{edge},m-1} \le 65.0\text{ ms}$：**跳过 PLL 更新**，由单调时钟平滑外推；
   - 若 $> 65.0\text{ ms}$ 且处于播放态：标记音频欠载停滞（Audio Underrun Stall），冻结外推速率 $\hat{r} \to 0$ 直至新跳变恢复。
3. **硬件管线输出延迟补偿**：
   $$p_{\text{dac},m} = p_{\text{raw},m} - r \cdot L_{\text{hw}}$$
   其中 $r = \text{playbackRate} \in [0.5, 1.5]$，$L_{\text{hw}}$ 为平台基准音频管线延迟（原生 FFI 低延迟流取实时帧缓冲延迟；`audioplayers` 默认基线：iOS `18.0 ms`、Windows `22.0 ms`、Android `32.0 ms`，剩余个体外设差异由玩家 `audioOffsetMs` 归零）。
4. **5 点速率归一化滑动中位数 + MAD 尖峰门限滤波**：
   维护最近 $W = 5$ 个有效音频跳变点 $\{(t_j, p_{\text{dac},j})\}_{j=m-4}^{m}$，将历史点按标称速率 $r$ 投影至当前时刻 $t_m = t_{\text{obs},m}$：
   $$d_j = p_{\text{dac},j} + r \cdot (t_m - t_j), \qquad j \in \{m-4, \dots, m\}$$
   取 5 点中位数作为无毛刺相位观测值：
   $$\tilde{p}_m = \text{median}(d_{m-4}, d_{m-3}, d_{m-2}, d_{m-1}, d_m)$$
   **Hampel / MAD 孤立毛刺剔除**：计算中位绝对偏差 $\text{MAD}_m = \text{median}_j |d_j - \tilde{p}_m|$。若最新单点 $|d_m - \tilde{p}_m| > \max(12.0\text{ ms},\; 3.5 \cdot \text{MAD}_m)$ 且连续超限次数 $< 3$，则判定为 OS 调度/GC 偶发延迟毛刺，本轮采用中位数 $\tilde{p}_m$ 而不触发硬同步。

---

### 4.3 第二级：临界阻尼二阶 Type-II $\alpha$-$\beta$ 锁相环与 120Hz 严格单调插值公式

#### (1) 变步长临界阻尼 $\alpha$-$\beta$ 增益与状态更新
PLL 状态向量为 $(\hat{x}_m, \hat{r}_m, t_m)$，其中 $\hat{x}_m$ 为单调时刻 $t_m$ 的估计曲目相位（$\text{ms}$），$\hat{r}_m$ 为估计有效流速（曲目 $\text{ms}$ / 物理 $\text{ms}$，初值 $\hat{r}_0 = r$，确保对晶振恒定频偏实现 **Type-II 零稳态相位误差**）。

设定连续域自然角频率 $\omega_n = 2\pi f_n$（取 $f_n = 0.80\text{ Hz}$，即 $\omega_n = 0.0050265\text{ rad/ms}$）与 **临界阻尼比 $\zeta = 1.0$（零超调震荡）**。对任意音频跳变间隔 $\Delta t_m = \text{clamp}(t_m - t_{m-1},\; 1.0,\; 100.0)\text{ ms}$，变步长离散增益为：
$$\begin{aligned}
\alpha(\Delta t_m) &= \text{clamp}\!\left(1.0 - e^{-2 \zeta \omega_n \Delta t_m},\;\; 0.02,\;\; 0.35\right) \\
\beta(\Delta t_m) &= \frac{\omega_n^2 \, \Delta t_m}{1.0 + \zeta \omega_n \Delta t_m} \qquad (\text{单位：}\text{ms}^{-1})
\end{aligned}$$
*(典型值校核：当 $\Delta t_m = 20\text{ ms}$ 时，$\alpha = 0.1821$，无量纲频率增益 $\beta \cdot \Delta t_m = 0.00917$，满足离散稳定判据 $0 < \beta \Delta t_m < 4 - 2\alpha$ 且无振铃收敛时间 $\tau_s \approx 800\text{ ms}$。)*

先验预测与相位残差：
$$\hat{x}_{m|m-1} = \hat{x}_{m-1} + \hat{r}_{m-1} \cdot \Delta t_m, \qquad e_m = \tilde{p}_m - \hat{x}_{m|m-1}$$

**三区误差自适应策略**：

| 残差区间 $|e_m|$ | 区间模式 | 状态更新规则与物理作用 |
| :---: | :--- | :--- |
| $|e_m| \le 0.35\text{ ms}$ | **微死区锁定（Micro-Deadband）** | $\hat{x}_m = \hat{x}_{m\|m-1} + 0.5\,\alpha(\Delta t_m)\,e_m$，$\hat{r}_m = \hat{r}_{m-1}$（冻结频率积分器，消除量化底噪微颤） |
| $0.35\text{ ms} < |e_m| \le 45.0\text{ ms}$ | **PLL 临界阻尼平滑追踪** | $\hat{x}_m = \hat{x}_{m\|m-1} + \alpha(\Delta t_m)\,e_m$；<br>$\hat{r}_m = \text{clamp}\big(\hat{r}_{m-1} + \beta(\Delta t_m)\,e_m,\; 0.985\,r,\; 1.015\,r\big)$（最大频偏修正钳位 $\pm 1.5\%$） |
| $|e_m| > E_{\text{hard}} = 45.0\text{ ms}$ | **双帧确认硬同步（Hard Sync）** | 连续 **2 次** 有效跳变满足 $|e_m| > 45.0\text{ ms}$（或处于启动首 `250 ms` 暖机窗）：<br>立即硬对齐 $\hat{x}_m \leftarrow \tilde{p}_m$，$\hat{r}_m \leftarrow r$，并同步复位渲染时钟 $x_{\text{bgm}} \leftarrow \tilde{p}_m$ |

#### (2) 120fps VSync 帧级限斜率严格单调输出插值器
在每次 VSync 帧（单调时刻 $t_{\text{frame},n}$，帧间隔 $\Delta t_{\text{vsync}} = \text{clamp}(t_{\text{frame},n} - t_{\text{frame},n-1},\; 0.0,\; 33.34)\text{ ms}$）调用 `getSynchronizedClockMs()` 时：

1. 计算 PLL 在 $t_{\text{frame},n}$ 的瞬时连续参考相位：
   $$\hat{x}_{\text{pll}}(t_{\text{frame},n}) = \hat{x}_m + \hat{r}_m \cdot \text{clamp}(t_{\text{frame},n} - t_m,\; 0.0,\; 65.0)$$
2. 为彻底杜绝 $\alpha \cdot e_m < 0$ 更新瞬间造成的 **音符单帧倒退抽搐**，输出时钟 $x_{\text{bgm},n}$ 通过限斜率比例追赶耦合至 $\hat{x}_{\text{pll}}$（追赶增益 $k_{\text{slew}} = 0.008\text{ ms}^{-1}$，斜率窗口 $[0.96\,r,\; 1.04\,r]$）：
   - 若 $|\hat{x}_{\text{pll}}(t_{\text{frame},n}) - x_{\text{bgm},n-1}| > E_{\text{hard}} = 45.0\text{ ms}$：
     $$x_{\text{bgm},n} = \hat{x}_{\text{pll}}(t_{\text{frame},n}) \qquad (\text{大偏差硬同步})$$
   - 否则（常规 120fps 平滑播放）：
     $$v_{\text{out},n} = \text{clamp}\!\Big(\hat{r}_m + k_{\text{slew}} \cdot \big(\hat{x}_{\text{pll}}(t_{\text{frame},n}) - x_{\text{bgm},n-1}\big),\;\; 0.96\,r,\;\; 1.04\,r\Big)$$
     $$x_{\text{bgm},n} = x_{\text{bgm},n-1} + v_{\text{out},n} \cdot \Delta t_{\text{vsync}}$$
   **数学保证**：在正向播放全程恒有 $\frac{dx_{\text{bgm}}}{dt} \ge 0.96\,r > 0$，**视觉帧位移严格单调递增（绝无倒退帧、绝无停顿帧）**，且最大视觉速度波动 $\le \pm 4\%$（人眼完全不可察觉），同时在 $\sim 120\text{ ms}$ 内无静差贴合 $\hat{x}_{\text{pll}}$！

---

### 4.4 `audioOffsetMs` / `judgeOffsetMs` 符号契约与变速物理判定窗

以 `x_bgm = getSynchronizedClockMs()` 为单一事实基准，严格派生渲染时钟与判定时钟：

$$\begin{aligned}
t_{\text{vis}} &= x_{\text{bgm}} - \text{audioOffsetMs} \\
t_{\text{judge}} &= t_{\text{vis}} - \text{judgeOffsetMs} = x_{\text{bgm}} - \text{audioOffsetMs} - \text{judgeOffsetMs}
\end{aligned}$$

- **符号物理语义校验**：
  - 当蓝牙耳机存在 $+120\text{ ms}$ 声音滞后时，玩家调大 `audioOffsetMs = +120.0` $\implies$ $t_{\text{vis}}$ 延后 $120\text{ ms}$，音符推迟 $120\text{ ms}$ 到达判定线 $Z=0$，与耳朵听到的鼓点精确重合；
  - 当触控屏采样存在 $+10\text{ ms}$ 输入延迟时，玩家调大 `judgeOffsetMs = +10.0` $\implies$ 传入 `ChuniJudgeSession.step(nowMs: t_judge, ...)` 的判定时钟回拨 $10\text{ ms}$，抵消触控迟滞且不破坏音画对齐。
- **变速练习模式（`playbackRate` $r \in [0.5, 1.5]$）物理判定窗一致性**：
  判定误差的真实物理体感毫秒为 $\Delta t_{\text{wall}} = \frac{t_{\text{judge}} - t_{\text{note}}}{r}$。判定会话按物理时间窗裁决（例如 `JUSTICE CRITICAL` $\pm 33.33\text{ ms}$，Fast/Late 分界 $\pm 16.67\text{ ms}$，`JUSTICE` $\pm 66.67\text{ ms}$，`ATTACK` $\pm 100.0\text{ ms}$），换算至谱面时间轴即为乘以速率因子 $r$，保证 `0.5x` 慢放练习不会将判定窗变相放大两倍，亦不会在 `1.5x` 倍速下苛刻压缩物理容错窗。

---

### 4.5 变速（`0.5x ~ 1.5x`）、A-B 循环跳转与生命周期瞬态时钟复位规则

```mermaid
stateDiagram-v2
    [*] --> LEAD_IN : startSession(t_start = -2500ms)
    LEAD_IN --> WARMUP_LOCK : x_bgm 跨越 0.0ms -> playBgm()
    WARMUP_LOCK --> TRACKING : 首250ms暖机完成
    TRACKING --> RATE_SETTLE : setPlaybackRate(0.5x..1.5x) [epoch++]
    RATE_SETTLE --> TRACKING : 40ms DSP重采样稳定后恢复常规增益
    TRACKING --> SEEK_FENCE : A-B Loop (x_bgm >= abEndMs) / seekBgm() [epoch++]
    SEEK_FENCE --> TRACKING : 收到首个靠近目标点回调或60ms栅栏到期
    TRACKING --> PAUSED : pauseBgm() / App退后台
    PAUSED --> WARMUP_LOCK : resumeBgm() [epoch++]
```

| 瞬态事件 | 触发条件 | 原子复位动作与防抖栅栏规则 |
| :--- | :--- | :--- |
| **1. 曲前倒计时（Lead-In）** | 进曲初始 $x_{\text{bgm}} \in [-2500, 0)\text{ ms}$ | 音频播放器就绪待命但不播放；PLL 以纯单调时钟按速率 $r$ 推进 $x_{\text{bgm}}(t) = t_{\text{lead0}} + r(t - t_{\text{mono0}})$；跨越 $0.0\text{ ms}$ 当帧立即触发 `playBgm(startMs: 0, playbackRate: r)` 并进入 `250 ms` `WARMUP_LOCK`（首帧有效音频边缘直接校准 $L_{\text{hw}}$ 初相，且钳位 $x_{\text{bgm}} \ge 0.0$ 严禁回跳负区间）。 |
| **2. `0.5x ~ 1.5x` 动态变速** | 用户调用 `setPlaybackRate(r_new)` | ① **连续相位锚定**：令 $x_{\text{anchor}} \leftarrow x_{\text{bgm},n}$（**严禁重置为陈旧 `p_raw`**，保证变速瞬间画面音符 0 像素跳变！）；<br>② 瞬时步进速率：$r \leftarrow r_{\text{new}},\; \hat{r}_m \leftarrow r_{\text{new}},\; \hat{x}_m \leftarrow x_{\text{anchor}},\; t_m \leftarrow t_{\text{now}}$；<br>③ **`clockEpoch++` + 清空 5 点中值队列**，设 `40 ms` DSP 群延迟稳定静默窗，随后在 `300 ms` 内临时启用快速捕获增益 $\alpha_{\text{fast}} = 0.28$ 平滑吸收系统 Time-Stretch 缓冲偏移。 |
| **3. A-B 练习循环跳转** | `abLoopEnabled && x_bgm >= abEndMs`（约束 `abEndMs >= abStartMs + 500 ms`）或手动 `seekBgm(targetMs)` | ① **优先递增 `clockEpoch++`** 并设定 `seekFenceUntil = t_now + 60 ms`（彻底拦截 `abEndMs` 附近尚未送达的异步回调，**根治跳回 `abStartMs` 后被残余旧回调再次拉回 `abEndMs` 触发无限双跳回弹的经典顽疾**！）；<br>② 调用 `seekBgm(abStartMs)`，硬复位 $\hat{x}_0 \leftarrow \text{abStartMs},\; x_{\text{bgm}} \leftarrow \text{abStartMs},\; \hat{r}_0 \leftarrow r,\; t_0 \leftarrow t_{\text{now}}$，清空 5 点中值队列与超限计数器；<br>③ **渲染与判定游标回卷**：二分定位 `firstActiveNoteIdx` 至首个 `effectiveEndMs >= abStartMs` 的音符，清除区间 `[abStartMs, abEndMs]` 内的 `activeNoteIds` / `completedNoteIds`，使循环段音符完整重生。 |
| **4. 暂停 / 切后台恢复** | `pauseBgm()` / `resumeBgm()` | 暂停时冻结 $x_{\text{frozen}} \leftarrow x_{\text{bgm}}$；恢复时递增 `clockEpoch++`，重置单调锚点 $t_0 \leftarrow t_{\text{resume}},\; \hat{x}_0 \leftarrow x_{\text{frozen}},\; \hat{r}_0 \leftarrow r$，清空中值队列，防止暂停期间巨大的 $\Delta t_m$ 击穿 PLL 积分器。 |

---

## 5. 模块验收不变量与边界测试矩阵

下游实现与自动化测试（`flutter test`）须逐项断言以下 10 条定量不变量：

1. **Slider 零接缝不变量**：对 $\forall k \in \{0..16\}$，在 $Y=0, Z=Z_{\text{bot}}=-0.248035$ 处，$|u(X_k, 0, Z_{\text{bot}}) - k/16| < 10^{-5}$ 且 $|v(X_k, 0, Z_{\text{bot}}) - 1.0| < 10^{-5}$。
2. **判定线恒等不变量**：在包含正速、静止（$s=0$）、倒退（$s=-4.0$）及斜坡变速（`durationMs > 0`）的混合 `SpeedEvent` 序列下，$\forall t_{\text{note}}$，当 $t_{\text{vis}} = t_{\text{note}}$ 时恒有 $|Z_g(t_{\text{note}}; t_{\text{vis}})| < 10^{-6}$。
3. **近平面无倒挂不变量**：将跨度 $[-5.0, +5.0]$ 世界单位的长条送入裁剪投影器，所有输出屏幕顶点均有限（无 `NaN`/`Infinity`）且满足相机裁剪前 $z_c \ge z_{\text{near}} = 0.35$。
4. **Track Cover 防削顶不变量**：在 `trackCoverRatio = 0.65` 下，位于 $Z = 0.20 < Z_{\text{cover}}(0.65) = 0.9268$ 的立体 `AIR` 箭（$Y \in [0.06, 0.50]$）必须完整发射 3 个 3D Quad（12 顶点），顶边不被裁切；位于 $Z = 1.20 > Z_{\text{cover}}(0.65)$ 的音符输出 0 顶点。
5. **倒退 Soflan 无漏裁不变量**：构造 $t_1 = 2000\text{ ms}$ 位于视野外（$Z > Z_{\text{far}}$）、$t_2 = 2400\text{ ms}$ 因负速段折返至 $Z = 4.0$ 的测试谱面，后缀下界剔除器必须完整保留 $t_2$。
6. **斜滑条透视仿射误差上界**：横跨 0..15 轨的近场斜滑条经 $\rho \le 1.12$ 微细分后，中点 2D 仿射 UV 与真实透视 UV 偏差 $< 0.001$。
7. **Painter's Algorithm 排序稳定性**：双趟 16-bit 基数排序后，$\forall i < j$，必有 $\text{layer}(q_i) \le \text{layer}(q_j)$，且同层内 $\text{invZ13}(q_i) \le \text{invZ13}(q_j)$；同键元素严格保持原始发射顺序。
8. **PLL 零稳态漂移与单调性**：注入 $+100\text{ ppm}$ 频偏与 $\pm 15\text{ ms}$ 均匀抖动的模拟音频回调流运行 180 秒，120Hz 输出序列 $x_{\text{bgm},n}$ 必须满足 $\forall n,\; x_{\text{bgm},n} > x_{\text{bgm},n-1}$（100% 严格单调无回跳），且稳态跟踪均值误差 $|\mathbb{E}[x_{\text{bgm}} - p_{\text{true}}]| < 0.5\text{ ms}$。
9. **A-B 循环残余回调免疫**：在 $x_{\text{bgm}} = 30000\text{ ms}$ 触发跳回 `abStartMs = 10000 ms` 后，人为注入一条旧 `epoch` 的 `p_raw = 29998 ms` 延迟回调，$x_{\text{bgm}}$ 必须保持在 $10000\text{ ms}$ 附近推进，绝不发生二次误跳。
10. **120fps 帧耗时与零 GC 预算**：在 400 同屏活动切片基准压测下，单帧几何裁剪+投影+基数排序平均耗时 $< 2.0\text{ ms}$，热循环内业务对象分配数为 `0`。
