# CHUNITHM v2.50 (X-VERSE) Judgement Authenticity Technical Audit & Verification Report

> **Auditor**: `carbon-judge-auditor` (`Gemini 4 Carbon High`)  
> **Target Version**: CHUNITHM X-VERSE (`chusan` v2.50.00 / v2.50.01)  
> **Audit Scope**: External Arcade Documentation + Read-Only Original Game Files (`E:/Game/mate/`) + Full Line-by-Line Code Audit across Rust Core SDK (`E:/ChuniPort/core-sdk/`) and Flutter/Dart Engine & Input Stack (`E:/ChuniPort/mobile-app/`)  
> **Compliance**: Zero `.dart`/`.rs` code modified during audit; `E:/Game/mate/` accessed strictly read-only.

---

## 1. Evidence Corpus & 60Hz / 120Hz Unit-Calibration Proof

### 1.1 Primary Read-Only Original Game Evidence (`E:/Game/mate/`)
1. **[JudgeTiming.ini](file:///E:/Game/mate/bin/JudgeTiming.ini)** (`454` lines, `51` raw sections / `50` merged sections — duplicate `[MINE]` header at lines `73–77` and `420–434`).
2. **Skill Override Timing Profiles** (`E:/Game/mate/data/A000/iniFile/iniFile000000..000004/`):
   - `JudgeTimingLv1.ini` (`TAP` tightened to `±1.5 / ±3.0 / ±4.5` frames), `JudgeTimingLv2.ini` (`±1.0 / ±2.0 / ±3.0`), `JudgeTimingLv3.ini`, `JudgeTimingAir.ini`, `JudgeTimingLv2Air.ini`.
3. **Binary `.rdata` & RTTI Symbol Inspection (`E:/Game/mate/bin/chusanApp.exe`, read-only)**:
   - Confirmed runtime checker classes: `projView::JudgeTimingManager`, `projView::JudgeTapChecker`, `projView::JudgeAirChecker`, `projFumen::ProgJudgeDataList`, `isFullCombo`, `isAllJustice`.
   - Confirmed `JudgeTimingManager` parses every section & parameter key in `JudgeTiming.ini` (`TAP.EASY`, `TAP.HARD`, `EXT.EASY`, `EXT.HARD`, `FLICK.TAP`, `FLICK.SLASH`, `FLICK.01..16`, `WIDTH`, `WIDTH_MOVE`, `KEEP`, `KEEP_JHV`, `KEEP_JCR`, `KEEP_JUS`, `KEEP_ATK`, `SLIDE.01..16`, `TRIG_FAST/LATE`, `AREA_FAST/LATE`, `MINE` `IN/OUT/NG`, `AIR`, `DIS_LOG`, `DIS_LIMIT`, `AIRHOLD`, `AIR.TAPUP/TAPDOWN/KEEPUP/KEEPDOWN/FLICKUP/FLICKDOWN/ACTION/LADDER`, `FAST_FIX/LATE_FIX`, `FAST_JHV/LATE_JHV`, `CUT`, `MINIMALIZE`).
4. **Official `.c2s` Chart & Footer Invariants (`8,205` corpus charts, `v1.00.14`–`v1.15.00`)**:
   - Verified directly against `E:/Game/mate/data/A000/music/music0003/0003_00.c2s` (`T_JUDGE_ALL = 333`, `T_PROG_00..95`), `0003_04.c2s`, `music0428/0428_04.c2s` (*Aleph-0* Ultima, `T_JUDGE_ALL = 1519`), and `bin/option/A900/music/music8206/8206_05.c2s` (`T_JUDGE_ALL = 4001` incl. `142 MNE`).
5. **Skill, Gauge & Trophy Rules (`E:/Game/mate/data/A000/`)**:
   - `gauge/gauge000031/Gauge.xml`, `skill/skill100010/Skill.xml`, `trophy/*/Trophy.xml`.
6. **Community & Wiki Verification Sources**:
   - *CHUNITHM 攻略 Wiki\** (`wikiwiki.jp/chunithmwiki/` — 判定・ノーツ仕様 / 縦連判定 / クリアランプ・称号条件)
   - *CHUNITHM Gamerch Wiki* & *@wiki* (ホールド・スライド可視中継点・エアーホールド判定仕様)
   - *萌娘百科: 中二节奏 (Moegirlpedia)* & *Wikipedia: CHUNITHM* (1,010,000 スコア計算・ATTACK コンボ継続仕様・ExTAP 仕様)

---

### 1.2 Critical Unit Calibration: `JudgeTiming.ini` Raw Values Are `60Hz` Frames (`16.6667 ms`), NOT `120Hz` Frames (`8.3333 ms`)

Gold cabinets (`CHUNITHM NEW` $\to$ `X-VERSE`, `gpio.dipsw2 = 0`) poll and render at **120Hz** ($\Delta t_{120} = \frac{1000}{120} = 8.\overline{3}\text{ ms}$), whereas legacy silver cabinets ran at **60Hz** ($\Delta t_{60} = \frac{1000}{60} = 16.\overline{6}\text{ ms}$).

**Direct Proof from `E:/Game/mate/` that `JudgeTiming.ini` numbers are authored in `60Hz` frames ($1.0\text{ unit} = \frac{1000}{60}\text{ ms} = 16.666667\text{ ms} = 2\text{ frames @ 120Hz}$)**:
1. `[TAP.EASY]` defines `FAST_JCR = -2.0, LATE_JCR = +2.0`, `FAST_JUS = -4.0, LATE_JUS = +4.0`, `FAST_ATK = -6.0, LATE_ATK = +6.0`. Multiplied by $\frac{1000}{60}\text{ ms}$, this yields the universal CHUNITHM millisecond truth anchors:
   - `JUSTICE CRITICAL`: $\pm 2.0\text{ F}_{60} = \pm 4.0\text{ F}_{120} = \mathbf{\pm 33.333\text{ ms}}$
   - `JUSTICE`: $\pm 4.0\text{ F}_{60} = \pm 8.0\text{ F}_{120} = \mathbf{\pm 66.667\text{ ms}}$
   - `ATTACK`: $\pm 6.0\text{ F}_{60} = \pm 12.0\text{ F}_{120} = \mathbf{\pm 100.000\text{ ms}}$
2. `JudgeTimingLv1.ini` defines `FAST_JCR = -1.5, LATE_JCR = +1.5` and `FAST_ATK = -4.5, LATE_ATK = +4.5`, while `[KEEP]` / `[AIRHOLD]` / `[OFFSET]` define `OFFSET = -0.5` and `AUTOPLAY = -0.5`. Half-frame `.5` increments in `60Hz` units equal **exact integer `120Hz` frames** ($\pm 3\text{ F}_{120} = \pm 25.0\text{ ms}$, $\pm 9\text{ F}_{120} = \pm 75.0\text{ ms}$, $-1\text{ F}_{120} = -8.333\text{ ms}$).
3. **Iron Rule**: Always convert `JudgeTiming.ini` frame values via $\text{ms} = \text{val}_{\text{ini}} \times \frac{1000.0}{60.0}$ (NEVER $\times \frac{1000.0}{120.0}$), while running the input/judgement loop decoupled in continuous `f64` milliseconds at $\ge 120\text{ Hz}$ (`8.333 ms` step).

---

### 1.3 Two Crucial Myth/Premise Verifications (Backed by Binary + `.ini` + Wiki Proof)

#### Verification A: Does `ATTACK` Break Combo or Break `FULL COMBO`?
- **Verified Authentic CHUNITHM v2.50 Rule**: **NO.**
  - In CHUNITHM, **`ATTACK` increments combo (`combo += 1`) and DOES NOT break `FULL COMBO` (`FC`)**.
  - **Only `MISS`** (including hitting a `DAMAGE`/`MNE` mine) resets `combo = 0` and breaks `FULL COMBO`.
  - `ATTACK` breaks **`ALL JUSTICE` (`AJ`)** while awarding **50%** unit weight. That is why *"1アタFC"* (`1-ATTACK FULL COMBO` — earning the gold `FULL COMBO` lamp while missing `ALL JUSTICE` by 1 `ATTACK`) is a core CHUNITHM clear state (confirmed across WIKIWIKI.jp, Gamerch, `@wiki`, Wikipedia, Moegirlpedia, and `Trophy.xml` / `Skill.xml`, where only special opt-in skills using `<changeJudgeResult>` / `<deathPenalty>` convert `ATTACK` to `MISS` or drain course life).
  - **Code Status**: All three of our engines increment combo on `ATTACK` and keep `isFullCombo = true` on `ATTACK` (though Dart & FFI Wrapper have an incomplete-song `finish()` bug — see **P1-3**).

#### Verification B: Are `HOLD`, `SLIDE`, and `AIR-HOLD` Sustain Ticks "ONLY `JC` or `MISS`", or Can They Emit `JUSTICE` and `ATTACK`?
- **Verified Authentic CHUNITHM v2.50 Rule**: **Sustain ticks CAN and DO emit `JUSTICE CRITICAL`, `JUSTICE` (赤J), `ATTACK`, AND `MISS`!**
  - **Direct Proof from `JudgeTiming.ini` & `chusanApp.exe`**:
    - `[KEEP]` (lines `65–72`, parsed by `chusanApp.exe` `JudgeTimingManager` symbols `KEEP_JHV`, `KEEP_JCR`, `KEEP_JUS`, `KEEP_ATK`):
      - `OFFSET = -0.5` (`-1.0 F@120 = -8.333 ms`), `SEOFFSET = -2.0` (`-4.0 F@120 = -33.333 ms`)
      - `KEEP_JHV = 3.0`, `KEEP_JCR = 3.0` (`6.0 F@120 = 50.000 ms`) $\to$ **`JUSTICE CRITICAL`**
      - `KEEP_JUS = 6.0` (`12.0 F@120 = 100.000 ms`) $\to$ **`JUSTICE` (赤J)**
      - `KEEP_ATK = 9.0` (`18.0 F@120 = 150.000 ms`) $\to$ **`ATTACK`**
      - Unheld $> 9.0\text{ F}_{60}$ ($> 18.0\text{ F}_{120} = > 150.000\text{ ms}$) $\to$ **`MISS`**
    - `[AIRHOLD]` (lines `196–204`):
      - `OFFSET = -0.5` (`-1.0 F@120 = -8.333 ms`), `HEIGHT_DOWN = 75`, `HEIGHT_UP = 205`
      - `KEEP_JHV = 12.0`, `KEEP_JCR = 12.0` (`24.0 F@120 = 200.000 ms`) $\to$ **`JUSTICE CRITICAL`**
      - `KEEP_JUS = 24.0` (`48.0 F@120 = 400.000 ms`) $\to$ **`JUSTICE` (赤J)**
      - `KEEP_ATK = 36.0` (`72.0 F@120 = 600.000 ms`) $\to$ **`ATTACK`**
      - Unheld $> 36.0\text{ F}_{60}$ ($> 72.0\text{ F}_{120} = > 600.000\text{ ms}$) $\to$ **`MISS`**
  - Confirmed by Japanese CHUNITHM wikis (`@wiki`, WIKIWIKI.jp, Hatena): briefly lifting a finger during a Hold/Slide or dropping hand height during an Air-Hold produces **赤J (`JUSTICE`)** or **`ATTACK`** when the gap/re-catch falls in `(KEEP_JCR, KEEP_JUS]` or `(KEEP_JUS, KEEP_ATK]`, and **`MISS`** only past `KEEP_ATK`.
  - **Code Status**: **`DartJudgeSession` (`judge_session_dart.dart:1248–1257`, `1407–1414`) and `ChartAwareNativeJudgeSession` (`hybrid_engine_bridge.dart:1969–1987`) VIOLATE THIS!** `DartJudgeSession` collapses the entire `150 ms` (`holdGraceMs`) window into `JUSTICE CRITICAL` and jumps straight to `MISS` (never emitting `JUSTICE` or `ATTACK`), while `ChartAwareNativeJudgeSession` synthesizes fake held bits for `150 ms` so Rust is also forced to emit `JUSTICE CRITICAL` on `140 ms`-early releases! (See **P0-4**.)

---

## 2. Complete Timing Window Reference Table (`F @ 60Hz`, `F @ 120Hz`, Exact `ms`)

All signed windows $[\Delta t_{\text{fast}}, \Delta t_{\text{late}}]$ represent $\Delta t = t_{\text{eff}} - t_{\text{target}}$ ($\Delta t < 0 = \text{FAST}$, $\Delta t > 0 = \text{LATE}$):

| `JudgeTiming.ini` Section | Note / Unit Target | Tier | `F @ 60Hz` (`.ini`) | `F @ 120Hz` (Gold Cab) | Exact Milliseconds (`ms`) | `JHV` (Zero FAST/LATE Center) & Special Flags |
| :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| **`[TAP.EASY]`** *(Standard Arcade Tap Anchor)* | `TAP`, `HLD` Head, `SLD` Head | `JCR`<br>`JUS`<br>`ATK`<br>`MIS` | `[-2.0, +2.0]`<br>`[-4.0, +4.0]`<br>`[-6.0, +6.0]`<br>`[-6.0, +6.0]` | `[-4.0, +4.0]`<br>`[-8.0, +8.0]`<br>`[-12.0, +12.0]`<br>`[-12.0, +12.0]` | `[-33.333, +33.333]`<br>`[-66.667, +66.667]`<br>`[-100.000, +100.000]`<br>`> +100.000` *(no fast miss)* | `JHV = ±1.0 F@60 (±16.667 ms)`<br>`FIX = ±2.0 F@60 (±33.333 ms)`<br>`CUT = 1`, `MINIMALIZE = 1` |
| **`[TAP.HARD]`** *(Strict INI Profile)* | `TAP`, `HLD` Head *(Hard profile)* | `JCR`<br>`JUS`<br>`ATK / MIS` | `[-2.0, +2.0]`<br>`[-4.0, +4.0]`<br>`[-5.0, +5.0]` | `[-4.0, +4.0]`<br>`[-8.0, +8.0]`<br>`[-10.0, +10.0]` | `[-33.333, +33.333]`<br>`[-66.667, +66.667]`<br>`[-83.333, +83.333]` | `JHV = ±1.0 F@60 (±16.667 ms)`<br>`FIX = ±2.0 F@60`, `CUT = 1`, `MINIMALIZE = 1` |
| **`[EXT.EASY]`** / **`[EXT.HARD]`** | `CHR` (`ExTap`), `HXD` Head, `SXD`/`SXC` Head | `JCR` *(all hits)*<br>`MIS` *(timeout)* | `±6.0` *(Easy)*<br>`±5.0` *(Hard)* | `±12.0` *(Easy)*<br>`±10.0` *(Hard)* | `±100.000` *(Easy)*<br>`±83.333` *(Hard)* | `JHV = ±6.0 / ±5.0` (**entire window = zero FAST/LATE**); **ONLY `JCR` or `MISS`**; `CUT = 1`, `MINIMALIZE = 0` |
| **`[FLICK.SLASH]`** + **`[FLICK.01..16]`** | `FLK` (`Flick` w/ lateral slide $\ge \text{WIDTH\_MOVE}$) | `JCR`<br>`JUS`<br>`MIS` *(untouched)* | `[-5.0, +5.0]`<br>`[-10.0, +10.0]`<br>`> +10.0` | `[-10.0, +10.0]`<br>`[-20.0, +20.0]`<br>`> +20.0` | `[-83.333, +83.333]`<br>`[-166.667, +166.667]`<br>`> +166.667` | `JHV = ±5.0 F@60 (±83.333 ms)` (zero FAST/LATE on `JCR`); `CUT = 0`; `WIDTH = min(16, w+2)` (`w=15->17`); `WIDTH_MOVE = 0.5..1.5` lanes |
| **`[FLICK.TAP]`** *(Unslashed Tap Fallback)* | `FLK` touched in `[-5F, +5F]` / `[-10F, +10F]` without slash | Tap-only timeout | Resolves at `+10.0` | Resolves at `+20.0` | Resolves at `> +166.667` | Touched without lateral slide $\to$ **`LATE ATTACK`** (`50%`, combo kept, breaks AJ); early swipe + lift before `-5F (-83.33ms)` $\to$ `FAST JUSTICE` |
| **`[KEEP]`** | `HoldTick`, `SlideTick` | `OFFSET`<br>`KEEP_JCR`<br>`KEEP_JUS`<br>`KEEP_ATK`<br>`MIS` | `-0.5`<br>`3.0`<br>`6.0`<br>`9.0`<br>`> 9.0` | `-1.0`<br>`6.0`<br>`12.0`<br>`18.0`<br>`> 18.0` | `-8.333`<br>`50.000`<br>`100.000`<br>`150.000`<br>`> 150.000` | `KEEP_JHV = 3.0` (**sustain ticks NEVER increment FAST/LATE**); `SEOFFSET = -2.0 F@60 (-33.333 ms)` |
| **`[SLIDE.01..16]`** | `Slide` area / trigger & hitbox width | `AREA`<br>`TRIG` | `[-3.0, +3.0]`<br>`[-9.0, +9.0]` | `[-6.0, +6.0]`<br>`[-18.0, +18.0]` | `[-50.000, +50.000]`<br>`[-150.000, +150.000]` | `WIDTH = 1.9, 2.9, 3.9` for `w = 1, 2, 3` (`±0.45` lane pad); `4.0..16.0` for `w >= 4` |
| **`[MINE]`** *(Merged 2 sections)* | `MNE` (`Damage` / Mine) | Active hit `[IN, OUT]`<br>Safe pass `> OUT` | `[-2.1, +1.0]`<br>`> +1.0` (`NG=2.1`) | `[-4.2, +2.0]`<br>`> +2.0` (`NG=4.2`) | **`[-35.000, +16.667]`**<br>`> +16.667` (`NG=35.0`) | `CUT = 0, MINIMALIZE = 0` (`tol = 0` exact lane only); touched $\to$ **`MISS`**, avoided $\to$ **`JCR` (`+1` unit, `+1` combo, `101%`)** |
| **`[AIR.TAPUP]`** & **`[AIR.KEEPUP]`** | `AIR`/`AUL`/`AUR` on `TAP`/`CHR`/`HLD` | `JCR`<br>`JUS`<br>`ATK / MIS` | `[0.0, +9.0]`*<br>`[-5.0, +14.0]`<br>`[-10.0, +19.0]` | `[0.0, +18.0]`*<br>`[-10.0, +28.0]`<br>`[-20.0, +38.0]` | `[0.0, +150.000]`*<br>`[-83.333, +233.333]`<br>`[-166.667, +316.667]` | *With `LOG = 6 F@60 (100 ms)` IR velocity buffer, upward motion in `[-100 ms, 0 ms]` latches into `0 ms` $\to$ effective `JCR = [-100.0, +150.0] ms` (`JHV` covers entire `JCR`); `DIS_LIMIT = 14 F@60 (233.3 ms)` |
| **`[AIR.FLICKUP]`** | `AIR`/`AUL`/`AUR` on `FLK`/`SLD` | `JCR`<br>`JUS`<br>`ATK / MIS` | `[0.0, +12.0]`*<br>`[-5.0, +17.0]`<br>`[-10.0, +22.0]` | `[0.0, +24.0]`*<br>`[-10.0, +34.0]`<br>`[-20.0, +44.0]` | `[0.0, +200.000]`*<br>`[-83.333, +283.333]`<br>`[-166.667, +366.667]` | *With `LOG = 6 F@60 (100 ms)`, effective `JCR = [-100.0, +200.0] ms` |
| **`[AIR.TAPDOWN]`** & **`[AIR.KEEPDOWN]`** | `ADW`/`ADL`/`ADR` on `TAP`/`CHR`/`HLD` | `JCR`<br>`JUS`<br>`ATK / MIS` | `[-6.0, +6.0]`<br>`[-11.0, +11.0]`<br>`[-16.0, +16.0]` | `[-12.0, +12.0]`<br>`[-22.0, +22.0]`<br>`[-32.0, +32.0]` | `[-100.000, +100.000]`<br>`[-183.333, +183.333]`<br>`[-266.667, +266.667]` | `JHV = ±6.0 F@60 (±100.0 ms)`; requires downward motion |
| **`[AIR.FLICKDOWN]`** | `ADW`/`ADL`/`ADR` on `FLK`/`SLD` | `JCR`<br>`JUS`<br>`ATK / MIS` | `[-6.0, +9.0]`<br>`[-11.0, +14.0]`<br>`[-16.0, +19.0]` | `[-12.0, +18.0]`<br>`[-22.0, +28.0]`<br>`[-32.0, +38.0]` | `[-100.000, +150.000]`<br>`[-183.333, +233.333]`<br>`[-266.667, +316.667]` | `JHV = [-6.0, +9.0] F@60` |
| **`[AIRHOLD]`** | `AHD`/`AHX`/`ASD`/`ASC` interior ticks | `OFFSET`<br>`KEEP_JCR`<br>`KEEP_JUS`<br>`KEEP_ATK`<br>`MIS` | `-0.5`<br>`12.0`<br>`24.0`<br>`36.0`<br>`> 36.0` | `-1.0`<br>`24.0`<br>`48.0`<br>`72.0`<br>`> 72.0` | `-8.333`<br>`200.000`<br>`400.000`<br>`600.000`<br>`> 600.000` | `KEEP_JHV = 12.0` (zero FAST/LATE); level-triggered by IR beam presence (`HEIGHT 75..205`) |
| **`[AIR.ACTION]`** | `AAC` & every `AHD`/`ASD`/`ASC` segment tail | `JCR`<br>`JUS`<br>`ATK / MIS` | `[-6.0, +6.0]`<br>`[-11.0, +11.0]`<br>`[-16.0, +16.0]` | `[-12.0, +12.0]`<br>`[-22.0, +22.0]`<br>`[-32.0, +32.0]` | `[-100.000, +100.000]`<br>`[-183.333, +183.333]`<br>`[-266.667, +266.667]` | `JHV = ±6.0 F@60 (±100.0 ms)`; requires vertical motion / beam change |
| **`[AIR.LADDER]`** | `ALD` (`AirCrush`, `density > 0`) | `JCR` *(all hits)*<br>`MIS` *(timeout)* | `[-16.0, +16.0]`<br>`> +16.0` | `[-32.0, +32.0]`<br>`> +32.0` | `[-266.667, +266.667]`<br>`> +266.667` | `JHV = ±16.0 F@60`; **ONLY `JCR` or `MISS`**; `density <= 0` is decorative (`0` judge units!) |

---

## 3. Side-by-Side 4-Way Architecture Comparison Table

| Dimension / Mechanic | Authentic CHUNITHM v2.50 Arcade (`JudgeTiming.ini` + `.c2s` + Wiki) | Rust Core (`chuni-session` / `chuni-chart` / `chuni-types` / `chuni-ffi`) | Pure Dart Engine (`judge_session_dart.dart` / `c2s_parser.dart` / `models.dart`) | FFI Wrapper (`ChartAwareNativeJudgeSession` & `HybridChuniEngineBridge`) |
| :--- | :--- | :--- | :--- | :--- |
| **`JudgeTiming.ini` Runtime Loading** | Loaded at boot by `JudgeTimingManager` (`60Hz` frame units $\times 16.6667\text{ ms}$). | `ini.rs` parses `.ini`, **BUT `chuni_session_create` uses `JudgeConfig::default()` when `judge_cfg_json == NULL`**! `ini.rs` is never wired in FFI! | `DartFallbackEngine.mount` loads `bin/JudgeTiming.ini` via `JudgeTimingConfig.fromIni`, **but `fromIni` forces `mMs >= aMs + 33.33` and ignores `[KEEP]`, `[AIRHOLD]`, `[AIR.ACTION]`, `[AIR.TAPDOWN]`, `[AIR.LADDER]`**. | **BROKEN (`P0-2`)**: `createSession` (`hybrid_engine_bridge.dart:338`) passes `null` to `_native.sessionCreate`, falsely assuming Rust loads `JudgeTiming.ini` by default! |
| **32-Cell `slider_mask32` Spatial Geometry (`16 cols × 2 vertical rows`)** | 16 horizontal lanes $\times$ 2 **vertical** rows (`cell = 2*lane + row`, `row 0` = upper, `row 1` = lower). Any horizontal lane mask must include **both rows (`3 << 2*c`)**. | **BROKEN (`P0-1`)**: `lane_mask32` (`session.rs:960`) treats bits `0..31` as **32 horizontal half-lanes**! `tol = 1` gives `row 1` ONLY on `lane - 1` (upper-row touch misses!) and `row 0` ONLY on `lane + width` (lower-row touch misses!), and fractional slides drop one row! | **CORRECT**: Converts `sliderMask32` to `laneMask16` (`3 << (lane * 2)`), plus preserves intra-lane 2nd-row rising edges (`judge_session_dart.dart:425–430`). Uses `expand: 1` ($\pm 1$ full lane). | Mixes `cellSpanMask32` (both rows) with `_rustLaneMask32` (half-cell mirror of Rust bug) for neighbor remapping. |
| **`TAP` Timing & Late Timeout** | `JCR ±33.33ms (±2F@60)`, `JUS ±66.67ms (±4F@60)`, `ATK ±100.0ms (±6F@60)` (`±83.33ms` in `TAP.HARD`). Zero early `FAST MISS`; untouched `MISS` right at `+100.0ms (+6F@60)`. | `JudgeConfig::default()`: `33.33 / 66.67 / 100.0`, **but `miss = 133.333ms (+8F@60)`** (33.3ms zombie window where hits are rejected yet `MISS` is delayed). Zero early `FAST MISS` works. | `33.33 / 66.67 / 100.0`, **but `mMs = 133.333ms (+8F@60)`** (even `fromIni` line `112` forces `max(mRaw, a + 33.333)`). Zero early `FAST MISS` works. | Inherits `+133.333ms` timeout from Rust `JudgeConfig::default()`. |
| **Judge Protection / Anti-Roll-In / Dense Stream (`CUT=1`, `FAST_FIX`)** | 1. Exact-lane priority over neighbor tolerance.<br>2. No early `FAST MISS`.<br>3. Lateral slide-in / active Hold neighbor & post-hit `FAST_FIX` (`±2F@60 = 33.33ms`..`66.67ms`) suppresses `FAST ATTACK` on **all `[TAP.*]` heads (`Tap`, `HoldHead`, `SlideHead`)**, plus dense same-lane overlap bisects/suppresses fast `ATTACK`. | Pass 1 exact-lane priority works; Protection 2A + 2B (`66.67ms`) implemented **ONLY on `TapHead` (`session.rs:367, 442`) — MISSING on `HoldHead` and `SlideHead`!** | Pass 1 exact-lane priority works; Protection 2A + 2B implemented **ONLY on `NoteType.tap` (`judge_session_dart.dart:786`) — MISSING on `Hold` and `Slide` heads!** | Wrapper Protection 2 (`hybrid_engine_bridge.dart:1756`) also checks `n.type != NoteType.tap` — **MISSING on `Hold` and `Slide` heads!** |
| **`ExTap` (`CHR`) & `ExHold`/`ExSlide` Heads (`HXD`, `SXD`, `SXC`)** | `±100.0ms (±6F@60)` (`±83.33ms` Hard). **ONLY `JCR` or `MISS`**. `JHV` spans full window $\implies$ **ZERO `FAST` or `LATE` ever**. | **PARTIAL/BUGGY (`P0-5`)**: Promotes grade to `JCR`, **but passes raw `delta_ms` (`±50ms`) to `commit_judgement`, setting `is_fast`/`is_late` and incrementing `fast_count`/`late_count`**! Also `JudgeConfig::default().ex_tap.miss = 133.33ms`, and `ExTap` lacks judge-line slide-over catch. | `ExTap` (`CHR`) awards `JCR` (`deltaMs = 0`, zero FAST/LATE) on rising edge or `[-16.67ms, +exTapMs]` held contact. **BUG**: `ExHold`/`ExSlide` heads (`1116, 1177`) pass raw `delta` with `recordTiming: true`, falsely incrementing `_fastCount`/`_lateCount`! | **BUGGY (`P1-1`, `P1-2`)**: `_stepAuthenticExTaps` (`1560`) & mask (`1670`) omit `expand: 1` neighbor tolerance (causing Rust/Dart double-judge desync on neighbor taps!), and `encodeChartForNativeSession` (`405`) encodes `HXD`/`SXD`/`SXC` as `'CHR'`, breaking ExHold/ExSlide heads in Rust! |
| **`FLICK` (`FLK`)** | `[FLICK.SLASH]`: `WIDTH = w+2` (`±1` lane), direction-agnostic (`L`/`R`) slide $\ge \text{WIDTH\_MOVE}$ (`0.5..1.5` lanes), `CUT = 0`. `JCR` `±83.33ms (±5F@60, JHV=±5F -> 0 FAST/LATE)`; `JUS` `±(83.33..166.67]ms (±10F@60)`. Early touch held/slid into `[-5F,+5F]` $\to$ `JCR`; early swipe + lift before `-5F` $\to$ `FAST JUS`; **tap-only without slide $\to$ `LATE ATTACK` at timeout**; untouched $\to$ `MISS`. Edge flick (`lane=0` or `lane+w=16`) has tap/border relief. | **BROKEN (`P0-3`)**: `(available & mask) != 0` (`session.rs:473`) awards **`JCR` on a stationary single tap without any slide!** Consumes rising bits (`CUT=1` instead of `0`), grades immediately on early contact (`-90ms` $\to$ false `FAST ATTACK`), and `changed_slider` fires when unrelated fingers lift! | Requires 2-lane lateral movement (`popCount >= 2` or `enteredNewLane`); tap-only timeout $\to$ `LATE ATTACK`; early slide $\to$ `JCR`. **BUGS**: Default windows `116.7 / 66.7 / 100 / 133.3ms` mismatch `[FLICK.SLASH]` `83.33 / 166.67ms`; `JC` flick at `+40ms` falsely increments `_lateCount` (`1079`); pre-held 2-lane fingers can fail `enteredNewLane`. | Isolates non-overlapping Flicks from Rust and runs `_stepAuthenticFlicks`. **BUG**: When `_hasNonManagedGroundOverlap` is `true` (`1653`), raw input leaks to Rust `FlickHead`, which steals rising bits from overlapping `Tap`/`Hold` notes and then gets suppressed! |
| **`HOLD` (`HLD`/`HXD`) & `SLIDE` (`SLD`/`SLC`/`SXD`/`SXC`) Head & Ticks** | `PROGJUDGE` octave-folded ticks (`Hold`: interior `< end`; `Slide`: `<= end` unless tail `AIR`/`FLK` attached). Head = `TAP` (or `ExTap`); `Slide` pre-hold catches at `0ms`. Missed head allows mid-body re-catch. Sustain ticks (`[KEEP]`): **`50ms` `JCR`, `100ms` `JUS`, `150ms` `ATK`, `>150ms` `MIS`**, `OFFSET = -8.33ms`, **zero FAST/LATE**, **zero tail-lift timing penalty**. | `chuni-chart` tick counts match `.c2s` `T_JUDGE_HLD`/`T_JUDGE_SLD`! **BUGS**: `JudgeConfig::default()` uses `33.3/66.7/100/133.3ms` instead of `[KEEP]` `50/100/150ms`; **0ms pre-tick release grace** (`-5ms` release $\to$ `MISS`); late tick catch increments `late_count`; mid-hold re-catch after missed head fails to enable `span.head_judged` (Protection 2A). | **BROKEN (`P0-4`, `P0-6`, `P1-4`)**: 1. `C2sParser` ignores `PROGJUDGE`, hardcodes `48` ticks, **adds illegal tail tick to `Hold` & `AirHold`**, and miscomputes `MET` & `CLK_DEF`!<br>2. `DartJudgeSession` `heldAtHead` auto-hits `Hold` head `JC` on stationary full-hold at `-33ms` and hits pre-held `Slide` head as `-66.6ms FAST JUS`!<br>3. Sustain ticks **ONLY emit `JC` (`<=150ms`) or `MISS` (`>150ms`) — NEVER `JUS` or `ATK`**, and fail late re-catches after `tickMs`! | Synthesizes fake held bits across full `holdGraceMs = 150ms` (`1971`), masking real `50..100ms` `JUS` and `100..150ms` `ATK` drops into fake `JCR`! Also samples `sampleNoteLaneWidth` at un-offset `nowMs` instead of `t`. |
| **`AIR` (`Up`/`Down`/`Slant`), `AIR-HOLD`, `AIR-ACTION`, `AIR-CRUSH` (`ALD`)** | `AirUp`: `JCR [-100*, +150]ms` (`+200ms` on Flick), `JUS [-83.3, +233.3]ms`, `ATK [-166.7, +316.7]ms`. `AirDown` & `AirAction`: `±100 / ±183.3 / ±266.7 ms` (**require motion/beam change**). `AirHold`: no judge at `start_tick`, interior `[AIRHOLD]` `200/400/600ms` ticks + segment-end `AirAction` (`AAC`). `ALD` (`AirCrush`): `density<=0` = **0 units (decorative)**; `density>0` = `±266.7ms` **ONLY `JCR` or `MISS`**. | `chuni-chart` handles `ALD (density=0) -> 0 units` properly! **BUGS**: `JudgeConfig::default()` Air windows (`66.7/100/133.3/166.7ms`) are **2x too narrow**; `AirHold` places tick at `start_tick` instead of `(start, end]` + tail `AirAction` and uses `config.air` instead of `[AIRHOLD]` `200/400/600ms`; `AirCrush` ignores `delta_ms < 0`; `AHD..AHD` chains aren't merged. | **BROKEN (`P0-7`, `P0-8`)**: 1. `_stepAirImpulse` (`1305`) & `_stepAirAction` (`1451`) include `(airMask6 != 0 && delta >= 0)` $\implies$ **motionless raised hand auto-JCRs every `AirDown` and `AirAction`!**<br>2. `_stepAirHold` head (`1351`) can NEVER emit `ATTACK` (`JC : J` ternary)!<br>3. Decorative `ALD (density=0)` becomes playable `+1` `NoteType.airAction` unit in `C2sParser` & `DartJudgeSession` (breaking `AutoPlay` & fallback)! | `_parseNativeCompiledChart` (`854`) & `encodeChartForNativeSession` (`378`) collapse `air_crush` (`ALD`) into `NoteType.airAction`, corrupting `AutoPlay` and re-encoded sessions on all charts with decorative 3D `ALD` traces! |
| **`DAMAGE` / `MINE` (`MNE`)** | **`+1` judge unit in `T_JUDGE_TAP` & `T_JUDGE_ALL`**. Active window `[IN, OUT] = [-2.1F, +1.0F]@60 = [-35.000, +16.667] ms`, exact lane (`tol = 0`). Touched $\to$ **`MISS`** (`combo = 0`, breaks FC/AJ); untouched past `+16.667ms` $\to$ **`JCR` (`+1` JC, `+1` combo, `101%` score)**. | **MOSTLY CORRECT** (`+1` unit, untouched $\to$ `JCR`, `tol = 0`, 50ms post-hold tail immunity), **EXCEPT (`P1-5`)**: `MINE_EARLY_WINDOW_MS = 16.667` & `MINE_LATE_WINDOW_MS = 33.333` (`session.rs:10–11`) **SWAP `IN` (`-35.0ms`) and `OUT` (`+16.67ms`)** and clamp `win.miss.min(16.667)`! | **BROKEN (`P0-9`)**: Excludes `NoteType.damage` from `_totalUnits` (`224`) & `C2sParser.totalComboWeight` (`766`); untouched mines give **0 `JC`, 0 combo, 0 score** (`1487`); touched mines increment `_m++` without `_judgedUnits++`, corrupting `totalNotes`, `maxCombo`, `justiceCritical`, and `_maxPossibleScore`! Also swaps `16.67 / 33.33ms`. | **DESYNC BUG (`P0-9`)**: Clamps mine window to `16.67 / 33.33ms` (`1897`), and when a `C2sParser` chart with mines + Flick/ExTap runs through `ChartAwareNativeJudgeSession`, `_totalUnits` excludes mines while Rust emits `JCR` (`+1.01`) per avoided mine, inflating score above `100%`! |
| **1,010,000 Scoring, Combo, `FC` / `AJ`, `FAST/LATE` & Rating** | Uniform unit weight `1.0` (`JCR=101%, JUS=100%, ATK=50%, MIS=0%`). **Exact integer `floor`**: $\lfloor \frac{(101 N_{JC} + 100 N_J + 50 N_A)\times 10000}{N} \rfloor$. `ATK` keeps combo & `FC`, breaks `AJ`; `MIS` breaks combo, `FC`, `AJ`. `FAST/LATE` only outside `JHV`. Rating `500k..800k` linear, `trunc2` floor. | **EXACT** 128-bit integer `floor` score (`session.rs:674`), exact `rating.rs` (`500k..800k` + `trunc2` `+1e-9`), exact `all_judged` `FC`/`AJ` check! **BUG (`P1-6`)**: `is_fast`/`is_late` uses `1e-6 ms` instead of `JHV` (`16.667ms` Tap / full-JCR Air & Flick / never ExTap & ticks). | **BROKEN (`P0-10`, `P1-3`, `P1-7`)**: 1. `_currentScore` uses float **`.round()`** instead of integer `floor` (`GV-6` `332 JC + 1 J` on `N=333` gives `1,009,970` instead of `1,009,969`!)<br>2. `finish()` awards `FC`/`AJ = true` on incomplete/0-hit aborts!<br>3. `ChuniRatingMath` returns `0.0` for `500k..799,999` and lacks `+1e-9` before `.floor()` (`14.90 + 2.15 -> 17.04` instead of `17.05`!), and `ChartFumenMeta.constant` turns `levelDecimal=5` into `.50`! | **BROKEN (`P0-10`)**: Whenever `hasManagedNotes` is `true` (>98% of charts with any Flick or ExTap!), `ChartAwareNativeJudgeSession` (`2230, 2362`) **overwrites** Rust's exact integer floor score and rating with Dart's `.round()` score, incomplete-song `FC`/`AJ`, and buggy `ChuniRatingMath`! |

---

## 4. Prioritized Discrepancy & One-Pass Fix Specification (`P0` / `P1` / `P2`)

Every item below specifies exact file paths, line numbers, root cause, and drop-in formulas so an implementation worker can resolve 100% of discrepancies in a single pass.

---

### `P0 CRITICAL` — Gameplay-Breaking, Wrong Verdict, or Wrong Final Score Bugs

#### `P0-1`: 32-Cell `lane_mask32` Horizontal-vs-Vertical Topology Bug in Rust `session.rs`
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L958-L972) (`pub fn lane_mask32`)
  - [lib.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/lib.rs#L108-L113) (`GV-5` test vectors)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1173-L1181) (`_rustLaneMask32`)
- **Discrepancy**:
  In `GroundSliderEngine` ([ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L155-L157)), `cellIndex = 2 * lane + row` encodes **16 horizontal lanes (`0..15`) $\times$ 2 vertical rows (`row 0` = upper half, `row 1` = lower half)**. `session.rs::lane_mask32` mistakenly computes `start = floor(lane * 2) - tol_half_units` and `end = ceil((lane + width) * 2) + tol_half_units`, treating bits `0..31` as 32 horizontal half-lanes. With `tol = 1`, left neighbor `lane - 1` ONLY sets bit `2*(lane-1) + 1` (**lower row only** — touching upper row misses!), right neighbor `lane + width` ONLY sets bit `2*(lane+width)` (**upper row only** — touching lower row misses!), and fractional moving slides (e.g. `lane = 4.5`) drop the upper row of their left edge lane and the lower row of their right edge lane.
- **Exact Fix**:
  Compute lane span in 16-lane horizontal coordinates first, then activate **both vertical row bits (`0b11 << (2 * l)`)** for every covered lane:
  ```rust
  pub fn lane_mask32(lane: f64, width: f64, tol_half_units: i32) -> u32 {
      let pad = (tol_half_units.max(0) as f64) * 0.5;
      let start_lane = ((lane - pad).floor() as i32).clamp(0, 16);
      let end_lane = ((lane + width.max(0.0) + pad).ceil() as i32).clamp(0, 16);
      if start_lane >= end_lane {
          return 0;
      }
      let mut mask = 0u32;
      for l in start_lane..end_lane {
          mask |= 0b11u32 << (l * 2);
      }
      mask
  }
  ```
  *(Note: For integer `lane = 4.0, width = 4.0`, `tol = 0 -> lanes 4..8 -> 0x0000_FF00`; `tol = 1 (pad = 0.5) -> floor(3.5)=3 .. ceil(8.5)=9 -> lanes 3..9 (both rows!) -> 0x0003_FFC0`.)* Update `_rustLaneMask32` and `GV-5` unit tests to match.

---

#### `P0-2`: `JudgeTiming.ini` Is Never Loaded into Native Rust FFI Sessions + Wrong `JudgeConfig::default()` Windows
- **Files & Lines**:
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L322-L355) (`HybridChuniEngineBridge.createSession`)
  - [chuni-types/src/lib.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-types/src/lib.rs#L451-L520) (`JudgeWindowMs::default`, `JudgeConfig::default`)
  - [ini.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/ini.rs#L120-L246) (`to_judge_config_for_difficulty`)
- **Discrepancy**:
  1. `HybridChuniEngineBridge.createSession` passes `nativeJudgeCfg = null` to `chuni_session_create`, assuming Rust automatically reads `JudgeTiming.ini`. In reality, `chuni_session_create` ([chuni-ffi/src/lib.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-ffi/src/lib.rs#L254-L258)) falls back to `JudgeConfig::default()`, leaving `ini.rs` completely unused at runtime.
  2. `JudgeConfig::default()` has wrong fallback windows: `tap.miss = 133.333` (should be `100.0`, `6F@60`, zero zombie gap after `attack = 100.0`), `ex_tap` (`66.67 / 133.33` instead of `100.0 / 100.0`), `flick` (`50 / 83.33 / 116.67 / 150` instead of `[FLICK.SLASH]` `83.333 / 166.667 / 166.667 / 166.667`), `hold` & `slide` (`33.33 / 66.67 / 100 / 133.33` instead of `[KEEP]` `50.0 / 100.0 / 150.0 / 150.0`), `air` & `air_action` (`66.67 / 100 / 133.33 / 166.67` instead of `[AIR.TAPUP]`/`[AIR.ACTION]` `100..150 / 183.3..233.3 / 266.7..316.7 ms`), and lacks dedicated `air_hold` (`[AIRHOLD]` `200 / 400 / 600 ms`) and `air_crush` (`[AIR.LADDER]` `266.667 ms`).
  3. `ini.rs::to_judge_config_for_difficulty` selects `[TAP.HARD]` (`±83.33ms` ATK) for `diff_idx >= 2`, whereas CHUNITHM uses identical `[TAP.EASY]` (`±33.333 / ±66.667 / ±100.000 ms`) across all difficulties `BASIC`–`ULTIMA` unless an explicit Hard timing profile is requested.
- **Exact Fix**:
  1. Update `JudgeConfig::default()` in `chuni-types/src/lib.rs` (and `JudgeTimingConfig` defaults in `judge_session_dart.dart:26–44`) to exact `JudgeTiming.ini` `60Hz`-derived milliseconds:
     - `tap`: `JCR = 33.333333, JUS = 66.666667, ATK = 100.0, MIS = 100.0`
     - `ex_tap`: `JCR = 100.0, JUS = 100.0, ATK = 100.0, MIS = 100.0`
     - `flick`: `JCR = 83.333333, JUS = 166.666667, ATK = 166.666667, MIS = 166.666667`
     - `hold` & `slide`: `JCR = 50.0, JUS = 100.0, ATK = 150.0, MIS = 150.0` (plus `KEEP_OFFSET_MS = -8.333333`)
     - `air` (`AirDown`/`AirAction` symmetric base; `AirUp` late-extended in `session.rs`): `JCR = 100.0 (AirUp: +150.0), JUS = 183.333333 (AirUp: +233.333333), ATK = 266.666667 (AirUp: +316.666667), MIS = 266.666667 (AirUp: +316.666667)`
     - `air_hold` (new field w/ `#[serde(default)]` or dedicated constant): `JCR = 200.0, JUS = 400.0, ATK = 600.0, MIS = 600.0`
     - `mine`: `IN = -35.0, OUT = +16.666667` (`[-2.1F, +1.0F] @ 60Hz`).
  2. When mounting `mateRoot` in `HybridChuniEngineBridge.mount`, load `<mateRoot>/bin/JudgeTiming.ini` once (read-only) and pass the serialized `JudgeConfig` map (including `judge_offset_ms` and `skill_gauge_mode`) into `_native.sessionCreate`.
  3. In `judge_session_dart.dart:112`, remove `math.max(mRaw, a + 33.333)` so `mMs` equals `LATE_MIS` (`100.0 ms`, `6F@60`) instead of `133.333 ms`.

---

#### `P0-3`: Native Rust `FlickHead` Awards `JUSTICE CRITICAL` on Stationary Single-Tap & Emits False `FAST`
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L462-L482) (`JudgeUnitKind::FlickHead`)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L989-L1085) (`_stepFlick`)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1388-L1515), [L1639-L1656](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1639-L1656)
- **Discrepancy**:
  1. In `session.rs:473`, `if (available & mask) != 0 || slash_hit` immediately resolves `FlickHead` on a **stationary 1-lane press** with `JCR` at `0ms` or `FAST ATTACK` at `-90ms`, and consumes rising bits (`CUT = 1` instead of `[FLICK.SLASH] CUT = 0`).
  2. Because Rust's native Flick logic was broken, `ChartAwareNativeJudgeSession` masked Flick lanes out of `effectiveSliderMask32` and shadow-evaluated Flicks in Dart — **except** when `_hasNonManagedGroundOverlap` is `true` (`hybrid_engine_bridge.dart:1653`), where input leaks into Rust, causing Rust's broken `FlickHead` to steal rising bits from overlapping `Tap`/`Hold` notes and then have its event discarded!
  3. In `DartJudgeSession._stepFlick` (`1079`), `recordTiming: true` with `deltaMs = +40ms` (`<= flickJcMs = 83.33ms`) falsely increments `_lateCount++` on a `JUSTICE CRITICAL` Flick (violating `[FLICK.SLASH] LATE_JHV = 5.0 == LATE_JCR`). Also, pre-holding 2 lanes before `-flickEarlyMs` latches both lanes in `flickInitialLaneMask16`, blocking `enteredNewLane` unless a 3rd lane is entered; and outermost edge flicks (`lane == 0` or `lane + width == 16`) lack `[FLICK.TAP]` outer-bezel relief.
- **Exact Fix**:
  Implement stateful 2-stage `[FLICK.SLASH]` + `[FLICK.TAP]` directly inside Rust `JudgeSession` (per-Flick state: `touched: bool, initial_lane_mask16: u16, last_touch_delta_ms: f64`) AND mirror identically in `DartJudgeSession`:
  - Hitbox: `span16 = lane_range_mask16(lane, width, 1)` (`WIDTH = w + 2`, `CUT = 0` — **never** consume rising bits from `Tap`/`Hold`!).
  - Active window: `delta_ms in [-166.667, +166.667]` (`[-10F, +10F] @ 60Hz`):
    - On first contact (`active16 = current_lane_mask16 & span16 != 0`): set `touched = true, initial_lane_mask16 = active16`. If `(active16.count_ones() >= 2 && (rising_lane16 & span16) != 0)` OR (`(lane == 0.0 || lane + width >= 16.0) && width <= 2.0 && (rising_lane16 & span16) != 0` edge-flick relief with lateral sub-cell/grace swipe): mark slashed!
    - On subsequent frames while `active16 != 0`: if `(active16 & !initial_lane_mask16) != 0` OR `(cell_rising32 & lane_mask32(lane, width, 2)) != 0` across distinct lanes:
      - If `delta_ms < -83.333` (`-5F@60`): keep `slashed_early = true` while finger remains on `span16`; if finger stays/slides into `[-83.333, +83.333]`, commit **`JusticeCritical` with `delta_ms = 0.0` (`is_fast = false, is_late = false`)**! If finger lifts completely off `span16` before `-83.333`, commit **`Justice` (`FAST JUSTICE`, `delta_ms < 0`)**!
      - If `delta_ms in [-83.333, +83.333]`: commit **`JusticeCritical` with `delta_ms = 0.0` (zero FAST/LATE)**!
      - If `delta_ms in (+83.333, +166.667]`: commit **`Justice` (`LATE JUSTICE`, `delta_ms > 0`)**!
  - Timeout `delta_ms > +166.667`:
    - If `touched`: commit **`Attack` (`LATE ATTACK`, `delta_ms = +166.667`, `is_late = true`)**.
    - Else: commit **`Miss`**.
  - Once native Rust `session.rs` implements this directly, remove the lossy Flick bit-masking & event-suppression shadow layer from `ChartAwareNativeJudgeSession`!

---

#### `P0-4`: `Hold`, `Slide`, and `AirHold` Sustain Ticks Must Support 4-Tier `[KEEP]` / `[AIRHOLD]` Grading (`JCR / JUS / ATK / MIS`) & Zero FAST/LATE
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1217-L1263) (`_stepHoldOrSlide`), [L1389-L1419](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1389-L1419) (`_stepAirHold`)
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L518-L533) (`HoldTick | SlideTick`), [L577-L588](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L577-L588) (`AirHoldHead | AirHoldTick`)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1927-L1988) (synthetic `150ms` hold-bit injection)
- **Discrepancy**:
  1. `DartJudgeSession` evaluates every tick immediately at `t >= tickMs` and awards **only `JC` (`t - lastHeldMs <= 150ms`) or `MISS` (`> 150ms`)**, never emitting `JUSTICE` (`50..100ms`) or `ATTACK` (`100..150ms`), and failing to allow late re-catches at `tickMs + 1..150ms`.
  2. `ChartAwareNativeJudgeSession` (`hybrid_engine_bridge.dart:1969–1987`) injects fake held bits into `effectiveSliderMask32` for `holdGraceMs = 150ms`, forcing Rust to award `JC` even when the player released `140ms` early.
  3. Rust `session.rs` has **0ms pre-tick release tolerance** (releasing at `tickMs - 4ms` causes `MISS` even though `[KEEP] OFFSET = -8.333ms` and `KEEP_JCR = 50.0ms`!), uses `tap`/`air` windows instead of `[KEEP]` (`50/100/150ms`) & `[AIRHOLD]` (`200/400/600ms`), and increments `late_count` when a sustain tick is caught late (`session.rs:527, 583`).
