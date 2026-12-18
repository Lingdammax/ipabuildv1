# CHUNITHM `.c2s` Timeline, Spatial Judgement, Scoring & Rating Mathematical Specification

> **Status**: Frozen Normative Spec (`M2/M3` reference for `chuni-chart` & `chuni-session`)  
> **Corpus Scope**: Verified against 100% of merged enabled charts (`8,176` enabled / `8,205` total `.c2s`, v1.00.14 ~ v1.15.00, `RESOLUTION = 384`) and `JudgeTiming.ini` (51 raw sections / 50 unique after `[MINE]` merge).  
> **Clean-Room Rule**: Derived strictly from plaintext `.c2s` headers/bodies/footers (`T_*`), `Music.xml`, and `JudgeTiming.ini`.

---

## 1. `.c2s` Full Opcode Catalog & Dual-View Timeline Integration

### 1.1 Header & Footer Directives

- **Header (`13` directives + `MUSICID` alias)**:
  - `VERSION <editor_ver> <format_ver>`
  - `MUSIC <id>` (alias `MUSICID`), `SEQUENCEID <seq>`, `DIFFICULT <str>`, `LEVEL <f64>`, `CREATOR <utf8_or_sjis_str>`, `TUTORIAL <0|1>`
  - `RESOLUTION <R>` — canonical ticks per fixed grid bar (`R = 384` across all 8,205 corpus files; $1\text{ quarter beat} = R / 4 = 96\text{ ticks}$).
  - `BPM_DEF <init_bpm> <base_bpm> <max_bpm> <min_bpm>` — `init_bpm` (`bpm_def[0]`) is fallback at tick `0` if `BPM 0 0` is omitted.
  - `MET_DEF <den> <num>` — default time signature at tick `0` (e.g. `MET_DEF 4 4`).
  - `CLK_DEF <ticks>` — default intro click interval (typically `384` or `0`).
  - `PROGJUDGE_BPM <f64>` (default `240.000`), `PROGJUDGE_AER <f64>` (default `0.999`).
- **Footer (`T_*` compiler audit invariants)**:
  - Record/Note/Unit counts: `T_REC_*`, `T_NOTE_*`, `T_NUM_*`, `T_CHRTYPE_*`.
  - Judge unit counts:
    $$\text{T\_JUDGE\_TAP} = \text{T\_NUM\_TAP} + \text{T\_NUM\_CHR} + \text{T\_NUM\_MNE}$$
    $$\text{T\_JUDGE\_ALL} = \text{T\_JUDGE\_TAP} + \text{T\_JUDGE\_HLD} + \text{T\_JUDGE\_SLD} + \text{T\_JUDGE\_AIR} + \text{T\_JUDGE\_FLK} = \sum_{b=0}^{19} \text{T\_PROG}_{5b}$$
    *(Note: Official `.c2s` `T_JUDGE_TAP` and `T_JUDGE_ALL` include `MNE` mines with unit count `1`; `T_LEN_HLD/SLD/AHD/ALL` report cumulative hold durations in integer milliseconds.)*
  - Boundary timestamps: `T_FIRST_RES`, `T_FINAL_RES` (ticks); `T_FIRST_MSEC = floor(time_ms(T_FIRST_RES))`, `T_FINAL_MSEC = floor(time_ms(T_FINAL_RES))`.

### 1.2 Complete Body Opcode Catalog (31 Corpus Opcodes + Legacy Aliases)

All event positions `(bar, tick)` satisfy $0 \le \text{lane} < 16$, $1 \le \text{width} \le 16$, $\text{lane} + \text{width} \le 16$. Under horizontal mirror (`ChartCompileOpts::mirror = true`), $\text{lane}' = 16 - \text{lane} - \text{width}$ and directional tags flip (`L <-> R`, `AUL <-> AUR`, `ADL <-> ADR`, `LC <-> RC`, `LS <-> RS`).

