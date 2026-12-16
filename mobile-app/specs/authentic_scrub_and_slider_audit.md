# CHUNITHM 原版街机手台擦键（こすり）、32 格触摸输入与反卷入（巻き込み / CUT / MINIMALIZE）深度逆向考证报告

- **审计角色**: `carbon-scrub-auditor`（严格只读逆向与权威考证，零代码改动、零写入 `E:/Game/mate/`）
- **考证基准二进制与配置**:
  - 原版主程序 PE32 (`coff-i386`, `ImageBase = 0x00400000`): [chusanApp.exe](file:///E:/Game/mate/bin/chusanApp.exe) (`26,306,048` B)
  - 原版判定参数表: [JudgeTiming.ini](file:///E:/Game/mate/bin/JudgeTiming.ini) (`454` 行, `1.0 F = 1/60s = 16.666667 ms`, 120Hz 硬件轮询下由 `GameDeviceManager` 将 `LOG`/`DIS_LOG` 帧环形缓冲乘 2)
  - 测试谱面实据: `Oshama Scramble!` (`music0333`, `ULTIMA 15.0`, `BPM 190.000`, `T_JUDGE_ALL = 2390`) — [0333_04.c2s](file:///E:/Game/mate/data/A000/music/music0333/0333_04.c2s) & [Music.xml](file:///E:/Game/mate/data/A000/music/music0333/Music.xml)
  - 现有代码审计范围:
    - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs)
    - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart)
    - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart)
    - [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart)
    - [gameplay_screen.dart](file:///E:/ChuniPort/mobile-app/lib/app/gameplay_screen.dart)

---

## 核心结论速览（Executive Summary）

1. **原版街机 100% 原生支持「按住不放跨格擦键（こすり / タプスラ）」触发所有地面音符！**
   - `chusanApp.exe` 的 `GameDeviceManager::update` (`0x00c52270`) 对 32 格电容手台 (`16 列 × 2 行`, `837-15093-06`) **逐格独立计算上升沿** `cellTrigger[x, y] = currCellOn[x, y] && !prevCellOn[x, y]`，再按列取或：**`laneTrigger[x] = cellTrigger[x, 0] || cellTrigger[x, 1]`** (`0x00c52090`)。
   - 手指按住不放从格 `A` 滑入未按下的格 `B`（**哪怕在同一轨内从上行 `(x, 0)` 滑入下行 `(x, 1)`**），格 `B` 都会产生 `0 -> 1` 跳变并触发 `isLaneTrigger(x_B, 0) == true`，可直接触发 **红 `Tap`、黄 `ExTap` (`CharaTapNote`)、`Hold` 头、`Slide` 头、以及 `Flick` 第一阶段**。
   - **绝不能**像被叫停的 `fix-scrub-exploit` 那样去加「按住滑动不给 Trigger」或「限制单指扫频触发 Tap」——那样会直接摧毁 CHUNITHM 最核心的 **タプスラ（楼梯擦键）** 与 **上下分割（下段按 Hold、上段拍/擦同轨 Tap）** 原版街机玩法！

2. **即便在 100% 原版 `chusanApp.exe` 判定下，若开启 `AUTO AIR` 并以 `~3.7 Hz` 来回全程擦 `Oshama Scramble! ULT 15.0` 前 `328` 颗物量（前 `22.58s`），MISS 也本来就很少（实测仿真 `M ≈ 12`），但原版会打出大量 `ATTACK`（`A ≈ 74`，即「巻き込み / 早アタ」），绝不会像用户截图那样拿到 `JC 183 / A 63 / M 5`！**
   - 前 `328` 颗判定单元中，有 **`55` 颗 Air 系音符**（被 `AUTO AIR` 100% 判为 `JC`）、**`17` 颗 ExTap**（`±100ms` 碰到即 `JC`）、**`24` 颗 8 轨半屏宽巨型 Flick**（`±83.33ms` 宽 `JC` 窗）、**`10` 颗 Hold/Slide 持续 Tick**——光这 `106` 颗非普通红 Tap 就保底送了 **`~100` 颗 `JC`**！剩余 `222` 颗 `3~4` 轨宽红 Tap/HoldHead/SlideHead 的总命中窗宽达 `200ms` (`[-100, +100]ms`)，在 `~135ms` 半周期来回扫掠下绝大多数都会在 `±100ms` 内被扫中，因此 **MISS 少（`~3.7%`）是原版物理必然**；原版街机真正惩罚乱擦的手段是 **`FAST ATTACK`（巻き込み，单颗仅 50% 分数，直接毁掉 SSS/AJ 并在 Hard/Absolute 血条下暴毙）**，以及真机没有 `AUTO AIR` 时单手擦台会漏光 `55` 颗 Air（`M = 67`）。

3. **导致用户打出 `JC 183 / J 77 / A 63 / M 5 / FAST 172 / LATE 79`（比原版多 `~20 JC`、少 `~11~25 A`、少 `~7 M`、多 `~71 FAST/LATE`）的真正罪魁祸首，是我们代码与旧构建中的 5 项非原版偏差**：
   - **偏差 A（最大乱擦免死金牌 — 自造的 Layer 2A `prev_adj_lane_mask16`）**: 我们在 `session.rs:1148`、`judge_session_dart.dart:1035`、`hybrid_engine_bridge.dart:1278` 脑补了「只要上一帧相邻轨按着，就屏蔽当前轨的 `FAST ATTACK` (`-100ms..-66.67ms`)」。**原版 `chusanApp.exe` 根本没有这条规则！** 连续擦键时每一帧新滑入的轨道 `k` 必然与上一帧按住的 `k-1`（或 `k+1`）相邻，导致 **连续空轨乱擦获得了近乎 100% 的 `FAST ATTACK` 免死金牌**，本该在 `-85ms` 被吸进去判 `FAST ATTACK`（巻き込み）的音符被放过，等 `60ms` 后鼠标回扫时反而撞进 `±33.33ms` 白嫖了 `JC`/`J`！（对照消融实验：仅删掉自造的 Layer 2A/2B，`ATTACK` 立刻从 `58` 暴涨 `+25` 到 `83`！）
   - **偏差 B（全局 `±1` 轨判定框膨胀 `laneToleranceHalfUnits = 1` / `expand: 1`）**: 原版 `chusanApp.exe` (`0x00c413b1..0x00c413cd`) 中 **`TapNote`、`CharaTapNote` (`ExTap`)、`HoldNote` 头与身、`SlideNote` 头的水平判定宽度 100% 严格等于谱面精确轨宽 `[startLane .. startLane + width - 1]`（`tol = 0`，零邻轨宽容！）**；`JudgeTiming.ini` 中只有 `[SLIDE.01..03]` 滑条持续体有 `+0.9` 轨宽 (`±0.45` 轨) 以及 `[FLICK.01..15]` 第二阶段滑移质心有 `+2` 轨 (`±1` 轨)。我们把所有地面音符都外扩了 `±1` 整轨（2 轨键变 4 轨、3 轨键变 5 轨），使乱划覆盖率与边缘折返命中率虚高。
   - **偏差 C（`ExTap` 与 `SlideHead` 无上升沿静态按住白嫖 + `Flick` 单帧双轨即判 `JC`）**: 原版 `CharaTapNote` (`vtable 0x01915310`) 与非中继 `SlideNote` 头 (`0x00c32c74`) 均只调用 `NotesBase::judgeTap` (`0x00c3f0a0`)，**严格要求 `isLaneTrigger` 上升沿**，手指静止不动绝不会触发 `ExTap` 或 `SlideHead`；原版 `FlickNote` (`0x00c44800..0x00c44a60`) 要求**跨帧触控质心位移 `>= 1.0` 轨**，单帧同时点亮多轨（`max_cx - min_cx == 0`）绝不能在同帧直接完成 Stage 2。
   - **偏差 D（`GroundSliderEngine` 单帧 `Supercover` + `8.0ms` `sweepGraceMs` + `7.0ms` `releaseGraceMs` + `0.15` 迟滞把 0 宽度鼠标甩动变成「11 轨同步大巴掌」）**: 鼠标 1 帧甩过 10 轨时，`_bridgeSweepSlabSupercover` 在同一时间戳把 `11` 条轨道同时置 1 并保持 `8ms`，配合单帧 `popCount >= 2` 的 Flick 捷径，一帧即可瞬秒任意 Flick 与宽跨度多押。
   - **偏差 E（`RELEASE/ChuniMate-Windows-x64/` 仍滞留在 `19:11 / 21:26 / 21:28` 旧版二进制）**: 用户测试运行的 Release 目录尚未打包 `23:10–23:18` 的 18 项修复，仍含 `150ms` `holdGraceMs` 假按住注入（白送 Hold/Slide Tick `JC`）与 `±1.0ms` `JHV` 死区 Bug（导致 `111` 颗 `JC` 被误计入 `FAST`/`LATE`，造出 `FAST 172 + LATE 79 = 251 > J 77 + A 63 = 140` 的反常统计）。

---

## 问题一：原版街机 32 格手台对「按住单指/单手来回乱划（擦键/こすり）」到底是怎么判的？

### 1.1 `chusanApp.exe` 32 格硬件轮询与 `isLaneTrigger` 上升沿生成逆向实锤

原版街机手台硬件为 `837-15093-06` 32 分区投射电容触摸板（`16 列 × 上下 2 行 = 32 格`），由 `projMecha::Bd15093_6Control` 与 `projMecha::TouchSliderIF` (`0x00a92500..0x00a93200`) 以 32 字节压力数组 `raw[x + 16 * y]` (`x ∈ 0..15`, `y ∈ {0: 上段, 1: 下段}`) 送入 `GameDeviceManager`。

在 `GameDeviceManager::init` (`0x00c51e4b..0x00c51f0b`) 与 `GameDeviceManager::update` (`0x00c52270..0x00c524ff`) 中：
- 当 120Hz 模式启用 (`byte ptr [0x01cae948] != 0`) 时，`DIS_LOG` (`15 -> 30`)、`DIS_LIMIT` (`14 -> 29`) 与各 `[AIR.*] LOG` (`6 -> 12`) 自动翻倍以对齐 `60Hz` 帧单位时间（即物理采样周期为 **`8.333 ms` / 120Hz**）。
- 每帧生成的 `SliderSnapshot`（大小 `0x58` 字节，存入环形缓冲区 `GameDeviceManager + 0x98`）包含以下核心位图：

| `SliderSnapshot` 偏移 | 查询函数 VA | 原版 x86 逻辑还原（`0x00c52270..0x00c524ff`） | 物理含义 |
| :--- | :--- | :--- | :--- |
| `+0x28` (`bitset<32>`) | `0x00c520f0(x, y, ago)` | `cellOn[x, y] = (raw[x + 16*y] >= 1)` | 单格 `(x, y)` 当前是否按下 |
| `+0x2c` (`bitset<32>`) | `0x00c52130(x, y, ago)` | `cellTrigger[x, y] = cellOn[x, y] && !prev.cellOn[x, y]` | **单格 `(x, y)` 独立上升沿** |
| `+0x30` (`uint16/32`) | `0x00c52030(x, ago)` | `laneOn[x] = cellOn[x, 0] \|\| cellOn[x, 1]` | 第 `x` 轨任一上下格是否按下 |
| **`+0x34` (`uint16/32`)** | **`0x00c52090(x, ago)`** | **`laneTrigger[x] = cellTrigger[x, 0] \|\| cellTrigger[x, 1]`** | **第 `x` 轨触发上升沿（任一子格新按下即触发！）** |
| `+0x38` (`bitset<32>`) | `0x00c52170` / `0x00c53470` | 仅被 `HoldNote` (`0x00c4def5`) / `SlideNote` (`0x00c3228e`) 读写 | Hold/Slide 跨段重按状态传递（不参与 Tap 判定） |

### 1.2 ILT 全量调用图证明：哪些音符能被「按住滑入（こすり）」直接触发？

我们对 `chusanApp.exe` `.text` 段全部 `92,216` 个 ILT 跳转桩 (`0x00401000..0x00475000`) 进行了全量交叉引用解析：
1. `GDM::isLaneTrigger(x, 0)` (`0x00c52090`) 在整个 `26.3 MB` 主程序中**仅有 2 处调用点**：
   - **`0x00c3f18d`（位于 `NotesBase::judgeTap` `0x00c3f0a0` 内）**——而 `NotesBase::judgeTap` 被全部 4 类地面点按/头判音符共用：
     - **红 `Tap` (`TapNote::update`)**: `0x00c416a6 -> 0x00c3f0a0` (`vtable = 0x01914f40`)
     - **黄 `ExTap` (`CharaTapNote`)**: `vtable = 0x01915310`，其 `vfunc[0..19]`（除析构函数 `vfunc[2]` 外）与 `TapNote` **字节级 100% 相同** (`0x00c41680 -> 0x00c3f0a0`)，仅在构造函数 (`0x00c4f725`) 将 `isEx` (`[esi + 0x79] = 1`) 置 1 以加载 `[EXT.EASY]` 窗口！
     - **`Hold` 头 (`HoldNote::updateHead`)**: `0x00c4e4f2 -> 0x00c3f0a0`（含 `HLD` 与金头 `HXD`）
     - **`Slide` 头 (`SlideNote::updateHead`)**: `0x00c32c74 -> 0x00c3f0a0`（含 `SLD` 与金头 `SXD`；中继段 `SLC`/`SXC` 初始化时 `headState == 4` 跳过头判）
   - **`0x00c446a9`（位于 `FlickNote::judgeFlick` `0x00c444b0` 第一阶段内）**。
2. `GDM::isLaneOn` (`0x00c52030`) 与 `GDM::isCellOn` (`0x00c520f0`) 在整个主程序中**仅用于**：`HoldNote` 持续体 (`0x00c4decb`)、`SlideNote` 持续体 (`0x00c32260`)、`CrushNote` 持续体 (`0x00c3815b`)、`FlickNote` 第二阶段触控质心追踪 (`0x00c44807`)、`DamageNote` 地雷 (`0x00c431d7`) 与手台 LED 灯效 (`0x00b48e66`)——**没有任何一处用于 `ExTap` 或 `SlideHead` 的静态按住免抬手触发！**

> [!IMPORTANT]
> **问题一铁证结论**：
> 1. **按住单指从格 A 滑到格 B，格 B 100% 产生 `Trigger` 上升沿**，且能原汁原味触发 **红 Tap、`Hold` 头、`Slide` 头、`ExTap`、以及 `Flick`（滑过 `>= 1.0` 轨质心位移时直接完成 Stage 1 + Stage 2）**。甚至下排按死 `Hold` 时，手指滑入/拍击**同一轨上排** `(x, 0)` 也会触发 `laneTrigger[x] = 1`（即日本 Wiki 记载的「上下分割」技巧）。
> 2. **在原版街机上开启 `AUTO AIR` 用单手以 `~3.7 Hz` 来回狂擦 `Oshama Scramble! ULT 15.0` 前 `328` 颗音符，MISS 确实也会很少（仿真 `M = 12 / 328 = 3.7%`）**——因为 `200ms` 的 `[TAP.EASY]` 总命中窗宽于 `~135ms` 的扫掠重访周期；但原版街机会毫不留情地判出 **`~74` 个 `ATTACK`（巻き込み / 早アタ）**，总分仅 `~88 万`（A/AA 级废分），绝不会像当前旧构建那样被保护成高占比 `JC`！

---

## 问题二：SEGA `chusanApp.exe` 中真实的反卷入（`CUT` / `MINIMALIZE` / `FAST_FIX`）与同帧多键仲裁机制

### 2.1 原版 `CUT = 1`、`MINIMALIZE = 1`、`FAST_FIX = -2.0` 的完整汇编级还原

通过追踪 `g_pJudgeTimingManager` (`[0x01cb9ed4]`) 在全二进制中的全部 27 处交叉引用，我们完整还原了 `NotesManager::loadFumen` (`0x00b4357a..0x00b4372a`) -> `FumenData::calcNoteOverlaps` (`0x011f0cd0..0x011f11eb`) -> `JudgeTapChecker::init` (`0x00c3c970..0x00c3cd76`) 的三段式原版防卷入算法：

#### 第一步：谱面加载期精确同轨重叠二分裁剪（`CUT = 1`, `0x011f0dc2..0x011f0fcd`）
- 仅收集 `CUT == 1` 的地面头判音符（`[TAP.*]`: `CUT=1, MINIMALIZE=1, FAST_FIX=-2.0, LATE_FIX=+2.0`；`[EXT.*]`: `CUT=1, MINIMALIZE=0, FAST_FIX=-6.0, LATE_FIX=+6.0`）。**`[FLICK.TAP]` 与 `[FLICK.SLASH]` 的 `CUT = 0`，完全不参与裁剪（`0x011f0d8f`）！**
- 对任意两颗时间严格先后（`t1 < t2`，**同时押和弦 `t1 == t2` 不裁剪**）且 `dt = t2 - t1 < |FAST_MIS(N2)| + LATE_MIS(N1)`（即 `< 6F + 6F = 12.0 F = 200.0 ms`）的音符 `(N1, N2)`：
  1. 计算二者的**精确轨道交集**（调用 `0x011ffb10` 取谱面原始整数宽度，**零 `±1` 邻轨外扩**）：
     $$\text{ovStart} = \max(l_1,\, l_2), \qquad \text{ovEnd} = \min(l_1 + w_1 - 1,\, l_2 + w_2 - 1)$$
  2. **若 $\text{ovStart} > \text{ovEnd}$（两颗音符没有任何共享轨道，例如不重叠的相邻楼梯 `lane 0..2 -> lane 3..5` 或空轨乱划）：`0x011f0f3e: jg 0x011f0fa8` 直接跳过，不做任何窗口裁剪！**
  3. 若存在共享轨道 $l \in [\text{ovStart}, \text{ovEnd}]$，取时间中点半距 $\text{halfDt} = 0.5 \times (t_2 - t_1)$ (`0x011f0f7e: mulss xmm3, [0x01796960]`)，分别写入 `N1.nextCutOffset[l] = min(..., halfDt)` (`0x011ff460`) 与 `N2.prevCutOffset[l] = min(..., halfDt)` (`0x011ff510`)。

#### 第二步：同颗音符全宽最小化传播（`MINIMALIZE = 1`, `0x011f0fd3..0x011f1168`）
- 若音符 `N` 的 `MINIMALIZE == 1`（即红 `Tap`、普通 `Hold` 头、普通 `Slide` 头；**黄键 `[EXT.*]` 的 `MINIMALIZE = 0` 跳过此步！**）：
  - 只要 `N` 覆盖轨道中有**任意一条轨道**被前序音符裁剪过（`hasPrev == true`），取 $\text{minPrev} = \min_{l \in N} \text{prevCutOffset}[l]$，并将 $\max(|\text{FAST\_FIX}| = 2.0\text{F},\, \text{minPrev})$ **传播到该音符 `N` 的全部轨道 (`0..15`)**（后序 `LATE_FIX` 对称同理）。
  - **物理意义**：当后一颗宽音符 `N2`（如 `lane 4..7`）与前一颗音符 `N1`（如 `lane 2..4`, 相隔 `60ms`）仅在 `lane 4` 部分重叠时，`MINIMALIZE = 1` 会把 `N2` 在非重叠轨 `lane 5, 6, 7` 上的早判外窗（`FAST ATTACK` / `FAST JUSTICE`）也一并收缩到 `-33.33ms` (`FAST_FIX`)，防止玩家拍 `N1` 时手指稍微压到 `lane 5` 就把 `N2` 卷成 `FAST ATTACK`！而黄键 `ExTap` 即使早碰也是 `100% JC` 绝无 `FAST ATTACK`，所以 `[EXT.*]` 设 `MINIMALIZE = 0` 保留非重叠轨完整的 `±100ms` `JC` 窗。

#### 第三步：逐轨窗口钳制公式（`JudgeTapChecker::init`, `0x00c3cc69..0x00c3cd56`）
`JudgeTapChecker` 内部维护长度为 `16` 的 `LaneWindow[16]` 数组（每轨 `0x38` 字节独立窗口！）：
- 当 `hasPrevOnLane[l] != 0` 时 (`0x00c3cc81..0x00c3ccc5`)：
  $$\text{clampFast}(l) = \min\big(-\text{prevCutOffset}[l],\; \text{FAST\_FIX}\big) \quad (\text{其中 } \text{FAST\_FIX} = -2.0\text{F} = -33.333\text{ ms})$$
  凡是比 $\text{clampFast}(l)$ 更早的早判边界（`fast_mis`, `fast_atk`, `fast_jus`）全部上提至 $\text{clampFast}(l)$。
  - 例 1：同轨间隔 `8.0 F (133.3ms)` -> `halfDt = 4.0 F` -> `clampFast = min(-4.0F, -2.0F) = -4.0F (-66.67ms)` -> **`FAST ATTACK` (`[-6F, -4F)`) 被 100% 裁除**，`FAST JUSTICE` 与 `JCR` 完整保留。
  - 例 2：同轨极密纵连间隔 `3.0 F (50.0ms)` -> `halfDt = 1.5 F` -> `clampFast = min(-1.5F, -2.0F) = -2.0F (-33.33ms)` -> **`FAST ATTACK` 与 `FAST JUSTICE` 全部裁除，同时 `FAST_FIX = -2.0F` 铁律保底 `JUSTICE CRITICAL` (`[-2F, +2F]`) 永不被压缩！**
- 当 `hasNextOnLane[l] != 0` 时 (`0x00c3ccf6..0x00c3cd4b`)：对称取 $\text{clampLate}(l) = \max(+\text{nextCutOffset}[l],\; \text{LATE\_FIX} = +2.0\text{F})$ 下压迟判外窗。

### 2.2 逐条核查我们现有代码中的保护机制（真伪对照表）

| 我们代码中的机制 | 代码位置 | 原版 `chusanApp.exe` 真伪核查结果 |
| :--- | :--- | :--- |
| **Protection 1**：早于 `-attack (-100ms)` 的上升沿绝不产生 `FAST MISS` | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L460-L473), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1102-L1106) | **100% 符合原版！** 原版 `[TAP.EASY]` `FAST_MIS = -6.0` 与 `FAST_ATK = -6.0` 完全相等，`dt < -6.0F` 时 `0x00c3f0dd` 直接返回 `false`，绝无早判 MISS。 |
| **Layer 2A (`prev_adj_lane_mask16`)**：上一帧任意相邻轨按着就屏蔽 `FAST ATTACK` | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L1147-L1150), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1034-L1037), [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1277-L1280) | **100% 脑补假机制（严禁保留）！** 原版空轨乱划早进 `[-100ms, -66.67ms)` **立即判 `FAST ATTACK` (`3`) 并消耗音符** (`0x00c3bf70 -> 0x00c3c510`)。这正是日本 Wiki 所称擦键必防的「巻き込み（早アタ）」。 |
| **Layer 2A (`active_hold_neighbor_mask16`)**：按着 Hold/Slide 时邻边 `±1` 轨屏蔽 `FAST ATTACK` | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L308-L310), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L710-L714), [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1760-L1769) | **100% 脑补假机制！** 原版与 Wiki 明确指出：按 Hold/Slide 时手指晃动或压到邻轨流过来的 Tap **本来就会触发巻き込み (`FAST ATTACK`)**，玩家必须靠立指或上下分割避免。 |
| **Layer 2B (`66.67ms` post-hit `±1` 邻轨早判 Attack 锁死)** | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L1151-L1170), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1038-L1051) | **非原版（尤其 `±1` 邻轨扩散错误）！** 原版没有运行时 `±1` 邻轨 4 帧冷却锁，而是完全由 `0x011f0cd0` 的静态精确轨交集 `CUT=1` + 同音符全宽 `MINIMALIZE=1` 处理。无轨道交集的相邻楼梯绝不屏蔽 `FAST ATTACK`。 |
| **同帧触发仲裁优先级 (`Pass 1 Exact -> Pass 2 ±1 Neighbor`)** | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L432-L581), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L723-L815) | **原版根本不存在 `Pass 2 (±1 邻轨宽容)`！** 原版 `NotesManager::updateJudge` (`0x00b444a1..0x00b4458f`) 的真实同帧仲裁是**逐轨最早目标帧唯一锁 (`earliestTargetFramePerLane[0..15]`)**（详下）。 |

