# 32格10指跨手擦键防断连状态机、上划虚拟Air防误触解耦与局域网 WebSocket/UDP 远程触控手台协议大纲

> **文档状态**：冻结架构契约 v1.0（Clean-Room Specification）  
> **适用模块**：`lib/input/`（`ground_slider_engine.dart`, `air_input_controller.dart`, `ground_slider_widget.dart`, `wireless_controller_server.dart`, `wireless_controller_screen.dart`）、`lib/engine_bridge/`（`DartJudgeSession` / Rust Native FFI `chuni_session_step`）  
> **洁净室合规声明**：本规范 100% 基于电容触控屏采样物理模型、施密特触发器（Schmitt Trigger）滞回控制理论、计算几何网格遍历算法以及开放社区 Brokenithm 兼容网络协议从零推导编写，不依赖任何专有商业二进制代码。

---

## 0. 核心接口契约与 32 格位拓扑对齐

本子系统的每一帧聚合输出严格对齐 `lib/core_types/interfaces.dart` 中的 `InputFrameState` 以及 `E:/ChuniPort/contracts/ffi_contract.h` 中的 C-ABI 判定步进签名：

```c
// C-ABI 冻结签名 (ffi_contract.h)
char* chuni_session_step(
    int64_t  sess,
    double   now_ms,
    uint32_t slider_mask32, // bit 0..31: 16轨 x 2行 地面触控位掩码
    uint8_t  air_mask6,     // bit 0..5 : 6段垂直红外光束遮挡位掩码 (IR0最低 -> IR5最高)
    int8_t   air_motion     // -1: 下劈(Down), 0: 静止/悬停(Idle), +1: 上挑(Up)
);
```

### 0.1 16×2（32格）规范坐标空间与位掩码拓扑（Canonical LTR Column-Major Layout）

设屏幕 Ground Slider 触控区的屏幕像素矩形为 $\mathcal{R}_{\text{slider}} = [X_0, X_1] \times [Y_{\text{top}}, Y_{\text{bot}}]$，其中宽 $W_s = X_1 - X_0 > 0$，高 $H_s = Y_{\text{bot}} - Y_{\text{top}} = H_{\text{screen}} \cdot \text{sliderHeightRatio}$（`0.20..0.48`，默认 `0.32`）。

定义连续归一化网格坐标 $(u, v)$：

$$u(x) = \frac{x - X_0}{W_s} \times 16.0, \qquad v(y) = \frac{y - Y_{\text{top}}}{H_s} \times 2.0$$

在 Slider 内部 $(x, y) \in \mathcal{R}_{\text{slider}}$ 时，$u \in [0, 16]$，$v \in [0, 2]$：
- **水平轨道索引（Lane）**：$c \in \{0, 1, \dots, 15\}$，**从左至右递增**（与 `ChartNote.lane` `0..15` 完全同向），单轨物理宽度 $w_c = W_s / 16$。
- **垂直子行索引（Row）**：$r \in \{0, 1\}$，**从上至下递增**（$r = 0$ 为上半排 Upper Cell $v \in [0, 1)$，$r = 1$ 为下半排 Lower Cell $v \in [1, 2]$），单行物理高度 $h_r = H_s / 2$。
- **32 格规范线性索引（Cell Index）与 `sliderMask32` 位映射**：采用**列主序奇偶交织布局（Column-Major Interleaved）**：

$$k(c, r) = 2c + r \in \{0, 1, \dots, 31\}, \qquad c = k \gg 1, \quad r = k \ \& \ 1$$

| 轨道 $c$（左 $\to$ 右） | `c = 0`（最左轨） | `c = 1` | $\cdots$ | `c = 7` | `c = 8` | $\cdots$ | `c = 15`（最右轨） |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **上半排 `r = 0` (Upper)** | `bit 0` | `bit 2` | $\cdots$ | `bit 14` | `bit 16` | $\cdots$ | `bit 30` |
| **下半排 `r = 1` (Lower)** | `bit 1` | `bit 3` | $\cdots$ | `bit 15` | `bit 17` | $\cdots$ | `bit 31` |

**位运算性质（$O(1)$ 判定友好性）**：
1. 单轨激活判定（上或下半排任一按下）：`isLaneActive(mask32, c) := ((mask32 >>> (2 * c)) & 0x3) != 0`。
2. 跨度音符 `[lane, lane + width - 1]` 命中检测（`width` $\in [1..16]$）：
   $$\text{noteBitSpan}(c, W) = \left(\left(1 \ll (2W)\right) - 1\right) \ll (2c), \qquad \text{isHit} \iff (\text{sliderMask32} \ \& \ \text{noteBitSpan}(c, W)) \neq 0$$
3. **与街机物理/Brokenithm 右起索引（RTL）的 $O(1)$ 对合置换（Involution）**：
   开放社区 Brokenithm 报文与部分物理手台固件按**从右至左**排列列号（右起第 0 列顶格为 index 0、底格为 index 1，最左列为 index 30, 31）。定义双射对合变换 $\pi_{\text{rtl}} : \{0..31\} \to \{0..31\}$：
   $$k_{\text{rtl}} = \pi_{\text{rtl}}(k_{\text{ltr}}) = 2(15 - (k_{\text{ltr}} \gg 1)) + (k_{\text{ltr}} \ \& \ 1) = \left(30 - (k_{\text{ltr}} \ \& \ \sim 1)\right) \mid (k_{\text{ltr}} \ \& \ 1)$$
   满足自逆性 $\pi_{\text{rtl}}(\pi_{\text{rtl}}(k)) \equiv k$，在网络/USB-HID 编解码边界一次查表或位操作即可无损互转。

---

## 1. 16×2（32格）多点触控原始 `pointerId` 追踪状态机

### 1.1 零手势竞技场延迟捕获与 16 槽零 GC 指针池

1. **绕过 `GestureArena` 消除消歧延迟**：
   Flutter 高层 `GestureDetector` 为区分 Tap / Pan / Scale 会引入 $18\text{--}50\text{ ms}$ 竞技场竞争延迟，且多指交叉时易触发意外 `GestureDisposition.rejected`。Slider 与上屏 Air 区域必须直接使用底层 `Listener(behavior: HitTestBehavior.opaque)` 监听原始事件流：
   - `PointerDownEvent`
   - `PointerMoveEvent`
   - `PointerUpEvent`
   - `PointerCancelEvent`
2. **10+ 指并发追踪结构**：
   - 维护以 `pointerId` 为键的活跃触点追踪器（桌面与移动端均保证支持 $\ge 10\text{--}16$ 指并发独立追踪，互不抢占焦点）。
   - **电容屏双指贴合重心吞并补偿（Fat-Finger / Chord Pad Footprint）**：
     当玩家使用单拇指横压双轨或相邻双指紧贴同押（相邻轨同押）时，部分移动设备触控 IC 会将间距 $< 7\text{ mm}$ 的两个电容峰合并为单个较大接触椭圆的 `pointerId`（上报较大的 `radiusMajor` 或 `size`）。
     若 `event.radiusMajor > R_chord_thresh`（默认 $R_{\text{chord\_thresh}} = 0.62 w_c$），定义有效水平接触半宽 $\tilde{\rho}_u = \min\!\left(0.55,\; \frac{\text{radiusMajor} - 0.35 w_c}{w_c}\right)$，将触点水平投影从单点 $u_p$ 扩展为闭区间 $[u_p - \tilde{\rho}_u,\; u_p + \tilde{\rho}_u]$，确保紧贴双指或横置拇指能够同时稳定置位相邻两轨 `[c, c+1]`。
3. **多源位掩码合成与 32 格亮度 / RGB 数组零 GC 更新**：
   - 每一帧（或每次输入事件触发）合成总地面掩码：
     $$\text{sliderMask32}(t) = M_{\text{touch}}(t) \;\vee\; M_{\text{grace}}(t) \;\vee\; M_{\text{keyboard}}(t) \;\vee\; M_{\text{usbHid}}(t) \;\vee\; M_{\text{wireless}}(t)$$
   - **亮度数组 `cellIntensities[32]`（`0..255`，预分配固定长度缓冲，0 临时对象分配）**：
     - 触点覆盖格（`PRESSED`）或当帧插值扫过格（`SWEPT_PULSE`）：瞬时阶跃激发 $I_k \leftarrow \max(I_k,\; \text{round}(255 \cdot \text{clamp}(0.75 + 0.25 p,\; 0.8,\; 1.0)))$（默认满压 `255`，上升时间 $\tau_{\text{attack}} = 0\text{ ms}$）。
     - 释放防抖保持格（`GRACE_HOLD`）：保持峰值平台亮度 $I_k \ge 220$。
     - 空闲余晖衰减格（`OFF`）：按帧间隔 $\Delta t$（秒）执行无分配衰减：
       $$I_k(t + \Delta t) = \max\!\left(0,\; I_k(t) - D_{\text{decay}} \cdot \Delta t\right), \quad D_{\text{decay}} \in [850, 1200]\text{ units/s}$$
       （或等效指数余晖 $I_k(t+\Delta t) = I_k(t)\cdot e^{-\Delta t / \tau_{\text{glow}}}, \tau_{\text{glow}} \approx 55\text{ ms}$），在 $220\text{--}300\text{ ms}$ 内平滑归零。
   - **32×3 RGB 灯光数组 `ledRgb96`（`Uint8List(96)`，索引 `[3*k, 3*k+1, 3*k+2]` 对应格 $k$ 的 `R, G, B`）**：
     - **无线手台从机模式且已收到主机 `LED` 帧**：直接映射主机下发的权威 96 字节 RGB，并叠加本地触控高光增量 $\Delta I_{\text{local}} = 0.25 I_k$。
     - **本地独立游玩模式**：由静态底色（`ChuniColors.bgCard` / 分割霓虹暗光）与触控激发色（默认青金渐变 `ChuniColors.cyanAccent` $\leftrightarrow$ `ChuniColors.goldAccent`，在音符命中帧叠加 `ChuniColors.forJudge(kind)` 脉冲）按归一化亮度 $\alpha_k = I_k / 255.0$ 线性插值写入预分配 `Uint8List(96)`。