| Category | Opcode (Aliases) | Columns & Syntax (Tab-Separated) | Semantics & Dual-View Role |
| :--- | :--- | :--- | :--- |
| **Tempo / Meter** | `BPM` | `BPM <bar> <tick> <bpm>` (4) | Instantaneous tempo change ($\text{bpm} > 0$) for Judge & Render views. |
| | `MET` | `MET <bar> <tick> <den> <num>` (5) | **Note col3=`den`, col4=`num`** (e.g. `MET 116 0 16 69` = 69/16; `MET 133 176 4 0` suppresses barlines). |
| | `CLK` | `CLK <bar> <tick>` (3) | Metronome click SFX marker; 0 judge units. |
| **Visual Scroll** | `SFL` | `SFL <bar> <tick> <dur> <speed>` (5) | Global visual scroll multiplier over $[t, t+\text{dur})$. |
| | `SLP` | `SLP <bar> <tick> <dur> <speed> <grp>` (6) | Per-group (`grp`) visual scroll multiplier over $[t, t+\text{dur})$. |
| | `SLA` | `SLA <bar> <tick> <lane> <w> <dur> <grp>` (7) | Binds lanes $[\text{lane}, \text{lane}+w)$ during $[t, t+\text{dur})$ to `SLP` group `grp`. |
| | `DCM` (`DCS`) | `DCM <bar> <tick> <dur> <speed>` (5) | Per-note / per-vertex Donkama scroll multiplier over half-open $[t, t+\text{dur})$; **never alters the global `SFL`/`SLP` timeline integral**. |
| | `STP` | `STP <bar> <tick> <dur>` (4) | Visual scroll freeze ($\text{speed} = 0$) over $[t, t+\text{dur})$; **never pauses audio/judge time**. |
| **Ground Tap** | `TAP` | `TAP <bar> <tick> <lane> <w>` (5) | Normal Tap (`NoteKind::Tap`). |
| | `CHR` (`XTP`,`XTR`) | `CHR <bar> <tick> <lane> <w> [eff]` (5~6) | ExTap (`NoteKind::ExTap`, `eff` $\in \{\text{UP,DW,CE,RC,LC,RS,LS,BS}\}$); any non-Miss hit $\to$ `JCR`. |
| | `FLK` | `FLK <bar> <tick> <lane> <w> <dir>` (6) | Flick (`NoteKind::Flick`, `dir` $\in \{\text{L,R,U,A}\}$). |
| | `MNE` | `MNE <bar> <tick> <lane> <w>` (5) | Mine / Damage note (`NoteKind::Mine`); untouched past late bound $\to$ `JCR`, touched $\to$ `Miss`. |
| **Ground Long** | `HLD` | `HLD <bar> <tick> <lane> <w> <dur>` (6) | Hold (`NoteKind::Hold`); head judged as `Tap`. |
| | `HXD` | `HXD <bar> <tick> <lane> <w> <dur> [eff]` (6~7) | ExHold (`NoteKind::Hold` w/ ExTap golden head). |
| | `SLD` | `SLD <bar> <tick> <l0> <w0> <dur> <l1> <w1> [nxt] [eff]` (7~9) | Straight Slide segment (`is_curve = false`). |
| | `SLC` | `SLC <bar> <tick> <l0> <w0> <dur> <l1> <w1> [nxt] [eff]` (7~9) | Curved Slide relay segment (`is_curve = true`). |
| | `SXD` | `SXD <bar> <tick> <l0> <w0> <dur> <l1> <w1> <nxt> [eff]` (8~10) | ExSlide straight segment (head judged as `ExTap`). |
| | `SXC` | `SXC <bar> <tick> <l0> <w0> <dur> <l1> <w1> <nxt> [eff] [p]` (8~10) | ExSlide curved relay segment (head judged as `ExTap`, `is_curve = true`). |
| **Air Instant** | `AIR` (`AUP`) | `AIR <bar> <tick> <lane> <w> <p_op> [col]` (6~7) | Vertical upward Air (`NoteKind::AirUp`), attached to ground parent at same `(t, lane, w)`. |
| | `ADW` | `ADW <bar> <tick> <lane> <w> <p_op> [col]` (6~7) | Vertical downward Air (`NoteKind::AirDown`). |
| | `AUL` / `AUR` | `AUL\|AUR <bar> <tick> <lane> <w> <p_op> [col]` (6~7) | Diagonal upward Air (`AirUpLeft` / `AirUpRight`). |
| | `ADL` / `ADR` | `ADL\|ADR <bar> <tick> <lane> <w> <p_op> [col]` (6~7) | Diagonal downward Air (`AirDownLeft` / `AirDownRight`). |
| **Air Long/3D** | `AHD` | `AHD <bar> <tick> <lane> <w> <p_op> <dur> [col]` (7~8*) | Vertical Air-Hold (`NoteKind::AirHold`; *6-col legacy omits `p_op`). |
| | `AHX` | `AHX <bar> <tick> <lane> <w> <p_op> <dur> <col>` (8) | Colored/Ex vertical Air-Hold (`NoteKind::AirHold`). |
| | `ASD` | `ASD <bar> <tick> <l0> <w0> <p_op> <h0> <dur> <l1> <w1> <h1> <col>` (12) | Straight 3D Air-Slide segment (`is_curve = false`, chains with `AHD`/`AHX`/`ASD`/`ASC`). |
| | `ASC` | `ASC <bar> <tick> <l0> <w0> <p_op> <h0> <dur> <l1> <w1> <h1> <col>` (12) | Curved 3D Air-Slide segment (`is_curve = true`). |
| | `ALD` (`ACR`) | `ALD <bar> <tick> <l0> <w0> <dens> <h0> <dur> <l1> <w1> <h1> [col]...` (11~13) | 3D Air-Crush / Air-Trace (`NoteKind::AirCrush`); judge tick interval = `dens` ($\text{dens} \le 0 \implies$ visual-only, 0 judge units). |
| | *(Alias)* `AAC` | `AAC <bar> <tick> <lane> <w> [h]` (5~6) | Explicit standalone `NoteKind::AirAction` (legacy/custom charts). |

### 1.3 Coordinate Grid, Variable `MET` Barlines & Piecewise `BPM` Millisecond Integral

1. **Serialized `.c2s` Grid Coordinate**:
   Every `(bar, tick)` in serialized `.c2s` files uses fixed `RESOLUTION`-tick indexing (verified against `T_FINAL_RES` across `0428_04.c2s` with 38 `MET` changes and `8206_05.c2s` with `69/16` & `10/4` `MET` changes):
   $$t = \text{abs\_tick}(\text{bar}, \text{tick}) = \text{bar} \cdot R + \text{tick}, \quad R = \text{RESOLUTION} = 384$$
2. **Multi-Segment `MET` Musical Barline Formula**:
   Given sorted, same-tick-deduplicated `MET` segments $\{(t_m, \text{den}_m, \text{num}_m)\}_{m=0}^{M-1}$ with $t_0 = 0$:
   - Musical measure length in segment $m$:
     $$L_m = \begin{cases} \text{None (barlines suppressed)}, & \text{num}_m = 0 \lor \text{den}_m = 0 \\ \operatorname{round}\!\left(R \cdot \dfrac{\text{num}_m}{\text{den}_m}\right), & \text{otherwise} \end{cases}$$
   - Barlines within $[t_m, t_{m+1})$ occur at $t = t_m + j \cdot L_m$ ($j = 0, 1, 2, \dots$ while $t < t_{m+1}$).
   - *(External variable-meter authoring import only)*: If an external source indexes measures by true musical measure $k$ of signature $(\text{num}_j, \text{den}_j)$, cumulative tick is $T(k) = \sum_{j=0}^{k-1} R \cdot \frac{\text{num}_j}{\text{den}_j} + \text{local\_tick}$. **Never apply this variable sum to native `.c2s` `(bar, tick)` pairs.**
3. **Multi-Segment `BPM` Exact Millisecond Integral (Judge View)**:
   Let quarter-note resolution be $Q = R / 4 = 96$. Given sorted, deduplicated `BPM` segments $\{(t_k, B_k)\}_{k=0}^{K-1}$ ($t_0 = 0$, $B_k > 0$):
   $$T_{\text{ms}}(t_0) = 0, \qquad T_{\text{ms}}(t_k) = \sum_{i=0}^{k-1} (t_{i+1} - t_i) \cdot \frac{60,000}{B_i \cdot Q} = \sum_{i=0}^{k-1} (t_{i+1} - t_i) \cdot \frac{240,000}{B_i \cdot R}$$
   *(Accumulate segment anchors $T_{\text{ms}}(t_k)$ in `f64` using Neumaier compensated summation for zero drift across $150+$ BPM changes.)*  
   For any tick $t \ge 0$, let $k = \max \{i \mid t_i \le t\}$:
   $$\text{time\_ms}(t) = T_{\text{ms}}(t_k) + (t - t_k) \cdot \frac{60,000}{B_k \cdot Q} + \text{offset\_ms}$$
   Inverse mapping for $\tau = \text{time\_ms} - \text{offset\_ms}$ with $k = \max \{i \mid T_{\text{ms}}(t_i) \le \tau\}$:
   $$t(\tau) = t_k + (\tau - T_{\text{ms}}(t_k)) \cdot \frac{B_k \cdot Q}{60,000}$$