### 2.3 原版同帧一触多键与优先级排序实锤（`NotesManager::updateJudge`, `0x00b444a1..0x00b4458f`）

原版每一帧判定分两趟扫描活动音符队列 (`[NotesManager + 0x2e8 .. +0x2ec]`)：
1. **第一趟（冻结每轨最早目标帧，`0x00b444d0..0x00b44564`）**:
   - 先将 `earliestTargetFramePerLane[0..15]` (`[NotesManager + 0x3c8]`) 全部置为 `-1` (`0xffffffff`)。
   - 对每颗活动地面头判音符调用 `NotesBase::updateActiveLaneTargets` (`0x00c3ec00`)：仅在音符精确覆盖轨道 `esi ∈ [startLane .. startLane + width - 1]` 且当前帧落入该轨裁剪后的 `[fast_mis, late_mis)` 时，写入 `int(note.targetFrame)`，并求全队列最小值：
     $$\text{earliestTargetFramePerLane}[\text{lane}] = \min_{N \text{ active on lane}} \lfloor N.\text{targetFrame} \rfloor$$
   - **关键细节**：该数组在第一趟结束后**整帧冻结，绝不在第二趟中途重算**！
2. **第二趟（执行音符判定，`0x00b44580..0x00b4458d` -> `NotesBase::judgeTap` `0x00c3f19b..0x00c3f1b3`）**:
   - 音符 `N` 在轨道 `esi` 上看到 `isLaneTrigger(esi, 0) == true` 时，必须满足 **`int(N.targetFrame) == earliestTargetFramePerLane[esi]`** (`0x00c3f1b0: cmp ecx, dword ptr [eax + 4*esi]; jne skip`) 才允许判定！
   - **直接推论**：
     - **严格的「同轨时间最早优先」**：同一帧内单个格子的 `Trigger` **绝不可能一穿二打中先后两颗不同时间的音符**（`t1 < t2` 时，`t2 != earliestTargetFramePerLane[esi]` 被 100% 拦截）。
     - **同刻重叠/多押以及 `Flick (CUT=0)` 共享规则**：若两颗音符目标帧完全相同 (`int(t1) == int(t2)`) 且轨道相邻或重叠（或与 `CUT=0` 的 `FlickNote` 同刻重叠，`FlickNote` 在 `0x00c446a9` 不检查 `earliestTargetFramePerLane` 也不消耗 `Trigger`），同一帧触发可同时命中同刻音符。