- **Exact Fix**:
  Track `last_held_ms` per active `Hold`/`Slide` (and `last_air_present_ms` for `AirHold`), evaluating each sustain tick at `eff_tick_ms = target_ms - 8.333333` (`OFFSET = -0.5 F@60`) with `[KEEP]` (`JCR = 50.0, JUS = 100.0, ATK = 150.0 ms`) for ground and `[AIRHOLD]` (`JCR = 200.0, JUS = 400.0, ATK = 600.0 ms`) for AirHold:
  - At `eff_now_ms >= eff_tick_ms`:
    - Let `drop_gap_ms = eff_now_ms - last_held_ms` (where `is_touching_now` sets `last_held_ms = eff_now_ms`, so `drop_gap_ms = 0.0` if currently held, or equals time since release if finger was held prior to `eff_tick_ms`).
    - **Immediate `JCR`**: if `is_touching_now` and `eff_now_ms - eff_tick_ms <= keep_jcr_ms`, OR if `last_held_ms >= eff_tick_ms - keep_jcr_ms` (held within `keep_jcr_ms` before `eff_tick_ms`!): commit **`JusticeCritical`** (`delta_ms = 0.0`, `record_timing = false`).
    - **Late re-catch (`eff_now_ms in (eff_tick_ms, eff_tick_ms + keep_atk_ms]`)**: if `is_touching_now`, grade `late_dt = eff_now_ms - eff_tick_ms`: `<= keep_jcr_ms -> JCR`, `<= keep_jus_ms -> Justice`, `<= keep_atk_ms -> Attack` (**always `delta_ms = 0.0` / `record_timing = false` so sustain ticks NEVER increment `fast_count` or `late_count`!**).
    - **Timeout (`eff_now_ms > eff_tick_ms + keep_atk_ms`)**: if `last_held_ms >= eff_tick_ms - keep_jus_ms` $\to$ `Justice`; else if `last_held_ms >= eff_tick_ms - keep_atk_ms` $\to$ `Attack`; else $\to$ `Miss` (`record_timing = false`).
  - In `ChartAwareNativeJudgeSession`, cap digitizer tremor bridge grace to `<= 16.67ms` (1 frame @ 60Hz) instead of `150.0ms`, and use `t = nowMs - timingConfig.judgeOffsetMs` instead of raw `nowMs` when sampling `sampleNoteLaneWidth`.