4. **Visual Scroll Displacement Integral (Render View Only — `SFL`/`SLP`/`SLA`/`DCM`/`STP` Invariance)**:
   Visual modifiers **must never** alter `time_ms(t)` or `judge_ticks_ms`. Each note / path control point $p$ resolves its pre-mirror `SLA` group $g_p \in \mathbb{Z}_{\ge 0}$ (`0` = main highway; `>= 1` via full-containment `SLA` over half-open $[t, t+\text{dur})$) and its per-vertex Donkama multiplier $s_p$ (`DCM`/`DCS` over half-open $[t, t+\text{dur})$, default $1.0$). Each group $g$ integrates strictly its own `speed_events` (`SFL`/`STP` on group `0`, `SLP` on group `grp`; unlisted groups integrate at identity $1.0\times$ without falling back to group `0`):
   $$Y_g(\tau) = \int_{0}^{\tau} v_g(u)\,du, \qquad \Delta Y_p(\tau_{\text{now}}) = \text{HiSpeed} \cdot s_p \cdot \left(Y_{g_p}(\tau_p) - Y_{g_p}(\tau_{\text{now}})\right)$$
   Because $\Delta Y_p(\tau_p) = 0$ regardless of $g_p$ or $s_p$, every note reaches the judgment line at its exact audio timestamp $\tau_p$.

### 1.4 Chained Slide & 3D Air-Slide Path Interpolation (`SLD`/`SLC`/`SXD`/`SXC` & `ASD`/`ASC`)

1. **Chain Assembly**: Consecutive segments where `seg[i+1].start_tick == seg[i].end_tick` and `(start_lane, start_width)` (plus `start_height` for Air-Slide) match `seg[i]`'s end endpoint merge into a single `NoteEvent` with knots $K_0, K_1, \dots, K_S$ ($K_0 = \text{seg}_0.\text{start}$, $K_{i+1} = \text{seg}_i.\text{end}$). Duplicate overlapping chains at identical coordinates maintain FIFO queue pairing.
2. **Straight Segments (`SLD`, `SXD`, `ASD`)**: Piecewise linear in tick/time between $K_i$ and $K_{i+1}$.
3. **Curved Segments (`SLC`, `SXC`, `ASC`)**: Subdivide each segment $i \in [0, S-1]$ into $M = \text{curve\_subdivisions}$ ($\ge 1$, default `8`) sub-steps $u = m / M$ ($m = 1 \dots M$) at tick $t(u) = \operatorname{round}(t_i + u(t_{i+1} - t_i))$ using **1D Catmull-Rom spline** independently on `lane` (clamped to $[0, 16]$), `width` (clamped to $[1, 16]$), and `height` (clamped to $\ge 0$):
   $$P_1 = K_i,\quad P_2 = K_{i+1},\quad P_0 = \begin{cases} K_{i-1}, & i > 0 \\ K_0, & i = 0 \end{cases},\quad P_3 = \begin{cases} K_{i+2}, & i + 2 \le S \\ K_S, & i + 2 > S \end{cases}$$
   $$\operatorname{CR}(P_0, P_1, P_2, P_3, u) = \tfrac{1}{2}\Big(2P_1 + (-P_0 + P_2)u + (2P_0 - 5P_1 + 4P_2 - P_3)u^2 + (-P_0 + 3P_1 - 3P_2 + P_3)u^3\Big)$$
4. **Runtime Spatial Lookup (`interpolate_path`)**: At timestamp $\tau \in [\tau_{\text{start}}, \tau_{\text{end}}]$, binary-search adjacent `PathControlPoint`s $(p_a, p_b)$ with $p_a.\text{time\_ms} \le \tau \le p_b.\text{time\_ms}$, $\alpha = \frac{\tau - p_a.\text{time\_ms}}{p_b.\text{time\_ms} - p_a.\text{time\_ms}} \in [0, 1]$, returning $\big(p_a.\text{lane} + \alpha(p_b.\text{lane} - p_a.\text{lane}),\; p_a.\text{width} + \alpha(p_b.\text{width} - p_a.\text{width})\big)$.

---

## 2. `PROGJUDGE_BPM` & `PROGJUDGE_AER` Dynamic Judge Tick Density

### 2.1 Power-of-Two Octave Folding Step Formula

Let $Q = R / 4 = 96$ (1 quarter beat), $B_{\text{cur}} = \max(\text{BPM}(t), 1.0)$, and effective threshold:
$$\Theta = \max(1.0,\; \text{PROGJUDGE\_BPM}) \times \max(0.01,\; \text{PROGJUDGE\_AER})$$
*(For standard headers `PROGJUDGE_BPM = 240.000`, `PROGJUDGE_AER = 0.999`, $\Theta = 239.76$.)*

Starting from $\Delta t = Q$ ($96$ ticks), fold by powers of $2$ so the effective judge frequency stays in $[\Theta, 2\Theta)$ beats/min equivalent:
1. **Subdivide (slow BPM)**: While $B_{\text{cur}} \cdot \dfrac{Q}{\Delta t} < \Theta$ and $\Delta t > 6$: $\Delta t \leftarrow \dfrac{\Delta t}{2}$.
2. **Coarsen (high BPM)**: While $B_{\text{cur}} \cdot \dfrac{Q}{\Delta t} \ge 2\Theta$ and $\Delta t < 2R$: $\Delta t \leftarrow 2\Delta t$.

Closed-form integer expression (for $R = 384, Q = 96$):
$$k = \operatorname{clamp}\!\left(\left\lfloor \log_2\!\left(\frac{B_{\text{cur}}}{\Theta}\right) \right\rfloor,\; -4,\; +3\right), \qquad \Delta t_{\text{prog}}(B_{\text{cur}}) = \operatorname{round}\!\left(Q \cdot 2^k\right)$$

| Active BPM Range ($\Theta = 239.76$) | Octave $k$ | Step $\Delta t_{\text{prog}}$ (ticks) | Musical Subdivision |
| :--- | :---: | :---: | :---: |
| $[29.97,\; 59.94)$ | $-3$ | `12` | $1/32$ note |
| $[59.94,\; 119.88)$ | $-2$ | `24` | $1/16$ note |
| $[119.88,\; 239.76)$ *(e.g. `120`..`239`)* | $-1$ | `48` | $1/8$ note |
| $[239.76,\; 479.52)$ *(e.g. `240`..`479`)* | $0$ | `96` | $1/4$ note |
| $[479.52,\; 959.04)$ *(e.g. `480`..`959`)* | $+1$ | `192` | $1/2$ note |
| $\ge 959.04$ *(e.g. `1360`, `1700`)* | $+2$ | `384` | $1/1$ bar |