---

## 问题三：`GroundSliderEngine` 与真实 120Hz 电容手台逐项对比 + `JC 183 / J 77 / A 63 / M 5` 五因子量化拆解

### 3.1 [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart) 逐项机制与真实 120Hz 手台差异

| 模块 / 参数 | 现有代码位置与行为 | 真实 `837-15093-06` 120Hz 电容手台行为 | 偏差与影响评估 |
| :--- | :--- | :--- | :--- |
| **`rising` 边沿粒度（32 格 vs 16 轨）** | [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L267) (`slider_mask32 & !prev_slider`)；[judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L670-L678) & [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1692-L1698)（32 格上升沿按列两行取或进 `laneRisingMask16`） | `0x00c52440`: `laneTrigger[x] = cellTrigger[x, 0] \|\| cellTrigger[x, 1]` | **完全一致（100% 忠于原版）！** 保持 32 格独立上升沿按轨取或是支持原版「上下分割」的关键，切勿改成纯 16 轨上升沿！ |
| **`_bridgeSweepSlabSupercover` + `sweepGraceMs = 8.0ms`** | [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L376-L389), [L764-L813](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L764-L813)：单帧跨多格时将线段穿过的所有格子写入 `_cellGraceUntilMs = now + 8.0ms` | 真实手指有物理宽度（`1~2` 轨）且以有限手臂速度扫过电容板，120Hz (`8.33ms`) 逐帧依次激活途经格；手离开某格当帧立即归 `0` | **鼠标 1 帧甩过 10 轨（如 `lane 2 -> 12`）时**：同一帧内 `mask32` **同时点亮全部 `11` 轨**（若斜向跨过 `normY = 0.50` 行界还会点亮 `12~22` 个子格），单帧瞬间产生 **`10` 个 `laneRising` 位（斜跨行界时最高 `11` 个 `laneRising` / `12+` 个 `cellRising` 位）**！在触屏低帧率掉帧补桥时合理，但配合 `sweepGraceMs = 8ms` 会把 1 像素鼠标瞬移变成 11 轨同步大巴掌，并在我们的旧 Flick 逻辑里 1 帧瞬秒 Flick。 |
| **`releaseGraceMs = 7.0ms`** | [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L27), [L448-L456](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L448-L456)：离开格子或抬起后继续保持按下 `7.0ms` | 硬件无 `7ms` 离格保持（`[KEEP]` 的 `50/100/150ms` 断触宽容是在 `KeepChecker` 判定层算的，不是硬件粘滞） | `< 1F@120Hz (8.33ms)` 对纵连阻塞很小，但在高速扫掠时会让刚划过的多条轨道额外残留 1 帧按下态，放大 `prev_lane_mask16` 覆盖面。 |
| **`hysteresisMargin = 0.15` & `rowHysteresisMargin = 0.12`** | [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L23-L26), [L427-L445](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L427-L445)：进入新格立即触发，旧格在跨出边界 `0.15` 轨（竖滑 AirLock 时 `0.50` 轨）内保持双格同时 `occupiedMask` | 真实手指指腹跨在两块电容焊盘交界处（约 `±0.10~0.15` 轨物理搭界）确实会同时感应相邻两格 | `0.15` 轨水平迟滞模拟真实指腹跨缝物理搭界是合理的（防止压缝抖动断 Hold）；**但正因为跨缝会自然双格同亮，判定层绝对不能允许「单帧 `popCount >= 2` 直接完成 Flick」**，否则压缝单点就会秒判 Flick！ |
| **单轨内短促横划脉冲 (`dxLanes >= 0.45`, `rawVx > 0.8`)** | [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L390-L416)：未跨轨但单轨内位移 `>= 0.45` 轨时向邻格注入 `8ms` 脉冲 | **真实手台绝无此机制！** 真机单块焊盘内部没有亚像素 X 坐标，不跨入邻格（或滑出 `0`/`15` 边缘松开）绝不会点亮邻格 | **非原版辅助机制**：在单轨内小幅晃动鼠标也会凭空给邻轨造出一个 `rising` 上升沿，既能替 Flick 偷第 2 轨，又可能误触邻轨 Tap！在原版边缘 Flick (`lane 0` 或 `15`) 中，真机靠的是 `0x00c448db..0x00c44943` **滑出外侧边缘松手时质心跳至 `-0.5` / `16.5`** 的原版边缘逃逸算法，而非伪造内侧邻轨脉冲！ |