---

#### `P0-5`: `ExTap` (`CHR`) & `ExHold`/`ExSlide` Heads (`HXD`, `SXD`, `SXC`) Increment `fast_count` / `late_count` & Lack Judge-Line Slide-Over Catch in Rust
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L343-L392), [L483-L517](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L483-L517), [L815-L851](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L815-L851)
  - [lib.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/lib.rs#L143-L148)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1109-L1120), [L1166-L1181](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1166-L1181)
- **Discrepancy**:
  In `JudgeTiming.ini` `[EXT.EASY]` (`±100.0ms`) & `[EXT.HARD]` (`±83.33ms`), `FAST_JHV` and `LATE_JHV` span the **entire** hit window (`±6.0F` / `±5.0F`), meaning `ExTap`, `ExHold` head, and `ExSlide` head **NEVER emit `FAST` or `LATE`** (`delta_ms = 0.0`, `is_fast = false`, `is_late = false`), and ONLY ever resolve to `JusticeCritical` or `Miss`. Currently:
  - Rust `session.rs` passes raw `delta_ms` (`±50.0ms`) to `commit_judgement` for `ExTapHead` and `ExSlideHead`, setting `is_fast`/`is_late = true` and incrementing `fast_count`/`late_count`, AND only checks `rising_slider` on `ExTapHead` (missing `[-16.67ms, +100ms]` judge-line slide-over contact).
  - Dart `DartJudgeSession` (`1116, 1177`) passes raw `delta` and `recordTiming: true` for `note.isEx` (`HXD`/`SXD`/`SXC`) heads, incrementing `_fastCount`/`_lateCount` and polluting `_deltaHistoryMs`.
- **Exact Fix**:
  - In `session.rs`, for `JudgeUnitKind::ExTapHead` and `JudgeUnitKind::ExSlideHead`:
    1. Allow hit on rising edge in `[-win.justice_critical, +win.justice_critical]` (`±100.0ms`) **OR** exact-lane held/slide-over contact `(slider_mask32 & lane_mask32(lane, width, 0)) != 0` in `[-16.667, +win.justice_critical]`.
    2. Always pass `report_delta = 0.0` to `commit_judgement` so `is_fast == false`, `is_late == false`, and `fast_count`/`late_count` remain `0` (update `lib.rs:147` test assertion from `assert!(o2.events[0].is_late)` to `assert!(!o2.events[0].is_late)`).
  - In `judge_session_dart.dart:1116, 1177`: when `note.isEx`, force `deltaMs: 0.0` and `recordTiming: false`.
  - Remove the shadow ExTap masking/suppression layer from `ChartAwareNativeJudgeSession` once `session.rs` matches 100%.

---

#### `P0-6`: Pure Dart `C2sParser` Corrupts Variable-`MET` Timelines, Overwrites `RESOLUTION` with `CLK_DEF`, Ignores `PROGJUDGE_BPM`, and Adds Illegal Tail Ticks to `Hold` & `AirHold`
- **Files & Lines**:
  - [c2s_parser.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L110-L115), [L144-L152](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L144-L152), [L215-L237](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L215-L237), [L437-L448](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L437-L448), [L646-L665](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L646-L665), [L766-L777](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L766-L777)
- **Discrepancy**:
  When running in pure Dart fallback (or unit tests parsing `.c2s` via `C2sParser`):
  1. `case 'CLK_DEF':` (`line 111`) overwrites `resolution` with `CLK_DEF`!
  2. `toAbsTick` (`lines 215–237`) integrates variable `MET` measure lengths (with `num` and `den` swapped at `lines 146–147`!), whereas serialized `.c2s` coordinates **always** use fixed `absTick = measure * resolution + tick` (`specs/c2s_judge_math.md` §1.3).
  3. `buildHoldTicks` (`lines 437–448`) hardcodes `tickInterval = resolution ~/ 8` (`48`) ignoring `PROGJUDGE_BPM` / `PROGJUDGE_AER` octave folding, and unconditionally pushes `endTick` onto **`Hold` (`HLD`/`HXD`)** (which must have **0 tail ticks**, `include_end = false`!) and **`Slide`** even when an `AIR*` or `FLK` is attached to the tail!
- **Exact Fix**:
  1. Remove `case 'CLK_DEF':` from modifying `resolution` (`c2s_parser.dart:111`).
  2. Replace `toAbsTick(measure, tick)` with `measure * resolution + tick` (`c2s_parser.dart:237`), and parse `MET <m> <t> <den> <num>` (`den = parts[3], num = parts[4]`).
  3. Parse `PROGJUDGE_BPM` (default `240.0`) and `PROGJUDGE_AER` (default `0.999`) headers, implement `computeProgjudgeStepTicks(bpmAtTick(cur), progjudgeBpm, progjudgeAer, resolution)`, and set `includeEnd = false` for `HLD`/`HXD`, `includeEnd = !hasAttachedTailAirOrFlick` for `SLD`/`SLC`/`SXD`/`SXC`, and `(start, end]` (`includeStart = false, includeEnd = !hasAttachedTailAirOrAld`) for `AHD`/`AHX`/`ASD`/`ASC`.

---

#### `P0-7`: Motionless Raised Hand Auto-Hits Every `AirDown` and `AirAction` as `JUSTICE CRITICAL` in `DartJudgeSession` + `AirHold` Head Can Never Emit `ATTACK`
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1304-L1306) (`_stepAirImpulse`), [L1351](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1351) (`_stepAirHold`), [L1451](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1451) (`_stepAirAction`)
- **Discrepancy**:
  1. In `_stepAirImpulse` (`line 1305`), `isDown` (`ADW`/`ADL`/`ADR`) includes `|| (airMask6 != 0 && delta >= 0)`, and `_stepAirAction` (`line 1451`) includes `|| (airMask6 != 0 && delta >= 0)`. Holding a hand completely motionless in the air (`airMask6 = 0x3F, airMotion = 0`) automatically hits **100% of `AirDown` and `AirAction` notes as `JUSTICE CRITICAL` at `delta = 0.0`** without any downward or wave motion!
  2. In `_stepAirHold` (`line 1351`), `kind: delta.abs() <= config.airJcMs ? JudgeKind.justiceCritical : JudgeKind.justice` can never emit `JudgeKind.attack` even when `delta.abs() > config.airJMs`.