---

### 1.2 空间滞回边界（Hysteresis Margin）与微毫秒防抖释放窗（$\le 8\text{ ms}$）数学证明

#### (1) 空间二维施密特滞回边界模型

定义水平滞回裕度 $h_x \in [0.12, 0.25]$（归一化轨道单位，默认 $h_x = 0.15$，对应物理宽度 $\delta_x = h_x w_c$）与垂直行间滞回裕度 $h_y \in [0.10, 0.22]$（归一化行单位，默认 $h_y = 0.12$，对应 $\delta_y = h_y h_r$）。

对任意格 $(c, r) \in \{0..15\} \times \{0, 1\}$，定义其**进入触发域（Entry Domain）** $\mathcal{B}_{\text{in}}(c, r)$ 与**维持保持域（Retention Domain）** $\mathcal{B}_{\text{out}}(c, r)$：

$$\mathcal{B}_{\text{in}}(c, r) = [c,\; c + 1) \times [r,\; r + 1)$$

$$\mathcal{B}_{\text{out}}(c, r) = [c - h_x,\; c + 1 + h_x] \times [r - h_y,\; r + 1 + h_y]$$

单指 $p$ 在时刻 $t$ 占据的位掩码集合 $O_p(t) \subseteq \{0..31\}$ 遵循施密特滞回律：
- **置位条件（Make）**：$(u_p(t), v_p(t)) \in \mathcal{B}_{\text{in}}(c, r) \implies (2c+r) \in O_p(t)$。
- **保持条件（Hold）**：若前一采样时刻 $(2c+r) \in O_p(t^-)$ 且当前 $(u_p(t), v_p(t)) \in \mathcal{B}_{\text{out}}(c, r)$，则继续保留 $(2c+r) \in O_p(t)$。
- **退出条件（Break）**：仅当 $(u_p(t), v_p(t)) \notin \mathcal{B}_{\text{out}}(c, r)$ 时，才从 $O_p(t)$ 移除 $(2c+r)$，并将其转入微毫秒释放宽限窗 `GRACE_HOLD`。

#### (2) 定理 1：零死区无缝覆盖与跨轨滑动“先通后断（Make-Before-Break）”连续性证明

**证明**：
1. **零死区完备划分**：$\bigcup_{c=0}^{15}\bigcup_{r=0}^{1} \mathcal{B}_{\text{in}}(c, r) = [0, 16) \times [0, 2)$（右/下闭边界经 `clamp(0, 0.999999)` 收敛至末格），故任意落入 $\mathcal{R}_{\text{slider}}$ 的 `PointerDown` 必唯一激活至少一个主格，不存在轨道缝隙盲区。
2. **先通后断正重叠时间窗**：设手指沿水平方向以连续轨迹 $u(t)$（速度 $v_u = du/dt > 0$）从第 $c$ 轨滑向第 $c+1$ 轨（如跟随斜向 `SLIDE` 或跨轨 `HOLD`）：
   - 手指进入第 $c+1$ 轨触发域 $\mathcal{B}_{\text{in}}(c+1, r)$ 的时刻为 $t_{\text{make}}$，满足 $u(t_{\text{make}}) = c + 1$。
   - 手指离开第 $c$ 轨保持域 $\mathcal{B}_{\text{out}}(c, r)$ 的时刻为 $t_{\text{break}}$，满足 $u(t_{\text{break}}) = c + 1 + h_x$。
   - 因 $h_x > 0$ 且 $v_u > 0$，必有 $t_{\text{break}} > t_{\text{make}}$，双轨共同置位重叠时长为：
     $$\Delta t_{\text{overlap}} = t_{\text{break}} - t_{\text{make}} = \frac{h_x}{v_u} = \frac{h_x \cdot w_c}{|v_x|} > 0$$
   因此，在接缝 $u = c + 1$ 附近绝不会出现 $O_p(t) = \emptyset$ 的零掩码瞬态空洞，从根源上消除了慢速压缝与斜向长条滑动时的“缝隙断 Hold”。$\blacksquare$

#### (3) 定理 2：电容屏高斯位置抖动误断率上界证明

**证明**：
设手指静止按压于分割线 $u = c + 1$ 右侧极近处 $u_0 = c + 1 + \epsilon$（$\epsilon \ge 0$，已激活第 $c+1$ 轨），触控芯片采样坐标叠加零均值高斯白噪声 $\eta(t) \sim \mathcal{N}(0, \sigma_u^2)$，其中 $\sigma_u = \sigma_x / w_c$。
在无滞回（$h_x = 0$）时，当 $\epsilon \to 0^+$，单次采样跨线误断概率高达 $P_{\text{drop}}(0) = \Pr(\eta < -\epsilon) \to 0.5$（每帧 50% 高频抖动断连！）。
引入滞回 $h_x > 0$ 后，触发第 $c+1$ 轨退出的充要条件为 $\eta(t) < -(h_x + \epsilon) \le -h_x$。单次采样误退格概率上界为：

$$P_{\text{drop}}(h_x) \le \Pr\big(\eta(t) < -h_x\big) = \frac{1}{2}\operatorname{erfc}\!\left(\frac{h_x}{\sqrt{2}\,\sigma_u}\right)$$

取典型 6.7 英寸手机横屏参数：$W_s \approx 148\text{ mm} \implies w_c = 9.25\text{ mm}$，电容屏实测 RMS 抖动 $\sigma_x \le 0.30\text{ mm} \implies \sigma_u \approx 0.0324$。代入 $h_x = 0.15$：

$$\frac{h_x}{\sqrt{2}\,\sigma_u} = \frac{0.15}{1.4142 \times 0.0324} \approx 3.274 \implies P_{\text{drop}} \le \frac{1}{2}\operatorname{erfc}(3.274) \approx 1.81 \times 10^{-6}$$

即使在 240Hz 触控采样下，期望误断间隔亦超过 $2300\text{ 秒}$（$> 38$ 分钟连续压缝不发生一次抖动断连）。$\blacksquare$

#### (4) 定理 3：微毫秒防抖释放窗（$\tau_{\text{grace}} \le 8\text{ ms}$）的双界约束证明

当跨手擦键换手（左手滑出第 $c$ 轨的同时右手接替按入第 $c$ 轨）或高速扫键出现单次触控扫描漏点时，可能产生微毫秒级物理悬空缝隙 $\Delta t_{\text{gap}}$。为此引入释放宽限窗 $\tau_{\text{grace}}$（默认 $\tau_{\text{grace}} = 7.0\text{ ms}$，严格限制 $\tau_{\text{grace}} \le 8.0\text{ ms}$）：

1. **防断连下界（Bridging Digitizer Scan Micro-Gaps）**：
   主流高刷移动设备触控采样率 $f_{\text{tp}} \in [120, 360]\text{ Hz}$（周期 $T_{\text{tp}} \in [2.78, 8.33]\text{ ms}$）。取 $\tau_{\text{grace}} = 7.0\text{ ms}$，可完整桥接 240Hz/360Hz 触控屏的 $1\sim 2$ 个异常丢点周期与跨手交替微间隙，使 `HOLD`/`SLIDE` 检查点保持连续 `1`。
2. **防粘键与纵连不吃音上界（Non-Blocking Rapid Jacks Bound）**：
   - 在 120fps 渲染/判定主循环下，单帧周期为 $T_{120} = \frac{1000}{120} \approx 8.333\text{ ms}$。约束 $\tau_{\text{grace}} \le 8.0\text{ ms} < T_{120}$ 保证了释放延迟**至多跨越 1 个 120Hz 判定帧**，对玩家体感属于零迟滞（Sub-frame latency）。
   - 考察极限高速同轨纵连（例如 `BPM = 300` 的 32 分音符爆发纵连），相邻两次击打的起始间隔（IOI）为：
     $$\text{IOI}_{\min} = \frac{60000}{300 \times 8} = 25.0\text{ ms}$$
     设单次击打手指触屏驻留时间为 $\tau_{\text{dwell}} \approx 10\text{--}13\text{ ms}$，则物理抬起空隙为 $\Delta t_{\text{off}} = \text{IOI}_{\min} - \tau_{\text{dwell}} \in [12.0, 15.0]\text{ ms}$。
     由于 $\tau_{\text{grace}} = 7.0\text{ ms} \le 8.0\text{ ms} < 12.0\text{ ms}$，位掩码在第二次 `PointerDown` 到来前必然回落至 `0` 至少 $4.0\text{--}7.0\text{ ms}$，从而产生干净的 `0 -> 1` 上升沿！
   - **同格重按抢占激励（Re-Tap Edge Preemption）**：若玩家在 $< 7\text{ ms}$ 内以双指交替超高速敲击同一格（新 `pointerId` 的 `PointerDown` 命中处于 `GRACE_HOLD` 的格），状态机立即将该格刷新为 `PRESSED` 并记录一次显式新触点上升沿，绝不吞吃双指超高速交互纵连。$\blacksquare$