### 3.2 `Oshama Scramble! ULT 15.0` 前 `328` 颗物量构成与 7 级受控消融实验

通过直接挂载 `chuni_core.dll` 解析 [0333_04.c2s](file:///E:/Game/mate/data/A000/music/music0333/0333_04.c2s)，前 `328` 颗判定单元（`0.00s .. 22.58s`）的精确构成为：
- **Air 系单元 (`55` 颗, `16.8%`)**: `AirAction 18` + `AirUp 16` + `AirDown 11` + `AirCrush 7` + `AirHoldTick 3`
- **黄键 `ExTap` (`17` 颗, `5.2%`)**: `CHR 15` + `HXD 头 2`（`±100ms` 纯 `JC` 窗，零 `FAST`/`LATE`）
- **半屏宽巨型 `Flick` (`24` 颗, `7.3%`)**: 开局连续 `width = 8` 半屏宽 Flick（`±83.33ms` 宽 `JC` 窗）
- **持续 `HoldTick` / `SlideTick` (`10` 颗, `3.0%`)**: `HoldTick 5` + `SlideTick 5`
- **标准 `[TAP.EASY]` 头判 (`222` 颗, `67.7%`)**: `Tap 178` + `HoldHead 37` + `SlideHead 7`（其中 **`85` 颗**在原版 `0x011f0cd0` 中具有真实同轨重叠 `CUT/MINIMALIZE` 早判收缩）

> [!NOTE]
> **为什么用户截图会出现 `FAST 172 + LATE 79 = 251 > J 77 + A 63 = 140`（多出 `111` 次 FAST/LATE）？**
> `328` 颗总判定减去 `5` 颗 `MISS` = `323` 颗命中；`323 - 251 = 72` 颗零偏移命中——恰好等于 **`55 (Air) + 17 (ExTap) = 72`**！其余 `183 - 72 = 111` 颗地面 `JUSTICE CRITICAL` 因为用户运行的是 **`RELEASE/ChuniMate-Windows-x64/` 下 `21:26/21:28` 旧版构建**（尚未打入 `P1-6` `±16.667ms JHV` 死区修复，仍用 `±1.0ms` 死区），全部被误计入了 `FAST` / `LATE`！这一算术恒等式 100% 锁定了用户运行的确系未更新的旧版 Release 构建。

我们对同一条单鼠标按住来回乱划轨迹（`3.7 Hz` 往返扫频，带自然微幅呼吸调频以防锁死 190 BPM 相位）在前 `328` 颗物量上运行了 **7 级受控消融仿真**：

| 实验组 | 引擎配置 | `JC` | `J` | `A` | `M` | `FAST` | `LATE` | 核心归因解读 |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **0. 用户实测** | 旧版 Windows Release 实机单鼠标乱划 + `AUTO AIR` | **183** | **77** | **63** | **5** | **172** | **79** | 用户上报基准 (`TOT = 328`) |
| **A. 旧版全还原** | 旧 `21:28` 构建 (`150ms holdGrace` + `±1ms JHV` + `Layer 2A/2B` + `tol=1` + `Supercover` + `AutoAir`) | **166~183** | **77~100** | **58~63** | **4~5** | **169~172** | **52~79** | 完全复现极低 MISS (`4~5`)、低 ATTACK (`~60`) 与畸高 `FAST+LATE` (`221~251`) |
| **B. 当前 `23:18` 源码** | 修完 18 项 Bug（`±16.67ms JHV`、`16.67ms` 颤抖桥），但仍保留 `Layer 2A/2B` + `tol=1` + `slideOver` | **164** | **102** | **58** | **4** | **148** | **39** | 修完 `P1-6 JHV` 后虚高 `FAST+LATE` 下降 `-34`，`150ms` 假按住消失减少虚高 `JC` |
| **C. 消融因子 ④** | 在 B 基础上**删除自造 `Layer 2A (prev_adj)` 与 `Layer 2B (66.67ms)`** | **159** | **84** | **83 (+25!)** | **2** | **159** | **34** | **实锤！删掉自造 Layer 2A 后，空轨乱擦立刻恢复原版「巻き込み」，`ATTACK` 暴增 `+43%` (`58 -> 83`)，`JC+J` 减少 `-23`！** |
| **D. 消融非原版框** | 在 C 基础上**删除 `tol=1 (±1 轨外扩)` 与静止 `ExTap/SlideHead slideOver`** | **158** | **95** | **72** | **3** | **149** | **44** | 命中框缩回精确轨宽，边缘偷判消失 |
| **E. 100% 原版 `chusanApp.exe`** | **原版 120Hz 逻辑** (`tol=0`, 仅 `SLIDE.01..03 +0.9`, 跨帧质心 `Flick`, `CUT+MINIMALIZE`, `AutoAir ON`) | **163** | **79** | **74** | **12** | **143** | **37** | **原版街机物理基线**：`MISS` 升至 `12`（涨 `2.4x`），`ATTACK` 高达 `74`（A/AA 废分），`JC` 比用户实测低 `-20` |
| **F. 消融因子 ③** | 原版 `chusanApp.exe` + **60Hz 裸鼠标点瞬移（关 `Supercover` / 关 `Grace`）** | **167** | **87** | **61** | **13** | **129** | **45** | 关掉 `Supercover` 后 60Hz 鼠标跨轨漏扫使早卷入 `FAST ATTACK` 反而变少，但高速段会漏键 |
| **G. 消融因子 ②** | 原版 `chusanApp.exe` @ 120Hz 连续擦台 + **关闭 `AUTO AIR`** | **108 (-55!)** | **79** | **74** | **67 (+55!)** | **143** | **37** | **真机无 `AUTO AIR` 单手擦台**：`55` 颗 Air 全漏，`MISS = 67`，`JC` 跌至 `108` (`32.9%`)，直接关门失败！ |

### 3.3 五大贡献因素定量拆解汇总（对用户 `JC 183 / J 77 / A 63 / M 5 / FAST 172 / LATE 79` 的精确贡献）

1. **① 旧 `.exe` / `.dll` 未打包 `23:10–23:18` 的 18 项修复**:
   - 贡献了 **`+60 ~ +75` 次虚假 `FAST` / `LATE` 计数**（`±1.0ms` 死区 Bug 把 `111` 颗 `JC` 算进 `FAST/LATE`），并通过 `P0-4` (`150ms` 假按住桥接) 多送了 **`+4 ~ +8` 颗 `JC`**、少判了 **`-2 ~ -4` 颗 `MISS`**。
2. **② `AUTO AIR` 开启**:
   - 直接无条件贡献了 **`+55` 颗 `JUSTICE CRITICAL`**（占全部 `183` 颗 `JC` 的 **`30.1%`**！）并消除了 **`-55` 颗 `MISS`**。
3. **③ `GroundSliderEngine` (`Supercover` + `8ms sweepGrace` + `7ms releaseGrace` + 单轨短划脉冲) + 单帧双轨 Flick 捷径**:
   - 使 60Hz 零宽度鼠标具备无断点的全轨扫掠能力，单帧 10 轨甩动同步点亮 11 轨并 1 帧秒过 Flick，贡献约 **`+5 ~ +8` 颗 `JC`**、消除 **`-3 ~ -5` 颗折返/Flick 漏判**。
4. **④ `filter_fast_attack_protected_bits` Layer 2A (`prev_adj_lane_mask16`) 屏蔽 `FAST ATTACK`**:
   - **乱划不爆绿（Attack 偏少、JC/J 偏高）的头号软件元凶**——为连续扫掠屏蔽了约 **`20 ~ 25` 颗本该必出的 `FAST ATTACK`（巻き込み）**，让它们延后到下一趟扫掠转化成了 **`+8 ~ +12` 颗 `JC`** 与 **`+12 ~ +15` 颗 `J`**！
5. **⑤ 原版街机自身 32 格「擦键（こすり）」与宽窗口固有物理占比**:
   - 在开启 `AUTO AIR` 前提下，原版街机物理机制本身就足以在 `Oshama Scramble! ULT` 前 `328` 物量中擦出约 **`~108` 颗地面 `JC`**（`17 ExTap + ~21 巨型 Flick + ~7 Tick + ~63 红 Tap`）+ **`55` 颗 `AutoAir JC` = `~163 JC`** 及仅 **`~12` 颗 `MISS`**，但代价是 **`~74` 颗 `ATTACK`**。

---

## 问题四：`fix-scrub-exploit` 紧急叫停前脏文件核查与当前构建产物状态

我们对全部 4 个核心源文件及编译产物目录进行了严格只读时间戳与内容核查（`fix-scrub-exploit` 于 `#189` `2026-12-16 23:56:20` 派发并随即被叫停）：

| 文件路径 | 字节大小 | 最后修改时间 (`LastWriteTime`) | 总行数 | 核查结论 |
| :--- | ---: | :--- | ---: | :--- |
| [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs) | `73,975` B | `2026/12/16 23:10:37` | `1,857` 行 | **100% 干净未被 `#189` 触碰**（停留在 `#172` 状态） |
| [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart) | `93,494` B | `2026/12/16 23:14:12` | `2,511` 行 | **100% 干净未被 `#189` 触碰**（停留在 `#170` 状态） |
| [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart) | `78,931` B | `2026/12/16 23:18:06` | `2,332` 行 | **100% 干净未被 `#189` 触碰**（停留在 `#170` 状态） |
| [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart) | `31,088` B | `2026/12/16 19:53:51` | `892` 行 | **100% 干净未被 `#189` 触碰** |
| [dist/win-x64/chuni_core.dll](file:///E:/ChuniPort/dist/win-x64/chuni_core.dll) | `8,792,576` B | `2026/12/16 23:15:41` | — | `#174` 编译的新 Rust DLL（已拷入 `windows/native/`） |
| [RELEASE/.../chuniport_mobile.exe](file:///E:/ChuniPort/RELEASE/ChuniMate-Windows-x64/chuniport_mobile.exe) | `138,752` B | **`2026/12/16 19:11:53`** | — | **过期旧产物！** 尚未执行 `flutter build windows` 重新打包 |
| [RELEASE/.../chuni_core.dll](file:///E:/ChuniPort/RELEASE/ChuniMate-Windows-x64/chuni_core.dll) | `8,775,680` B | **`2026/12/16 21:26:47`** | — | **过期旧 DLL！** 缺失 `#170/#172` 的全部 18 项修复 |

---

## 问题五：100% 忠于原版街机实锤证据的精确修改建议清单

### Part A：必须修复的「与原版 `chusanApp.exe` 不符」的偏差 / Bug

1. **【P0 — 彻底删除自造的 Layer 2A (`prev_adj_lane_mask16` / `active_hold_neighbor_mask16`) 与 Layer 2B (`66.67ms` `±1` 邻轨锁)，替换为 100% 原版 `CUT = 1` + `MINIMALIZE = 1` + `FAST_FIX = -2.0` 静态逐轨裁剪】**
   - **原版实锤出处**: `chusanApp.exe` `0x00b4357a..0x00b4372a`、`0x011f0cd0..0x011f11eb`、`0x00c3cc69..0x00c3cd56`；[JudgeTiming.ini](file:///E:/Game/mate/bin/JudgeTiming.ini#L4-L66) (`[TAP.*] CUT=1, MINIMALIZE=1, FAST_FIX=-2.0, LATE_FIX=+2.0`；`[EXT.*] CUT=1, MINIMALIZE=0`；`[FLICK.*] CUT=0, MINIMALIZE=0`)；CHUNITHM 日文 Wiki「巻き込み / 早アタ」词条。
   - **精确修改要求**:
     - 在 [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L1132-L1174)、[judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1022-L1087)、[hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1270-L1292) 中**移除 `prev_adj_lane_mask16`、`active_hold_neighbor_mask16` 与 `POST_HIT_EARLY_ATTACK_LOCKOUT_MS (66.67ms)`**。
     - 在 Session 初始化阶段预计算每颗 `CUT=1` 音符（`TapHead`, `ExTapHead`, `HoldHead`, `SlideHead`, `ExSlideHead`）的 16 轨独立 `[fast_atk[l], fast_jus[l], fast_jcr[l], late_jcr[l], late_jus[l], late_atk[l]]`：
       1. 仅对 `0 < t2 - t1 < 200.0ms` 且**精确轨道有交集** (`max(l1, l2) <= min(l1+w1-1, l2+w2-1)`, `tol = 0`) 的音符对，在交集轨 `l` 上记录 `halfDt = 0.5 * (t2 - t1)`。
       2. 对 `MINIMALIZE = 1` 的非 Ex 音符，若任一覆盖轨被裁剪，将 `max(33.333ms, minPrevCut)`（与 `max(33.333ms, minNextCut)`）传播到该音符全部覆盖轨。
       3. 按 `clampFast[l] = min(-prevCut[l], FAST_FIX)`（非 Ex 为 `-33.333ms`，Ex 为 `-100.0ms`）与 `clampLate[l] = max(+nextCut[l], LATE_FIX)` 钳制逐轨窗口。**空轨乱划与无交集楼梯必须 100% 原样触发 `FAST ATTACK`！**

2. **【P0 — 校准地面音符水平判定宽度：`Tap` / `ExTap` / `Hold` / `SlideHead` 默认 `tol = 0`（精确谱面轨宽），仅 `SLIDE.01..03` 持续体加 `+0.9` 轨、`FLICK` 第二阶段加 `+2` 轨】**
   - **原版实锤出处**: `chusanApp.exe` `NotesBase::init` (`0x00c413b1..0x00c413cd`: `judgeStartLane = startLane`, `judgeWidth = width`)、`HoldNote::update` (`0x00c4de91..0x00c4dea9`)、`FlickNote::judgeFlick` Stage 1 (`0x00c4465f..0x00c44696` 精确轨宽) vs Stage 2 (`0x00c44270`, `0x00c44772` `WIDTH = w + 2`)；[JudgeTiming.ini](file:///E:/Game/mate/bin/JudgeTiming.ini#L232-L418) (`[SLIDE.01..03] WIDTH = 1.9 / 2.9 / 3.9`, `[SLIDE.04..16] WIDTH = 4.0..16.0`)。
   - **精确修改要求**:
     - 将 [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L112) 与 [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L368-L371) 的默认 `laneToleranceHalfUnits` 从 `1` 改为 **`0`**，移除 `DartJudgeSession` / `ChartAwareNativeJudgeSession` 中对 `Tap`、`ExTap`、`Hold`、`SlideHead` 的 `expand: 1` 邻轨兜底（仅可在用户显式开启移动端小屏辅助选项时可选启用，街机原版默认必须为 `0`）。
     - `SlideTick` / `Slide` 持续体按 `JudgeTiming.ini`：当 `width <= 3` 时水平判定区间左右各扩 `+0.45` 轨（总宽 `+0.9`），`width >= 4` 时精确等于 `[lane, lane + width)`。

3. **【P0 — 移除 `ExTap` 与非中继 `SlideHead` 的静止无上升沿白嫖（`slide_over_hit` / `active_on_time`）】**
   - **原版实锤出处**: `CharaTapNote` `vtable = 0x01915310` (`0x00c416a6 -> 0x00c3f0a0`) 与 `SlideNote::updateHead` (`0x00c32c74 -> 0x00c3f0a0`) 均只认 `GDM::isLaneTrigger(x, 0)` (`0x00c52090`)。
   - **精确修改要求**:
     - 移除 [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L601-L605) / [L738-L743](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L738-L743)、[judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1243-L1257)、[hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1662-L1669) 中无需上升沿即可触发 `ExTap` 与独立 `SlideHead` (`SLD`/`SXD`) 的 `isLaneOn` 分支（注：确保 `.c2s` 中继滑条段 `SLC`/`SXC` 保持合并为同一条 Slide 路径而不生成独立 Head 即可；跨格擦入 `ExTap`/`SlideHead` 本来就会产生 `laneTrigger` 上升沿，因此正常擦黄键手感 100% 不受影响，只会堵住「按死不动自动吃黄键」的假机制！）。

4. **【P1 — 对齐原版 `NotesManager` 同帧 `earliestTargetFramePerLane[0..15]` 仲裁与 `FlickNote` 跨帧质心位移规则】**
   - **原版实锤出处**: `NotesManager::updateJudge` (`0x00b444a1..0x00b4458f`, `0x00c3f19b..0x00c3f1b3`)；`FlickNote::judgeFlick` (`0x00c44650..0x00c44b90`, `[FLICK.01..16] SLIDE = 1.0`, `[FLICK.TAP] LATE_SLIDE = 9.0`)。
   - **精确修改要求**:
     - 每帧开始先按音符在各覆盖轨的裁剪后有效窗计算 `earliest_target_ms_per_lane[0..15]` 并整帧冻结，确保同帧一轨触发严格归属时间最早的音符（同刻多押 `|t1 - t2| <= 1ms` 可共享，`Flick` `CUT=0` 不抢占 Tap 的 `Trigger`）。
     - `FlickNote` 移除「单帧 `popCount >= 2` 直接秒判 `JC`」([session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L639), [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1435-L1442))：Stage 1 要求在精确轨 `[lane..lane+w-1]` 的 `±6F (±100ms)` 内命中 `laneTrigger`（或滑入触发）；Stage 2 要求在 `[lane-1..lane+w]` 范围内**跨帧**触控质心（含 `lane 0 -> -0.5` 与 `lane 15 -> 16.5` 外边缘滑出逃逸）累计位移 `>= 1.0` 轨，若到 `+9.0F (+150ms)` 仍未滑够 `1.0` 轨则降级为 `LATE ATTACK`。

5. **【P1 — 收敛 `GroundSliderEngine` 中的非原版邻轨伪脉冲与跨轨同时保持时长，并重新打包 `RELEASE/ChuniMate-Windows-x64/`】**
   - **原版实锤出处**: `GameDeviceManager::update` (`0x00c52270`)；[ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L390-L416), [L764-L813](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L764-L813)。
   - **精确修改要求**:
     - **移除 [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L390-L416) 的「单轨内 `dxLanes >= 0.45` 伪造邻轨脉冲」**（实现原版 `FlickNote` 的 `-0.5 / 16.5` 边缘滑出质心逃逸后，边缘 1~2 轨 Flick 无需伪造邻轨脉冲即可丝滑触发，且彻底杜绝单轨微晃误触邻轨 Tap！）。
     - `Supercover` 跨轨插值在 60Hz 触屏/鼠标下**必须保留**（否则快速划过会因帧率欠采样漏掉中间轨），但中间过渡格（非终点当前停留格）只应作为 **1 帧瞬态脉冲（下一 `step` 立即释放，不叠加额外保持）**，避免单帧甩鼠标把 10 条轨道长时间同时按死。
     - 完成上述代码修改后，必须重新编译 `chuni_core.dll` **并执行 `flutter build windows --release` 同步更新 `RELEASE/ChuniMate-Windows-x64/`**，替换掉 `19:11 / 21:26` 的过期二进制！

---

### Part B：原版街机本来就是如此、严禁乱改破坏手感的真实机制（Do NOT Touch!）

> [!CAUTION]
> 以下 5 条机制经 `chusanApp.exe` 汇编 100% 证实属于 **SEGA 原版街机核心物理设计**，后续任何修复工作**绝对禁止破坏**：
> 1. **严禁禁止「按住手指跨格滑入产生 `Trigger` 上升沿」**：`cell (x1, y1) -> cell (x2, y2)` 触发 `laneTrigger[x2] = 1` 是原版 **こすり / タプスラ（擦楼梯）** 的根基，红 Tap、`ExTap`、`Hold` 头、`Slide` 头、`Flick` 都必须能被跨格滑入正常触发。
> 2. **严禁把 `32 格上升沿按列取或` 退化成 `纯 16 轨上升沿`**：`laneTrigger[x] = cellTrigger[x, 0] || cellTrigger[x, 1]` (`0x00c52440`) 是原版 **上下分割（下段按 Hold、上段拍/擦同轨 Tap）** 的唯一硬件机制，必须 100% 保留。
> 3. **严禁给单指针每帧最多触发音符数加人为上限（如“一帧最多触发 1 颗 Tap”）**：原版同帧跨多轨扫掠或多指和弦在每条有 `laneTrigger` 的轨道上独立按 `earliestTargetFramePerLane[lane]` 判定，没有任何跨轨数量封顶。
> 4. **严禁缩小 `[TAP.EASY]` (`±33.33 / ±66.67 / ±100.0 ms`, `JHV ±16.67 ms`)、`[EXT.EASY]` (`±100.0 ms` 纯 JC)、`[FLICK.SLASH]` (`±83.33 / ±166.67 ms`) 或 `[KEEP]` (`-8.33ms` 偏移, `50/100/150 ms`) 的原版时间窗口**。
> 5. **严禁把「空轨乱擦很少出 MISS（而是出大量 FAST ATTACK）」当成 Bug 去强行改成 MISS**：原版 `[TAP.EASY]` 中 `FAST_MIS == FAST_ATK == -6.0F (-100ms)`，早于 `-100ms` 忽略、落入 `[-100ms, -66.67ms)` 判 `FAST ATTACK` 就是 100% 原版街机行为！