- **Exact Fix**:
  - Remove `(airMask6 != 0 && delta >= 0)` from `isDown` (`line 1305`, keep only `airMotionDown || airMotion < 0 || airFalling`) and from `_stepAirAction` (`line 1451`, keep only `airMotion != 0 || airChanged`). For `AirUp` (`line 1306`), restrict passive held presence to high beams within `JCR` (`(airMask6 & 0x30) != 0 && delta >= 0.0 && delta <= config.airUpJcLateMs`), matching `session.rs:550–553`.
  - Fix `_stepAirHold` (`line 1351`) classification (and align `AirHold` ticks/tail with **P1-8**).

---

#### `P0-8`: Decorative `ALD` (`AirCrush` with `density == 0`, 212,041 Corpus Notes) Turns into Playable `AirAction` Judge Units in Dart & FFI Re-Encoding
- **Files & Lines**:
  - [models.dart](file:///E:/ChuniPort/mobile-app/lib/core_types/models.dart#L25-L41) (`enum NoteType`)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L364-L410) (`encodeChartForNativeSession`), [L854](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L854) (`_parseNativeCompiledChart`)
  - [c2s_parser.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L646-L665) (`case 'ALD'`)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L221-L238), [L631-L643](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L631-L643)
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L601-L608) (`JudgeUnitKind::AirCrush`)
- **Discrepancy**:
  1. `_parseNativeCompiledChart` (`hybrid_engine_bridge.dart:854`) maps `'air_crush'` (`ALD`) to `NoteType.airAction` with `tickTimesMs = []` when `density == 0`. `DartJudgeSession` (`235`) then counts every `NoteType.airAction` as `+1` judge unit (even when `density == 0`!), and `C2sParser` (`646`) unconditionally emits `+1` `NoteType.airAction` for every `ALD` line without checking `density <= 0` (`col 5`). This corrupts `totalNotes`, `AutoPlay`, fallback play, and `encodeChartForNativeSession` across every chart containing 3D decorative `ALD` art!
  2. For playable `ALD` (`density > 0`), `[AIR.LADDER]` in `JudgeTiming.ini` grants `JCR` on `air_present` across the full `[-16F, +16F] @ 60Hz` (`[-266.667, +266.667] ms`) window (`ONLY JCR or MISS`), whereas `session.rs:602` restricts `AirCrush` to `delta_ms >= 0.0` (ignoring early swipes in `[-266.67ms, 0)`), and `DartJudgeSession` judges multi-tick `ALD` as a single 1-unit `AirAction` requiring motion instead of per-tick `air_present` `JCR`!
