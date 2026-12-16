# CHUNITHM X-VERSE (v2.50) Authentic Stage, Notes, Bitmap Digits, Judge Art & FX Specification

> **Document Path**: `specs/authentic_stage_fx.md`  
> **Author**: `carbon-stage-fx-director` (Phase 2 Arcade Gameplay Stage & FX Visual Director)  
> **Consumers**: `neon-sprite-kit` (`lib/arcade_assets/`) & `neon-stage-authentic` (`lib/gameplay/renderer/`, `lib/input/ground_slider_widget.dart`)  
> **Source Archive**: `E:/Game/mate/data/` (Strictly Read-Only — 457 `.svo`, 16 `.dds`, 63 `.afb`, 115 `A000/stage`, 7 `A000/frame`, 3 `A000/ddsFieldWall` binary-inspected)  
> **Companion Specs**: `specs/highway_3d_sync.md` (3D Pinhole Camera & Theorem 1.1 Slider Alignment), `specs/authentic_ui_blueprint.md` (Top HUD & Global UI)

---

## 0. Hard Visual Mandate — Zero Flat Vector / Solid-Rectangle Notes

1. **STRICT BAN ON FLAT COLORED RECTANGLES**:
   - Rendering Tap, ExTap, Hold, Slide, Flick, Air-Hold, Air-Action, or Damage notes as flat solid-colored vector `Canvas.drawRect` / `drawRRect` / untextured vertex quads is **strictly forbidden** whenever `ArcadeTextureAtlas` / `NoteTextureAtlas` has authentic textures loaded.
   - Procedural vector geometry in `Highway3DPainter` is permitted **solely** as a headless unit-test fallback when no game data (`E:/Game/mate/data/`, `.chupack` VFS, or `extracted_ui_kit`) is mounted.
2. **STRICT BAN ON SYSTEM FONTS FOR GAMEPLAY COMBO, SCORE & JUDGE CALLOUTS**:
   - Center-lane `COMBO` digits, top-HUD `SCORE` digits, and `JUSTICE CRITICAL` / `JUSTICE` / `ATTACK` / `MISS` / `FAST` / `LATE` popups **must** render from the authentic embedded `.afb` bitmap sprite sheets (`chu_count_combo.afb`, `chu_count_score.afb`, `CHU_EF_Tap_text_v10.afb`, `CHU_EF_Tap_textAirAction_v10.afb`) using exact UV sub-rects defined in Section 3.
3. **120 FPS ZERO-GC RENDERING**:
   - All `.dds` chunks inside `.svo` and `.afb` containers are decoded asynchronously at startup/preload into `ui.Image` handles and queried synchronously via `getCached(...)` inside `CustomPainter.paint`.
   - Never allocate `Paint`, `Path`, `TextPainter`, `Float32List`, or `ImageShader` objects per note inside the 120fps frame loop; batch sprites with `Canvas.drawAtlas` or preallocated `ZeroGcQuadBatch` / `ui.Vertices.raw`.

---

## 1. Binary Container Anatomy & Exact Embedded DDS Extraction Tables

### 1.1 Container Binary Rules (`.svo` & `.afb`)

Both Sega `.svo` (`0x41 0x56 0x54 0x53` = `"AVTS"`) 3D note models and Acroarts `.afb` (`0x46 0x49 0x4C 0x53` = `"FILS"`) particle/UI archives store **uncompressed, contiguous, standard DirectDraw Surface (`"DDS "`, `0x44 0x44 0x53 0x20`, `dwSize == 124`)** files directly inside the binary stream:

- **DDS Validation Signature**:
  - `bytes[off .. off+4] == [0x44, 0x44, 0x53, 0x20]` (`"DDS "`)
  - `uint32_le(off + 4) == 124` (`DDS_HEADER.dwSize`)
  - `uint32_le(off + 76) == 32` (`DDS_PIXELFORMAT.dwSize`)
  - `width = uint32_le(off + 16)`, `height = uint32_le(off + 12)`, `mipMapCount = max(1, uint32_le(off + 28))`
- **Exact DDS Byte Length Calculation** (for slicing `bytes.sublist(off, off + totalDdsBytes)`):
  - Header length = `128` bytes (or `148` bytes if `fourCC == "DX10"`).
  - For each mip level `m = 0 .. mipMapCount - 1` with `w_m = max(1, width >> m)`, `h_m = max(1, height >> m)`:
    - `DXT1 (BC1)`: `max(1, (w_m + 3) >> 2) * max(1, (h_m + 3) >> 2) * 8`
    - `DXT3 (BC2)` / `DXT5 (BC3)`: `max(1, (w_m + 3) >> 2) * max(1, (h_m + 3) >> 2) * 16`
    - Uncompressed `BGRA8888` (`bpp == 32`): `w_m * h_m * 4`
    - Uncompressed `BGR888` (`bpp == 24`, `rMask = 0x00FF0000, gMask = 0x0000FF00, bMask = 0x000000FF`): `w_m * h_m * 3` (**Important**: `arcade_dds_extractor.dart` MUST support 24-bit `BGR888` with alpha = `255`, used by `ntt_ahact_*.svo`, `ntt_airlad_*.svo`, `CHU_EF_Slide_Keep_v10.afb` DDS[1], and `chu_ef_air_bomb_01.afb`!).
- **How Internal `.dds` Filenames Map to Embedded DDS Indices**:
  - In **`.afb` (`FILS`)**, immediately preceding `DDS[0]`, a texture descriptor table lists each embedded texture's ASCII filename twice consecutively (display name + resource name, e.g., `chu_count_number_combo_v110.dds\0...chu_count_number_combo_v110.dds\0`). Deduplicating consecutive identical `[A-Za-z0-9_.\-]+\.dds` strings before `DDS[0]` yields an **exact 1-to-1 ordered list** matching `DDS[0], DDS[1], ..., DDS[N-1]`!
  - In **`.svo` (`AVTS`)**, the header contains 1024-byte slot tags at `0x480` (`1152`), `0x880` (`2176`), `0xC80` (`3200`) prefixed with `__HndToSvo__<name>.dds`, followed by material bindings before `DDS[0]`. Note that in two width-5/6 `.svo` pairs (`ntt_extap_05..06.svo` and `ntt_dmg_05..06.svo`), the exporter ordered the effect DDS before the body DDS — **Section 1.3 documents exact byte offsets for every width so zero mis-indexing can occur**.

---

### 1.2 Standalone Textures in `data/dds/*.dds` (All 16 Files)

All standalone `.dds` files start at byte offset `0x0` (`0`):

| Relative VFS Path | File Bytes | W x H | Mips | Pixel Format | Gameplay Role & Active Pixel Region |
| :--- | ---: | :---: | :---: | :--- | :--- |
| `data/dds/chu_notes_holdjoint_v10.dds` | 87,508 | `128x128` | 8 | `BGRA8888` | **Hold Ribbon Body** (`0..127, 0..127`, alpha `32..255`, warm gold-amber rails `avgRGB=(225,152,67)`) |
| `data/dds/chu_notes_slidejoint_v10.dds` | 87,508 | `128x128` | 8 | `BGRA8888` | **Slide Ribbon Body** (`0..127, 0..127`, alpha `32..255`, cool sapphire-cyan rails `avgRGB=(75,168,227)`) |
| `data/dds/chu_notes_slidejoint_effect_v10.dds` | 5,628 | `128x8` | 8 | `BGRA8888` | **Slide Active Joint Highlight Strip** (dual edge glow `x=0..52` & `x=75..127`, `RGB(255,246,94)`) |
| `data/dds/chu_notes_slide_line_v10.dds` | 32,896 | `64x128` | 1 | `BGRA8888` | **Slide Center Spine Line** (`x=12..50, y=0..127`, vivid electric cyan `avgRGB=(38,240,255)`) |
| `data/dds/chu_notes_slide_line.dds` | 32,896 | `64x128` | 1 | `BGRA8888` | Legacy green center spine (`x=12..50, y=0..127`, `avgRGB=(129,244,107)`) |
| `data/dds/chu_notes_airhold_slidejoint_v10.dds` | 87,508 | `128x128` | 8 | `BGRA8888` | **Air-Hold / Air-Slide Ribbon Body** (`0..127, 0..127`, alpha `32..255`, translucent emerald-lime `avgRGB=(75,187,87)`) |
| `data/dds/chu_notes_fieldjoint_v10.dds` | 256 | `16x16` | 1 | `DXT1 (BC1)` | Black opaque field mask tile (`RGB(0,0,0)`) |
| `data/dds/chu_notes_fieldjoint_v10_white_BC1.dds` | 256 | `16x16` | 1 | `DXT1 (BC1)` | Pure white tintable field tile (`RGB(255,255,255)`) |
| `data/dds/ntt_ahline.dds` | 4,224 | `64x64` | 1 | `DXT5 (BC3)` | **Air-Hold Vertical Center Guide** (lime-green `x=12..51, y=0..63`, `avgRGB=(120,255,36)`) |
| `data/dds/ntt_ahline_sky.dds` | 16,512 | `64x64` | 1 | `BGRA8888` | Uncompressed Air-Hold guide (`x=12..51, y=0..63`, `avgRGB=(120,255,37)`) |
| `data/dds/ntt_ahline_pink.dds` | 4,224 | `64x64` | 1 | `DXT5 (BC3)` | **Air-Hold Pink Variant Guide** (magenta-pink `x=12..51, y=0..63`, `avgRGB=(222,86,196)`) |
| `data/dds/ntt_ahroof.dds` | 384 | `64x8` | 1 | `DXT1 (BC1)` | **Air-Hold Top Cap/Roof Stripe** (`0..63, 0..7`, neon lime `avgRGB=(134,251,7)`) |
| `data/dds/ntt_ahroof_sky.dds` | 384 | `64x8` | 1 | `DXT1 (BC1)` | Air-Hold roof stripe (`0..63, 0..7`, `avgRGB=(134,251,7)`) |
| `data/dds/ntt_ahroof_pink.dds` | 384 | `64x8` | 1 | `DXT1 (BC1)` | **Air-Hold Pink Roof Stripe** (`0..63, 0..7`, magenta-pink `avgRGB=(224,77,189)`) |
| `data/dds/ntt_airlad_line.dds` | 16,512 | `64x64` | 1 | `BGRA8888` | **Air-Crush / Air-Trace Guide Line** (`x=16..47, y=0..63`, violet-silver `avgRGB=(142,131,146)`) |
| `data/dds/ntt_airtrain_04.dds` | 65,664 | `128x128` | 1 | `BGRA8888` | **Air-Trace Stream Ribbon** (`x=1..126, y=0..127`, cyan-teal `avgRGB=(5,191,160)`) |