---

### 1.3 32 格追踪与防抖状态机转移表

```mermaid
stateDiagram-v2
    [*] --> OFF
    OFF --> PRESSED : PointerDown 落入 B_in(c,r)
    OFF --> SWEPT_PULSE : 单帧跨多格插值路径穿过 (c,r)
    PRESSED --> PRESSED : PointerMove 仍位于 B_out(c,r) 或多指 refCount >= 1
    PRESSED --> GRACE_HOLD : 最后一指移出 B_out(c,r) 或 PointerUp (设 deadline = t + tau_grace)
    SWEPT_PULSE --> PRESSED : 新触点/后续移动驻留入 B_in(c,r)
    SWEPT_PULSE --> GRACE_HOLD : 当前判定步消费后进入扫键余留窗 (deadline = t + tau_sweep)
    GRACE_HOLD --> PRESSED : t <= deadline 期间任一手指重入 B_in(c,r) (无缝续接/重按抢占)
    GRACE_HOLD --> OFF : t > deadline 且 refCount == 0 (位清零，启动余晖衰减)
```

| 当前格状态 | 触发事件 | 守卫条件（Guard Condition） | 状态内部变更动作（Action） | 下一状态 | `mask` 位 | 亮度 `I_k` |
| :--- | :--- | :--- | :--- | :--- | :---: | :--- |
| `OFF` | `PointerDown(p)` | $(u_p, v_p) \in \mathcal{B}_{\text{in}}(c, r)$ | `O_p \|= (1<<k)`; `refCount[k]++`; `I[k] = I_press` | `PRESSED` | `1` | `204..255` |
| `OFF` | `PointerMove(p)` 插值穿过 | $(c, r) \in \text{SweepPath}(p) \setminus O_p$ | `graceUntil[k] = max(graceUntil[k], t + tau_sweep)`; `I[k] = max(I[k], I_press)` | `SWEPT_PULSE` | `1` | `204..255` |
| `OFF` | `FrameTick(dt)` | `refCount[k] == 0 && t >= graceUntil[k]` | `I[k] = max(0, I[k] - D_decay * dt)` | `OFF` | `0` | 线性/指数衰减 |
| `PRESSED` | `PointerMove(p)` 保持 | $(u_p, v_p^{\text{clamp}}) \in \mathcal{B}_{\text{out}}(c, r)$ | 维持 `k in O_p`；刷新 `I[k] = max(I[k], I_press)` | `PRESSED` | `1` | `204..255` |
| `PRESSED` | `PointerMove(p)` 滑出 / `PointerUp(p)` | $(u_p, v_p^{\text{clamp}}) \notin \mathcal{B}_{\text{out}}(c, r)$ 且其它指仍占据 `refCount[k] > 1` | 从 `O_p` 清除 `k`；`refCount[k]--`（邻指继续维持！） | `PRESSED` | `1` | `204..255` |
| `PRESSED` | `PointerMove(p)` 滑出 / `PointerUp(p)` | 最后一指离开 `refCount[k] == 1 -> 0` | 从 `O_p` 清除 `k`；`refCount[k] = 0`；`graceUntil[k] = max(graceUntil[k], t + tau_grace)` | `GRACE_HOLD` | `1` | 保持峰值 |
| `SWEPT_PULSE` | `FrameTick(dt)` | `t < graceUntil[k] && refCount[k] == 0` | 维持扫键脉冲锁存，确保 `step()` 100% 采样到中间格 | `GRACE_HOLD` | `1` | 保持峰值 |
| `GRACE_HOLD` | `PointerDown(p)` / `PointerMove(p)` | $t \le \text{graceUntil}[k]$ 且 $(u_p, v_p) \in \mathcal{B}_{\text{in}}(c, r)$ | `O_p \|= (1<<k)`; `refCount[k]++`; 跨手无缝续接 Hold | `PRESSED` | `1` | `204..255` |
| `GRACE_HOLD` | `FrameTick(dt)` | `t >= graceUntil[k] && refCount[k] == 0` | 宽限期满释放位掩码；启动余晖衰减 | `OFF` | `0` | 开始衰减 |
| `ANY` | `FocusLoss` / `Reset` | 暂停 / 切后台 / 场景切换 | 清空 `_pointers`, `graceUntil[*] = 0`, `I[*] = 0` | `OFF` | `0` | `0` |

---

### 1.4 连续移动插值扫过算法（2D Supercover Bresenham / 区间投影）

当手指以 $v_x = 5.0\text{ m/s}$ 横扫屏幕时，单帧（$8.33\text{ ms}$ @ 120Hz 或 $16.67\text{ ms}$ @ 60Hz OS 批处理）水平位移可达 $\Delta c = 4\sim 8$ 轨。仅对终点 $(u_1, v_1)$ 求交会导致中间格全部漏触发，造成 `SLIDE` 中继点断连或 `FLICK` 擦键失效。

#### 算法规范：二维网格超覆盖（2D Supercover Bresenham / Slab Interval Projection）

给定同一 `pointerId` 的连续两帧归一化网格坐标 $\mathbf{G}_0 = (u_0, v_0) \to \mathbf{G}_1 = (u_1, v_1)$，对应主格 $(c_0, r_0) \to (c_1, r_1)$：

1. **连续线段参数化与区间投影（Exact Slab Intersection）**：
   令 $\mathbf{G}(s) = (1 - s)\mathbf{G}_0 + s\mathbf{G}_1,\; s \in [0, 1]$。
   - 若 $c_0 == c_1$ 且 $r_0 == r_1$：无跨格跳跃，直接进入滞回保持逻辑。
   - 对所有被水平区间覆盖的列 $c \in [\min(c_0, c_1),\; \max(c_0, c_1)]$：
     - 当 $|u_1 - u_0| < 10^{-6}$ 时，参数区间为 $[s_{c,\min}, s_{c,\max}] = [0, 1]$；
     - 否则计算线段穿过第 $c$ 列边界 $[c, c+1]$ 的精确参数子区间：
       $$s_{c,0} = \frac{c - u_0}{u_1 - u_0}, \quad s_{c,1} = \frac{(c + 1) - u_0}{u_1 - u_0}$$
       $$s_{c,\min} = \max\!\big(0,\; \min(s_{c,0}, s_{c,1})\big), \qquad s_{c,\max} = \min\!\big(1,\; \max(s_{c,0}, s_{c,1})\big)$$
     - 若 $s_{c,\min} \le s_{c,\max}$，计算该子区间上的垂直行范围：
       $$v_{\min}(c) = \min\big(v(s_{c,\min}),\; v(s_{c,\max})\big), \qquad v_{\max}(c) = \max\big(v(s_{c,\min}),\; v(s_{c,\max})\big)$$
       - 若 $v_{\min}(c) < 1.0$：线段实际穿过格 $(c, 0)$（上半排），置入扫过集合 $\mathcal{S}_{\text{sweep}}$；
       - 若 $v_{\max}(c) \ge 1.0$：线段实际穿过格 $(c, 1)$（下半排），置入扫过集合 $\mathcal{S}_{\text{sweep}}$。
2. **等效整数二维 Bresenham 步进实现（零浮点分支超轻量备选）**：
   令 $\Delta c = |c_1 - c_0|, \Delta r = |r_1 - r_0|$，主步长 $N = \max(\Delta c, \Delta r)$。对 $i = 1 \dots N-1$，插值格 $(c_i, r_i) = \left(\text{round}(c_0 + (c_1 - c_0)\frac{i}{N}),\; \text{round}(r_0 + (r_1 - r_0)\frac{i}{N})\right)$；当对角跨行（$\Delta c \ge 1 \land \Delta r == 1$）时，在转折列同时置位上下两格（Supercover 4-连通补全），保证斜擦绝无对角漏缝。
3. **扫过中间格锁存保证**：
   对所有 $(c, r) \in \mathcal{S}_{\text{sweep}}$，写入 `_cellGraceUntilMs[2c+r] = max(_cellGraceUntilMs[2c+r], nowMs + sweepGraceMs)`（默认 `sweepGraceMs = 8.0 ms`），并激发亮度 `_cellIntensitiesFloat[2c+r]`。这保证了即便一帧跳过 4~16 轨，下一个 `ChuniJudgeSession.step()` 也能 **100% 观测到路径上每一个中间格的高电平脉冲**。

---

## 2. 三模式 Air 与 Slider 原位上划防误触解耦状态机

### 2.1 Air 信号语义与音符判定映射契约

| `InputFrameState` 字段 | 类型与取值域 | 物理/判定语义 | 驱动的谱面音符类型（`NoteType`） |
| :--- | :--- | :--- | :--- |
| `airMask6` | `int` (`0x00..0x3F`) | Bit `0..5` 依次对应从低到高第 1~6 束红外传感器（`IR0` 贴近 Slider 上沿 $\to$ `IR5` 最高空域）。`airMask6 != 0` 表示手处于空中感应区。 | `airHold`（持续要求 `airMask6 != 0`）、以及配合 `airMotion` 触发所有 Air 音符 |
| `airMotion` | `int` (`-1`, `0`, `+1`) | `+1`：向上挥手/上挑脉冲；`-1`：向下挥手/下劈脉冲；`0`：空中悬停或无动作。 | `+1` 触发 `airUp` / `airUpLeft` / `airUpRight` / `airAction`；`-1` 触发 `airDown` / `airDownLeft` / `airDownRight` / `airAction` |