- **Exact Fix**:
  1. Add `NoteType.airCrush` to `models.dart` (or respect `tickTimesMs` on `airCrush`):
     - `density <= 0` (`tickTimesMs.isEmpty`): **0 judge units** (`totalComboWeight += 0`, visual render only!).
     - `density > 0`: **`tickTimesMs.length` judge units** (`{start_tick + m * density <= end_tick}`), each judged inside `[-266.667, +266.667] ms` by `airPresent` (`airMask6 != 0 || airMotion != 0`) $\to$ **`JusticeCritical` (`deltaMs = 0.0`, `recordTiming = false`)**, or `> +266.667 ms` $\to$ **`Miss`**.
  2. In `session.rs:602`, change `if delta_ms >= 0.0 && air_present` to `if delta_ms >= -win.justice_critical && delta_ms <= win.justice_critical && air_present` (with `air_crush` window = `266.667 ms`).
  3. Map `'air_crush' <-> NoteType.airCrush` cleanly in `_parseNativeCompiledChart` and `encodeChartForNativeSession` (preserving `raw_opcode: 'ALD'` and `judge_ticks_ms`).

---

#### `P0-9`: `DAMAGE` / `MINE` (`MNE`) Excluded from Total Units & Score in Dart + Inverted `[IN, OUT]` Window (`[-16.67, +33.33]` vs Authentic `[-35.0, +16.67] ms`)
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L39-L40), [L224](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L224), [L670-L674](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L670-L674), [L1476-L1515](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1476-L1515)
  - [c2s_parser.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/c2s_parser.dart#L766-L768)
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L9-L11), [L295-L306](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L295-L306), [L534-L548](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L534-L548)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1897-L1898)
- **Discrepancy**:
  1. Official `.c2s` footers (`T_JUDGE_TAP = T_NUM_TAP + T_NUM_CHR + T_NUM_MNE`, verified on `8206_05.c2s` with `142 MNE`) and WIKIWIKI.jp confirm every `MNE` is **`+1` judgement unit**: avoiding it past `OUT` awards **`JUSTICE CRITICAL` (`+1` JC, `+1` combo, `101%` weight)**; touching it inside `[IN, OUT]` awards **`MISS` (`+1` Miss, `combo = 0`, `0%` weight)**. `DartJudgeSession` and `C2sParser` skip `NoteType.damage` in `_totalUnits` / `totalComboWeight` and award nothing when avoided, desyncing `totalNotes`, `maxCombo`, `justiceCritical`, `_maxPossibleScore`, and FFI `encodeChartForNativeSession` reconciliation!
  2. `JudgeTiming.ini` `[MINE]` (lines `75–77`) specifies **`IN = -2.1 F@60 = -35.000 ms`** and **`OUT = +1.0 F@60 = +16.667 ms`**. All three files (`session.rs:10–11`, `judge_session_dart.dart:39–40`, `hybrid_engine_bridge.dart:1897–1898`) inverted/hardcoded `[-16.667, +33.333] ms` and clamped `mineBeforeMs` to `16.667`, discarding `IN = -35.0 ms` even when `JudgeTiming.ini` was parsed!