---

### 1.3 Highway Lines, Judgment Line & Note Models in `data/svo/*.svo`

#### A. Judgment Goal Line, Measure Barlines & 16-Lane Dividers

| Relative VFS Path | DDS Idx | Internal Texture Name | Offset (Hex / Dec) | DDS Bytes | W x H | Mips | Format | Active Ink & Visual Profile |
| :--- | :---: | :--- | :---: | ---: | :---: | :---: | :--- | :--- |
| `data/svo/chu_goalline_v10.svo` | `0` | `chu_goalline_v10.dds` | `0x3580` (`13696`) | 4,224 | `32x32` | 1 | `BGRA8888` | **Judgment Line** (`y=4..10` gold halo `RGB(248,181,0,a=120)`, `y=12..18` white core `RGB(255,255,255,a=255)`, `y=20..25` gold rim) |
| `data/svo/chu_barline_white_v10.svo` | `0` | `chu_barline_white_v10.dds` | `0x3780` (`14208`) | 2,176 | `64x8` | 1 | `BGRA8888` | Measure barline (`y=3..5`, `RGB(255,255,255)`). Also available: `blue`, `green`, `navy`, `olive`, `orange`, `purple`, `red`, `skyblue`, `yellow` at identical `0x3780` (`64x8` `BGRA8888`)! |
| `data/svo/chu_notesfield_line_<color>_04_v10.svo` | `0` | `chu_notesfield_line_<color>_v10.dds` | `0x3A00` (`14848`) | 16,512 | `64x64` | 1 | `BGRA8888` | Major 4-lane highway divider (`x=30..34, y=0..63`); `<color>` matches `Stage.xml` `<notesFieldLine>` (`orange`, `white`, `skyblue`, `yellow`, `blue`, `green`, `navy`, `olive`, `purple`, `red`) |
| `data/svo/chu_notesfield_line_<color>_08_v10.svo` | `0` | `ntf_line_<color>.dds` | `0x3700` (`14080`) | 4,224 | `16x64` | 1 | `BGRA8888` | Sub-lane 8/16 highway divider (`x=6..8, y=1..63`) |

#### B. Ground & Air Note `.svo` Embedded DDS Table (Exact Widths `01..16`)