---

### 2.2 模式 A（`AirInputMode.topZone`）：上屏独立 6 段红外区触控

1. **空间分区**：
   屏幕上方区域 $\mathcal{R}_{\text{topAir}} = [X_0, X_1] \times [Y_{\text{airTop}}, Y_{\text{sliderTop}})$（排除右上角暂停/练习浮条按钮热区）沿垂直方向从下至上均分为 6 条红外感应带 $b \in \{0, 1, 2, 3, 4, 5\}$：
   $$b(y) = \text{clamp}\!\left(\left\lfloor 6.0 \times \frac{Y_{\text{sliderTop}} - y}{Y_{\text{sliderTop}} - Y_{\text{airTop}}} \right\rfloor,\; 0,\; 5\right)$$
   - 靠近 Slider 顶边处 $y \to Y_{\text{sliderTop}}^-$ 对应 $b = 0$（最低光束 `bit 0`）；
   - 靠近屏幕顶部 $y \to Y_{\text{airTop}}^+$ 对应 $b = 5$（最高光束 `bit 5`）。
2. **触点归属隔离与动作推导**：
   - 凡 `PointerDown` 起始于 $\mathcal{R}_{\text{topAir}}$ 的 `pointerId`，标记为 `PointerZone.TOP_AIR`，**绝不写入** `sliderMask32`（即便后续手指向下滑入 Slider 区域，除非配置允许跨区落地，默认严格隔离以防空中下劈误触地面 `DAMAGE` 地雷！）。
   - **`airMask6` 合成**：所有活跃 `TOP_AIR` 触点所在高度带（含帧间快速纵划插值扫过的中间高度带，带 $16\text{ ms}$ 扫过锁存）按位或合成 `airMask6`。
   - **`airMotion` 合成**：
     - 新触点 `PointerDown` 落入 $\mathcal{R}_{\text{topAir}}$：立即激发 `+1` 上挑脉冲（维持 $\tau_{\text{motion}} = 65\text{ ms}$），使玩家单指点触上屏即可瞬时击中 `AIR-UP` / `AIR-ACTION`；
     - 触点在 $\mathcal{R}_{\text{topAir}}$ 内持续移动：计算一阶指数平滑垂直速度 $\hat{v}_y = \alpha \frac{\Delta y}{\Delta t} + (1-\alpha)\hat{v}_y$（屏幕 $y$ 向下为正）：
       - $\hat{v}_y < -V_{\text{top,min}}$（向上划）：输出 `airMotion = +1`（刷新 $65\text{ ms}$ 脉冲窗）；
       - $\hat{v}_y > +V_{\text{top,min}}$（向下劈）：输出 `airMotion = -1`（刷新 $65\text{ ms}$ 脉冲窗）；
       - $|\hat{v}_y| \le V_{\text{top,min}}$ 且脉冲窗到期：输出 `airMotion = 0`，同时保持 `airMask6 != 0` 稳定续接 `AIR-HOLD`。

---

### 2.3 模式 B（`AirInputMode.sliderSwipeUp`）：Slider 原位上划虚拟 Air —— 双通道正交防误触严格解耦状态机

移动端/平板横屏游玩最核心的痛点是：**玩家在同一块 Slider 区域既要按住地面 `HOLD`/`SLIDE`、进行高速水平 `FLICK` 擦键，又要通过原位向上划动触发 `AIR-UP` / `AIR-HOLD` / `AIR-ACTION` / `AIR-DOWN`**。若上划触发 Air 时切走或断开了地面触点，会导致地面 `HOLD`/`SLIDE` 瞬间断连（MISS）。

#### 核心架构公理：双通道正交投影解耦（Dual-Channel Orthogonal Decoupling）

每一个起始于 Slider 区域（`origin == SLIDER`）的触点 $p$，在生命周期内同时独立馈入两个**状态完全正交、互不抢占**的处理通道：

```mermaid
flowchart LR
    P["原始触点事件流\nPointerDown / Move / Up\n(pointerId, x, y, t)"] --> CH_H["通道 H：水平地面位掩码维持通道\n(Ground Slider Mask Channel)"]
    P --> CH_V["通道 V：垂直手势虚拟 Air 通道\n(Virtual Air Gesture Channel)"]

    CH_H -->|"y_ground = max(y, Y_slider_top)\n水平动态滞回增宽防溜轨"| M32["uint32 sliderMask32\n+ cellIntensities[32]"]
    CH_V -->|"位移 dy + 速度 vy + 极角锥 |dy| > k|dx|\n极值锚点重锁定"| AIR["uint8 airMask6\n+ int8 airMotion (-1/0/+1)"]
```

#### 五条严格防误触与不断连解耦铁律

1. **铁律一：触点不抬起，地面掩码永不断（Top-Edge Unconditional Ground Y-Clamping）**
   - 只要 `origin == SLIDER` 的触点 $p$ **尚未发生物理抬起（`PointerUp` / `PointerCancel`）**，即便手指为了上划触发虚拟 Air 并维持 `AIR-HOLD` 而向上滑出 Slider 顶边进入 3D 轨道画面区（即归一化纵坐标 `normY < 0`，直至屏幕最顶端 `normY >= -topClampMax`，其中 `topClampMax >= (1 - sliderHeightRatio) / sliderHeightRatio` $\approx 2.2$）：
   - **通道 H 必须将其有效地面纵坐标钳位至上半排顶边**：
     $$y_p^{\text{ground}}(t) = \text{clamp}(y_p(t),\; Y_{\text{sliderTop}},\; Y_{\text{bot}} - \epsilon), \qquad \text{normY}_p^{\text{ground}} = \text{clamp}(\text{normY}_p,\; 0.0,\; 0.999999)$$
   - **严禁**因手指上划越过 $Y_{\text{sliderTop}}$ 而在通道 H 触发虚拟 `PointerUp`！这意味着：**单根手指按住地面 `TAP + HOLD` 后直接原地向上一推并按住屏幕不放，可同时 100% 稳定按住地面 `HOLD`（甚至左右平移跟随地面 `SLIDE`！）与空中 `AIR-HOLD`（天地同指双押）！**

2. **铁律二：多指位或隔离，邻指上挑零干扰（Multi-Pointer Bitwise-OR Isolation）**
   - 通道 V 的虚拟 Air 触发仅读取触点运动学增量 $(\Delta x_p, \Delta y_p, v_{x,p}, v_{y,p})$，**对通道 H 只读零写**。
   - 当左手指 $p_1$ 按住地面 `HOLD`、右手指 $p_2$（哪怕在同一轨或相邻轨！）快速上划并抬手触发 `AIR-UP` 时，$p_1$ 的 `occupiedMask` 与格引用计数 `refCount` 丝毫不受 $p_2$ 状态跃迁或抬手影响，地面长条零断连。

3. **铁律三：极角方向锥门控，杜绝高速水平/斜向 Slide 与 Flick 误触 Air（Elevation Cone Anti-Crosstalk Gate）**
   - 每个触点 $p$ 在通道 V 维护局部极值锚点 $(x_{\text{anc}}, y_{\text{anc}}, t_{\text{anc}})$（初始为 `PointerDown` 坐标；当垂直速度反向过零或停滞 $> 90\text{ ms}$ 时平滑跟随重置锚点）。
   - 定义相对锚点位移 $\Delta x = x(t) - x_{\text{anc}}$，$\Delta y = y(t) - y_{\text{anc}}$（屏幕向上为 $\Delta y < 0$），以及平滑垂直速度 $v_y(t) = \text{EMA}(\delta y / \delta t)$。
   - **触发虚拟上划 Air（`airMotion = +1`）必须同时满足以下三项充要条件**：
     $$\begin{cases}
     \text{① 垂直上划位移门限：} & \Delta y < -D_{\text{up}}, \quad D_{\text{up}} = \max(18.0\text{ lp},\; 0.20 H_s) \\
     \text{② 垂直上划速度门限：} & v_y(t) < -V_{\text{up,min}}, \quad V_{\text{up,min}} = 0.42\text{ lp/ms}\; (420\text{ lp/s}) \\
     \text{③ 极角仰角锥比值门限：} & |\Delta y| > \kappa_{\text{cone}} \cdot |\Delta x|, \quad \kappa_{\text{cone}} = \tan(50^\circ) \approx 1.192
     \end{cases}$$
   - **防误触几何意义**：条件 ③ 将有效上划限制在垂直轴 $\pm 40^\circ$ 锥角内。玩家在 Slider 上做全屏高速水平 `FLICK` 或跨越上下排的斜向 `SLIDE`（通常 $|\Delta y| / |\Delta x| \le 0.5 < 1.192$）时，被极角锥 **100% 滤除**，绝不误触发 Air（不会导致提前误判吃掉后续 Air 的 `ATTACK/MISS`）。