- **Exact Fix**:
  1. Set default mine bounds to `MINE_EARLY_WINDOW_MS = 35.0` (`2.1 F@60 = 4.2 F@120`) and `MINE_LATE_WINDOW_MS = 16.666667` (`1.0 F@60 = 2.0 F@120`) in `session.rs`, `judge_session_dart.dart`, and `hybrid_engine_bridge.dart` (do not clamp `35.0` down to `16.667`; update `lib.rs:677` test from `-25ms` to `-40ms`).
  2. Include `NoteType.damage` (`+1` unit) in `C2sParser` `totalComboWeight` and `DartJudgeSession._totalUnits`; when `delta > config.mineAfterMs` untouched (including in `_stepAutoPlay`), call `_recordJudge(note: note, kind: JudgeKind.justiceCritical, deltaMs: 0.0, nowMs: t, outEvents: outEvents, recordTiming: false)`; when touched inside `[-config.mineBeforeMs, +config.mineAfterMs]`, call `_recordJudge(..., kind: JudgeKind.miss, ..., recordTiming: false)` (plus extra `-0.04` damage gauge penalty).

---

#### `P0-10`: Floating-Point `.round()` vs Exact 128-Bit Integer `floor` in `1,010,000` Score Calculation (`DartJudgeSession` & `ChartAwareNativeJudgeSession`)
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L248), [L1541-L1553](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1541-L1553), [L1610-L1617](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1610-L1617)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1088), [L1354-L1365](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1354-L1365), [L2222-L2231](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L2222-L2231)
  - [native_ffi_loader.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/native_ffi_loader.dart#L635), [L786-L794](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/native_ffi_loader.dart#L786-L794), [L816-L820](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/native_ffi_loader.dart#L816-L820)
- **Discrepancy**:
  Authentic CHUNITHM arcade (and Rust `rating.rs::calc_score`) truncates via integer floor:
  $$\text{score} = \left\lfloor \frac{(101 \cdot N_{\text{JCR}} + 100 \cdot N_{\text{JUS}} + 50 \cdot N_{\text{ATK}}) \times 10,000}{N_{\text{total}}} \right\rfloor$$
  Dart uses `((_earnedWeight / _totalUnits) * 1000000.0).round()`. On Golden Vector `GV-6` (`N = 333, 332 JCR + 1 JUS`), `336320000 / 333 = 1009969.9699...`, so Dart `.round()` returns **`1,009,970`** instead of authentic **`1,009,969`** (off by `+1`), and because `ChartAwareNativeJudgeSession` activates `hasManagedNotes = true` whenever a chart contains any `Flick` or `ExTap` (>98% of charts!), it **overwrites** Rust's exact integer score with Dart's `.round()` score!
- **Exact Fix**:
  Replace `double _earnedWeight` in `DartJudgeSession`, `ChartAwareNativeJudgeSession`, and `NativeChuniJudgeSession` with exact 64-bit integer `int _earnedWeightX100 = 0` (`+101` for `JC`, `+100` for `J`, `+50` for `A`, `+0` for `M`):
  ```dart
  int get _currentScore => _totalUnits <= 0
      ? 0
      : ((_earnedWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);

  int get _maxPossibleScore {
    if (_totalUnits <= 0) return 0;
    final remaining = math.max(0, _totalUnits - _judgedUnits);
    final maxWeightX100 = _earnedWeightX100 + remaining * 101;
    return ((maxWeightX100 * 10000) ~/ _totalUnits).clamp(0, 1010000);
  }
  ```

---

### `P1 MAJOR` — Mechanic, Protection, Rating, or FAST/LATE Parity Bugs

#### `P1-1`: Protection 2 (Anti-Roll-In & `66.67 ms` Post-Hit Early-Attack Lockout) Missing on `HoldHead` and `SlideHead` + Mid-Hold Re-Catch Protection Gap
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L367), [L442](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L442), [L800-L812](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L800-L812)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1087-L1132), [L1146-L1193](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1146-L1193)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1755-L1775)
- **Discrepancy**:
  1. `HoldHead` and non-Ex `SlideHead` use `JudgeTapChecker` (`[TAP.*] CUT = 1, FAST_FIX = -2.0`) in CHUNITHM, yet `filter_fast_attack_protected_bits` / `_filterFastAttackProtectedLanes16` currently guards `unit_kind == JudgeUnitKind::TapHead` / `note.type == NoteType.tap` ONLY, leaving `HoldHead` and `SlideHead` unprotected against `-85ms` lateral roll-in `FAST ATTACK`s.
  2. Also add dense-stream same-lane `FAST_FIX` overlap clamping: when an unjudged or just-judged note $N_1$ at $t_1$ overlaps horizontally with $N_2$ at $t_2 > t_1$ and $t_2 - t_1 < 133.33\text{ ms}$, suppress $N_2$'s `FAST ATTACK` (and before $\max(t_1 + 33.33\text{ ms}, \frac{t_1 + t_2}{2})$) so high-BPM streams/jacks (`BPM >= 225`) don't leak early `ATTACK`s.
  3. In `session.rs:800–805`, include `JudgeUnitKind::HoldTick | JudgeUnitKind::SlideTick` when setting `span.head_judged = true` so mid-hold re-catching after a missed head activates `active_hold_neighbor_mask16` (Protection 2A).