### 2.2 Tick Sequence Generation & Alignment with `T_JUDGE_*` / `T_PROG_*`

For a long note spanning $[t_{\text{start}}, t_{\text{end}}]$ ($t_{\text{end}} > t_{\text{start}}$):
1. **Head unit**: Always emitted at $t_0 = t_{\text{start}}$ (counted in `T_JUDGE_TAP` for `HLD`/`HXD`/`SLD` chains; counted in `T_JUDGE_AIR` when an `AHD`/`AHX`/`ASD`/`ASC` chain has no attached ground/air head or via its attached `AIR` head).
2. **Progressive stepping**: Iterate $t_{\text{next}} = t_{\text{cur}} + \Delta t_{\text{prog}}(\text{BPM}(t_{\text{cur}}))$ starting from $t_{\text{cur}} = t_{\text{start}}$:
   - **`Hold` (`HLD`/`HXD`)**: `include_end = false` — emit while $t_{\text{next}} < t_{\text{end}}$ (strictly interior ticks; counted in `T_JUDGE_HLD`).
   - **`AirHold` (`AHD`/`AHX`/`ASD`/`ASC` chain)**: `include_end = false` — emit while $t_{\text{next}} < t_{\text{end}}$ (interior ticks counted in `T_JUDGE_AIR`; any terminal `AirAction`/`ALD` at $t_{\text{end}}$ provides the tail action unit).
   - **`Slide` (`SLD`/`SLC`/`SXD`/`SXC` chain)**:
     - If an `AIR*` or `FLK` child attaches to the slide's tail ($t == t_{\text{end}}$ on overlapping lanes): `include_end = false` ($t_{\text{next}} < t_{\text{end}}$; the child note supplies the tail judgement).
     - Otherwise: `include_end = true` — emit while $t_{\text{next}} \le t_{\text{end}}$ (counted in `T_JUDGE_SLD`).
   - **`AirCrush` (`ALD`)**: Does **not** use `PROGJUDGE_BPM`; uses explicit `density` ($\text{dens} \le 0 \implies \emptyset$; $\text{dens} > 0 \implies \{t_{\text{start}} + m \cdot \text{dens} \le t_{\text{end}}\}$, stopping after $t_{\text{start}}$ if $\text{dens} > t_{\text{end}} - t_{\text{start}}$).
3. **`T_PROG_00..95` Bucket Alignment & `total_judge_count`**:
   - Every judge unit at tick $t$ falls into $5\%$ progress bucket $b = \min\!\left(19,\; \left\lfloor \frac{20 \cdot t}{T_{\text{chart\_end}}} \right\rfloor\right)$, satisfying $\sum_{b=0}^{19} \text{T\_PROG}_{5b} = \text{T\_JUDGE\_ALL}$.
   - `CompiledChart.meta.total_judge_count` MUST equal total expanded `JudgeUnit`s across all notes **including `Mine` (+1 each)** so `total_judge_count == JudgeSession::total_notes() == T_JUDGE_ALL`.

---

## 3. 16-Track Touch (`slider_mask32`), 6-Zone Air (`air_mask6`, `air_motion`) & `JudgeTiming.ini`

### 3.1 `slider_mask32` Bit Mapping & Spatial Tolerance

The 16 ground lanes ($\ell \in [0, 16)$) are subdivided into 32 half-lane touch cells ($c \in \{0, \dots, 31\}$, bit $c$ of `slider_mask32: u32`, where lane $\ell$ owns cells $2\ell$ [upper/top] and $2\ell + 1$ [lower/bottom]):
$$\text{start\_cell} = \operatorname{clamp}\!\left(\lfloor 2 \cdot \text{lane} \rfloor - \text{tol},\; 0,\; 32\right), \qquad \text{end\_cell} = \operatorname{clamp}\!\left(\lceil 2 \cdot (\text{lane} + \text{width}) \rceil + \text{tol},\; 0,\; 32\right)$$
$$\operatorname{lane\_mask32}(\text{lane}, \text{width}, \text{tol}) = \begin{cases} 0, & \text{start\_cell} \ge \text{end\_cell} \\ \texttt{0xFFFF\_FFFF}, & \text{end\_cell} - \text{start\_cell} \ge 32 \\ \big((1_{\text{u32}} \ll (\text{end\_cell} - \text{start\_cell})) - 1\big) \ll \text{start\_cell}, & \text{otherwise} \end{cases}$$

- **Tolerance Rules (`tol` in half-lane units)**:
  - `Tap`, `ExTap`, `HoldHead`, `HoldTick`, `SlideHead`, `SlideTick`: `tol = config.lane_tolerance_half_units` (default `1` = $\pm 0.5$ lane; aligns with `SLIDE.01..03` `WIDTH = 1.9, 2.9, 3.9` $\implies +0.45$ lane per side).
  - `Flick`: `tol = max(config.lane_tolerance_half_units, 1)` (aligns with `FLICK.01..15` `WIDTH = w + 2` $\implies \pm 1.0$ lane max).
  - **`Mine` (`MNE`)**: **`tol = 0` strictly** (never expands into adjacent lanes; matches `MINE` `CUT = 0, MINIMALIZE = 0`).
- **Edge vs Level Triggering**:
  - `rising_slider = slider_mask32 & !prev_slider_mask32`; `changed_slider = slider_mask32 ^ prev_slider_mask32`.
  - `TapHead`, `ExTapHead`, `HoldHead`: require `(available_rising & mask) != 0`.
  - `FlickHead`: satisfied by `(available_rising & mask) != 0` (`[FLICK.TAP]` fallback) **or** `((slider_mask32 & mask) != 0 && (changed_slider & widen(mask, 2)) != 0)` (`[FLICK.SLASH]` motion).
  - `HoldTick`, `SlideHead`, `SlideTick`: level-held `(slider_mask32 & mask) != 0` inside `[ -win.justice_critical, +win.attack ]`.
  - `Mine`: if `(slider_mask32 & lane_mask32(lane, width, 0)) != 0` inside `[IN, OUT]` $\to$ immediate `Miss`; once `eff_now_ms > target_ms + OUT` untouched $\to$ `JusticeCritical`.

### 3.2 6-Layer IR Air (`air_mask6`, `air_motion`) State Machine & Debounce