4. **铁律四：上划瞬态水平滞回动态增宽，防止拇指生理弧线溜出窄轨 Hold（Velocity-Coupled Horizontal Hysteresis Widening）**
   - 人体工程学上，拇指或食指快速向上挑动时，指关节旋转会天然附带 $\pm (0.25\sim 0.45) w_c$ 的寄生横向弧线偏移。若玩家正按住宽度为 `width = 1` 或 `2` 的窄地面 `HOLD` 原位上挑，常规滞回 $h_x = 0.15$ 可能被生理弧线带出轨外。
   - **动态增宽法则**：当触点 $p$ 处于快速纵向运动主导态（$|v_y| > 1.5 |v_x| \land |v_y| > V_{\text{up,min}}$）或刚刚触发虚拟 Air 后的锁存保护窗 $\tau_{\text{xLock}} = 85\text{ ms}$ 内，通道 H 对该触点已持有的轨道将水平退出滞回裕度临时扩展为：
     $$h_x^{\text{eff}}(p) = h_{x,\text{airLock}} = 0.50 \quad (\text{单侧容许偏移半轨宽度不掉 Hold！})$$
     一旦纵向速度平缓，自动平滑恢复至常规 $h_x = 0.15$。

5. **铁律五：单指不离屏连续触发 `AIR-HOLD`、`AIR-DOWN` 与连续 `AIR-ACTION` 振荡状态机**
   - 触点 $p$ 触发上划进入 `V_AIR_RAISED` 状态后：
     - **上挑脉冲**：输出 `airMotion = +1` 持续 $\tau_{\text{pulse}} = 65\text{ ms}$（约 8 帧 @ 120Hz），并将 `airMask6` 置为与上划幅度成正比的红外遮挡掩码（如 `0x3F` 全 6 束或按高度渐进置位 `((1 << bands) - 1)`，最少 `0x0F`）。
     - **持续悬停（`AIR-HOLD`）**：只要触点 $p$ 继续按住屏幕不抬起（且未主动下劈回底部解除区），即使手指停止移动（`airMotion` 在 $65\text{ ms}$ 后回落至 `0`），**`airMask6` 持续保持非零（`0x3F`）**，完美续接任意长度的 `AIR-HOLD`！
     - **空中挥击与下劈（`AIR-ACTION` / `AIR-DOWN`）**：在 `V_AIR_RAISED` 状态下，每当垂直速度过零拐点时自动更新极值锚点 $y_{\text{anc}}$：
       - 若从高点向下快速划动满足 $\Delta y > +D_{\text{down}}$（$D_{\text{down}} = 0.75 D_{\text{up}}$）、$v_y > +V_{\text{down,min}}$ 且 $|\Delta y| > 1.0 |\Delta x|$：立即发出 **`airMotion = -1` 脉冲（持续 $65\text{ ms}$）**，完美命中 `AIR-DOWN` 与向下 `AIR-ACTION`！
       - 若随后再次向上挑动满足 $\Delta y < -0.75 D_{\text{up}}$：再次发出 **`airMotion = +1` 脉冲**！玩家只需单指按住屏幕上下小幅搓动，即可在**全程不松开地面 `HOLD`** 的前提下连续命中一连串 `AIR-ACTION`！
     - **快速挑起离屏兼容（Flick-and-Lift Pulse Persistence）**：若玩家采用“向上快速一挑随即手指离开屏幕”的习惯手势（触发 `V_AIR_RAISED` 后 $< 65\text{ ms}$ 内发生 `PointerUp`），通道 V 的 `airMotion = +1` 与 `airMask6` 脉冲仍保持完满的 $\tau_{\text{pulse}} = 65\text{ ms}$ 最小脉宽后再归零，保证轻巧快挑 100% 稳定触发判定；同时通道 H 正常执行 $\tau_{\text{grace}} \le 8\text{ ms}$ 地面释放。

#### 模式 B 通道 V 状态转移表

| 通道 V 状态 | 触发事件 / 运动学条件 | 通道 V 动作 | 通道 H（地面）耦合保障 | 下一状态 | `airMask6` | `airMotion` |
| :--- | :--- | :--- | :--- | :--- | :---: | :---: |
| `V_GROUND` | `PointerDown` in Slider | 记录初始锚点 `(x_anc, y_anc, t)` | 正常置位 `sliderMask32` | `V_GROUND` | `0x00` | `0` |
| `V_GROUND` | `PointerMove` 水平/斜滑 (`\|dy\| <= 1.19\|dx\|` 或 `dy >= -D_up`) | 若停滞或反向则慢速跟随锚点 | 正常 32 格扫键插值 + 滞回 | `V_GROUND` | `0x00` | `0` |
| `V_GROUND` | `PointerMove` 快速上划 (`dy < -D_up && vy < -V_min && \|dy\| > 1.19\|dx\|`) | `pulseUntil = t + 65ms`; `motionDir = +1`; 重置峰值锚点 | `y_ground` 钳位 `>= Y_top`; $h_x$ 临时扩至 `0.50` ($85\text{ ms}$) | `V_AIR_RAISED` | `0x3F` | `+1` |
| `V_AIR_RAISED` | `FrameTick` / `PointerMove` 平稳按住 (`t >= pulseUntil`) | 保持虚拟抬手状态，更新拐点锚点 | 持续维持地面 `HOLD` 或横向跟随 `SLIDE`！ | `V_AIR_RAISED` | `0x3F` | `0` |
| `V_AIR_RAISED` | `PointerMove` 空中下劈 (`dy > +0.75 D_up && vy > +V_min && \|dy\| > \|dx\|`) | `pulseUntil = t + 65ms`; `motionDir = -1`; 更新谷值锚点 | 地面 `HOLD` 继续无缝维持！ | `V_AIR_RAISED` | `0x3F` | `-1` |
| `V_AIR_RAISED` | `PointerMove` 再次上挑 (`dy < -0.75 D_up && vy < -V_min && \|dy\| > \|dx\|`) | `pulseUntil = t + 65ms`; `motionDir = +1`; 更新峰值锚点 | 地面 `HOLD` 继续无缝维持！ | `V_AIR_RAISED` | `0x3F` | `+1` |
| `V_AIR_RAISED` | `PointerUp` (`t < pulseUntil`) | 转入脉冲余留态直至 `pulseUntil` | 通道 H 独立进入 `GRACE_HOLD` ($\le 8\text{ ms}$) | `V_PULSE_TAIL` | `0x3F` | `±1` |
| `V_AIR_RAISED` | `PointerUp` (`t >= pulseUntil`) | 立即释放该指虚拟 Air 贡献 | 通道 H 独立进入 `GRACE_HOLD` ($\le 8\text{ ms}$) | `V_IDLE` | `0x00` | `0` |
| `V_PULSE_TAIL` | `FrameTick` (`t >= pulseUntil`) | 脉冲期满清零 | 已释放 | `V_IDLE` | `0x00` | `0` |

---

### 2.4 模式 C（`AirInputMode.usbHid`）：USB-HID 外设手台输入适配接口

面向桌面与移动端 OTG 接入的实体仿街机手台（如 Tasoller、YuanCon、OpeNITHM、RP2040/STM32 自制手台），定义标准化外设接入契约：

1. **输入接入抽象方法**：
   ```dart
   void updateUsbHidRawState({
     required int sliderMask32,        // 32-bit 规范 LTR 位掩码（或由 32 字节电容压力经施密特阈值转换）
     required int airMask6,            // 6-bit 红外遮挡位掩码 (bit 0 = IR0 最低 .. bit 5 = IR5 最高)
     Uint8List? cellPressures32,       // 可选 32 字节原始模拟量 (0..255)，提供按压力度渐变亮度
     bool isArcadeRtlOrder = false,    // 若硬件报文为右起 RTL 顺序，自动执行 pi_rtl 对合映射
     List<int>? airBitPermutation6,    // 可选红外线序重映射（如街机 IO 奇偶交错 [1,0,3,2,5,4] -> [0,1,2,3,4,5]）
     double? timestampMs,
   });
   ```
2. **模拟压力施密特二值化（针对上报 32 字节电容模拟量的 HID 手台）**：
   对每格模拟压力 $P_k \in [0, 255]$ 采用双阈值滞回比较器：
   - 触发阈值 $P_{\text{on}} = 48$，释放阈值 $P_{\text{off}} = 32$（防止手掌轻拂台面边缘时产生临界高频毛刺）。
3. **由纯 6-bit 光束序列推导 `airMotion` 的质心差分算法（6-Beam Centroid Derivative Estimator）**：
   实体红外手台与 Brokenithm 协议仅上报 6 束光遮挡状态 $m(t) \in [0, 63]$，不含显式 `airMotion` 字段。引擎按下式确定性实时解算 `airMotion` $\in \{-1, 0, +1\}$：
   - 计算遮挡光束数 $n(t) = \operatorname{popcount}(m(t))$。当 $n(t) > 0$ 时，定义激活光束高度质心：
     $$\bar{h}(t) = \frac{\sum_{b=0}^{5} b \cdot \big((m(t) \gg b) \ \& \ 1\big)}{n(t)} \in [0.0,\; 5.0]$$
   - **状态跃迁判定（脉冲保持窗 $\tau_{\text{irPulse}} = 55\text{ ms}$）**：
     1. **由空入遮挡（$n(t^-) == 0 \to n(t) > 0$）**：
        - 若最低遮挡光束 $b_{\min} \le 2$（手从下方抬入塔区）：触发 `airMotion = +1`，设参考质心 $\bar{h}_{\text{ref}} = \bar{h}(t)$；
        - 若最低遮挡光束 $b_{\min} \ge 4$（手从塔顶向下劈入）：触发 `airMotion = -1`，设参考质心 $\bar{h}_{\text{ref}} = \bar{h}(t)$。
     2. **持续遮挡中质心移动（$n(t^-) > 0 \land n(t) > 0$）**：
        - 若 $\bar{h}(t) - \bar{h}_{\text{ref}} \ge +0.50$：触发 `airMotion = +1`，更新 $\bar{h}_{\text{ref}} \leftarrow \bar{h}(t)$；
        - 若 $\bar{h}(t) - \bar{h}_{\text{ref}} \le -0.50$：触发 `airMotion = -1`，更新 $\bar{h}_{\text{ref}} \leftarrow \bar{h}(t)$。
     3. **由遮挡离空（$n(t^-) > 0 \to n(t) == 0$）**：
        - 若离空前最后质心 $\bar{h}_{\text{last}} \le 1.2$ 且此前呈下降趋势：补发/维持 `airMotion = -1`；
        - 若离空前最后质心 $\bar{h}_{\text{last}} \ge 4.0$ 且此前呈上升趋势（手快速上挥冲出最高光束顶）：维持 `airMotion = +1`。