---

#### `P1-2`: `encodeChartForNativeSession` Breaks `ExHold` (`HXD`) & `ExSlide` (`SXD`/`SXC`) + `_stepAuthenticExTaps` Missing `±1` Neighbor Fallback
- **Files & Lines**:
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L405), [L1560](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1560), [L1670](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L1670)
- **Discrepancy**:
  1. `hybrid_engine_bridge.dart:405` serializes `'raw_opcode': n.isEx ? 'CHR' : nativeKind(n.type).toUpperCase()`. When `n` is an ExHold or ExSlide (`n.isEx == true`), Rust `session.rs:1126, 1140` checks `raw_opcode == "HXD"` / `"SXD"` / `"SXC"` — so `'CHR'` fails to match, demoting every Dart-encoded ExHold and ExSlide head to a normal non-Ex `HoldHead` / `SlideHead`!
  2. `_stepAuthenticExTaps` (`1560`) and its Rust isolation mask (`1670`) omit `expand: 1`, causing neighbor-lane taps on ExTaps to leak into Rust Pass 2 while `_stepAuthenticExTaps` later emits a duplicate `MISS`.
- **Exact Fix**:
  1. In `encodeChartForNativeSession` (`line 405`):
     ```dart
     final rawOpcode = switch (n.type) {
       NoteType.exTap => 'CHR',
       NoteType.hold => n.isEx ? 'HXD' : 'HLD',
       NoteType.slide => n.isEx ? 'SXD' : 'SLD',
       NoteType.slideCurve => n.isEx ? 'SXC' : 'SLC',
       NoteType.airCrush => 'ALD',
       _ => nativeKind(n.type).toUpperCase(),
     };
     ```
  2. Eliminate `_stepAuthenticExTaps` once `P0-5` lands in `session.rs` (or add Pass-1 `expand: 0` + Pass-2 `expand: 1` parity).

---