> **CRITICAL NAMING & POWER-OF-TWO CROP DISCOVERY**:
> - In `data/svo/ntt_<type>_<WW>.svo`, `<WW>` (`01..16`) is the **exact note width in lanes (`1..16` lanes)**! (Internally, Sega's Maya exporter inverted the number as a fraction of the 16-lane field: `ntt_tap_01.svo` embeds `chu_notes_tap_16_v110.dds` [`64x128`], while `ntt_tap_16.svo` embeds `chu_notes_tap_01_v110.dds` [`1024x128`]. Always index external files by lane width `WW = 01..16`!)
> - Because D3D9 textures use power-of-two widths (`64, 128, 256, 512, 1024`), non-power-of-two widths (`03`, `05`, `06`, and `slideend` `09..14`) have **transparent horizontal margins** inside the DDS canvas! You **MUST** sample the `Active Crop Rect (x0..x1, y0..y1)` below so the rounded metallic end-caps land flush on the exact left and right lane boundaries `[lane, lane + width]`.

| Note Family (`data/svo/<file>`) | Widths `WW` | Body DDS Idx & Offset | Body W x H | Format (Mips) | Active Pixel Crop `(x0..x1, y0..y1)` | Secondary / Effect Embedded DDS Blocks |
| :--- | :---: | :---: | :---: | :--- | :---: | :--- |
| **Red Tap**<br>`ntt_tap_<WW>.svo` | `01`<br>`02`<br>`03`<br>`04`<br>`05, 06`<br>`07, 08`<br>`09..16` | `[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3780` (`14208`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`) | `64x128`<br>`128x128`<br>`256x128`<br>`256x128`<br>`512x128`<br>`512x128`<br>`1024x128` | `BGRA8888` (3) | `(1..62, 2..120)`<br>`(2..125, 2..120)`<br>`(34..221, 2..120)`<br>`(2..253, 2..120)`<br>`(66..445, 2..120)`<br>`(2..509, 2..120)`<br>`(2..1021, 2..120)` | None |
| **Gold ExTap**<br>`ntt_extap_<WW>.svo` | `01`<br>`02`<br>`03`<br>`04`<br>**`05, 06`**<br>`07, 08`<br>`09..16` | `[0]` `0x5880` (`22656`)<br>`[0]` `0x5880` (`22656`)<br>`[0]` `0x5880` (`22656`)<br>`[0]` `0x5880` (`22656`)<br>**`[1]` `0x5D00` (`23808`)**<br>`[0]` `0x5880` (`22656`)<br>`[0]` `0x5880` (`22656`) | `64x128`<br>`128x128`<br>`256x128`<br>`256x128`<br>`512x128`<br>`512x128`<br>`1024x128` | `BGRA8888` (3) | `(1..62, 2..120)`<br>`(2..125, 2..120)`<br>`(34..221, 2..120)`<br>`(2..253, 2..120)`<br>`(66..445, 2..120)`<br>`(2..509, 2..120)`<br>`(2..1021, 2..120)` | **`chu_notes_chara_effect_v110.dds`** (`8x64` `DXT5`, 640B golden shimmer sweep):<br>`w01`: `[1]` `0x10100`; `w02`: `[1]` `0x1A900`; `w03,04`: `[1]` `0x2F900`; **`w05,06`: `[0]` `0x5A80`**; `w07,08`: `[1]` `0x59900`; `w09..16`: `[1]` `0xAD900` |
| **Hold Start**<br>`ntt_hold_<WW>.svo` | `01`<br>`02`<br>`03`<br>`04`<br>`05, 06`<br>`07, 08`<br>`09..16` | `[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3780` (`14208`)<br>`[0]` `0x3980` (`14720`)<br>`[0]` `0x3980` (`14720`) | `64x128`<br>`128x128`<br>`256x128`<br>`256x128`<br>`512x128`<br>`512x128`<br>`1024x128` | `BGRA8888` (3) | Same as `ntt_tap_<WW>` | None |
| **Hold End / Tail**<br>`ntt_holdend_<WW>.svo` | `01..04`<br>`05, 06`<br>`07..16` | `[0]` `0x3A80` (`14976`)<br>`[0]` `0x3800` (`14336`)<br>`[0]` `0x3A80` (`14976`) | Same as `ntt_tap` | `BGRA8888` (3) | Same as `ntt_tap_<WW>` | None (amber core without white strike-bar) |
| **Slide Start**<br>`ntt_slide_<WW>.svo` | `01..04`<br>`05, 06`<br>`07..16` | `[0]` `0x3980` (`14720`)<br>`[0]` `0x3780` (`14208`)<br>`[0]` `0x3980` (`14720`) | Same as `ntt_tap` | `BGRA8888` (3) | Same as `ntt_tap_<WW>` | None |
| **Slide End / Relay**<br>`ntt_slideend_<WW>.svo` | `01..03`<br>`04`<br>`05`<br>`06`<br>`07, 08`<br>`09, 10`<br>`11, 12`<br>`13, 14`<br>`15, 16` | `[0]` `0x3A80` (`14976`)<br>`[0]` `0x3680` (`13952`)<br>`[0]` `0x3700` (`14080`)<br>`[0]` `0x3800` (`14336`)<br>`[0]` `0x3680` (`13952`)<br>`[0]` `0x3700` (`14080`)<br>`[0]` `0x3700` (`14080`)<br>`[0]` `0x3700` (`14080`)<br>`[0]` `0x3A80` (`14976`) | `64/128/256x128`<br>`256x128`<br>`384x128`<br>`512x128`<br>`512x128`<br>`1024x128`<br>`1024x128`<br>`1024x128`<br>`1024x128` | `BGRA8888` (3) | `w01..03`: as `ntt_tap`<br>`(2..253, 2..120)`<br>`(34..349, 3..121)`<br>`(66..445, 2..120)`<br>`(2..509, 2..120)`<br>`(194..829, 2..120)`<br>`(130..893, 3..121)`<br>`(66..957, 3..121)`<br>`(2..1021, 2..120)` | None |
| **Flick**<br>`ntt_flick_<WW>.svo` | `01..04`<br>`05, 06`<br>`07..16` | `[0]` `0x3980` (`14720`)<br>`[0]` `0x3780` (`14208`)<br>`[0]` `0x3980` (`14720`) | Same as `ntt_tap` | `BGRA8888` (3) | Same as `ntt_tap_<WW>` | Pair with directional arrow `chu_ef_flick_arrow.dds` (`CHU_EF_Flick_reaction_v10.afb` `[0]` `0x6560`, crop `130..209, 7..126`) |
| **Air-Hold Anchor**<br>`ntt_ahtap_<WW>.svo`<br>`ntt_ahtapend_<WW>.svo` | `01..04`<br>`05, 06`<br>`07..16` | `ahtap`: `0x3A80` (`05,06`: `0x3780`)<br>`ahtapend`: `0x3B80` (`05,06`: `0x3800`) | Same as `ntt_tap` | `BGRA8888` (3) | Same as `ntt_tap_<WW>` | Emerald-green metallic ground base bar (`avgRGB=(116,197,114)`) |
| **Air-Action Prism**<br>`ntt_ahact_<WW>.svo` | `01`<br>`02`<br>`03, 04`<br>`05..08`<br>`09..16` | `[0]` `0x5600` (`22016`)<br>(all widths `01..16` at `0x5600`!) | `64x64`<br>`128x64`<br>`256x64`<br>`512x64`<br>`1024x64` | **`BGR888`** (3) | `(0..W-1, 0..63)` | `[1]` **`ntt_ahact_eff.dds`** (`8x64` `DXT1`, 384B neon magenta rim `RGB(255,106,209)`):<br>`w01`: `0x9580`; `w02`: `0xD480`; `w03,04`: `0x15280`; `w05..08`: `0x24E80`; `w09..16`: `0x44680` |
| **Damage / Mine**<br>`ntt_dmg_<WW>.svo` | `01`<br>`02`<br>`03, 04`<br>**`05, 06`**<br>`07, 08`<br>`09..16` | `[0]` `0xB380` (`45952`)<br>`[0]` `0xB380` (`45952`)<br>`[0]` `0xB380` (`45952`)<br>**`[2]` `0x74F80` (`479104`)**<br>`[0]` `0xB380` (`45952`)<br>`[0]` `0xB380` (`45952`) | `64x128`<br>`128x128`<br>`256x128`<br>`512x128`<br>`512x128`<br>`1024x128` | `BGRA8888` (3) | `(0..W-1, 0..120)`<br>(for `05,06`: `(64..447, 0..120)`) | **2 Electric Lightning Sheets (`DXT5`, `BlendMode.plus`)**:<br>1) `chu_notes_dnt_biri04_v110.dds` (`1024x128`, 3 mips, 172,160B): `w01`: `0x15C00`, `w03,04`: `0x35400`, `w05,06`: `0xAE80`, `w07,08`: `0x5F400`, `w09..16`: `0xB3400`<br>2) `chu_notes_dnt_birief01_v110.dds` (`2048x128`, 1 mip, 262,272B): `w01`: `0x3FC80`, `w03,04`: `0x5F480`, `w05,06`: `0x34F00`, `w07,08`: `0x89480`, `w09..16`: `0xDD480` |
| **3D Air Up (Green)**<br>`ntt_airup_<WW>.svo`<br>**Slant Up**<br>`ntt_airuptilt_<WW>.svo` | `01`<br>`02`<br>`03`<br>`04`<br>`05, 06`<br>`07, 08`<br>`09..16` | `airup`: `[0]` `0x5400` (`21504`)<br>`airuptilt`: `[0]` `0x5500` (`21760`) | `64x256`<br>`128x256`<br>`256x256`<br>`256x256`<br>`512x256`<br>`512x256`<br>`1024x256` | `BGRA8888` (1) | `(10..53, 3..185)`<br>`(29..98, 3..185)`<br>`(61..194, 3..185)`<br>`(30..225, 3..185)`<br>`(101..410, 3..185)`<br>`(36..475, 3..185)`<br>`(1..1022, 3..185)` | `[1]` **`ntt_airupadd_<WW>.dds`** (`Wx256` `DXT1`, additive green glow `RGB(0,52,0)`):<br>`w01`: `0x15480`; `w02`: `0x25480`; `w03,04`: `0x45480`; `w05..08`: `0x85480`; `w09..16`: `0x105480` (`+0x100` for `airuptilt`).<br>Pink variant `ntt_airup_<WW>_pnk.svo` has `DXT5` body at `0x5480` (`0x5500` tilt). |
| **3D Air Down (Pink)**<br>`ntt_airdw_<WW>.svo`<br>**Slant Down**<br>`ntt_airdwtilt_<WW>.svo` | `01..16` | `airdw`: `[0]` `0x5400` (`21504`)<br>`airdwtilt`: `[0]` `0x5500` (`21760`) | Same as `ntt_airup` | `BGRA8888` (1) | Same as `ntt_airup_<WW>` | `[1]` **`ntt_airdwadd_<WW>.dds`** (`Wx256` `DXT1`, additive magenta glow `RGB(64,15,56)`) at same offsets as `airup`. Green variant `ntt_airdw_<WW>_grn.svo` has `DXT5` body at `0x5480` (`0x5500` tilt). |
| **Air-Hold Shadow & Belt**<br>`ntt_ahsdw_04.svo`<br>`ntt_ahline.svo`<br>`ntt_ahroof_04.svo` | `04`<br>all<br>`04` | `[0]` `0x6180` (`24960`)<br>`[0]` `0x3C80` (`15488`)<br>`[0]` `0x3C00` (`15360`) | `256x64`<br>`64x64`<br>`64x8` | `DXT5` (3)<br>`BGRA8888` (3)<br>`DXT1` (3) | `(3..202, 3..60)`<br>`(12..51, 0..63)`<br>`(0..63, 0..7)` | `ntt_ahsdw_04.svo` `[1]` at `0xB600`: `chu_notes_airhold_ring_wall_v110.dds` (`8x128` `DXT5`) |

> **Fast 5-Bucket Preload Shortcut**: Notice that widths **`01` (`64x128`), `02` (`128x128`), `04` (`256x128`), `08` (`512x128`), and `16` (`1024x128`)** fill 100% of their horizontal canvas (`2 .. W-3`) with zero padding! If VRAM/startup budget prefers 5 textures per note type instead of all 16, map `laneWidth == 1 -> w01`, `2 -> w02`, `3..4 -> w04`, `5..8 -> w08`, `9..16 -> w16` (or load all 16 using the exact crop table above).

---

### 1.4 Acroarts Bitmap Counters, Judge Text & FX Archives in `data/acroarts/*.afb`

| Relative VFS Path | File Bytes | DDS Idx | Internal Texture Name | Offset (Hex / Dec) | DDS Bytes | W x H | Format | Blend / Purpose |
| :--- | ---: | :---: | :--- | :---: | ---: | :---: | :--- | :--- |
| **`chu_count_combo.afb`** | 318,592 | `0`<br>`1` | `chu_count_number_combo_v110.dds`<br>`chu_count_text_combo_v110.dds` | `0x5AE0` (`23264`)<br>`0x45B60` (`285536`) | 262,272<br>32,896 | `2048x128`<br>`512x64` | `DXT5`<br>`DXT5` | `srcOver` — Giant center-lane **COMBO digits `0..9`** + **`"COMBO"`** label |
| `chu_count_combo_s.afb` | 97,504 | `0`<br>`1` | `chu_count_text_combos.dds`<br>`chu_count_number_white_v110.dds` | `0x5B40` (`23360`)<br>`0x7BC0` (`31680`) | 8,320<br>65,664 | `256x32`<br>`1024x64` | `DXT5`<br>`DXT5` | `srcOver` — Compact `"COMBO"` + white digits `0..9` |
| `chu_count_chain.afb` | 318,592 | `0`<br>`1` | `chu_count_text_chain_v110.dds`<br>`chu_count_number_red_v110.dds` | `0x5AE0` (`23264`)<br>`0xDB60` (`56160`) | 32,896<br>262,272 | `512x64`<br>`2048x128` | `DXT5`<br>`DXT5` | `srcOver` — Matching `"CHAIN"` + red digits `0..9` |
| **`chu_count_score.afb`** | 131,232 | `0`<br>`1`<br>`2` | `chu_count_text_score_v110.dds`<br>`chu_count_number_white_v110.dds`<br>`chu_count_number_comma_v110.dds` | `0x6E80` (`28288`)<br>`0xEF00` (`61184`)<br>`0x1EF80` (`126848`) | 32,896<br>65,664<br>4,224 | `512x64`<br>`1024x64`<br>`64x64` | `DXT5`<br>`DXT5`<br>`DXT5` | `srcOver` — Top HUD **`"SCORE"`** + **digits `0..9`** + **comma `,`** |
| `chu_count_score_s.afb` | 172,288 | `0`<br>`1`<br>`2` | `chu_count_text_scores.dds`<br>`chu_count_number_white_v110.dds`<br>`chu_count_number_comma_v110.dds` | `0x6EE0` (`28384`)<br>`0x8F60` (`36704`)<br>`0x28FE0` (`167904`) | 8,320<br>131,200<br>4,224 | `256x32`<br>`2048x64`<br>`64x64` | `DXT5`<br>`DXT5`<br>`DXT5` | `srcOver` — High-res wide `"SCORE"` digits (`204.8x64` cells) |
| `chu_count_border.afb` | 274,208 | `0`<br>`1`<br>`2` | `chu_count_number_white_v110.dds`<br>`chu_count_number_comma_v110.dds`<br>`chu_count_border.dds` | `0x7220` (`29216`)<br>`0x172A0` (`94880`)<br>`0x18320` (`99104`) | 65,664<br>4,224<br>174,928 | `1024x64`<br>`64x64`<br>`512x256` | `DXT5`<br>`DXT5`<br>`DXT5` (10m) | `srcOver` — Rank border pace counter (`RANK S..SSS+` labels in `512x256`) |
| **`CHU_EF_Tap_text_v10.afb`** | 1,161,952 | `0`<br>`1` | `chu_ef_textset.dds`<br>`chu_ef_textset_v10_heaven.dds` | `0x48C0` (`18624`)<br>`0x104940` (`1067328`) | 1,048,704<br>94,464 | `512x512`<br>`268x88` | `BGRA8888`<br>`BGRA8888` | `srcOver` — **Master 12-Entry Judge & Fast/Late Atlas** + Rainbow **JC** |
| **`CHU_EF_Tap_textAirAction_v10.afb`** | 2,660,160 | `0`<br>`1`<br>`2` | `chu_ef_textset.dds`<br>`CHU_EF_Text_AirAction_v10.dds`<br>`CHU_EF_Text_AirActionFL.dds` | `0x9520` (`38176`)<br>`0x1095A0` (`1086880`)<br>`0x1C9620` (`1873440`) | 1,048,704<br>786,560<br>786,560 | `512x512`<br>`512x384`<br>`512x384` | `BGRA8888`<br>`BGRA8888`<br>`BGRA8888` | `srcOver` — **Air / Air-Action Crowned Arch Judge Emblems** (2x2 grid) + Fast/Late overlays |
| **`CHU_EF_Tap_KeyBeam_v10.afb`** | 13,632 | `0` | `CHU_EF_Field_Line_v10.dds` | `0x1420` (`5152`) | 8,320 | `16x128` | `BGRA8888` | `plus` — **16-Lane Vertical Touch KeyBeam Gradient** |
| `CHU_EF_AirBounce_KeyBeam_v10.afb` | 10,112 | `0` | `CHU_EF_Field_Line_03_v10.dds` | `0x660` (`1632`) | 8,320 | `64x128` | `DXT5` | `plus` — Air-trigger horizontal/vertical pulse beam |
| **`CHU_EF_Tap_bomb_v10.afb`** | 57,056 | `0`<br>`1`<br>`2` | `CHU_EF_Cross_Flare_Yellow_00_v10.dds`<br>`CHU_EF_Cross_Flare_Orange_00_v10.dds`<br>`CHU_EF_Cross_Flare_Green_00_v10.dds` | `0x1CC0` (`7360`)<br>`0x5D40` (`23872`)<br>`0x9DC0` (`40384`) | 16,512<br>16,512<br>16,512 | `128x128`<br>`128x128`<br>`128x128` | `DXT5`<br>`DXT5`<br>`DXT5` | `plus` — Judge-colored 4-point cross-flare burst (`JC`=Yellow, `J`=Orange, `A`=Green) |
| **`CHU_EF_Tap_reaction_v20.afb`** | 25,173,184 | `0`<br>`1`<br>`2` | `Tap_Reaction_Attack_v10.dds`<br>`Tap_Reaction_JusticeCritical_v10.dds`<br>`Tap_Reaction_Justice_v10.dds` | `0x1AA0` (`6816`)<br>`0x801B20` (`8395552`)<br>`0x1001BA0` (`16784288`) | 8,388,736<br>8,388,736<br>8,388,736 | `4096x4096`<br>`4096x4096`<br>`4096x4096` | `DXT1`<br>`DXT1`<br>`DXT1` | `plus` — **8x8 (`512x512`) 60fps Starburst Flipbooks** (`A`: 25f, `JC`: 28f, `J`: 25f) |
| `CHU_EF_Tap_reaction_v10.afb` | 422,784 | `0`<br>`1`<br>`2`<br>`3`<br>`4`<br>`5`<br>`6` | `CHU_EF_Normal_02_Center_Light_v10.dds`<br>`CHU_EF_flash_01_v10.dds`<br>`chu_ef_tap_uzuAtk.dds`<br>`CHU_EF_hamon_02_v10.dds`<br>`CHU_EF_flash_05_v10.dds`<br>`chu_ef_tap_uzuJcr.dds`<br>`chu_ef_tap_uzuJst.dds` | `0x4F60` (`20320`)<br>`0x14FE0` (`85984`)<br>`0x45060` (`282720`)<br>`0x4D0E0` (`315616`)<br>`0x55160` (`348512`)<br>`0x571E0` (`356832`)<br>`0x5F260` (`389728`) | 65,664<br>196,736<br>32,896<br>32,896<br>8,320<br>32,896<br>32,896 | `128x128`<br>`256x256`<br>`256x256`<br>`256x256`<br>`128x128`<br>`256x256`<br>`256x256` | `BGRA8888`<br>`BGR888`<br>`DXT1`<br>`DXT1`<br>`DXT1`<br>`DXT1`<br>`DXT1` | `plus` — Low-VRAM modular Tap hit shockwave, flash, and vortex (`uzuJcr`/`uzuJst`/`uzuAtk`) |
| **`CHU_EF_Flick_reaction_v20.afb`** | 25,172,000 | `0`<br>`1`<br>`2` | `Flick_Reaction_Justice_v10.dds`<br>`Flick_Reaction_Attack_v10.dds`<br>`Flick_Reaction_JusticeCritical_v10.dds` | `0x1600` (`5632`)<br>`0x801680` (`8394368`)<br>`0x1001700` (`16783104`) | 8,388,736<br>8,388,736<br>8,388,736 | `4096x4096`<br>`4096x4096`<br>`4096x4096` | `DXT1`<br>`DXT1`<br>`DXT1` | `plus` — **8x8 (`512x512`) 60fps Flick Slash Flipbooks** (`J`: 37f, `A`: 34f, `JC`: 41f) |
| `CHU_EF_Flick_reaction_v10.afb` | 444,800 | `0`<br>`1`<br>`2`<br>`3` | `chu_ef_flick_arrow.dds`<br>`CHU_EF_flash_01_v10.dds`<br>`CHU_EF_Normal_02_Center_Light_v10.dds`<br>`CHU_EF_hamon_02_v10.dds` | `0x6560` (`25952`)<br>`0x1E5E0` (`124384`)<br>`0x4E660` (`321120`)<br>`0x5E6E0` (`386784`) | 98,432<br>196,736<br>65,664<br>32,896 | `256x128`<br>`256x256`<br>`128x128`<br>`256x256` | `BGR888`<br>`BGR888`<br>`BGRA8888`<br>`DXT1` | `plus` — Flick arrow chevron (`[0]`) + modular slash sparks (`[4..6]` at `0x66760`, `0x687E0`, `0x6A860`) |
| **`CHU_EF_Flick_bomb_v10.afb`** | 268,000 | `0`<br>`1` | `CHU_EF_Flick_bomb_star01.dds`<br>`CHU_EF_Flick_bomb_star02.dds` | `0x1540` (`5440`)<br>`0x215C0` (`136640`) | 131,200<br>131,200 | `512x512`<br>`512x512` | `DXT1`<br>`DXT1` | `plus` — Cyan-teal starburst particles on Flick hit |
| **`CHU_EF_Slide_Keep_v10.afb`** | 316,256 | `0`<br>`1`<br>`2` | `CHU_EF_Glow_Ring_01_v10.dds`<br>`chu_ef_slidekeep_lightball.dds`<br>`chu_ef_slidekeep_lightning.dds` | `0x1140` (`4416`)<br>`0x211C0` (`135616`)<br>`0x2D240` (`184896`) | 131,200<br>49,280<br>131,200 | `512x512`<br>`128x128`<br>`512x512` | `DXT1`<br>`BGR888`<br>`DXT1` | `plus` — Continuous Hold/Slide lock aura (`4x4` `128x128` lightning flipbook in `[2]`) |
| `CHU_EF_Airhold_Keep_v10.afb` | 4,256 | `0` | `CHU_EF_Goalline_Glay_Alpha01_v10.dds` | `0xB80` (`2944`) | 1,152 | `32x32` | `DXT5` | `plus` — Air-Hold active goalline lock glow |
| `CHU_EF_Airhold_Float_v10.afb` | 26,080 | `0`<br>`1` | `CHU_EF_Goalline_Glay_Alpha02_v10.dds`<br>`CHU_EF_Airline_00_v10.dds` | `0x2040` (`8256`)<br>`0x24C0` (`9408`) | 1,152<br>16,512 | `32x32`<br>`512x64` | `DXT5`<br>`DXT1` | `plus` — Floating Air-Hold horizontal elevation laser (`512x64`, `y=22..41`) |
| `chu_ef_airhold_section_01.afb` | 142,144 | `0`<br>`1` | `CHU_EF_Glow_Point_01_v10.dds`<br>`CHU_EF_Glow_Ring_01_v10.dds` | `0x9A0` (`2464`)<br>`0x2A20` (`10784`) | 8,320<br>131,200 | `128x128`<br>`512x512` | `DXT1`<br>`DXT1` | `plus` — Air-Hold tick ring pulse (identical offsets across `01,02,03,04,06,08,16`) |
| **`chu_ef_air_bomb_01.afb`** | 126,112 | `0`<br>`1`<br>`2`<br>`4`<br>`6` | `CHU_EF_Normal_01_Horizontal_b_v10.dds`<br>`CHU_EF_Glowline_01_v10.dds`<br>`chu_ef_airbomb_belt.dds`<br>`CHU_EF_Cross_Flare_Orange_00_v10.dds`<br>`CHU_EF_Cross_Flare_Yellow_00_v10.dds` | `0x50C0` (`20672`)<br>`0x79C0` (`31168`)<br>`0x8500` (`34048`)<br>`0x15200` (`86528`)<br>`0x19F00` (`106240`) | 10,496<br>2,872<br>49,280<br>16,512<br>16,512 | `144x144`<br>`64x64` (7m)<br>`128x128`<br>`128x128`<br>`128x128` | `DXT1`<br>`DXT1`<br>`BGR888`<br>`DXT5`<br>`DXT5` | `plus` — Elevated 3D Air-Up hit burst (plus `[3,5,7]` `128x8` `BGR888` color ramps at `0x14580, 0x19280, 0x1DF80`) |
| `chu_ef_airdown_bomb_01.afb` | 129,664 | `0..8` | Same as `air_bomb` + `CHU_EF_Glowline_17_v10.dds` | `0x5EE0` (`24288`) .. `0x1ED60` | — | `144x144`..`128x128` | `DXT1`/`BGR888`/`DXT5` | `plus` — Downward Air-Down slam burst |
| `chu_ef_dmg_notes_lightning_v110.afb` | 198,240 | `0`<br>`1`<br>`2`<br>`3` | `CHU_EF_common_02_v110.dds`<br>`CHU_EF_Glow_Point_01_v10.dds`<br>`chu_ef_lightning_01_v110.dds`<br>`chu_ef_slidekeep_lightning.dds` | `0x23C0` (`9152`)<br>`0x6440` (`25664`)<br>`0x84C0` (`33984`)<br>`0x10540` (`66880`) | 16,512<br>8,320<br>32,896<br>131,200 | `64x64`<br>`128x128`<br>`512x128`<br>`512x512` | `BGRA8888`<br>`DXT1`<br>`DXT1`<br>`DXT1` | `plus` — Damage hit electric shock burst |
| `chu_ef_exnt_nml.afb` | 570,176 | `0`<br>`1`<br>`2`<br>`4` | `CHU_EF_exnt_nml_awa01.dds`<br>`CHU_EF_exnt_nml_awa02.dds`<br>`CHU_EF_exnt_nml_line.dds`<br>`CHU_EF_Glow_Ring_Glay_00_v10.dds` | `0x27A0` (`10144`)<br>`0x42820` (`272416`)<br>`0x828A0` (`534688`)<br>`0x851A0` (`545184`) | 262,272<br>262,272<br>2,176<br>16,512 | `512x1024`<br>`512x1024`<br>`128x32`<br>`128x128` | `DXT1`<br>`DXT1`<br>`DXT1`<br>`DXT5` | `plus` — **ExTap Golden Aura / Rising Sparkles** |

---

## 2. 100% Authentic Note Texture Mapping & 3D Perspective Projection

All note quads project through `HighwayProjection` (`specs/highway_3d_sync.md`) using Painter's Algorithm radix sort keys `(layerId << 13) | invZ13`:

### 2.1 Ground Capsule Note Anatomy (`layerId = 2`, Tap / ExTap / Hold / Slide / Flick / AirHold-Base)

Every authentic CHUNITHM ground note texture (`Wx128` `BGRA8888`, active vertical span `y = 2..120`) is a **pre-lit 3D metallic capsule** containing:
- `y = 2..12`: Brushed chrome back rim (`RGB(222, 244, 242)`).
- `y = 12..46`: Glossy tinted upper bevel.
- `y = 48..56`: Pure `#FFFFFF` horizontal specular strike line (`y = 52` aligns with exact note timestamp `Z_note`!).
- `y = 58..96`: Deep saturated translucent jewel body (`Red` `#D50000` for Tap, `Gold` `#DCBA00` for ExTap, `Amber` `#E87800` for Hold, `Sapphire` `#003FD5` for Slide, `Cyan-Chrome` `#00C3E7` for Flick, `Emerald` `#0DD500` for AirHold base).
- `y = 98..108`: Dark metallic front bezel.
- `y = 110..120`: Built-in soft drop shadow (`alpha = 106 -> 0`).

**3D World-to-Quad Mapping**:
- Given a note at normalized depth `zNorm` (`worldZ = zNorm * 12.0`), lane start `L0 = note.lane`, and lane end `L1 = note.lane + note.width`:
  - Map the note's depth thickness in world `Z` (`deltaZ = 0.22` world units, or screen half-thickness `13.5 * scaleAtZ(zNorm)` px centered so `y = 52 / 120 = 0.433` of the active crop lands strictly on `Z_note`).
  - Left & right X edges follow perspective frustum `projectGround(L0, zBack/zFront)` and `projectGround(L1, zBack/zFront)` so wide notes taper naturally with depth while keeping crisp rounded chrome end-caps from the width-matched `ntt_<type>_<WW>.svo` crop rect `(x0..x1, 2..120)`.

### 2.2 Specific Rules per Note Type

1. **Red Tap (`NoteType.tap`)**:
   - Texture: `ntt_tap_<WW>.svo` DDS `[0]`, crop `(x0..x1, 2..120)`, `BlendMode.srcOver`.
2. **Gold ExTap (`NoteType.exTap`)**:
   - Base: `ntt_extap_<WW>.svo` body DDS (`[0]` for `01..04, 07..16`; `[1]` for `05..06`), crop `(x0..x1, 2..120)`, `BlendMode.srcOver`.
   - **Mandatory Shimmer Overlay**: Additive (`BlendMode.plus`) pass using `chu_notes_chara_effect_v110.dds` (`8x64` `DXT5`) sweeping across the note bar (`phase = fract(wallTimeSec * 1.8 + note.timeMs * 0.001)`), pulsing alpha `0.35 + 0.35 * sin(wallTimeSec * 9.0)` with bright gold sparkles rising `18 * scaleAtZ(zNorm)` px above the bar.
3. **Hold (`NoteType.hold`)**:
   - **Ribbon (`layerId = 0`)**: Subdivide `[zStart_clipped, zEnd_clipped]` using `HighwayProjection.perspectiveSubdivisions(z0, z1)` (`rho <= 1.12`). Map `data/dds/chu_notes_holdjoint_v10.dds` (`128x128`, `u = 0..1` across `[L0, L1]`, `v` tiled every `1.0` world Z unit). When actively held (`isHolding`), pulse additive brightness `+25%` (`Color(0x40FFD54F)`).
   - **Start Head (`layerId = 2`)**: `ntt_hold_<WW>.svo` (clamped at `zJudge = 0.0` while actively held!).
   - **End Tail (`layerId = 1`)**: `ntt_holdend_<WW>.svo` at `zEnd`.
4. **Slide (`NoteType.slide`)**:
   - **Ribbon (`layerId = 0`)**: Piecewise-linear/curved segments `(lane_k, z_k) -> (lane_{k+1}, z_{k+1})`, subdivided via `perspectiveSubdivisions` and textured with `data/dds/chu_notes_slidejoint_v10.dds` (`128x128`).
   - **Center Cyan Guide Spine (`layerId = 1`)**: `0.45`-lane-wide strip centered along the slide spine textured with `data/dds/chu_notes_slide_line_v10.dds` (`64x128`, crop `x = 12..50, y = 0..127`).
   - **Relay Checkpoints & End (`layerId = 1`)**: `ntt_slideend_<WW>.svo` + `data/dds/chu_notes_slidejoint_effect_v10.dds` (`128x8` `BlendMode.plus`) at active joint.
   - **Start Head (`layerId = 2`)**: `ntt_slide_<WW>.svo` (locks to interpolated `(lane(t), zJudge = 0.0)` during active slide!).
5. **Flick (`NoteType.flick`)**:
   - Base capsule: `ntt_flick_<WW>.svo` (`BGRA8888` silver outer caps + glowing cyan-white core).
   - **Directional Cyan-White Chevron**: Above the capsule center `(laneCenter, Y = 0.06, Z_note)`, draw `chu_ef_flick_arrow.dds` (`CHU_EF_Flick_reaction_v10.afb` `[0]` `0x6560`, crop `x = 130..209, y = 7..126`) with `BlendMode.plus` + cyan-white tint (`#E0FFFF`), oscillating horizontally by `±0.18` lanes at `4.5 Hz` to signal swipe motion.
6. **3D Elevated Air Arrows (`layerId = 4`, Up / Down / Slant)**:
   - Ground base note (if simultaneous Tap/ExTap/Hold/Slide exists) renders on `layerId = 2`; standalone Air anchor bar renders subtle `chu_goalline_v10` / silver anchor at `Y = 0`.
   - **3D Volumetric Arrow Sprite Projection**:
     - Select `ntt_airup_<WW>.svo` (Vertical Air-Up, vivid lime `#11F400`), `ntt_airuptilt_<WW>.svo` (Slant Air-Up Left/Right, sheared horizontally by `±0.55` lanes from base `Y = 0.10` to tip `Y = 0.52`), `ntt_airdw_<WW>.svo` (Vertical Air-Down, vivid magenta-pink `#FF87F3`), or `ntt_airdwtilt_<WW>.svo` (Slant Air-Down).
     - Notice how `ntt_airup_<WW>.svo` DDS `[0]` (`Wx256`) encodes two regions vertically:
       - `y = 3..104`: White-rimmed neon 3D arrow body (`RGB(17,244,0)` or `RGB(255,135,243)` framed by crisp `#FFFFFF` borders). Project onto a **chevron-shaped 2-quad / 6-vertex 3D billboard** (left wing -> center apex elevated by `+0.16` world Y -> right wing; inverted apex for `airdw`!) spanning `worldY in [0.14, 0.50]` via `projectWorld3D(x, y, worldZ)`!
       - `y = 105..185`: Translucent white vertical motion-trail skirt (`alpha = 210 -> 0`), hanging beneath the arrow wings (`worldY in [0.03, 0.16]`).
     - Overlay DDS `[1]` (`ntt_airupadd_<WW>.dds` / `ntt_airdwadd_<WW>.dds`, crop `y = 12..83`) with `BlendMode.plus` for authentic self-luminous arcade neon bloom.
7. **Air-Hold, Air-Slide & Air-Action (`layerId = 3` & `4`)**:
   - **Ground Base (`layerId = 2`)**: `ntt_ahtap_<WW>.svo` at start, `ntt_ahtapend_<WW>.svo` at end.
   - **Ground Shadow (`layerId = 0`)**: `ntt_ahsdw_04.svo` DDS `[0]` (`256x64`, crop `3..202, 3..60`, `alpha = 0.45`) projected directly onto `Y = 0.0` beneath the elevated Air-Hold path.
   - **Elevated Translucent Ribbon (`layerId = 3`)**: Projected at 3D height `worldY(t) = 0.30 * heightUnits(t)` (`Y = 0.30` standard Air-Hold), textured with `data/dds/chu_notes_airhold_slidejoint_v10.dds` (`128x128`, alpha `0.62`), centered with `data/dds/ntt_ahline.dds` (`64x64`, crop `x = 12..51`, lime-green; or `ntt_ahline_pink.dds` for downward/pink segments), and edged along the top ridge with `data/dds/ntt_ahroof.dds` (`64x8`).
   - **Air-Action Checkpoints (`layerId = 4`)**: At each Air-Action tick `(timeMs, heightUnits)`, project a 3D prism quad (`worldY ± 0.06`, `worldZ ± 0.14`) textured with `ntt_ahact_<WW>.svo` DDS `[0]` (`Wx64` `BGR888` glossy violet-magenta bar) + DDS `[1]` (`ntt_ahact_eff.dds` `8x64` `BlendMode.plus` hot-pink rim).
   - **Air-Crush / Air-Trace (`airlad` / `airtrain`)**: Stream ribbons use `data/dds/ntt_airtrain_04.dds` (`128x128` cyan-teal) + `ntt_airlad_line.dds` (`64x64`), and floating trace bars use `ntt_airlad_<WW>.svo` (`[1]` `128x64` `BGRA8888` violet bar @ `0xAC80` + `[3]` `64x64` `BGR888` silver frame @ `0x13380` + `[0]` `32x128` `BlendMode.plus` glow @ `0x7C00`).
8. **Damage / Mine Note (`NoteType.damage`, `layerId = 2`)**:
   - Base hazard bar: `ntt_dmg_<WW>.svo` dark-indigo metallic spiked capsule (`[0]` @ `0xB380`, or `[2]` @ `0x74F80` for `w05,06`).
   - **Animated Electric Arcs (`BlendMode.plus`)**: Layer `chu_notes_dnt_biri04_v110.dds` (`1024x128`, scrolling `uOffset = fract(wallTimeSec * 2.4)`) and `chu_notes_dnt_birief01_v110.dds` (`2048x128`, stepped at 30Hz `uStep = ( (wallTimeSec * 30).floor() % 8 ) * 0.125`) across the capsule top so every mine crackles with live cyan-blue electricity (`RGB(92, 219, 255)`).

---

## 3. Exact Sprite-Sheet UV Grids & Animation Curves (Digits & Judge Art)

### 3.1 Giant Center-Lane Translucent Bitmap Combo (`data/acroarts/chu_count_combo.afb`)

1. **Digit Strip (`DDS[0]` @ `0x5AE0`, `2048x128` `DXT5`, `chu_count_number_combo_v110.dds`)**:
   - **Uniform 1x10 Grid**: 10 equal cells of **`204.8 x 128.0` px** (`du = 0.1` per digit `d in 0..9`, sequential order `0, 1, 2, 3, 4, 5, 6, 7, 8, 9` verified by pixel silhouette):
     - Uniform cell rect for digit `d`: `Rect.fromLTWH(d * 204.8, 0.0, 204.8, 128.0)` (`u0 = d * 0.1, v0 = 0.0, u1 = (d + 1) * 0.1, v1 = 1.0`).
   - **Tight Ink Bounding Boxes** (use with kerning `+10 px` at native scale so narrow digit `1` packs tightly like real CHUNITHM!):

| Digit | Uniform Cell X | Tight Ink `(x, y, w, h)` in `2048x128` | Normalized Tight UV `(u0, v0, u1, v1)` |
| :---: | :---: | :---: | :---: |
| **`0`** | `0.0 .. 204.8` | `(29, 7, 144, 116)` | `(0.01416, 0.05469, 0.08447, 0.96094)` |
| **`1`** | `204.8 .. 409.6` | `(264, 7, 68, 116)` | `(0.12891, 0.05469, 0.16211, 0.96094)` |
| **`2`** | `409.6 .. 614.4` | `(440, 7, 144, 116)` | `(0.21484, 0.05469, 0.28516, 0.96094)` |
| **`3`** | `614.4 .. 819.2` | `(644, 7, 144, 116)` | `(0.31445, 0.05469, 0.38477, 0.96094)` |
| **`4`** | `819.2 .. 1024.0` | `(846, 7, 151, 116)` | `(0.41309, 0.05469, 0.48682, 0.96094)` |
| **`5`** | `1024.0 .. 1228.8` | `(1054, 7, 144, 116)` | `(0.51465, 0.05469, 0.58496, 0.96094)` |
| **`6`** | `1228.8 .. 1433.6` | `(1255, 7, 147, 116)` | `(0.61279, 0.05469, 0.68457, 0.96094)` |
| **`7`** | `1433.6 .. 1638.4` | `(1463, 7, 145, 116)` | `(0.71436, 0.05469, 0.78516, 0.96094)` |
| **`8`** | `1638.4 .. 1843.2` | `(1666, 7, 149, 116)` | `(0.81348, 0.05469, 0.88623, 0.96094)` |
| **`9`** | `1843.2 .. 2048.0` | `(1871, 7, 147, 116)` | `(0.91357, 0.05469, 0.98535, 0.96094)` |

2. **`"COMBO"` Header Sprite (`DDS[1]` @ `0x45B60`, `512x64` `DXT5`, `chu_count_text_combo_v110.dds`)**:
   - Full word `"COMBO"` crop: `Rect.fromLTWH(4, 2, 504, 60)` (`u0 = 0.00781, v0 = 0.03125, u1 = 0.99219, v1 = 0.96875`).
3. **Placement, Layering & Pop Animation**:
   - Rendered **only when `snapshot.combo >= 2`**, centered horizontally at `projection.centerX` and vertically at `v = 0.40` of the gameplay viewport (`~432 px` on `1080p`), **above the highway deck (`Pass 1`) and BELOW approaching 3D notes (`Pass 2`)** so notes fly cleanly over the giant translucent combo!
   - **Target Size (1080p reference)**: `"COMBO"` label height `28 px` (`yCenter - 66 px`); digits base height `104 px` (`yCenter + 8 px`).
   - **Color Tint & Translucency**:
     - All Justice (`attackCount == 0 && missCount == 0`): Warm radiant gold-champagne modulation `Color(0xADFFE885)` (`alpha = 0.68`).
     - Full Combo (`missCount == 0 && attackCount > 0`): Crisp cyan-silver modulation `Color(0x9EE0F7FA)` (`alpha = 0.62`).
     - Standard Combo (`missCount > 0`): Silver-white modulation `Color(0x8CFFFFFF)` (`alpha = 0.55`).
   - **Per-Hit Bounce Curve** (`dt = currentTimeMs - lastComboIncrementMs`):
     - `0 <= dt < 90 ms`: `scaleY = 1.22 - 0.22 * easeOutCubic(dt / 90.0)`, `scaleX = 1.06 - 0.06 * easeOutCubic(dt / 90.0)` (anchors from bottom baseline of digits).

---

### 3.2 Top HUD Bitmap Score (`data/acroarts/chu_count_score.afb` & `chu_count_score_s.afb`)

1. **`"SCORE"` Label (`chu_count_score.afb` `DDS[0]` @ `0x6E80`, `512x64` `DXT5`)**:
   - Crop: `Rect.fromLTWH(5, 1, 502, 61)`.
2. **Score Digits `0..9` (`chu_count_score.afb` `DDS[1]` @ `0xEF00`, `1024x64` `DXT5`, `chu_count_number_white_v110.dds`)**:
   - **Uniform 1x10 Grid**: 10 equal cells of **`102.4 x 64.0` px** (`Rect.fromLTWH(d * 102.4, 0.0, 102.4, 64.0)`).
   - **Tight Ink Spans** (`y = 3..61`, `h = 59` — exact half-scale of `chu_count_number_combo_v110.dds`):
     - `0`: `x=15..86 (w=72)` | `1`: `x=132..165 (w=34)` — *Note: in score readouts (`1,009,850`), use **tabular fixed advance** (`54 px` at `64 px` height) so rapidly incrementing scores never jitter horizontally!* | `2`: `x=220..291 (w=72)` | `3`: `x=322..393 (w=72)` | `4`: `x=423..498 (w=76)` | `5`: `x=527..598 (w=72)` | `6`: `x=628..700 (w=73)` | `7`: `x=731..803 (w=73)` | `8`: `x=833..907 (w=75)` | `9`: `x=936..1008 (w=73)`.
   - *(Optional 2x Hi-DPI upgrade)*: `chu_count_score_s.afb` `DDS[1]` @ `0x8F60` (`2048x64` `DXT5`) uses `204.8 x 64.0` uniform cells.
3. **Thousands Separator Comma `,` (`chu_count_score.afb` `DDS[2]` @ `0x1EF80`, `64x64` `DXT5`, `chu_count_number_comma_v110.dds`)**:
   - Crop: `Rect.fromLTWH(13, 3, 38, 58)` (advance = `24 px` at `64 px` height; formatted as `X,XXX,XXX`, leading zeros rendered at `alpha = 0.32` if `score < 1,000,000`).

---

### 3.3 Judge Callouts & `FAST` / `LATE` Atlas (`CHU_EF_Tap_text_v10.afb` & `CHU_EF_Tap_textAirAction_v10.afb`)

#### A. Ground Judge & Fast/Late Master Atlas (`CHU_EF_Tap_text_v10.afb`)

**`DDS[0]` @ `0x48C0` (`512x512` `BGRA8888`, `chu_ef_textset.dds`) — All 12 Verified Pixel & UV Sub-Rects**:

| Sprite Key | Judge & Timing | Pixel Rect `(x, y, w, h)` | Normalized UV `(u0, v0, u1, v1)` | Visual Content (Pixel-Verified) |
| :--- | :--- | :---: | :---: | :--- |
| `judgeMiss` | `MISS` | `(51, 4, 142, 49)` | `(0.09961, 0.00781, 0.37695, 0.10352)` | Metallic steel-gray **`MISS`** |
| `judgeJustice` | `JUSTICE` | `(256, 4, 245, 49)` | `(0.50000, 0.00781, 0.97852, 0.10352)` | Blazing amber-orange **`JUSTICE`** |
| `judgeAttack` | `ATTACK` | `(10, 61, 223, 49)` | `(0.01953, 0.11914, 0.45508, 0.21484)` | Vivid emerald-green **`ATTACK`** |
| `judgeJCritGold` | `JUSTICE CRITICAL` | `(256, 61, 245, 73)` | `(0.50000, 0.11914, 0.97852, 0.26172)` | 2-line golden **`JUSTICE` / `CRITICAL`** |
| `judgeAttackLate` | `ATTACK` + `LATE` | `(10, 140, 223, 78)` | `(0.01953, 0.27344, 0.45508, 0.42578)` | Pre-stacked green `ATTACK` + crimson `LATE` |
| `judgeJusticeLate` | `JUSTICE` + `LATE` | `(256, 140, 245, 78)` | `(0.50000, 0.27344, 0.97852, 0.42578)` | Pre-stacked orange `JUSTICE` + crimson `LATE` |
| `judgeAttackFast` | `ATTACK` + `FAST` | `(10, 225, 223, 78)` | `(0.01953, 0.43945, 0.45508, 0.59180)` | Pre-stacked green `ATTACK` + sky-blue `FAST` |
| `judgeJusticeFast` | `JUSTICE` + `FAST` | `(256, 225, 245, 78)` | `(0.50000, 0.43945, 0.97852, 0.59180)` | Pre-stacked orange `JUSTICE` + sky-blue `FAST` |
| `badgeLateOnly` | `LATE` (standalone) | `(6, 309, 110, 36)` | `(0.01172, 0.60352, 0.22656, 0.67383)` | Standalone crimson-red **`LATE`** (`RGB(165,55,57)`) |
| `badgeFastOnly` | `FAST` (standalone) | `(129, 309, 109, 36)` | `(0.25195, 0.60352, 0.46484, 0.67383)` | Standalone vivid sky-blue **`FAST`** (`RGB(51,108,162)`) |
| `judgeJCritLate` | `JUSTICE CRITICAL` + `LATE` | `(256, 310, 245, 96)` | `(0.50000, 0.60547, 0.97852, 0.79297)` | 3-line `JUSTICE` / `CRITICAL` / crimson `LATE` |
| `judgeJCritFast` | `JUSTICE CRITICAL` + `FAST` | `(256, 413, 245, 96)` | `(0.50000, 0.80664, 0.97852, 0.99414)` | 3-line `JUSTICE` / `CRITICAL` / sky-blue `FAST` |

**`DDS[1]` @ `0x104940` (`268x88` `BGRA8888`, `chu_ef_textset_v10_heaven.dds`) — Iridescent Gold-Rainbow `JUSTICE CRITICAL`**:
- Pixel Rect: `(11, 5, 249, 75)` (`u0 = 0.04104, v0 = 0.05682, u1 = 0.97015, v1 = 0.90909`).
- **Rendering Rule for `JUSTICE CRITICAL`**: Draw `judgeJCritGold` (or `judgeJCritFast` / `judgeJCritLate` if sub-critical Fast/Late is enabled and `|deltaMs| > 16.67 ms`) as the base sprite, and **cross-blend `chu_ef_textset_v10_heaven.dds` on top with `BlendMode.plus` at `alpha = 0.45 + 0.35 * sin(ageMs * 0.045)`** so the `JUSTICE CRITICAL` text shimmers between gleaming gold and platinum-rainbow!

#### B. Air / Air-Action Crowned Arch Judge Atlas (`CHU_EF_Tap_textAirAction_v10.afb`)

When judging an **Air**, **Air-Hold**, or **Air-Action** note, CHUNITHM spawns the **Crowned Arch Emblem** at elevated 3D position `(laneCenter, worldY = 0.34, worldZ = 0.0)`:
- **`DDS[1]` @ `0x1095A0` (`512x384` `BGRA8888`, `CHU_EF_Text_AirAction_v10.dds`, 2x2 grid)**:
  - `JUSTICE CRITICAL` (Gold arch): `(7, 14, 242, 164)` (cell `0,0`)
  - `JUSTICE` (Orange arch): `(263, 14, 242, 164)` (cell `0,1`)
  - `ATTACK` (Green arch): `(7, 206, 242, 164)` (cell `1,0`)
  - `MISS` (Gray arch): `(263, 206, 242, 164)` (cell `1,1`)
- **`DDS[2]` @ `0x1C9620` (`512x384` `BGRA8888`, `CHU_EF_Text_AirActionFL.dds`, Fast/Late overlay)**:
  - `FAST` (Sky-blue arch sub-banner): `(7, 14, 242, 164)`
  - `LATE` (Crimson arch sub-banner): `(263, 14, 242, 164)`

#### C. Authentic 120fps Judge Popup Bounce-Scale & Fade Curve

- **Spawn Anchor**:
  - Ground notes: Horizontally centered over the judged note's lane `(note.lane + note.width * 0.5)` projected at `zNorm = 0.06` (`~52 px` above `judgeY` on 1080p); multi-note simultaneous chords consolidate or stagger cleanly per lane center (keep a ring buffer of up to **16 active judge popups** in `HighwayRenderScratch` so fast trills show independent lane popups without cutting off the previous lane's popup!).
  - Air notes: Projected at `projectAir(note.lane + note.width * 0.5, 0.0, heightUnits: 1.15)`.
- **Total Lifetime**: `T_judge = 380.0 ms` (`~46 frames` at 120fps):
  1. **Snap-In Overshoot (`0 <= t < 50 ms`, `u = t / 50.0`)**:
     - `scale = 0.55 + 0.63 * (1.0 - (1.0 - u) * (1.0 - u))` (`0.55 -> 1.18`)
     - `alpha = (t / 25.0).clamp(0.0, 1.0)`
     - `yOffsetPx = -10.0 * u`
  2. **Elastic Settle (`50 <= t < 115 ms`, `u = (t - 50.0) / 65.0`)**:
     - `scale = 1.18 - 0.18 * u` (`1.18 -> 1.00`)
     - `alpha = 1.0`, `yOffsetPx = -10.0`
  3. **Crisp Hold (`115 <= t < 270 ms`)**:
     - `scale = 1.00`, `alpha = 1.0`, `yOffsetPx = -10.0 - 2.0 * ((t - 115.0) / 155.0)`
  4. **Rapid Fade-Out (`270 <= t <= 380 ms`, `u = (t - 270.0) / 110.0`)**:
     - `scale = 1.00 + 0.05 * u`, `alpha = 1.0 - u * u`, `yOffsetPx = -12.0 - 6.0 * u`

---

## 4. Additive Blending (`BlendMode.plus`), Particle Curves & Brushed-Metal Ground Slider

### 4.1 16-Lane Vertical `KeyBeam` (`CHU_EF_Tap_KeyBeam_v10.afb`)

- **Texture**: `DDS[0]` @ `0x1420` (`16x128` `BGRA8888`, `CHU_EF_Field_Line_v10.dds`).
  - Measured vertical alpha profile: `y=0..8: a=255` (judge line base) -> `y=32: a=210` -> `y=64: a=125` -> `y=96: a=38` -> `y=120: a=6` -> `y=127: a=0` (`RGB = (211, 212, 211)` neutral silver-white, designed for vertex color modulation!).
- **3D Highway Quad Projection**:
  - For each lane `k in 0..15`, when lane `k` is pressed (`(sliderMask32 & (3 << (2 * k))) != 0`) or decaying after release:
  - Project a perspective quad on the highway deck from `z0 = 0.0` (`v_tex = 0.0`, bottom of beam at `judgeY`) to `z1 = 0.34 * beamLengthFactor` (`v_tex = 1.0`, reaching `~34%` up the 3D highway, `worldZ = 4.08`).
- **Blend Mode & Envelope**:
  - `BlendMode.plus` (additive light).
  - **Attack** (on press): `beamAlpha` ramps `0.0 -> 0.78` in `12 ms`, `beamLengthFactor = 1.0`.
  - **Sustain** (held): `beamAlpha = 0.62 + 0.08 * sin(wallTimeSec * 24.0)`.
  - **Release Decay** (`dt = nowMs - releaseMs`, `0..140 ms`): `beamAlpha = 0.62 * exp(-dt / 42.0)`, `beamLengthFactor = 1.0 + 0.15 * (dt / 140.0)`.
  - **Color Modulation**:
    - Neutral touch (no note judged on press): Warm champagne-white `Color(0xFFFFF3D6)`.
    - `JUSTICE CRITICAL` hit within last `120 ms` on lane `k`: Radiant gold `Color(0xFFFFE040)`.
    - `JUSTICE` hit: Warm orange-gold `Color(0xFFFF9E2C)`.
    - `ATTACK` hit: Emerald-cyan `Color(0xFF39FF7A)`.

### 4.2 Hit Starburst Flipbooks & Cross-Flares (`Tap_reaction_v20`, `Flick_reaction_v20`, `Tap_bomb_v10`)

1. **Full Arcade 60fps Starburst Flipbooks (`CHU_EF_Tap_reaction_v20.afb` & `CHU_EF_Flick_reaction_v20.afb`)**:
   - Every `4096x4096` `DXT1` texture is an **exact `8 x 8` uniform grid of `512 x 512` px frames** (`cellW = 512, cellH = 512`), played row-major (`frameIndex = row * 8 + col`) at **60 fps (`16.667 ms` per frame)** with **`BlendMode.plus`** (black `RGB(0,0,0)` adds zero):
     - `Tap_Reaction_JusticeCritical_v10.dds` (`[1]` @ `0x801B20`): **Frames `0 .. 27` (28 frames = `467 ms`)** — massive golden-white 8-ray starburst + expanding circular shockwave + sparkling gold embers!
     - `Tap_Reaction_Justice_v10.dds` (`[2]` @ `0x1001BA0`): **Frames `0 .. 24` (25 frames = `417 ms`)** — warm orange-amber shockwave + sparks.
     - `Tap_Reaction_Attack_v10.dds` (`[0]` @ `0x1AA0`): **Frames `0 .. 24` (25 frames = `417 ms`)** — compact emerald-green ring burst.
     - `Flick_Reaction_JusticeCritical_v10.dds` (`[2]` @ `0x1001700`): **Frames `0 .. 40` (41 frames = `683 ms`)** — sweeping golden-cyan crescent slash + upward shooting stars (`CHU_EF_Flick_bomb_v10.afb`).
     - `Flick_Reaction_Justice_v10.dds` (`[0]` @ `0x1600`): **Frames `0 .. 36` (37 frames = `617 ms`)**.
     - `Flick_Reaction_Attack_v10.dds` (`[1]` @ `0x801680`): **Frames `0 .. 33` (34 frames = `567 ms`)**.
   - **Screen Size & Anchor**: Centered at `(projectGround(laneCenter, 0.0).x, judgeY)`, rendered at **`280 x 280` logical px** (scaled by `viewportWidth / 1920 * 1.15`), `BlendMode.plus`.
   - **Mobile / Low-VRAM Option**: Because each `4096x4096` RGBA8888 `ui.Image` consumes `64 MB` of GPU RAM (`384 MB` if all 6 flipbooks are decoded uncompressed at 1:1), `ArcadeTextureAtlas` SHOULD either downsample `4096x4096 -> 2048x2048` (`256x256` per frame = `16 MB` per sheet, virtually indistinguishable at `280 px` display size!) OR compose the lightweight modular `CHU_EF_Tap_reaction_v10.afb` (`uzuJcr`/`uzuJst`/`uzuAtk` rotating `256x256` vortex + `CHU_EF_hamon_02_v10` expanding ring + `CHU_EF_Tap_bomb_v10.afb` `128x128` cross-flare, `< 2 MB` total!).
2. **Instantaneous Cross-Flare Punch (`CHU_EF_Tap_bomb_v10.afb`)**:
   - On frame 0 of any `JC`/`J`/`A` hit (and on every ExTap hit with ` scale = 1.45`), layer `CHU_EF_Cross_Flare_{Yellow,Orange,Green}_00_v10.dds` (`128x128` `DXT5`, `BlendMode.plus`):
   - `0..180 ms`: `scale = 0.6 + 1.1 * easeOutQuad(t / 180)`, `rotation = (t / 180) * 0.35 rad`, `alpha = 1.0 - (t / 180)`.
3. **Hold / Slide / Air-Hold Continuous Spark Loops (`CHU_EF_Slide_Keep_v10.afb` & `chu_ef_air_bomb_01.afb`)**:
   - While any Hold or Slide is actively locked at `zJudge = 0.0`:
     - Draw `CHU_EF_Glow_Ring_01_v10.dds` (`[0]` @ `0x1140`, `512x512`, `BlendMode.plus`) at `(activeLaneCenterX, judgeY)`, pulsing `diameter = 140 + 18 * sin(wallTimeSec * 18.0)` px, tinted Gold `#FFD54F` for Hold or Cyan `#00E5FF` for Slide.
     - Draw `chu_ef_slidekeep_lightball.dds` (`[1]` @ `0x211C0`, `128x128` `BGR888`, `BlendMode.plus`) at core (`84x84` px).
     - Draw `chu_ef_slidekeep_lightning.dds` (`[2]` @ `0x2D240`, `512x512` `DXT1` **`4 x 4` grid of `128 x 128` electric spark frames**) stepping at **30 fps** (`frame = (wallTimeSec * 30).floor() % 16`), `BlendMode.plus`, `156x156` px!
   - When an elevated 3D Air note hits (`chu_ef_air_bomb_01.afb` / `chu_ef_airdown_bomb_01.afb`), fire `chu_ef_airbomb_belt.dds` (`[2]` `128x128` `BGR888` horizontal shockwave belt stretched across note width `[L0, L1]` at `worldY = 0.32`) + `CHU_EF_Cross_Flare_Yellow_00_v10.dds` (`[6]` `128x128`) + upward/downward vertical laser streak (`CHU_EF_Glowline_01_v10.dds`).

---

### 4.3 Brushed-Metal 32-Cell Ground Slider & 16-Lane Golden LED Sensor Bar

To eliminate any dark flat "mobile touch pad" feel, the bottom `GroundSliderWidget` (`lib/input/ground_slider_widget.dart`) MUST replicate the physical **SEGA CHUNITHM X-VERSE Arcade Cabinet Ground Slider Console**:

1. **Top 16-Lane Golden LED Sensor & Bezel Bar (`height = 14..18 px` at top edge of slider, `v = 1.0` seam)**:
   - Physically sits between the bottom of the 3D highway screen (`Z = zBot = -0.248035`, where Theorem 1.1 guarantees lane divider `k` lands at `u = k / 16.0`) and the 32-cell capacitive glass deck.
   - Base chassis: Dark gunmetal anodized aluminum (`LinearGradient`: `#2A2E37 -> #14171D -> #0B0D11`) with horizontal micro-brushed hairline sheen (`1 px` `#FFFFFF` at `alpha = 0.08` every `3 px`).
   - **16 Golden LED Sensor Segments** (one per lane `k = 0..15`, inset by `2 px` horizontally):
     - Idle state: Warm arcade golden-amber standby glow (`#FFB300` -> `#FF8F00` at `alpha = 0.68`, inner specular core `#FFF8E1` at `alpha = 0.45`).
     - Pressed / Active state (`isLaneActive(sliderMask32, k)`): Blazing white-gold `#FFFDF0` core + `#FFD600` additive halo (`BlendMode.plus`, blur `8 px`), or overridden dynamically when `externalLedRgb96` drives cabinet LED sweep animations!
     - Air IR Beam feedback: Subtle 6-segment vertical IR indicator pips along the upper chamfer pulsing `#76FF03` (Air Up) / `#FF4081` (Air Down) when `airMask6 != 0`.
2. **Brushed-Metal & Smoked-Acrylic 32-Cell Deck (`16 Columns x 2 Rows`)**:
   - **Cell Surface**: Brushed dark titanium-glass gradient (`#1C2029 -> #252B36 -> #151820`) with a subtle diagonal specular acrylic reflection (`LinearGradient(topLeft -> bottomRight)`, white `alpha = 0.09 -> 0.0`).
   - **15 Internal Vertical LED Divider Bars + 1 Horizontal Row Split Bar**:
     - Every odd divider (`1, 3, 5, ..., 15`) is a narrow `1.5 px` recessed golden-amber light pipe (`#FFB300` at `alpha = 0.38`); every **even 2-lane octave divider (`2, 4, 6, 8, 10, 12, 14`)** is a thicker **`2.6 px` bright golden-amber LED divider (`#FFD54F` at `alpha = 0.78`)** matching physical CHUNITHM 8-key-pair arcade markings!
     - When an adjacent cell is touched (or `ledRgb96` illuminates that divider), the divider flares to `#FFF8E1` (`alpha = 0.96`) with a `10 px` golden-cyan additive bloom.
   - **Cell Touch Illumination**:
     - Touching cell `(lane, row)` lights the recessed acrylic pad from underneath with a warm golden-white -> cyan-gold radial/linear backlight (`#FFF59D` core -> `#FFB300` mid -> `#FF6F00` edge, or `ledRgb96` RGB color) with a crisp `65 ms` exponential release afterglow (`cellIntensities[cellIdx]`).

---

## 5. Stage Background (`A000/stage`), Decorative Frame (`A000/frame`) & `chu_goalline_v10` Integration at 120fps

### 5.1 Authentic `A000/stage` Resolution & Multi-Layer Composition

Each stage directory `data/A000/stage/stage<ID6>/` contains:
1. **`Stage.xml`**:
   - `<image><path>CHU_UI_Stage_<ID>.dds</path></image>`: `960 x 450` `DXT1 (BC1)` (`217,088` bytes) wide stage backdrop artwork!
   - `<notesFieldLine><str>Orange|White|SkyBlue|Yellow|...</str></notesFieldLine>`: Specifies the exact color variant of `data/svo/chu_notesfield_line_<color>_{02,04,08,16}_v10.svo` and `data/svo/chu_barline_<color>_v10.svo`!
   - `<notesFieldFile><path>nf_<name>.afb</path></notesFieldFile>`: Embedded highway floor & side-rail textures!
   - `<baseFile><path>st_<name>.afb</path></notesFieldFile>`: Animated stage background particles/rings!
2. **Verified Default & Built-In Stages**:
   - **X-VERSE Default Stage (`defaultHave == true`)**: `data/A000/stage/stage099999/` (`"設定なし"` / Default X-VERSE Ring Stage, `<notesFieldLine>Orange</notesFieldLine>`):
     - Static Backdrop: `data/A000/stage/stage099999/CHU_UI_Stage_99999.dds` (`960x450` `DXT1`)
     - NotesField Deck (`nf_99999.afb`): `DDS[0]` @ `0x5720` (`512x1024` `BGRA8888`, `chu_nf_basic_yellowring01_mainfild_y_v10.dds` — dark translucent tech-grid highway floor!) + `DDS[2]` @ `0x18B020` (`32x512` `BGRA8888`, `chu_nf_basic_yellowring01_side_y_v10.dds` — glowing golden metallic left/right highway border rails!)
     - Stage Rings (`st_99999.afb`): `DDS[0]` @ `0x28860` (`128x128` `DXT5`), `DDS[1]` @ `0x2C8E0` (`128x128` `DXT5` `oval02`), `DDS[2]` @ `0x30960` (`8x512` `BGRA8888` vertical sky gradient).
   - **Classic Named Stages**: `stage000001` (`CHUNITHM`, Orange line), `stage000002` (`CHUNITHM AIR`, SkyBlue), `stage000003` (`STAR`), `stage000004` (`AMAZON`), `stage000005` (`CRYSTAL`), `stage000006` (`PARADISE`, White line), `stage027901` (`Link! Like! LoveLive!`, White line).
   - **Fallback FieldWalls**: `data/A000/ddsFieldWall/ddsFieldWall0003/CHU_UI_Fieldwall_0003.dds` (`2048x512` `DXT1`) for 3D Track Cover (`trackCoverRatio > 0`).

### 5.2 Decorative Top Frame (`A000/frame`) & Top HUD Layering

All 7 authentic `data/A000/frame/frame<ID8>/CHU_UI_Frame_<ID8>.dds` files are **`764 x 140` px**:
- `frame00000001/CHU_UI_Frame_00000001.dds`: `764x140` `BGRA8888` (`NEW` — vivid X-VERSE gold/yellow `avgRGB=(223,195,43)`, `defaultHave=true`)
- `frame00000002/CHU_UI_Frame_00000002.dds`: `764x140` `BGRA8888` (`SUN`, `defaultHave=true`)
- `frame00000003/CHU_UI_Frame_00000003.dds`: `764x140` `BGRA8888` (`LMN` — Luminous, `defaultHave=true`)
- **`frame00000004/CHU_UI_Frame_00000004.dds`**: `764x140` `BGRA8888` (**`VRS` — VERSE / X-VERSE platinum-cyan frame** `avgRGB=(185,202,224)`, `defaultHave=true` — **Recommended Default Frame!**)
- **`frame00000005/CHU_UI_Frame_00000005.dds`**: `764x140` `DXT5` (`MAT` — ChuniMate gold-ivory frame `avgRGB=(234,214,145)`, `defaultHave=true`)
- `frame00001000/CHU_UI_Frame_00001000.dds`: `764x140` `DXT1` (`LinkedVerse`)
- `frame00001100/CHU_UI_Frame_00001100.dds`: `764x140` `BGRA8888` (`UnlockChallenge`)

**Viewport Composition (1920x1080 Logical Reference Above Slider)**:
1. **Stage Backdrop (`CHU_UI_Stage_*.dds`, `960x450`)**: Drawn with `BoxFit.cover` across the upper stage viewport `[0, 0, viewportW, highwayViewportH]`, gently breathing/panning (`scale = 1.02`) behind the translucent 3D highway trapezoid, with subtle vignette only inside the highway floor (`alpha = 0.78`) so the bright arcade stage art shines vividly on the left, right, and horizon!
2. **3D Highway Floor & Side Rails (`Pass 1`)**:
   - Perspective trapezoid from `vFar = 0.11656` (`farWidthRatio = 0.1380`) to `vBot = 1.0000` (`widthRatio = 1.0000`), textured with `nf_*.afb` `DDS[0]` (`512x1024`) or `highway_3d.frag` Mode 0 + stage-colored lane dividers (`Orange` `#FF9100` or `White` `#F4F4F4` from `<notesFieldLine>`).
   - Flanking metallic side rails (`nf_*.afb` `DDS[2]` `32x512`) projected along `lane = -0.35 .. 0.0` and `lane = 16.0 .. 16.35`.
   - **3D Track Cover** (`trackCoverRatio in [0.0, 0.65]`): Textured with `CHU_UI_Fieldwall_0003.dds` (`2048x512`) clipped strictly to ground depth `Z > Z_cover` so elevated 3D Air arrows (`Y >= 0.14`) fly cleanly **in front of** the track cover without ever being decapitated!
3. **`chu_goalline_v10.svo` Perspective Judgment Line (`Z = zJudge = 0.0`, `vJudge = 0.88491`)**:
   - Extract `DDS[0]` @ `0x3580` (`32x32` `BGRA8888`).
   - Project across `lane = 0.0 .. 16.0` on the ground plane spanning `worldZ in [-0.085, +0.085]` (`v_tex = 0.0` at `+0.085`, `v_tex = 1.0` at `-0.085`).
   - Because `y = 12..18` of `chu_goalline_v10.dds` is pure `#FFFFFF` (`a = 255`) flanked by warm golden-amber glow `RGB(248, 181, 0)` (`y = 4..10` & `y = 20..25`), it aligns to the sub-pixel with the `y = 52` white strike core of every approaching `ntt_*` note capsule!
4. **Top Decorative Frame & HUD (`CHU_UI_Frame_00000004.dds` + `CHU_UI_playing_00_v11.dds` + `chu_count_score.afb`)**:
   - Top decorative frame (`764x140`) anchors to the top-center/top-left music & gauge header plate (`y = 0..118` scaled on 1080p), housing the jacket thumbnail, difficulty badge + decimal constant, song title, clear gauge bar, and `chu_count_score.afb` bitmap score (`X,XXX,XXX`) — ZERO dark Material `Container`/`Card` panels!

---

## 6. Preset Constants Checklist for `neon-sprite-kit` (`ArcadeAtlasPresets`) & `neon-stage-authentic`

To guarantee zero friction between `lib/arcade_assets/` and `lib/gameplay/renderer/`:
- [ ] **`ArcadeDdsExtractor`**: Scans `.svo` and `.afb` for `0x44 0x44 0x53 0x20` (`dwSize == 124`), supports `DXT1`, `DXT3`, `DXT5`, `DX10`, `BGRA8888`, `RGBA8888`, **and 24-bit `BGR888`**, and maps internal `.dds` descriptor strings in 1-to-1 header order (while respecting the `w05,06` index table in Section 1.3).
- [ ] **`ArcadeAtlasPresets`**: Exposes exact `Rect` constants for `chu_count_combo.afb` (`204.8x128` uniform + tight ink table + `512x64` `"COMBO"`), `chu_count_score.afb` (`102.4x64` digits + `64x64` comma `(13,3,38,58)` + `"SCORE"`), `CHU_EF_Tap_text_v10.afb` (all 12 `chu_ef_textset.dds` rects + `268x88` rainbow `heaven` JC), `CHU_EF_Tap_textAirAction_v10.afb` (`2x2` Air arch emblems), and `ntt_<type>_<WW>.svo` active crop rects.
- [ ] **`Highway3DPainter`**: Replaces flat colored note rectangles with textured `ntt_*` capsules, adds ExTap `8x64` additive shimmer, textures Hold/Slide/AirHold ribbons with `data/dds/*.dds`, renders 3D Air arrows with `ntt_airup`/`airdw`/`tilt` + additive glow, renders `chu_goalline_v10`, `chu_count_combo.afb` translucent center-lane digits, `CHU_EF_Tap_text_v10.afb` bounce-scale judge popups, `CHU_EF_Tap_KeyBeam_v10.afb` 16-lane additive beams, and `Tap_reaction`/`Flick_reaction`/`Slide_Keep` additive particle bursts at 120fps.
- [ ] **`GroundSliderWidget`**: Renders the brushed-metal 32-cell arcade console with the 16-lane golden LED sensor bezel bar at the `v = 1.0` highway seam and golden octave divider light pipes.