4. **USB-HID 灯光同步回传**：
   支持以 60Hz/120Hz（脏帧差分触发）向手台 Bulk/Interrupt OUT 端点输出 `ReportID + 96B (32×3 RGB)` 灯光帧。

---

## 3. 局域网 Wi-Fi 无线触控手台协议规范（开放社区 Brokenithm WebSocket/UDP 兼容协议）

ChuniMate 同时内置**无线手台发射端（Controller Client：将手机/iPad 变为 120Hz+ 低延迟 32 格发光触控台）**与**无线手台接收服务（Host Server：PC 或大屏主机内置一键监听，无需任何第三方桥接软件）**，并向下兼容开放社区 Brokenithm 生态。

### 3.1 双栈传输层参数与极低延迟 Socket 调优规范

| 传输通道 | 默认端口 / 路径 | 适用场景 | 强制低延迟 Socket 参数规范 |
| :--- | :--- | :--- | :--- |
| **UDP 数据报通道（首选）** | `UDP 24864`（单播数据 + 广播/组播发现 `239.24.86.4:24864`） | 原生 Android / iOS / Windows 客户端互联 | 无队头阻塞（Zero HOL Blocking）；设置 IPv4 TOS / DSCP `EF (0xB8)` 走 Wi-Fi WMM `AC_VO` 语音高优先级队列；接收缓冲 `SO_RCVBUF = 64 KB` 防突发丢包。 |
| **WebSocket 二进制通道（兼容）** | `ws://<host_ip>:24865/brokenithm`（同时兼容根路径 `/`） | Web/PWA 版 Brokenithm 手台、或企业网禁 UDP 环境 | **强制开启 `SocketOption.tcpNoDelay = true`（禁用 Nagle 40ms 攒包算法！）**；服务端下发 `LED` 帧采用无积压最新帧覆盖策略（若 socket 写缓冲未排空则丢弃旧 LED 帧，严禁阻塞输入反向链路）。 |

**发送频率调度策略**：
- **边沿立即触发（Event-Driven Immediate Send）**：每当 `sliderMask32`、`airMask6` 或 `airMotion` 发生位跳变（上升沿或下降沿），**立即在当前事件微任务内发送 `INP` 包**（0 等待帧周期），并在 $+2.0\text{ ms}$ 后追加 1 次微突发冗余重传（对抗 Wi-Fi 随机单包丢失）。
- **稳态周期保活（Steady-State Streaming）**：有手指按压期间以 `120Hz`（每 $8.33\text{ ms}$）持续上报压力与亮度变化；全空闲期间降频至 `20Hz`（每 $50\text{ ms}$）省电保活。

---

### 3.2 精确二进制报文帧格式规范（Little-Endian 小端序）

服务端与客户端解析器通过**包长 + 3 字节 ASCII 标签 + 版本标志位**实现**单端口零配置双模自动嗅探（Auto-Demux）**：既无缝接受社区原版 Brokenithm 精简包（`Legacy V0`），又完整支持带 32 位防回退序列号、微秒时间戳与边沿防丢掩码的增强低延迟协议（`ChuniMate CBN1`）。

#### 3.2.1 `CBN1` 通用 12 字节帧头（`ChuniNetHeader`，所有扩展包共用）

| 字节偏移 | 长度 | 字段名 | 类型 | 取值与精确说明 |
| :---: | :---: | :--- | :---: | :--- |
| `0..2` | `3B` | `magicTag` | `ASCII[3]` | 报文类型标识：`"DSC"`, `"ANN"`, `"WEL"`, `"HBT"`, `"INP"`, `"LED"`, `"FNC"` |
| `3` | `1B` | `verFlags` | `uint8` | 高 4 位协议版本 `ver = 0x1`（即 `0x10 \| flags`）；低 4 位 `flags`：<br>• `bit 0` (`0x01`): `0` = ChuniMate 规范左起 LTR (`k = 2c+r`)，`1` = 街机/Brokenithm 右起 RTL (`k = 2(15-c)+r`)<br>• `bit 1` (`0x02`): `0` = `RGB` 字节序，`1` = 街机 `BRG` 字节序<br>• `bit 2` (`0x04`): `1` = 携带 `recentRisingOrMask32` 边沿冗余字段<br>• `bit 3` (`0x08`): `1` = 请求对端立即回执 / 附加扩展段 |
| `4..7` | `4B` | `seq` | `uint32_le` | 发送端单调递增包序列号（初始为 `1`，按每个独立方向数据流递增，遵循 RFC 1982 模 $2^{32}$ 算术） |
| `8..11` | `4B` | `timestampUs` | `uint32_le` | 发送端本地单调时钟微秒数 $\pmod{2^{32}}$（`Stopwatch.elapsedMicroseconds & 0xFFFFFFFF`） |

---

#### 3.2.2 局域网自动发现报文：`DSC`（客户端广播探测，24 字节）与 `ANN`（服务端宣告响应，64 字节）

- **`DSC`（Client $\to$ UDP `255.255.255.255:24864` & `239.24.86.4:24864`，总长 24 Bytes）**：

| 偏移 | 长度 | 字段 | 类型 | 说明 |
| :---: | :---: | :--- | :---: | :--- |
| `0..11` | `12B` | `header` | `ChuniNetHeader` | `magicTag = "DSC"` (`0x44 0x53 0x43`), `verFlags = 0x10` |
| `12..15` | `4B` | `protocolMagic` | `ASCII[4]` | 固定鉴别魔数 `"CBN1"` (`0x43 0x42 0x4E 0x31`)，防止与局域网无关 UDP 广播误碰 |
| `16..19` | `4B` | `clientNonce` | `uint32_le` | 客户端随机标识，用于匹配响应 |
| `20..21` | `2B` | `clientUdpPort` | `uint16_le` | 客户端接收端口 |
| `22..23` | `2B` | `capabilities` | `uint16_le` | `bit0`: 支持 32×3 RGB LED，`bit1`: 支持 6 段 Air，`bit2`: 支持振感反馈 |

- **`ANN`（Server $\to$ Client 单播回复，或服务端每 $1000\text{ ms}$ 主动局域网信标，总长 64 Bytes）**：

| 偏移 | 长度 | 字段 | 类型 | 说明 |
| :---: | :---: | :--- | :---: | :--- |
| `0..11` | `12B` | `header` | `ChuniNetHeader` | `magicTag = "ANN"` (`0x41 0x4E 0x4E`), `verFlags = 0x10` |
| `12..15` | `4B` | `protocolMagic` | `ASCII[4]` | 固定 `"CBN1"` |
| `16..19` | `4B` | `echoNonce` | `uint32_le` | 回显 `DSC.clientNonce`（主动周期信标填 `0`） |
| `20..23` | `4B` | `sessionEpoch` | `uint32_le` | 服务端当前会话纪元随机数（服务端重启或重置连接时变更，用于合法重置序列号水位） |
| `24..25` | `2B` | `udpPort` | `uint16_le` | 服务端 UDP 输入监听端口（默认 `24864`） |
| `26..27` | `2B` | `wsPort` | `uint16_le` | 服务端 WebSocket 监听端口（默认 `24865`） |
| `28..31` | `4B` | `serverFlags` | `uint32_le` | 当前连接数、是否正在打歌中（`bit0: inGameplay`） |
| `32..63` | `32B` | `hostNameUtf8` | `uint8[32]` | UTF-8 零填充主机显示名（如 `"ChuniMate-Desktop-PC\0..."`） |

---

#### 3.2.3 握手与心跳报文：`WEL`（32 字节）与 `HBT`（28 字节，含双向 RTT / 时钟偏置测算）

- **`WEL`（Client $\leftrightarrow$ Server 建连/会话绑定，32 Bytes；同时向下兼容原版 Brokenithm 3 字节 `"WEL"` / 4 字节 `[0x03,"WEL"]`）**：
  - `0..11`: `ChuniNetHeader` (`magicTag = "WEL"`, `verFlags` 协商 LTR/RTL 与 RGB/BRG)
  - `12..15`: `protocolMagic = "CBN1"`
  - `16..19`: `sessionEpoch` (`uint32_le`，客户端建连填随机 `clientSessionId`，服务端确认回复当前 `serverSessionEpoch`；此后客户端重置 `seq = 1`)
  - `20..21`: `targetRateHz` (`uint16_le`，默认 `120` 或 `240`)
  - `22..23`: `ledRateHz` (`uint16_le`，服务端向手台推送 RGB 帧率上限，默认 `60` 或 `120`)
  - `24..31`: `deviceTag` (`ASCII[8]`，如 `"ANDROID\0"` / `"IOS-PRO\0"` / `"WINDOWS\0"`)