#### `P1-3`: Incomplete / Early-Aborted Sessions Falsely Return `isFullCombo: true` & `isAllJustice: true` in Dart & FFI Wrapper
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1670-L1671) (`DartJudgeSession.finish`)
  - [hybrid_engine_bridge.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/hybrid_engine_bridge.dart#L2371-L2372) (`ChartAwareNativeJudgeSession.finish`)
  - [native_ffi_loader.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/native_ffi_loader.dart#L738-L739) (`NativeChuniJudgeSession.finish`)
- **Discrepancy**:
  `_isFullCombo` and `_isAllJustice` start `true` and only flip to `false` on `Miss` / `Attack`. Unlike Rust `session.rs:633–635` (`all_judged = total_notes > 0 && judged_count == total_notes`), `finish()` in Dart never checks `_judgedUnits == _totalUnits`, so aborting/finishing a song early with unjudged notes awards `FULL COMBO` and `ALL JUSTICE` on a `0`-score play!
- **Exact Fix**:
  In `finish()`:
  ```dart
  final allJudged = _totalUnits > 0 && _judgedUnits >= _totalUnits;
  isFullCombo: allJudged && _isFullCombo && _m == 0,
  isAllJustice: allJudged && _isAllJustice && _a == 0 && _m == 0,
  ```

---

#### `P1-4`: `DartJudgeSession` Stationary Pre-Hold Auto-Hits `Hold` Head `JC` & Prematurely Hits `Slide` Head as `-66.6 ms FAST JUSTICE`
- **Files & Lines**:
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1154-L1173) (`_stepHoldOrSlide`)
- **Discrepancy**:
  `heldAtHead = delta >= -(isSlide ? config.jMs : config.jcMs) && delta <= config.aMs && (currentLaneMask16 & headTouchSpan) != 0` allows a **stationary finger with zero rising edge** to auto-hit every `Hold` head as `JUSTICE CRITICAL` at `-33.33ms` ("全押し放置") and forces a pre-positioned `Slide` finger ("置きスライド") to fire immediately at `-66.6ms` as **`FAST JUSTICE`** instead of waiting until `delta >= 0.0` for `JUSTICE CRITICAL`!
- **Exact Fix**:
  - `Hold` (`NoteType.hold`): require `risingHit != 0` (unless `note.isEx`, which allows `heldAtJudgeLine` at `[-16.67ms, +exTapMs]` -> `JCR`).
  - `Slide` (`NoteType.slide` / `NoteType.slideCurve`): require `risingHit != 0` inside `[-headBound, +headBound]` **OR** pre-held catch at the judge line `delta >= 0.0 && delta <= config.jcMs && (currentLaneMask16 & forgivenSpan) != 0` $\to$ `JudgeKind.justiceCritical` (`deltaMs = 0.0`), matching `session.rs:503–509`!

---

#### `P1-5`: Asymmetric Air Timing Windows (`[AIR.TAPUP]`, `[AIR.FLICKUP]`, `[AIR.TAPDOWN]`, `[AIR.ACTION]`) Too Narrow in Both Rust & Dart
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L549-L600), [L695-L711](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L695-L711)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L36-L38), [L120-L122](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L120-L122), [L1284-L1333](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1284-L1333), [L1435-L1473](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1435-L1473)
- **Discrepancy**:
  `JudgeTiming.ini` gives `AirUp` a generous late-biased window (`JCR = [-100.0*, +150.0] ms` on Tap/Hold, `[-100.0*, +200.0] ms` on Flick/Slide; `JUS` up to `+233.3 / +283.3 ms`; `ATK` up to `+316.7 / +366.7 ms` — because the player's hand leaves the slider *after* hitting the ground parent note at `0ms`!) and gives `AirDown` & `AirAction` `±100.0 / ±183.333 / ±266.667 ms`. Rust defaults to `±66.67 / ±100 / ±133.33 ms` and Dart defaults to `±83.33 / ±116.67 / ±150.0 ms`, making real physical hand raises after ground taps drop to `JUSTICE` / `ATTACK` / `MISS`!
- **Exact Fix**:
  Evaluate `AirUp` with `fast: [-166.667, -83.333, -100.0 (via LOG=6f latch)]` / `late: [+150.0 (+200.0 if parent is Flick/Slide), +233.333, +316.667] ms`, and `AirDown` / `AirAction` with symmetric `±100.0 / ±183.333 / ±266.667 ms`. Clamp `delta_ms` to `0.0` (zero FAST/LATE) whenever an Air note hits `JusticeCritical`.

---

#### `P1-6`: `FAST` / `LATE` Classification Mismatch Across Rust (`1e-6 ms`), Dart (`16.67 ms`), and UI Display (`1.0 ms`)
- **Files & Lines**:
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L815-L817), [L845-L850](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L845-L850)
  - [models.dart](file:///E:/ChuniPort/mobile-app/lib/core_types/models.dart#L127-L142) (`FastLateDisplayMode.shouldDisplayFor`), [L713-L716](file:///E:/ChuniPort/mobile-app/lib/core_types/models.dart#L713-L716)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1569-L1576)
- **Discrepancy**:
  In `JudgeTiming.ini`, `FAST_JHV` / `LATE_JHV` defines the center deadband where hits emit **neither FAST nor LATE**:
  - `Tap` / `HoldHead` / `SlideHead`: `JHV = ±1.0 F@60 = ±2.0 F@120 = ±16.667 ms` (`FAST/LATE JC` only for `16.667 < |delta_ms| <= 33.333 ms`).
  - `ExTap` / `ExHoldHead` / `ExSlideHead` / `HoldTick` / `SlideTick` / `AirHoldTick` / `AirCrush` / `Mine`: **NEVER FAST or LATE** (`JHV` = entire window).
  - `Flick` / `AirUp` / `AirDown` / `AirAction`: `JHV == JCR` (**NEVER FAST or LATE on `JusticeCritical`**, only on `Justice` and `Attack`!).
  Currently, Rust `session.rs:815` uses `eps = 1e-6` (counting `+0.1ms` center hits as `LATE`), while `FastLateDisplayMode.shouldDisplayFor` (`models.dart:131`) uses `deltaMs.abs() <= 1.0` instead of `16.667` (flashing `FAST`/`LATE` popups on `+2ms` `JC` taps in `ALL (含JC)` mode!).
- **Exact Fix**:
  - Set `JHV_TAP_MS = 1000.0 / 60.0` (`16.666667 ms`).
  - For `TapHead`, `HoldHead`, `SlideHead`: `is_fast = delta_ms < -JHV_TAP_MS`, `is_late = delta_ms > JHV_TAP_MS`.
  - For `FlickHead`, `AirUp`, `AirDown`, `AirAction`: `is_fast = grade != JusticeCritical && delta_ms < 0.0`, `is_late = grade != JusticeCritical && delta_ms > 0.0`.
  - For `ExTapHead`, `ExSlideHead`, `HoldTick`, `SlideTick`, `AirHoldHead`, `AirHoldTick`, `AirCrush`, `Mine`: `is_fast = false, is_late = false`.
  - In `models.dart:131` (`FastLateDisplayMode.shouldDisplayFor`): when `kind == JudgeKind.justiceCritical`, require `deltaMs.abs() > 16.667`!

---

#### `P1-7`: Dart `ChuniRatingMath` (`< 800,000` Curve Missing + IEEE-754 `17.05 -> 17.04` Floor Bug) & `ChartFumenMeta.constant` `< 10` Decimal Bug
- **Files & Lines**:
  - [models.dart](file:///E:/ChuniPort/mobile-app/lib/core_types/models.dart#L196-L200) (`ChartFumenMeta.constant`), [L1605-L1646](file:///E:/ChuniPort/mobile-app/lib/core_types/models.dart#L1605-L1646) (`ChuniRatingMath`)
- **Discrepancy**:
  1. `ChuniRatingMath.singleSongRating` (`line 1626`) returns `0.0` for all scores in `500,000 .. 799,999` (`C / B / BB`), whereas authentic CHUNITHM & `rating.rs:85–88` interpolate linearly `((constant - 5.0).clamp(0, inf) * 0.5) * ((score - 500000) / 300000.0)`.
  2. `(raw * 100).floor() / 100.0` (`lines 1628, 1645`) lacks `+ 1e-9` before `.floor()`: for `constant = 14.90, score = 1009000`, IEEE-754 evaluates `14.90 + 2.15 = 17.049999999999997`, flooring to **`17.04` instead of `17.05`**!
  3. `ChartFumenMeta.constant` (`line 198`) checks `levelDecimal >= 10 ? levelDecimal / 100.0 : levelDecimal / 10.0`. In SEGA `Music.xml`, `<levelDecimal>` is **always** hundredths (`0..99`, e.g. `0` = `.00`, `50` = `.50`, `5` = `.05`); dividing `< 10` by `10.0` turns `14.05` into `14.50`!
- **Exact Fix**:
  - Add `static double trunc2(double x) => (!x.isFinite || x <= 0.0) ? 0.0 : ((x * 100.0 + 1e-9).floorToDouble() / 100.0);` in `ChuniRatingMath`, add the `500000 <= score < 800000` branch matching `rating.rs:61–91`, and floor individual entries with `trunc2` in `calculateTotalRating`.
  - In `ChartFumenMeta.constant` (`models.dart:198`), use `level + (levelDecimal / 100.0)` unconditionally (matching `xml_parsers.rs` and `specs/c2s_judge_math.md` §4.1).

---

#### `P1-8`: `.c2s` `AirHold` (`AHD`/`AHX`/`ASD`/`ASC`) Tick Placement (`T_PROG_80/85` Proof: No Judge at `start_tick`, Tail `AirAction` at `end_tick`) & `AHD..AHD` Chaining
- **Files & Lines**:
  - [compiler.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-chart/src/compiler.rs#L550-L602), [L704-L743](file:///E:/ChuniPort/core-sdk/crates/chuni-chart/src/compiler.rs#L704-L743), [L786-L837](file:///E:/ChuniPort/core-sdk/crates/chuni-chart/src/compiler.rs#L786-L837)
  - [session.rs](file:///E:/ChuniPort/core-sdk/crates/chuni-session/src/session.rs#L1177-L1185)
- **Discrepancy**:
  Proven mathematically against `0003_00.c2s` (`T_PROG_80 = 18, T_PROG_85 = 18` on `AHD 76 0 4 4 HLD 192`), `0428_04.c2s` (`T_JUDGE_AIR = 65` where 2 `AHX` tails attach to `ALD` at `8:96` & `12:96`), and `8206_05.c2s` (`T_REC_AHD = 296 -> T_NOTE_AHD = 152, T_NUM_AAC = 296`):
  1. An `AHD`/`AHX`/`ASD`/`ASC` segment `[start_tick, end_tick]` does **NOT** place an `AirHold` judge unit at `start_tick` (where the player's hand is on the ground slider hitting the parent `TAP`/`CHR`/`HLD`/`SLD`!). Instead, it places interior `[AIRHOLD]` presence ticks at `{start_tick + step, ..., < end_tick}` and places a purple **`AirAction` (`AAC`)** unit at `end_tick` (suppressed if an explicit `AIR*` or playable `ALD` attaches at `end_tick` on overlapping lanes).
  2. Continuation `AHD`/`AHX` records with `parent_type == "AHD" | "AHX" | "ASD" | "ASC"` chain onto the preceding `AirHold` (preserving `AirAction` joint checks at intermediate segment endpoints while stepping `PROGJUDGE` continuously across the chain).

---

### `P2 MINOR` — Input Edge-Cases, Interpolation Polish & Gauge Modes

#### `P2-1`: `AirInputMode.sliderSwipeUp` Latches `_SwipeAirState.airRaised` (`airMask6 = 0x3F`) Until `PointerUp` Even After Finger Returns to Ground Slider
- **Files & Lines**:
  - [air_input_controller.dart](file:///E:/ChuniPort/mobile-app/lib/input/air_input_controller.dart#L558-L588) (`AirInputController.observeSliderPointerMove`)
- **Discrepancy**:
  Once a slider pointer swipes upward into `_SwipeAirState.airRaised` (`track.airMask6 = 0x3F`), there is no state transition back to `_SwipeAirState.ground` while the finger stays on glass. If a player swipes up for an `AIR-UP` while holding a ground note and then slides their finger back down onto the ground slider to follow a 15-second `SLIDE`, `airMask6` remains stuck at `0x3F` for the entire 15 seconds, causing `high_beam_held` to prematurely trigger subsequent `AirUp` notes.
- **Exact Fix**:
  When `track.state == _SwipeAirState.airRaised` and the pointer returns downward into the lower half of the ground slider (`normY >= 0.55` after a downward swipe pulse has completed, or `normY >= 0.75` steady for `> 120ms`), transition `track.state = _SwipeAirState.ground` and `track.airMask6 = 0`.

---

#### `P2-2`: Two-Finger Sub-`7 ms` Same-Cell Alternating Jack Preemption in `GroundSliderEngine`
- **Files & Lines**:
  - [ground_slider_engine.dart](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L273-L312) (`handlePointerDown`), [L720-L745](file:///E:/ChuniPort/mobile-app/lib/input/ground_slider_engine.dart#L720-L745) (`_computeCombinedMask32`)
- **Discrepancy**:
  If Pointer 1 lifts off cell `k` (setting `_cellGraceUntilMs[k] = nowMs + 7.0`) and Pointer 2 lands on the **exact same cell `k`** `< 7.0 ms` later, `touchMask | graceMask` stays `1` continuously without a `0 -> 1` transition in `sliderMask32`.
- **Exact Fix**:
  Track `_freshRetapCellMask32` when `handlePointerDown` lands on a cell that was held *only* by `_cellGraceUntilMs` (zero other active pointers occupying `k`), and either clear `k` for 1 frame or pass/consume the rising edge cleanly so sub-`7ms` 2-finger single-cell jacks never drop an edge.

---

#### `P2-3`: Unified Curved Slide Sampling (`gameplay_screen.dart` Hermite vs Catmull-Rom) & Dart `SkillGaugeMode` Parity
- **Files & Lines**:
  - [gameplay_screen.dart](file:///E:/ChuniPort/mobile-app/lib/app/gameplay_screen.dart#L547-L574) (`_sampleSlideLaneWidthAt`)
  - [judge_session_dart.dart](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L369-L405), [L1543-L1564](file:///E:/ChuniPort/mobile-app/lib/engine_bridge/judge_session_dart.dart#L1543-L1564)
- **Discrepancy**:
  1. `gameplay_screen.dart:569` uses cubic Hermite smoothstep `u * u * (3 - 2 * u)` instead of `DartJudgeSession.sampleNoteLaneWidth` (Catmull-Rom); unify callers on `DartJudgeSession.sampleNoteLaneWidth` (and skip re-applying Catmull-Rom when `slidePoints` are already subdivided by Rust `chuni-chart`).
  2. Port Rust `session.rs:867–921` 4-mode `SkillGaugeMode` (`Normal`, `Guard`, `Hard`, `Absolute`) + `Gauge.xml` difficulty scaling (`Basic..Expert` vs `Master..WE`) to `DartJudgeSession` so fallback/AutoPlay gauge progression matches Native FFI 1:1.

---

## 5. Verification Checklist for One-Pass Patch Acceptance

1. **Unit Calibration**: All `JudgeTiming.ini` tests verify `1.0 F_ini = 16.666667 ms = 2.0 F_120`, with `Tap JCR = ±33.333 ms`, `JUS = ±66.667 ms`, `ATK = ±100.000 ms`, `MIS = +100.000 ms`.
2. **32-Cell Spatial Matrix**: `lane_mask32(4.0, 4.0, 1) == 0x0003_FFC0` (covering **both** upper row `0` and lower row `1` of lanes `3..9`), and fractional moving Slide `lane = 4.5, width = 2.0` responds identically on upper and lower slider rows.
3. **`Flick` Parity**: Single stationary tap on `FLK` resolves to `LATE ATTACK` at `+166.67 ms` (never `JCR`); early 2-lane swipe in `[-166.67, +83.33] ms` held into `[-83.33, +83.33] ms` resolves to `JCR` with `fastCount == 0, lateCount == 0`; untouched resolves to `MISS`; overlapping `Tap + Flick` chords never drop either note.
4. **`ExTap` / `ExHold` / `ExSlide` Parity**: Hits anywhere in `±100.0 ms` (and judge-line slide-over in `[-16.67, +100.0] ms`) resolve strictly to `JCR` with `fastCount == 0, lateCount == 0`; untouched resolves to `MISS`.
5. **`Hold` / `Slide` / `AirHold` `[KEEP]` 4-Tier Parity**: Continuous hold or `<= 50 ms` (`<= 200 ms` AirHold) gap $\to$ `JCR`; `(50, 100] ms` (`(200, 400] ms` AirHold) gap/re-catch $\to$ `JUSTICE`; `(100, 150] ms` (`(400, 600] ms` AirHold) gap/re-catch $\to$ `ATTACK`; `> 150 ms` (`> 600 ms` AirHold) $\to$ `MISS`; zero `fastCount`/`lateCount` on sustain ticks; zero tail-release timing penalty.
6. **`Air` / `AirCrush` / `Mine` Parity**: Motionless raised hand hits `AirHold` & `AirCrush` (`ALD density > 0`, `±266.67 ms` `JCR`) and high-beam `AirUp`, **never** `AirDown` or `AirAction`; decorative `ALD (density == 0)` emits `0` judge units in both Rust and Dart (`AutoPlay` & manual); `Mine` (`[-35.0, +16.67] ms`, `tol = 0`) counts as `+1` unit (`JCR` when avoided, `MISS` when touched).
7. **Exact Scoring, Combo, `FC`/`AJ` & Rating**: `calc_score(332, 1, 0, 333) == 1_009_969` (integer `floor`, never `1,009,970`) identically across Rust, Dart, and FFI Wrapper; `ATTACK` increments combo and preserves `FULL COMBO` while breaking `ALL JUSTICE`; `MISS` resets combo to `0` and breaks `FULL COMBO`; incomplete plays (`judged < total`) return `isFullCombo = false, isAllJustice = false`; `singleSongRating(14.90, 1009000) == 17.05` in both Rust and Dart.