Let `air6 = air_mask6 & 0x3F` (bit `0` = lowest IR beam #1 .. bit `5` = highest IR beam #6) and $\operatorname{top}(m) = 0$ if $m = 0$ else $8 - \operatorname{clz}_8(m) \in \{1 \dots 6\}$:
- `air_up_trig`: `air_motion > 0` **or** `(air_motion == 0 && air6 != 0 && top(air6) > top(prev_air6))`.
- `air_down_trig`: `air_motion < 0` **or** `(air_motion == 0 && prev_air6 != 0 && (air6 == 0 || top(air6) < top(prev_air6)))`.
- `air_action_trig`: `air_motion != 0` **or** `(air6 != prev_air6 && (air6 | prev_air6) != 0)`.
- `air_present`: `air6 != 0 || air_motion != 0`.
- **Note Trigger & Single-Step Debounce**:
  - `AirUp` / `AirUpLeft` / `AirUpRight`: requires `air_up_trig` (or `air_present` at $|\Delta t| \le \text{JCR}$ when hand is already raised above `DIS_LIMIT`).
  - `AirDown` / `AirDownLeft` / `AirDownRight`: requires `air_down_trig`.
  - `AirAction`: requires `air_action_trig`.
  - `AirHoldHead`, `AirHoldTick`, `AirCrush`: level-triggered by `air_present`.
  - **Debounce / Anti-Double-Fire**: Within a single `step()`, one upward/downward/action motion edge may trigger multiple **simultaneous** Air notes ($|t_a - t_b| \le 1.0\text{ ms}$), but is marked consumed for any later non-simultaneous Air note ($|t_b - t_{\text{claimed}}| > 1.0\text{ ms}$), matching `AIR.DIS_LIMIT = 14` frames debounce.

### 3.3 `JudgeTiming.ini` Complete Section Mapping (`60 fps` Frame $\to$ Millisecond)

Conversion constant: $\text{FRAME\_MS} = \dfrac{1000}{60} = 16.\overline{6}\text{ ms}$. Effective timestamp: $t_{\text{eff}} = t_{\text{now}} - \text{judge\_offset\_ms}$, timing error $\Delta t = t_{\text{eff}} - t_{\text{target}}$ ($\Delta t < 0 \implies \text{FAST}$, $\Delta t > 0 \implies \text{LATE}$).  
**Duplicate Section Rule**: `JudgeTiming.ini` contains **two `[MINE]` sections** (lines 73–77 defining `OFFSET, IN, OUT, NG` and lines 420–434 defining `CUT, MINIMALIZE, FAST_*, LATE_*`). Parsers **must merge** keys across repeated `[SECTION]` headers in file order without error.

| `JudgeTiming.ini` Section(s) | Applied Unit Kind | `JCR` Frames (ms) | `JUS` Frames (ms) | `ATK` Frames (ms) | `MIS` Frames (ms) | Special Keys & Exact Semantics |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| `[TAP.HARD]` *(Master/Ultima/Expert/WE)* | `TapHead`, `HoldHead` | `[-2, +2]` (`±33.333`) | `[-4, +4]` (`±66.667`) | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | `FAST_JHV=-1, LATE_JHV=+1` (Heaven `±16.667ms`); `FIX=±2` |
| `[TAP.EASY]` *(Basic/Advanced)* | `TapHead`, `HoldHead` | `[-2, +2]` (`±33.333`) | `[-4, +4]` (`±66.667`) | `[-6, +6]` (`±100.000`) | `[-6, +6]` (`±100.000`) | `CUT=1, MINIMALIZE=1` |
| `[EXT.HARD]` | `ExTapHead`, `ExHoldHead`, `ExSlideHead` | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | Entire `±5f` hit window promotes to `JusticeCritical` |
| `[EXT.EASY]` | `ExTapHead` (Basic/Adv) | `[-6, +6]` (`±100.000`) | `[-6, +6]` (`±100.000`) | `[-6, +6]` (`±100.000`) | `[-6, +6]` (`±100.000`) | Entire `±6f` hit window promotes to `JusticeCritical` |
| `[FLICK.TAP]` | `FlickHead` (press) | `[-2, +2]` (`±33.333`) | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | `[-5, +5]` (`±83.333`) | Fallback when touched without slash movement (`Attack`/`Justice` or `JCR`) |
| `[FLICK.SLASH]` | `FlickHead` (slide) | `[-5, +5]` (`±83.333`) | `[-10, +10]` (`±166.667`) | `[-10, +10]` (`±166.667`) | `[-10, +10]` (`±166.667`) | `[FLICK.01..16]`: `WIDTH = min(16, w+2)` (`w=15->17`), `WIDTH_MOVE = 0.5..1.5` |
| `[KEEP]` | `HoldTick`, `SlideTick` | `3.0` (`50.000`) | `6.0` (`100.000`) | `9.0` (`150.000`) | `9.0` (`150.000`) | `OFFSET=-0.5f (-8.333ms)`, `SEOFFSET=-2.0f (-33.333ms)` |
| `[SLIDE.01..16]` | `SlideHead` / width | `AREA: ±3` (`±50.000`) | `TRIG: ±9` (`±150.000`) | `TRIG: ±9` (`±150.000`) | `TRIG: ±9` (`±150.000`) | `WIDTH = 1.9, 2.9, 3.9` for `01..03`, `4.0..16.0` for `04..16` |
| `[MINE]` *(merged x2)* | `Mine` | *(avoided)* $\to$ `JCR` | — | — | `IN=-2.1` (`-35.0`), `OUT=+1.0` (`+16.667`) | `NG=2.1 (35.0ms)`, `OFFSET=0.00001`, `CUT=0, MINIMALIZE=0` |
| `[AIR]` & `[AIRHOLD]` | `AirHoldHead/Tick` | `12.0` (`200.000`) | `24.0` (`400.000`) | `36.0` (`600.000`) | `36.0` (`600.000`) | `DIS_LOG=15, DIS_LIMIT=14`, `OFFSET=-0.5f`, `HEIGHT=75..205` |
| `[AIR.TAPUP]` / `[AIR.KEEPUP]` | `AirUp` (on Tap/Hold) | `[0, +9]` (`0..150.0`) | `[-5, +14]` (`-83.3..233.3`) | `[-10, +19]` (`-166.7..316.7`) | `[-10, +19]` | Asymmetric late-biased window |
| `[AIR.FLICKUP]` | `AirUp` (on Flick/Slide) | `[0, +12]` (`0..200.0`) | `[-5, +17]` (`-83.3..283.3`) | `[-10, +22]` (`-166.7..366.7`) | `[-10, +22]` | Asymmetric extra-late window |
| `[AIR.TAPDOWN]` / `[AIR.KEEPDOWN]` | `AirDown` (Tap/Hold) | `[-6, +6]` (`±100.000`) | `[-11, +11]` (`±183.333`) | `[-16, +16]` (`±266.667`) | `[-16, +16]` | Symmetric window |
| `[AIR.FLICKDOWN]` | `AirDown` (Flick) | `[-6, +9]` (`-100..150`) | `[-11, +14]` (`-183.3..233.3`) | `[-16, +19]` (`-266.7..316.7`) | `[-16, +19]` | Asymmetric window |
| `[AIR.ACTION]` | `AirAction` | `[-6, +6]` (`±100.000`) | `[-11, +11]` (`±183.333`) | `[-16, +16]` (`±266.667`) | `[-16, +16]` | `LOG=6, HEIGHT_ABS=25` |
| `[AIR.LADDER]` | `AirCrush` (`ALD`) | `[-16, +16]` (`±266.667`) | `[-16, +16]` (`±266.667`) | `[-16, +16]` (`±266.667`) | `[-16, +16]` | Entire `±16f` presence window promotes to `JusticeCritical` |
| `[OFFSET]` | Global offsets | — | — | — | — | `MUSIC=0, DRAW=0, JUDGE=0, ANSWER=-1.0f, AUTOPLAY=-0.5f` |

*(Symmetric `JudgeWindowMs` simplification: when using symmetric scalar bounds `(jcr, jus, atk, mis)` in `JudgeConfig`, map each category to $\max(|\text{FAST}|, |\text{LATE}|)$ or canonical `[TAP.HARD]`/`[EXT.HARD]`/`[KEEP]`/`[AIR.ACTION]`/`[MINE]` magnitudes; asymmetric fast/late bounds may optionally be evaluated when `ParsedJudgeTimingIni` is active.)*

### 3.4 Fast/Late Classification & Greedy Anti-Steal Priority

1. **Fast / Late Flags** ($\varepsilon = 10^{-6}\text{ ms}$):
   - For any non-`Miss` hit: `is_fast = (delta_ms < -1e-6)`, `is_late = (delta_ms > +1e-6)`. Exact hit (`|delta_ms| <= 1e-6`) sets both `false`. (`Miss` events do not increment `fast_count` / `late_count`.)
2. **Greedy Earliest-Unjudged Anti-Steal Rules**:
   - **Pass 1 (Timeout)**: Any unjudged unit with $\Delta t > \text{win.miss}_{\text{late}}$ settles immediately (`Mine` $\to$ `JusticeCritical` with $\Delta t = 0$; all others $\to$ `Miss`).
   - **Pass 2 (Chronological Greedy Match)**: Sort units by `(target_ms, note_id)`. Iterate in ascending `target_ms`:
     - **Fast-Miss Guard (`CUT = 1`)**: A rising press on overlapping lanes only claims the **earliest** unjudged note inside `[ -win.miss_fast, +win.miss_late ]`. Subsequent notes at $t_2 > t_1 + 1.0\text{ ms}$ cannot have their fast-attack/fast-miss window triggered by the same rising edge (`consumed_rising_by_lane`), preventing dense streams from chaining early `Attack`/`Miss` steals.
     - **Chord Sharing**: Simultaneous chord notes ($|t_2 - t_1| \le 1.0\text{ ms}$) **may** share rising touch cells if their widened masks overlap at the boundary.

---

## 4. 1,010,000 Scoring, Decimal Chart Constant & Rating Formulas

### 4.1 Chart Constant (`Music.xml`)

From `<fumens><MusicFumenData>` fields `<level>` ($L \in \mathbb{N}$) and `<levelDecimal>` ($D \in \{0 \dots 99\}$):
$$\text{constant} = L + \frac{D}{100.0}$$
*(WORLD'S END charts have `diff_idx == 5` / `<type><id>5</id></type>`, `constant = 0.0`, and are excluded from Rating.)*

### 4.2 Unit Weights & Exact 1,010,000 Integer Scoring

1. **Uniform Judge Unit Weight**: Every expanded `JudgeUnit` (`TapHead`, `ExTapHead`, `FlickHead`, `HoldHead`, `HoldTick`, `SlideHead`, `SlideTick`, `AirUp`, `AirDown`, `AirHoldHead`, `AirHoldTick`, `AirAction`, `AirCrush`, `Mine`) has identical weight $w_u = 1$ (`weight_x100 = 100`).
2. **Grade Multipliers (`x100` integer scale)**:
   - `JusticeCritical`: $m = 101$ ($101\%$, $+1$ combo)
   - `Justice`: $m = 100$ ($100\%$, $+1$ combo)
   - `Attack`: $m = 50$ ($50\%$, $+1$ combo; breaks `is_all_justice`)
   - `Miss`: $m = 0$ ($0\%$, resets `combo = 0`; breaks `is_full_combo` & `is_all_justice`)
3. **128-Bit Exact Integer Truncation Formula**:
   Let $W = \sum_{u=1}^{N} \text{weight\_x100}_u = 100 N$ and $E = \sum_{u=1}^{N} (\text{weight\_x100}_u \cdot m_u)$ (`u128`):
   $$\text{score} = \min\!\left(1,010,000,\; \left\lfloor \frac{E \times 10,000}{W} \right\rfloor\right) = \left\lfloor \frac{(101 \cdot N_{\text{JCR}} + 100 \cdot N_{\text{JUS}} + 50 \cdot N_{\text{ATK}}) \times 10,000}{N} \right\rfloor$$
   *(Integer division `u128` truncates toward zero. All-`JCR` yields $\lfloor 1,010,000 N / N \rfloor = 1,010,000$ for every $N \ge 1$.)*

### 4.3 Rank Thresholds, Piecewise Single-Chart Rating & Best30 + New20 Formula

1. **Rank Thresholds**:
   `SSS+` $\ge 1,009,000$; `SSS` $\ge 1,007,500$; `SS+` $\ge 1,005,000$; `SS` $\ge 1,000,000$; `S+` $\ge 990,000$; `S` $\ge 975,000$; `AAA` $\ge 950,000$; `AA` $\ge 925,000$; `A` $\ge 900,000$; `BBB` $\ge 800,000$; `BB` $\ge 700,000$; `B` $\ge 600,000$; `C` $\ge 500,000$; `D` $< 500,000$.
2. **2-Decimal Floor Truncation Operator (`trunc2`)**:
   $$\operatorname{trunc2}(x) = \frac{\lfloor \max(0.0,\; x) \times 100.0 + 10^{-9} \rfloor}{100.0}$$
   *(Adding $+10^{-9}$ before `floor` eliminates IEEE-754 binary float representation underflow on exact hundredths such as `14.90 + 2.15 = 17.049999999999997` $\to$ `17.05`, while strictly flooring true fractional thousandths like `16.979` $\to$ `16.97`.)*
3. **Single-Chart Rating $R_{\text{single}}(C, S)$** (for $C > 0$; returns `0.00` if $C \le 0$ or $S < 500,000$):
   Let $R_A = \max(0.0,\; C - 5.00)$ and $R_{\text{BBB}} = 0.5 \cdot R_A$:
   $$R_{\text{raw}}(C, S) = \begin{cases}
   C + 2.15, & S \ge 1,009,000 \text{ (SSS+)} \\
   C + 2.00 + \dfrac{S - 1,007,500}{10,000}, & 1,007,500 \le S < 1,009,000 \text{ (SSS)} \\
   C + 1.50 + \dfrac{S - 1,005,000}{5,000}, & 1,005,000 \le S < 1,007,500 \text{ (SS+)} \\
   C + 1.00 + \dfrac{S - 1,000,000}{10,000}, & 1,000,000 \le S < 1,005,000 \text{ (SS)} \\
   C + \dfrac{S - 975,000}{25,000}, & 975,000 \le S < 1,000,000 \text{ (S / S+)} \\
   C - 3.00 + \dfrac{3 \cdot (S - 925,000)}{50,000}, & 925,000 \le S < 975,000 \text{ (AA / AAA)} \\
   C - 5.00 + \dfrac{2 \cdot (S - 900,000)}{25,000}, & 900,000 \le S < 925,000 \text{ (A)} \\
   R_{\text{BBB}} + (R_A - R_{\text{BBB}}) \cdot \dfrac{S - 800,000}{100,000}, & 800,000 \le S < 900,000 \text{ (BBB)} \\
   R_{\text{BBB}} \cdot \dfrac{S - 500,000}{300,000}, & 500,000 \le S < 800,000 \text{ (C / B / BB)} \\
   0.00, & S < 500,000 \text{ (D)}
   \end{cases}$$
   $$R_{\text{single}}(C, S) = \operatorname{trunc2}\!\big(R_{\text{raw}}(C, S)\big)$$
4. **Best30 + New20 Overall Player Rating**:
   Given individual truncated chart ratings (`best_entries` sorted descending, take top 30; `new_entries` sorted descending, take top 20; missing slots = `0.00`):
   $$R_{\text{player}} = \operatorname{trunc2}\!\left(\frac{\sum_{i=1}^{30} \operatorname{trunc2}(r_i^{\text{best}}) + \sum_{j=1}^{20} \operatorname{trunc2}(r_j^{\text{new}})}{50.0}\right)$$

---

## 5. Golden Test Vectors (Direct Unit-Test Alignment)

### GV-1: Variable `MET` + Multi-`BPM` Piecewise Integration & `SFL`/`STP`/`DCM` Invariance
- **Input** (`RESOLUTION = 384`, `offset_ms = 0.0`):
  - `BPM`: `(0,0) -> 120.0`, `(2,0)[768] -> 240.0`, `(3,96)[1248] -> 180.0`
  - `MET`: `(0,0) -> 4 4` (bar=384), `(1,0) -> 4 3` (bar=288), `(2,0) -> 8 7` (bar=336), `(3,0) -> 4 4` (bar=384)
  - Visual modifiers: `SFL 1 0 288 0.0`, `STP 2 0 96`, `SLP 2 96 96 2.0 0`, `DCM 3 0 1 2.5` (per-note Donkama on `TAP (3, 0)`; does not alter $Y_0$)
- **Expected Judge Timestamps**:
  - `TAP (1, 0)` $\to$ `abs_tick = 384`, `time_ms = 2000.000000`
  - `TAP (2, 0)` $\to$ `abs_tick = 768`, `time_ms = 4000.000000`
  - `TAP (3, 0)` $\to$ `abs_tick = 1152`, `time_ms = 5000.000000` (`scroll_speed = 2.5`)
  - `TAP (3, 192)` $\to$ `abs_tick = 1344`, `time_ms = 5583.333333333333` (`5250.0 + 1000.0 / 3.0`, `scroll_speed = 1.0`)
- **Expected Visual Scroll Tick Integral $Y_0(t)$**:
  - $Y_0(0) = 0.0$, $Y_0(384) = 384.0$, $Y_0(672) = 384.0$, $Y_0(768) = 480.0$, $Y_0(864) = 480.0$, $Y_0(960) = 672.0$, $Y_0(1152) = 864.0$, $Y_0(1344) = 1056.0$.

### GV-2: Real Corpus Complex Tempo & Meter Benchmarks (`0003_00.c2s`, `8206_05.c2s`, `0428_04.c2s`)
| Chart File | `BPM` / `MET` / `SFL` Count | `T_FIRST_RES` $\to$ Exact ms (`T_FIRST_MSEC`) | `T_FINAL_RES` $\to$ Exact ms (`T_FINAL_MSEC`) | `T_JUDGE_ALL` Breakdown |
| :--- | :---: | :---: | :---: | :--- |
| `0003_00.c2s` | `1` / `1` / `0` (`BPM=170`) | `1920` $\to$ `7058.823529` (`7058`) | `34176` $\to$ `125647.058824` (`125647`) | `333` (`TAP=219, HLD=24, SLD=48, AIR=42, FLK=0`) |
| `8206_05.c2s` | `18` (`21.25..1700`) / `3` (`69/16,10/4`) / `493` | `4416` $\to$ `16235.294118` (`16235`) | `47112` $\to$ `173025.137868` (`173025`) | `4001` (`TAP=1394` incl. `142 MNE`, `HLD=132, SLD=1277, AIR=1063, FLK=135`) |
| `0428_04.c2s` | `155` (`125..400`) / `38` (`376/384..0/4`) / `176` | `2016` $\to$ `10080.000000` (`10080`) | `48168` $\to$ `132940.1...` (`132940`) | `1519` (`TAP=1099, HLD=38, SLD=305, AIR=65, FLK=12`) |

### GV-3: `PROGJUDGE_BPM` / `PROGJUDGE_AER` Step & Long-Note Tick Counts
- **Header**: `RESOLUTION = 384`, `PROGJUDGE_BPM = 240.0`, `PROGJUDGE_AER = 0.999` ($\Theta = 239.76$).
- **Expected `compute_progjudge_step_ticks`**:
  - `BPM = 55.0` $\to$ `12`; `BPM = 110.0` $\to$ `24`; `BPM = 120.0` $\to$ `48`; `BPM = 170.0` $\to$ `48`; `BPM = 240.0` $\to$ `96`; `BPM = 300.0` $\to$ `96`; `BPM = 500.0` $\to$ `192`; `BPM = 1360.0` $\to$ `384`.
- **Expected Judge Ticks at `BPM = 170.0` (`step = 48`)**:
  - `HLD 1 0 0 4 192` ($[384, 576]$): ticks at `{384, 432, 480, 528}` $\to$ **4 units** (`1` head + `3` interior).
  - `SLD 1 0 0 4 192 8 4` (no tail Air/Flick): ticks at `{384, 432, 480, 528, 576}` $\to$ **5 units** (`1` head + `4` slide ticks).
  - `SLD 1 0 0 4 192 8 4` + `AUR 1 192 8 4 SLD`: Slide ticks `{384, 432, 480, 528}` (**4 units**) + `AUR` at `576` (**1 unit**) = **5 units total**.
  - `ALD 5 0 8 2 0 1.0 768 9 2 1.0 CYN` (`density = 0`) $\to$ **0 units**; `ALD 12 96 13 3 6 5.0 2 13 3 5.0 NON` (`density = 6, dur = 2`) $\to$ **1 unit** at `12:96`.

### GV-4: Catmull-Rom Curved Slide Interpolation
- **Input**: 2-segment curved chain `SLC` knots $(t_0=0, \ell_0=0.0, w_0=4.0) \to (t_1=96, \ell_1=4.0, w_1=4.0) \to (t_2=192, \ell_2=12.0, w_2=4.0)$:
  - Segment 0 ($P_0=0, P_1=0, P_2=4, P_3=12$) at midpoint $u = 0.5$ ($t = 48$):
    $\ell(0.5) = 0.5 \cdot (0 + 4(0.5) + (0 - 0 + 16 - 12)(0.25) + (0 + 0 - 12 + 12)(0.125)) = 0.5 \cdot (2.0 + 1.0 + 0) = \mathbf{1.5}$.
  - Segment 1 ($P_0=0, P_1=4, P_2=12, P_3=12$) at midpoint $u = 0.5$ ($t = 144$):
    $\ell(0.5) = 0.5 \cdot (8 + 12(0.5) + (0 - 20 + 48 - 12)(0.25) + (0 + 12 - 36 + 12)(0.125)) = 0.5 \cdot (8 + 6 + 4 - 1.5) = \mathbf{8.25}$.

### GV-5: `slider_mask32` Spatial Bitmask & `JudgeTiming.ini` Windows
- **`lane_mask32` Vectors**:
  - `lane = 4.0, width = 4.0, tol = 0` (`Mine`): cells `[8, 16)` $\to$ `0x0000_FF00`.
  - `lane = 4.0, width = 4.0, tol = 1` (`Tap`/`Hold`/`Slide`): cells `[7, 17)` $\to$ `0x0001_FF80`.
  - `lane = 0.0, width = 2.0, tol = 2` (left-clamped): cells `[0, 6)` $\to$ `0x0000_003F`.
  - `lane = 14.0, width = 2.0, tol = 1` (right-clamped): cells `[27, 32)` $\to$ `0xF800_0000`.
- **`JudgeTiming.ini` Millisecond Vectors**:
  - `[TAP.HARD]`: `JCR = 33.333333 ms`, `JUS = 66.666667 ms`, `ATK = 83.333333 ms`, `MIS = 83.333333 ms`.
  - `[KEEP]`: `JCR = 50.000000 ms`, `JUS = 100.000000 ms`, `ATK = 150.000000 ms`.
  - `[MINE]` (merged): `IN = -35.000000 ms`, `OUT = +16.666667 ms`, `NG = 35.000000 ms`, `CUT = 0.0`.

### GV-6: 1,010,000 Exact Integer Score Vectors
| Total Units $N$ | `(JCR, JUS, ATK, MIS)` | Exact Numerator $E \times 10,000$ / $W$ | Expected `score` | Expected `rank` |
| :---: | :---: | :---: | :---: | :---: |
| `1519` | `(1519, 0, 0, 0)` | `15,341,900,000 / 151,900` | `1,010,000` | `SSS+` |
| `1519` | `(1500, 15, 3, 1)` | `15,315,000,000 / 151,900` | `1,008,229` | `SSS` |
| `333` | `(332, 1, 0, 0)` | `3,363,200,000 / 33,300` | `1,009,969` | `SSS+` |
| `4001` | `(3950, 40, 10, 1)` | `40,345,000,000 / 400,100` | `1,008,372` | `SSS` |

### GV-7: Decimal Constant & Single-Chart Rating (`trunc2`) Vectors
For `<level>14</level><levelDecimal>90</levelDecimal>` $\implies C = 14.90$:
- `S = 1,009,000` (`SSS+`) $\to R_{\text{raw}} = 17.05 \to \mathbf{17.05}$
- `S = 1,008,229` (`SSS`) $\to R_{\text{raw}} = 16.9729 \to \mathbf{16.97}$ *(strict floor truncation, NOT `16.98`)*
- `S = 1,006,250` (`SS+`) $\to R_{\text{raw}} = 16.65 \to \mathbf{16.65}$
- `S = 1,003,450` (`SS`) $\to R_{\text{raw}} = 16.245 \to \mathbf{16.24}$
- `S = 987,500` (`S`) $\to R_{\text{raw}} = 15.40 \to \mathbf{15.40}$
- `S = 950,000` (`AAA`) $\to R_{\text{raw}} = 13.40 \to \mathbf{13.40}$
- `S = 912,500` (`A`) $\to R_{\text{raw}} = 10.90 \to \mathbf{10.90}$
- `S = 850,000` (`BBB`) $\to R_{\text{raw}} = 7.425 \to \mathbf{7.42}$
- `S = 499,999` (`D`) $\to \mathbf{0.00}$; low-constant clamp `C = 3.00, S = 900,000` $\to \mathbf{0.00}$.

### GV-8: Best30 + New20 Player Rating Truncation Vectors
- **Full 50 Slots**: 30 Best entries at `16.85` ($\sum = 505.50$) + 20 New entries at `17.05` ($\sum = 341.00$) $\to 846.50 / 50 = \mathbf{16.93}$.
- **Partial Slots & Floor Boundary**: 10 Best entries at `16.97` ($\sum = 169.70$, 20 empty = `0.00`) + 5 New entries at `17.05` ($\sum = 85.25$, 15 empty = `0.00`) $\to 254.95 / 50 = 5.099 \to \operatorname{trunc2}(5.099) = \mathbf{5.09}$ *(NOT `5.10`)*.