- **`HBT`（双向心跳 Ping/Pong，28 Bytes；每 $500\text{ ms}$ 发送一次，$1500\text{ ms}$ 无任何包判定断线；同时兼容原版 `"PNG"` $\to$ `"PON"` 3 字节心跳）**：

| 偏移 | 长度 | 字段 | 类型 | 说明 |
| :---: | :---: | :--- | :---: | :--- |
| `0..11` | `12B` | `header` | `ChuniNetHeader` | `magicTag = "HBT"` (`0x48 0x42 0x54`)；`verFlags.bit3 = 1` 表示 `PING` 请求，`0` 表示 `PONG` 响应 |
| `12..15` | `4B` | `pingSeq` | `uint32_le` | 心跳序号 |
| `16..19` | `4B` | `t1ClientTxUs` | `uint32_le` | 客户端发出 `PING` 的本地微秒时间戳 $t_1$ |
| `20..23` | `4B` | `t2ServerRxUs` | `uint32_le` | 服务端收到 `PING` 的微秒时间戳 $t_2$ |
| `24..27` | `4B` | `t3ServerTxUs` | `uint32_le` | 服务端发出 `PONG` 的微秒时间戳 $t_3$ |

客户端在本地时刻 $t_4$ 收到 `PONG` 后，即时计算纯网络往返延迟（自动扣除服务端处理驻留 $t_3 - t_2$）：
$$\text{RTT}_{\mu\text{s}} = (t_4 - t_1) - (t_3 - t_2), \qquad \hat{\theta}_{\text{offset}} = \frac{(t_2 - t_1) + (t_3 - t_4)}{2}$$
在无线手台 HUD 顶栏实时显示精确到 `0.1 ms` 的局域网单程延迟 $\text{OneWayLatency} \approx \text{RTT} / 2$！

---

#### 3.2.4 核心输入上报包：`INP`（核心负载 `AIR 6B + SLIDER 32B = 38B`）

解析器同时支持以下 **3 种线格式**（零配置自动兼容所有社区 Brokenithm 客户端与 ChuniMate 原生高刷模式）：

1. **格式 A —— `CBN1` 低延迟序列号标准帧（56 Bytes，ChuniMate 默认推荐）**：

| 字节偏移 | 长度 | 字段名 | 类型 | 精确语义 |
| :---: | :---: | :--- | :---: | :--- |
| `0..11` | `12B` | `header` | `ChuniNetHeader` | `magicTag = "INP"` (`0x49 0x4E 0x50`), `verFlags = 0x14` (LTR, RGB, 含边沿冗余掩码) |
| **`12..17`** | **`6B`** | **`air[6]`** | **`uint8[6]`** | **6 段红外传感器状态字节数组**：`air[b]` ($b \in 0..5$, 从低 `IR0` 到高 `IR5`)：`0x00` = 未遮挡，`0x01..0xFF`（标准置 `0xFF` 或 `0x01`）= 遮挡。对应 `airMask6` 的 `bit b = (air[b] != 0 ? 1 : 0)`。 |
| **`18..49`** | **`32B`** | **`slider[32]`** | **`uint8[32]`** | **32 格触控条状态与压力亮度数组**：`slider[k]` ($k \in 0..31$) 取值 `0..255`。当 `verFlags.bit0 == 0` 时按规范 LTR `k = 2*lane + row` 排列；当 `verFlags.bit0 == 1` 时按 Brokenithm RTL `k_rtl` 排列并在接收端经 $\pi_{\text{rtl}}$ 自动翻转为 LTR。置位判据：`slider[k] >= 32`（或非模拟源 `> 0`）置 `sliderMask32` 的第 $k$ 位，且将 `slider[k]` 直接映射为 `cellIntensities[k]`。 |
| `50` | `1B` | `airMotion` | `int8` | 发送端已解算的垂直手势动作：`-1` (`0xFF`), `0` (`0x00`), `+1` (`0x01`)；若填 `0x7F`（未知），由接收端调用 §2.4 质心差分器从 `air[6]` 自动推导。 |
| `51` | `1B` | `sysButtons` | `uint8` | 辅助街机功能键位掩码：`bit0 = COIN`, `bit1 = SERVICE`, `bit2 = TEST`, `bit3 = AIME_CARD_HOLD` |
| `52..55` | `4B` | `recentRisingOrMask32` | `uint32_le` | **防丢包边沿锁存掩码**：发送端最近 2 个输入发送周期内发生过 `0 -> 1` 按下触发的所有 32 格按位或（见 §3.3 防丢 Tap 算法）。 |

2. **格式 B —— 社区原版 Brokenithm 带头兼容帧（41 Bytes / 42 Bytes / 43 Bytes）**：
   - `41 Bytes`: `"INP"` (`3B`: `0x49 0x4E 0x50`) + `air[6]` (`6B`) + `slider[32]` (`32B`) = **41 Bytes**（若附带 1B `test/service` 功能字节则为 **42 Bytes**）。
   - 若首字节为长度前缀 `0x29` (`41`) 或 `0x2A` (`42`) 且偏移 `1..3` 为 `"INP"`（原版 TCP/WS 长度前缀变体，共 42/43 Bytes），自动剥离首字节长度后按相同偏移读取 `air[6]` + `slider[32]`，默认启用 RTL $\to$ LTR 索引翻转与奇偶红外映射（可在无线手台设置中一键切换镜像）。
3. **格式 C —— 极简裸 38 字节兼容帧（38 Bytes Raw）**：
   - 当收到长度恰好为 `38 Bytes` 的二进制帧时，直接解析为 `air[0..5]` (`6B`) + `slider[0..31]` (`32B`)。

---

#### 3.2.5 LED 灯光同步回传包：`LED`（核心负载 `32 × 3 = 96B RGB`，支持手台侧同步发光）

当主机端（PC / 主游戏端）判定音符爆发光效、轨道扫描光或按压涟漪时，将 32 格实时色彩回传给无线手台客户端，使手机/平板上的 32 格仿真玻璃触控条与主屏幕 **毫秒级同步霓虹发光**！

1. **格式 A —— `CBN1` 序列号标准 LED 帧（108 Bytes；带可选 Air 塔灯扩展时为 126 Bytes）**：

| 字节偏移 | 长度 | 字段名 | 类型 | 精确语义 |
| :---: | :---: | :--- | :---: | :--- |
| `0..11` | `12B` | `header` | `ChuniNetHeader` | `magicTag = "LED"` (`0x4C 0x45 0x44`), `verFlags = 0x10` (`bit0`: LTR/RTL, `bit1`: `0=RGB` / `1=BRG`) |
| **`12..107`** | **`96B`** | **`sliderRgb[96]`** | **`uint8[96]`** | **32 格 × 3 通道 RGB 亮度数据**：对格 $k \in \{0..31\}$：<br>• `sliderRgb[3*k + 0]` = `Red` (`0..255`)<br>• `sliderRgb[3*k + 1]` = `Green` (`0..255`)<br>• `sliderRgb[3*k + 2]` = `Blue` (`0..255`)<br>（若 `verFlags.bit1 == 1` 街机 `BRG` 模式，则三字节依次为 `B, R, G`，接收端自动重排为 `R, G, B`）。 |
| `108..125` *(可选)* | `18B` | `airTowerRgb[18]` | `uint8[18]` | 仅当包长 `== 126` 时存在：6 段红外区虚拟背景同步灯效（`6 × 3 RGB`）。 |

2. **格式 B —— 社区原版 Brokenithm / Umiguri 兼容 LED 帧（99 Bytes / 100 Bytes / 96 Bytes）**：
   - `99 Bytes`: `"LED"` (`3B`: `0x4C 0x45 0x44`) + `96B` (`32×3` RGB/BRG)；
   - `100 Bytes`: `[0x63]` (`len=99`) + `"LED"` (`3B`) + `96B`；
   - `96 Bytes`: 纯裸 `32×3` RGB 数组。客户端解析器按包长自动精确识别。

---

#### 3.2.6 辅助功能与虚拟刷卡包：`FNC`（36 字节 / 兼容原版 4 字节 `"FNC"+btn`）

允许玩家直接在无线手台屏幕上点击“投币 (COIN)”、“测试菜单 (TEST)”、“服务 (SERVICE)”或“一键感应虚拟 Aime / FeliCa 卡”：
- `0..11`: `ChuniNetHeader` (`magicTag = "FNC"`)
- `12`: `funcCode` (`0x01 = COIN`, `0x02 = SERVICE`, `0x03 = TEST`, `0x10 = VIRTUAL_CARD_TAP`)
- `13`: `cardFormat` (`0x01 = 20-digit AccessCode ASCII`, `0x02 = 16-hex FeliCa IDm`)
- `14..35`: `cardPayload[22]`（零填充的 20 位卡号或 16 位 HEX IDm 字符串）

---

### 3.3 低延迟 UDP/WS 乱序丢包处理与序列号防回退算法

无线局域网（Wi-Fi 5/6/6E）存在多径重传、信道竞争与突发信标抖动，在 UDP 传输下会导致**报文乱序到达（Out-of-Order）、重复包（Duplicate）与短时丢包（Burst Loss）**。若旧包覆盖新包，会造成“已按下的键突然闪断回退”或“已松开的键幽灵重按”。

#### 1. RFC 1982 32 位模回绕序列号防回退门控（Anti-Rollback Sequence Gate）

设接收端记录当前会话纪元 `activeSessionEpoch` 与已应用的最高有效序列号 $S_{\text{max}}$（建连握手 `WEL` 时初始化 $S_{\text{max}} = 0$）。当收到序号为 $S_{\text{pkt}}$ 的 `INP` 或 `LED` 包时，计算有符号 32 位环形差值：

$$\Delta S = \operatorname{toInt32}\!\big((S_{\text{pkt}} - S_{\text{max}}) \ \& \ \text{0xFFFFFFFF}\big)$$

其中在 Dart（64-bit `int`）中的精确零开销位运算定义为：
```dart
@pragma('vm:prefer-inline')
int seqDiff32(int sPkt, int sMax) {
  final u32 = (sPkt - sMax) & 0xFFFFFFFF;
  return (u32 & 0x80000000) != 0 ? (u32 - 0x100000000) : u32;
}
```

**判据与处理分支**：
- **$\Delta S > 0$（严格更新鲜报文）**：
  - 推进最高水位 $S_{\text{max}} \leftarrow S_{\text{pkt}}$；
  - 若 $\Delta S > 1$，累加丢包计数器 `lostPackets += (ΔS - 1)` 供网络诊断面板展示丢包率；
  - **立即更新当前电平状态**（`sliderMask32`, `airMask6`, `airMotion`, `cellIntensities` 或 `ledRgb96`）。
- **$\Delta S == 0$（微突发主动冗余重传包 / 重复包）**：
  - 丢弃电平状态重复写入（幂等无副作用）。
- **$\Delta S < 0$（乱序迟到旧包，例如 `#105` 先到、`#104` 后到）**：
  - **严禁回退当前电平状态**（丢弃旧包的 `slider[32]` 与 `air[6]` 持续态，**彻底杜绝状态回滚闪断**！）；
  - **唯一例外（乱序边沿补救）**：若 $|\Delta S| \le 2$ 且该迟到包携带了尚未被当前帧消费的瞬时敲击上升沿（通过下述 `recentRisingOrMask32` 补偿），仅可触发不超过 $\tau_{\text{grace}} = 7.0\text{ ms}$ 的瞬态脉冲补齐，绝不覆盖新包中已按住的其它轨道位。
- **发射端重启自愈（Session Epoch Reset）**：
  - 若客户端闪退重连发送了新 `WEL`（携带新 `sessionEpoch`），或连续收到 $4$ 个满足 $|\Delta S| > 65536$ 且内部连续递增的包，接收端自动重置 $S_{\text{max}} \leftarrow S_{\text{pkt}}$，避免重连后假死拒包。

#### 2. 零额外缓冲延迟的瞬态短 Tap / Flick 防丢包算法

若玩家单点一个极短的 `TAP`（触屏仅 $10\text{ ms}$）：包 `#201`（按下 `mask = 0x03`）在 Wi-Fi 上丢失，而 $10\text{ ms}$ 后的包 `#202`（已抬手 `mask = 0x00`）成功到达。纯状态覆盖协议会彻底漏掉这次 `TAP`！

**三重零延迟抗丢包保障**：
1. **边沿双发微突发（`0 ms` + `+2.0 ms` Edge Micro-Burst）**：跳变瞬间连发 2 个包（间隔 $2\text{ ms}$ 避开同一 Wi-Fi 微秒级突发干扰簇）。
2. **`recentRisingOrMask32` 滑动历史或锁存**：包 `#202` 虽然当前 `slider` 电平已回 `0`，但其偏移 `52..55` 的 `recentRisingOrMask32` 仍保留最近 2 个输入跳变周期内的上升沿位 `0x03`！
3. **接收端缺包边沿恢复**：当接收端检测到 $\Delta S \ge 2$（即中间恰好丢失了包 `#201`）且 `(pkt.recentRisingOrMask32 & ~currentMask32) != 0` 时，自动对缺失的上升沿位注入一个持续 $\tau_{\text{grace}} = 7.0\text{ ms}$ 的瞬态脉冲！
   - **可靠性增益**：设局域网随机单包丢包率为 $p = 2\%$（$0.02$）。无保护时短 Tap 漏判率为 $2\%$；采用“边沿立即发送 + `+2ms` 微重传 + 后续 1 包携带 `recentRisingOrMask32`”后，仅当连续 3 次独立传输全部丢失时才会漏判，漏判概率降至：
     $$P_{\text{miss\_tap}} = p^3 = (0.02)^3 = 8.0 \times 10^{-6} \quad (\text{降低 2500 倍，且引入 0.0 ms 排队缓冲延迟！})$$

#### 3. 突发断流防卡死看门狗（Anti-Stuck-Key Watchdog）

当无线手台突然断网、锁屏或走出 Wi-Fi 覆盖区时，若接收端永久保留最后一帧非零 `sliderMask32`，会导致主机屏幕光柱永久卡死常亮。接收端按距最后一次收到有效输入包的时间间隔 $\Delta t_{\text{silence}} = t_{\text{now}} - t_{\text{lastRx}}$ 执行三级平滑保护：
1. **正常抖动穿越期（$\Delta t_{\text{silence}} \le 25.0\text{ ms}$，约 3 帧 @ 120Hz）**：原样保持最后一次有效 `sliderMask32` 与 `airMask6`（吸收路由器突发信标延迟，保证长按 `HOLD` 不因偶发 $15\text{ ms}$ Wi-Fi 抖动而断连）。
2. **超时安全释放期（$\Delta t_{\text{silence}} > 80.0\text{ ms}$）**：判定无线输入流停滞，自动将 `_externalWirelessMask32`、无线 `airMask6` 与 `airMotion` 安全归零，启动本地余晖自然衰减，**100% 杜绝断网死键**。
3. **连接会话超时（$\Delta t_{\text{silence}} > 1500.0\text{ ms}$，连续丢失 3 个 `HBT` 心跳）**：将客户端连接状态标记为 `DISCONNECTED`，在 UI 状态栏提示重连，客户端后台每 $1000\text{ ms}$ 自动发起指数退避无感重连。

---

## 4. 关键推荐默认参数速查表（Engineering Parameter Defaults）

| 参数名 | 符号 | 推荐默认值 | 允许调节区间 | 物理与工程依据 |
| :--- | :---: | :---: | :---: | :--- |
| 水平轨道滞回裕度 | $h_x$ | `0.15` 轨宽 | `0.08 .. 0.30` | 先通后断消除压缝抖动，$P_{\text{drop}} < 2 \times 10^{-6}$ |
| 垂直上下排滞回裕度 | $h_y$ | `0.12` 行高 | `0.05 .. 0.25` | 防止上下排交界处亮度与子格位闪烁 |
| 微毫秒防抖释放窗 | $\tau_{\text{grace}}$ | `7.0 ms` | `0.0 .. 8.0 ms` | 严格 $\le 8\text{ ms} < T_{120\text{fps}}$，防跨手断 Hold 且不吃 300BPM 纵连 |
| 单帧跨多格扫键锁存窗 | $\tau_{\text{sweep}}$ | `8.0 ms` | `6.0 .. 12.0 ms` | 保证 `step()` 必采样到高速一帧跨 4~16 格的所有中间格 |
| 上划 Air 触发位移门限 | $D_{\text{up}}$ | `max(18 lp, 0.20 H_s)` | `12 .. 48 lp` | 兼顾手机小屏短冲程与平板大屏防误触 |
| 上划 Air 触发速度门限 | $V_{\text{up,min}}$ | `0.42 lp/ms` | `0.25 .. 0.90 lp/ms` | 区分慢速调整手指位置与快速上挑动作 |
| 上划 Air 极角锥门限 | $\kappa_{\text{cone}}$ | `1.192` ($\tan 50^\circ$) | `0.85 .. 1.73` | 仅接受垂直 $\pm 40^\circ$ 锥内手势，100% 过滤水平/斜向 Slide/Flick |
| 上划瞬态水平锁轨滞回 | $h_{x,\text{airLock}}$ | `0.50` 轨宽 ($85\text{ ms}$) | `0.35 .. 0.65` | 吸收拇指快速上挑时的生理横向弧线，窄轨 Hold 零脱轨 |
| 上划越顶地面钳位高度 | `topClampMax` | `2.5 × H_s`（覆盖全屏顶） | `0.65 .. 4.0 × H_s` | 手指不离屏滑入上屏维持 `AIR-HOLD` 时地面 `HOLD` 永不断 |
| 虚拟 Air 动作脉冲宽度 | $\tau_{\text{pulse}}$ | `65.0 ms` | `45.0 .. 90.0 ms` | 覆盖约 8 个 120Hz 判定步，兼容挑起即离屏快挑手势 |
| 无线 UDP / WS 默认端口 | `Port` | `UDP 24864` / `WS 24865` | `1024 .. 65535` | 双栈独立监听，支持 `CBN1` 序列号帧与原版 Brokenithm 帧自动嗅探 |
| 无线断流防卡键超时 | $\Delta t_{\text{stale}}$ | `25 ms` 保持 / `80 ms` 归零 | `50 .. 150 ms` | 穿越单次 Wi-Fi 信标抖动，断网 80ms 自动释放防死键 |
