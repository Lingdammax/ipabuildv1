# CHUNITHM X-VERSE (v2.50 / Codename `Mate`) Authentic Arcade UI Blueprint

> **Role**: Phase 2 Arcade UI Visual Direction Specification (`specs/authentic_ui_blueprint.md`)  
> **Target Runtime**: `E:/ChuniPort/mobile-app` (Windows / Android / iOS 120fps Flutter + Rust FFI / Dart Clean-Room)  
> **Read-Only Arcade Reference Root**: `E:/Game/mate/data/` (**STRICTLY READ-ONLY — NEVER MODIFY**)  
> **Pre-Extracted Kit Fallback**: `E:/ChuniPort/dist/extracted_ui_kit/` + `E:/ChuniPort/dist/ui_atlas_manifest.json` (currently **absent** in `E:/ChuniPort/dist/`; `lib/arcade_assets/` MUST decode live from `E:/Game/mate/data/` or mounted `.chupack` VFS via `ChuniEngineBridge.readFileBytes`, and hot-prefer `extracted_ui_kit` PNGs whenever present).

---

## 0. Design Mandate & Visual Philosophy — ZERO AI / Material Backend Feel

CHUNITHM X-VERSE (`v2.50`, internal SEGA surfboard codename **`Mate`**) is **NOT** a dark `#070A14` cyberpunk dashboard, admin panel, or Material 3 mobile app. Real CHUNITHM X-VERSE cabinet UI is **radiant, high-key, crisp Japanese arcade mecha-pop**:

1. **High-Key Daytime Sky & Radiant Yellow/White/Cyan Palette**:
   - Primary backdrop across Attract, Entry, Shutter, Song Select, UserBox, and Result is a **bright sunlit sky & geometric prism space** (`CHU_UI_Common_BK_00_Mate.dds` `#FFDE39` / `#FFFAE6`, `CHU_UI_Common_BK_00_Mate_cloud.dds` `#FFFFFF`, `CHU_UI_Common_BK_00_x_verse_x.dds` `#FFFFFF` geometric plates, `CHU_UI_Common_BK_02_sun.dds` additive sun flare).
   - Structural chrome uses **X-VERSE Signature Yellow (`#FFE100`)**, **Sky Cyan (`#00C8FF`)**, **Pure Crisp White (`#FFFFFF`)**, **Mecha Charcoal Ink (`#182030`)** for high-contrast typography/strokes, and **14°–18° slanted parallelogram metal/acrylic plates** with 2px–3px hard inner bevels and diagonal hazard stripes (`CHU_UI_Common_BK_03_Mate_a.dds`).
   - **ZERO `#070A14` (`ChuniColors.bgDeep`), `#10172A` (`bgPanel`), or `#162038` (`bgCard`) dark navy panels** anywhere on Screens 1–6.
2. **100% Bitmap Digits & Authentic DDS Sprite Slices**:
   - Timers, Song Levels, Scores, Judge Counts, Fast/Late Counts, and Tiered Player Ratings MUST render via **`ArcadeBitmapNumberText`** using the exact DDS sprite-sheet UV grids documented below—never plain system `Text('1,009,850')`.
3. **Zero Backend Clutter on Arcade Screens**:
   - Network configuration (`segatools.ini`), `.chupack` mounting, Wi-Fi Slider server controls, and latency calibration are **100% banished from Screens 1–6** and consolidated exclusively into **Screen 7: Hidden Arcade `SYSTEM TEST MENU`** (`#000000` Sega ALLS CRT maintenance mode).

---

## 1. Base Coordinate System, Responsive Scaling & Surfride `.srd` Binary Schema

### 1.1 Canonical `1920x1080` Logical Canvas & Multi-Aspect Scaling
Every SEGA Surfride `.srd` scene (`SCN ` chunk field `0x40 = 0x0780 (1920)`, `0x41 = 0x0438 (1080)`) is authored in a **1920×1080 top-left origin (`+X` right, `+Y` down)** coordinate space:
- **Cast Anchor Math**: A Surfride cast with world position `(wx, wy)`, size `(w, h)`, and pivot `(px, py)` occupies the exact 1920×1080 bounding rectangle:
  $$\text{Rect}_{\text{1080p}} = \big[\,wx - px,\; wy - py,\; w,\; h\,\big]$$
- **Responsive Viewport Mapping (`ArcadeViewport`)**:
  - **Background Layer** (`CHU_UI_Common_BK_*`): Fills the physical screen edge-to-edge (`BoxFit.cover` + UV scroll) so ultrawide 19.5:9 / 20:9 phones and 4:3 tablets never show black letterboxing.
  - **HUD & Foreground Zones**: Scale uniformly from `1920×1080` via `scale = min(screenW / 1920.0, screenH / 1080.0)`, pinning top-anchored zones (Persistent Player Header, Genre Bar, Countdown Timer, Gameplay Top HUD) to `safeArea.top` and bottom-anchored zones (Difficulty Tabs, Action Pedals, Ground Slider) to `safeArea.bottom`.
  - **NEVER wrap Screens 1, 4, 5, or 6 in `SingleChildScrollView`**—arcade screens are fixed-viewport compositions, not scrolling web pages.

### 1.2 SEGA Surfride `.srd` (`VTBF` / `SRFF`) Binary Crop Extractor Reference (for `lib/arcade_assets/`)
All `data/surfboard/**/*.srd` files share a deterministic chunk format starting after the 16-byte `VTBF....SRFF` file header:
- Repeating `vtc0` chunks: `magic = "vtc0"` (4B), `body_len: uint32_le` (4B), `body` (`body_len` bytes, starting with 4-char ASCII tag: `SCN `, `LAYR`, `NODE`, `TRS2`, `CIMG`, `CNUM`, `CSLI`, `CREF`, `TEXL`, `TEX `, `CROP`).
- **`TEX ` chunk**: Contains tagged fields `0x61` (type `0x02`: `u8_len` + ASCII texture basename without `.dds`), `0x40` (type `0x06`: `uint16_le` width), `0x41` (type `0x06`: `uint16_le` height), `0x63` (type `0x06`: `uint16_le` crop count).
- **`CROP` chunk** (immediately follows its `TEX ` chunk):
  - Bytes `0..3`: `"CROP"`, bytes `4..5`: `0x0000`, bytes `6..7`: `crop_count: uint16_le`.
  - Followed by `crop_count` **11-byte records**, each formatted as:
    ```text
    [0x65, 0x45, 0x02, left: int16_le, top: int16_le, right: int16_le, bottom: int16_le]
    ```
    where `x = left`, `y = top`, `w = right - left`, `h = bottom - top`, and normalized UVs are `(left / texW, top / texH, right / texW, bottom / texH)`.
- **`CREF` chunk** (immediately follows `CIMG` / `CNUM` / `CSLI`):
  - Bytes `0..3`: `"CREF"`, bytes `4..5`: `0x0000`, bytes `6..7`: `ref_count: uint16_le`.
  - Followed by `ref_count` **7-byte records**: `[0x4A, 0x45, 0x00, tex_index: int16_le, crop_index: int16_le]`.

---

## 2. Master Verified DDS & `A000` Asset Inventory

### 2.1 Core Surfboard DDS Atlas Inventory (`data/surfboard/texture/`)

| Relative Path (`data/...`) | Dimensions | Format | Mips | Size (Bytes) | Primary Screen(s) & Role |
| :--- | :---: | :---: | :---: | :---: | :--- |
| `surfboard/texture/CHU_UI_Common_BK_00_Mate.dds` | `1920×1080` | `DXT1` | 1 | `1,036,928` | **Screens 1–4, 6**: Bright X-VERSE sunlit yellow/cream sky backdrop (`#FFDE39`/`#FFFAE6`) |
| `surfboard/texture/CHU_UI_Common_BK_00_Mate_cloud.dds` | `1920×1080` | `DXT5` | 1 | `2,073,728` | **Screens 1, 3, 4, 6**: Alpha-blended scrolling `#FFFFFF` cloud layer |
| `surfboard/texture/CHU_UI_Common_BK_00_x_verse_x.dds` | `1536×726` | `DXT5` | 1 | `1,118,336` | **Screens 1, 4**: Crisp `#FFFFFF` X-VERSE geometric sky emblem & prism layer |
| `surfboard/texture/CHU_UI_Common_BK_01_Mate.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screens 1, 2, 4**: 8 floating architectural/mecha sky island & prism shards |
| `surfboard/texture/CHU_UI_Common_BK_01_x_verse_x.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screens 1, 4**: X-VERSE geometric floating wing decals |
| `surfboard/texture/CHU_UI_Common_BK_02_Mate_a.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screens 1, 2**: 36 geometric triangle/chevron scatter decals |
| `surfboard/texture/CHU_UI_Common_BK_02_sun.dds` | `1024×1024` | `BGRA8` | 0 | `4,194,432` | **Screens 1, 4, 6**: Uncompressed 32-bit additive sun lens-flare glow |
| `surfboard/texture/CHU_UI_Common_BK_03_Mate_a.dds` | `1024×512` | `DXT5` | 1 | `524,416` | **Screens 1, 2**: Slanted yellow/white top & bottom mecha structural belt plates |
| `surfboard/texture/CHU_UI_Common_BK_03_Mate_a_looptext.dds` | `205×16` | `DXT5` | 1 | `3,456` | **Screens 1, 2, 4**: Horizontally tiled (`Repeat`) micro-tech marquee text strip |
| `surfboard/texture/CHU_UI_Advertise_00_v250.dds` | `2048×1024` | `DXT5` | 0 | `2,097,280` | **Screen 1**: Official CHUNITHM X-VERSE (`v2.50`) logo, wordmarks, copyright, emblems |
| `surfboard/texture/CHU_UI_Advertise_00_eff_00.dds` | `1024×512` | `DXT5` | 1 | `524,416` | **Screen 1**: Additive specular sweep & logo glint bars |
| `surfboard/texture/CHU_UI_Advertise_chunilogo_BG.dds` | `1024×512` | `DXT5` | 1 | `524,416` | **Screen 1**: Title emblem backing badge, credit/GP digits, top info banner |
| `surfboard/texture/CHU_UI_Advertise_segalogo.dds` | `1080×512` | `DXT5` | 1 | `553,088` | **Screen 1**: Official SEGA attract corporate logo (`1080×512` centered) |
| `surfboard/texture/CHU_UI_Advertise_Allnetlogo.dds` | `768×384` | `DXT5` | 1 | `295,040` | **Screen 1**: Official ALL.Net emblem (`768×384`) |
| `surfboard/texture/CHU_UI_Entry_00_v11.dds` | `2048×1024` | `DXT5` | 0 | `2,097,280` | **Screen 1**: Entry frame, Aime wordmarks, pulsing radar rings, touch prompts |
| `surfboard/texture/CHU_UI_Entry_00_aime_v11.dds` | `512×512` | `DXT5` | 0 | `262,272` | **Screen 1**: Aime / Amusement IC card tap illustration (`511×414` active crop) |
| `surfboard/texture/CHU_UI_Entry_00_v16_00.dds` | `512×512` | `DXT5` | 0 | `262,272` | **Screen 1**: Entry confirm/guest action plates & pill frames |
| `surfboard/texture/CHU_UI_Entry_01_v10.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screen 1**: Cabinet Aime reader diagram (`668×380`) |
| `surfboard/texture/CHU_UI_Transition_v250.dds` | `512×120` | `DXT5` | 1 | `61,568` | **Screen 2**: Shutter center lock emblem (`399×44` & `268×44` v2.50 version plate) |
| `surfboard/texture/CHU_UI_UnlockChallenge_shutter.dds` | `1920×1080` | `DXT5` | 1 | `2,073,728` | **Screen 2**: Heavy full-frame interlocking mechanical shutter door texture |
| `surfboard/texture/CHU_UI_Common_00_v10.dds` | `1280×1024` | `DXT5` | 0 | `1,310,848` | **Screens 1, 3, 4, 6**: Common tactile arcade buttons (`OK`, `BACK`, `<`, `>`) |
| `surfboard/texture/CHU_UI_Common_01_v11.dds` | `1024×600` | `DXT5` | 0 | `614,528` | **Screens 3, 4, 5, 6**: **7-tier Player Rating digits (`18×26`)**, `LV.` digits (`28×36`), 9-slice frames |
| `surfboard/texture/CHU_UI_Common_rating_00_v13.dds` | `340×1024` | `DXT5` | 1 | `348,288` | **Screens 3, 4, 6**: **6 Tiered Rating Base Plates (`328×90`)** & Emblems (`124×86`) |
| `surfboard/texture/CHU_UI_Time_00_v10.dds` | `512×512` | `DXT5` | 1 | `262,272` | **Screens 1, 3, 4, 6**: **Countdown Timer Digits (`72×94`)**, `∞` (`152×84`), `TRACK` digits (`20×24`) |
| `surfboard/texture/CHU_UI_Time_title_00_v11.dds` | `1432×798` | `DXT5` | 1 | `1,145,728` | **Screens 1, 3, 4, 6**: Top-center Screen Title Marquee Plates (`716×102`) & `TIME` headers (`292×56`) |
| `surfboard/texture/CHU_UI_title_rank_00_v10.dds` | `768×1024` | `DXT5` | 1 | `786,560` | **Screen 3**: Trophy / Honor Title Rarity Backing Ribbons (`608×72`, 13 tiers) |
| `surfboard/texture/CHU_UI_Common_Avatar_body_00.dds` | `512×512` | `DXT5` | 1 | `262,272` | **Screens 3, 4, 5, 6**: Chunithm Penguin base limbs, hair tuft, beak, forehead |
| `surfboard/texture/CHU_UI_Common_Avatar_face_00.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screens 3, 4, 5, 6**: Penguin facial expressions (`4×6` grid of `224×140` faces) |
| `surfboard/texture/CHU_UI_Userbox_00_v11.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screen 3**: UserBox customization frame, equip slot plates (`307×60`), dividers |
| `surfboard/texture/CHU_UI_Userbox_TabBox_00.dds` | `1024×512` | `DXT5` | 0 | `524,416` | **Screen 3**: UserBox category tabs (`314×256` × 3) |
| `surfboard/texture/CHU_UI_Select_optionbox_00.dds` | `2560×2048` | `DXT5` | 0 | `5,243,008` | **Screens 3, 4**: Authentic Play Option / Speed / Mirror / Offset selector plates (`240×56`, `40×56` digits) |
| `surfboard/texture/CHU_UI_select_genre_00.dds` | `512×256` | `DXT5` | 1 | `131,200` | **Screen 4**: Top slanted Genre Tab metallic/gold frames (`322×78`) & medal sockets (`46×46`) |
| `surfboard/texture/CHU_UI_select_tag_base_v11.dds` | `964×664` | `DXT5` | 1 | `640,224` | **Screen 4**: Color-coded slanted Genre Tab fills (`316×76` × 18 genres) & Sort pill (`240×40`) |
| `surfboard/texture/CHU_UI_select_genre_badge_00.dds` | `512×256` | `DXT5` | 1 | `131,200` | **Screen 4**: Genre clear/FC/AJ/Rank completion medals (`66×76` & `86×76`) |
| `surfboard/texture/CHU_UI_Common_Select_genre_00_v10.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screen 4**: Genre & Version emblem art (`5×6` grid of `200×156` emblems) |
| `surfboard/texture/CHU_UI_Common_select_box_00.dds` | `2048×2352` | `DXT5` | 1 | `4,817,024` | **Screen 4**: **Difficulty-colored 3D Musicbox Card Bodies (`438×584`)** (BAS/ADV/EXP/MAS/ULT/WE) |
| `surfboard/texture/CHU_UI_Common_select_box_01.dds` | `2400×2400` | `DXT5` | 1 | `5,760,128` | **Screen 4**: Highlighted/Special 3D Musicbox Card Bodies (`438×584` × 14) |
| `surfboard/texture/CHU_UI_Select_musicbox_00.dds` | `512×1024` | `DXT5` | 1 | `524,416` | **Screen 4**: Musicbox frame rails, **Level box (`80×88`) + Digits (`40×52`) + `+` (`26×28`)**, PB score (`16×20`), BPM (`12×14`) |
| `surfboard/texture/CHU_UI_select_00.dds` | `1024×1024` | `DXT5` | 0 | `1,048,704` | **Screen 4**: Coverflow scrollbar, difficulty strip, mini rank stamps (`88×20`), arrows |
| `surfboard/texture/CHU_UI_Sort_00_v12.dds` | `1320×512` | `DXT5` | 1 | `675,968` | **Screen 4**: Sort/Filter modal cards (`346×408`) & criteria tabs (`188×56`) |
| `surfboard/texture/CHU_UI_playing_00_v11.dds` | `2048×1368` | `DXT5` | 1 | `2,801,792` | **Screen 5**: Gameplay Top HUD wings (`598×182`, `586×182`), Clear Gauge (`544×58`), HUD digits (`24×32`, `28×42`, `12×14`) |
| `surfboard/texture/CHU_UI_Playing_01_v16_00.dds` | `512×256` | `DXT5` | 0 | `131,200` | **Screen 5**: Top-left Character Bust frame, Skill window (`154×154`), Avatar pedestal (`210×72`) |
| `surfboard/texture/CHU_UI_Result_00_v16.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screen 6**: Giant `C` `L` `E` `A` `R` cut-in letters (`~200×212` each) & prism backdrops (`506×310`) |
| `surfboard/texture/CHU_UI_Result_01_v16.dds` | `2048×1024` | `DXT5` | 0 | `2,097,280` | **Screen 6**: Main Result Score/Notes/Rating 9-slice windows, **`C_judge_window_v250` (`314×233`)**, **`graph_s` (`442×318`)**, **`FULL COMBO` / `ALL JUSTICE` ribbons (`276×48`)** |
| `surfboard/texture/CHU_UI_Result_score_00.dds` | `1024×256` | `DXT5` | 0 | `262,272` | **Screen 6**: `NEW RECORD!!` v2.50 banner (`582×39`) & `HIGH SCORE` plate (`403×52`) |
| `surfboard/texture/CHU_UI_Result_score_NUM_01_v250.dds` | `1024×640` | `DXT5` | 1 | `655,488` | **Screen 6**: **Giant Result Score Bitmap Digits (`78×106` + `42×70` comma, 5 metallic rows)** |
| `surfboard/texture/CHU_UI_Result_score_NUM_00.dds` | `1024×1024` | `DXT5` | 1 | `1,048,704` | **Screen 6**: **JC/J/A/M Judge Digits (`20×26`)**, Fast/Late Digits (`22×30`), **10-Tier Large Rating Digits (`46×62`)** |
| `surfboard/texture/CHU_UI_Result_score_batch.dds` | `512×512` | `DXT5` | 1 | `262,272` | **Screen 6**: 11 Clear Type Stamps (`CLEAR`, `HARD`, `ABSOLUTE`, `CATASTROPHY`, `FAILED`, etc., `272×44`) |
| `surfboard/texture/CHU_UI_Result_Rank_00.dds` | `1024×1024` | `DXT5` | 0 | `1,048,704` | **Screens 4, 6**: **Slam-In Rank Stamps (`SSS+`, `SSS`, `SS+`, `SS`, `S+`, `S`, `AAA`..`D`)** & lightning/burst FX |
| `surfboard/texture/CHU_Result_chara_mask_00_v10.dds` | `1080×4` | `DXT5` | 1 | `4,448` | **Screen 6**: Horizontal gradient edge-feather mask for `1080×1080` character portrait |

### 2.2 Authentic `data/A000/` Dynamic Content Catalog Structure

| `A000` Subfolder | Verified Count | Folder / File Naming Pattern | Exact DDS Dimensions & Format | Usage Across Screens |
| :--- | :---: | :--- | :--- | :--- |
| `A000/namePlate/` | **838** (+`NamePlateSort.xml`) | `namePlate00000001/CHU_UI_NamePlate_00000001.dds` + `NamePlate.xml` (`<name><str>`) | `576×228` `DXT5` (`131,456 B`) | **Screen 3** Top-Left Persistent Player Header & UserBox selector (fallback: `CHU_UI_NamePlate_dummy.dds` `576×228`) |
| `A000/trophy/` | **7,971** (+`TrophySort.xml`) | `trophy000000/Trophy.xml` (`<name><str>`, `<rareType>0..12</rareType>`, `<explainText>`) | Text rendered over `CHU_UI_title_rank_00_v10.dds` (`608×72`) crop `[rareType]` | **Screen 3** Trophy honor ribbon (`NEW COMER`, `THE ACHIEVER`, etc.) |
| `A000/ddsImage/` | **3,170** | `ddsImage000000/DDSImage.xml` + 3 mip-tier files:<br>• `CHU_UI_Character_XXXX_YY_00.dds`<br>• `CHU_UI_Character_XXXX_YY_01.dds`<br>• `CHU_UI_Character_XXXX_YY_02.dds` | • `_00`: **`1080×1080` `DXT5`** (Full body)<br>• `_01`: **`512×512` `DXT5`** (Medium bust)<br>• `_02`: **`128×128` `DXT5`** (Square icon) | • `_00`: **Screen 6** Large Result Portrait<br>• `_01`: **Screens 3, 4, 5** UserBox / Prep Drawer / Gameplay Bust<br>• `_02`: **Screen 3** Persistent Header Chara Icon |
| `A000/avatarAccessory/` | **805** (+`AvatarAccessorySort.xml`) | `avatarAccessory0VCXXXXX/` (`AvatarAccessory.xml` + `CHU_UI_Avatar_Icon_*.dds` `256×256` + `CHU_UI_Avatar_Tex_*.dds`), where **3rd digit `C` (`1..7`) encodes exact slot**:<br>• `C=1`: **WEAR** (`011*`..`091*`)<br>• `C=2`: **HEAD** (`012*`..`092*`)<br>• `C=3`: **FACE** (`013*`..`093*`)<br>• `C=4`: **SKIN** (`014*`..`094*`)<br>• `C=5`: **ITEM** (`015*`..`095*`)<br>• `C=6`: **FRONT** (`016*`..`096*`)<br>• `C=7`: **BACK** (`017*`..`097*`) | All `DXT5`:<br>• `C=1` WEAR: **`516×436`**<br>• `C=2` HEAD: **`400×300`**<br>• `C=3` FACE: **`232×208`**<br>• `C=4` SKIN: **`256×512`**<br>• `C=5` ITEM: **`400×544`**<br>• `C=6` FRONT: **`520×400`**<br>• `C=7` BACK: **`544×588`** | **Screens 3, 4, 5, 6**: Right-side Chunithm Penguin Paper-Doll rig (`CHU_UI_Common_Avatar_Position_00.srd`) |
| `A000/music/` | **1,699** (+ `.chupack` / options up to 2,245) | `musicXXXX/CHU_UI_Jacket_XXXX.dds` + `Music.xml` | **`300×300`** `DXT1`/`DXT5` | **Screens 4, 5, 6**: Song Coverflow jackets, Gameplay HUD mini-jacket (`116×116`), Result jacket |
| `A000/stage/` | **115** (+`StageSort.xml`) | `stageXXXXXX/CHU_UI_Stage_XXXXX.dds` + `.afb` | **`960×450`** `DXT1` (`217,088 B`) | **Screens 3, 5**: UserBox Stage preview & 120fps Highway backdrop |
| `A000/frame/` | **7** (+`FrameSort.xml`) | `frameXXXXXXXX/CHU_UI_Frame_XXXXXXXX.dds` | **`764×140`** `BGRA8` (`427,968 B`) | **Screens 3, 5**: Gameplay Top HUD decorative Clear Gauge frame (`pos=(960, 106)`) |

---

## 3. Master Bitmap Font & Tiered Sprite-Sheet UV Preset Tables (`ArcadeAtlasPresets`)

`@neon-sprite-kit` MUST expose these exact verified pixel & normalized UV tables in `ArcadeAtlasPresets` so every UI screen renders 100% authentic bitmap numbers and badges with zero hardcoding drift.

### 3.1 Countdown Timer & Track Digits — `CHU_UI_Time_00_v10.dds` (`512×512`)
Source: `common/time/CHU_UI_Time_00_v10.srd`
- **Large Countdown Timer Digits `0–9` (`C_time_num`)** — `w = 72, h = 94`, **kerning = `-18` px**:
  - Row 0 (`0..4`, `y = 3`, `v = 0.0059..0.1895`):
    - `'0'`: `(3, 3, 72, 94)` | `'1'`: `(78, 3, 72, 94)` | `'2'`: `(153, 3, 72, 94)` | `'3'`: `(227, 3, 72, 94)` | `'4'`: `(302, 3, 72, 94)`
  - Row 1 (`5..9`, `y = 100`, `v = 0.1953..0.3789`):
    - `'5'`: `(3, 100, 72, 94)` | `'6'`: `(78, 100, 72, 94)` | `'7'`: `(153, 100, 72, 94)` | `'8'`: `(227, 100, 72, 94)` | `'9'`: `(302, 100, 72, 94)`
  - **Urgency Tint**: Normal (`> 15s`): `#FFFFFF`; Warning (`10..15s`): `#FFE100`; Critical (`<= 9s`): `#FF3838` + 1Hz scale pulse `1.12 -> 1.0`.
- **Free-Play Infinity Symbol (`C_infinity`)**: `(2, 196, 152, 84)` (`uv = 0.0039, 0.3828, 0.3008, 0.5469`).
- **Track Counter Base & Small Digits (`L_Track`)**:
  - `C_Track_bace`: `(155, 195, 176, 34)` | `C_Track_font` (`TRACK` label overlay): `(1, 476, 176, 34)`
  - `NUM_Track` (`0..9`, `w = 20, h = 24`, **kerning = `-6` px**):
    - `'0'..'4'`: `y = 230`, `x = 155, 176, 197, 218, 239` (`w=20, h=24`)
    - `'5'..'9'`: `y = 256`, `x = 155, 176, 197, 218, 239` (`w=20, h=24`)
- **Vertical Mode Ribbon (`PAT_Mode_Name` at `(1876, 93)`)**: `y = 281, w = 74, h = 194` at `x = 1, 76, 151, 226, 301` (5 mode variants).

### 3.2 Persistent Header 7-Tier Player Rating Digits & Plates — `CHU_UI_Common_rating_00_v13.dds` (`340×1024`) + `CHU_UI_Common_01_v11.dds` (`1024×600`)
Source: `common/playerData/CHU_UI_PlayerData_00_v10.srd`
- **Rating Backing Plates** in `CHU_UI_Common_rating_00_v13.dds` (`340×1024`, rendered at `328×90`):
  - `crop[26]` (Base / Color `< 12.00`): `(11, 4, 328, 90)`
  - `crop[27]` (Bronze / Silver `12.00–14.49`): `(11, 98, 328, 90)`
  - `crop[28]` (Gold `14.50–15.24`): `(11, 192, 328, 90)`
  - `crop[29]` (Platinum `15.25–15.99`): `(11, 286, 328, 90)`
  - `crop[30]` (Rainbow `16.00–16.99`): `(11, 380, 328, 90)`
  - `crop[31]` (Rainbow Kiwami `17.00+` v2.50 X-VERSE): `(11, 475, 328, 90)`
- **Header `RATING` Label & Bitmap Digits (`0..9` + `.`)** in `CHU_UI_Common_01_v11.dds` (`1024×600`, **digit `w = 18, h = 26`, kerning = `0` px**):
  - All 7 rows share identical X columns:
    - `'RATING'` label: `x = 480, w = 68, h = 28` | `'MAX'` label: `x = 845, w = 68, h = 28`
    - Digits `'0'..'9'`: `x = 551 + d * 24` (`551, 575, 599, 623, 647, 671, 695, 719, 743, 767`), `w = 18, h = 26`
    - Decimal dot `'.'`: `x = 792, w = 10, h = 20` (at `y_row + 5`)
  - Exact Row `y_row` by Rating Tier:
    1. **Platinum (`15.25–15.99`)**: `y_row = 0`
    2. **Gold (`14.50–15.24`)**: `y_row = 28`
    3. **Silver (`13.25–14.49`)**: `y_row = 56`
    4. **Bronze (`12.00–13.24`)**: `y_row = 84`
    5. **Color (`0.00–11.99`, tinted Green `#35E068` `<4.0`, Orange `#FF9E1B` `4.0–6.99`, Red `#FF3B5C` `7.0–9.99`, Purple `#B24BFF` `10.0–11.99`)**: `y_row = 112`
    6. **Rainbow (`16.00–16.99`)**: `y_row = 140`
    7. **Rainbow Kiwami (`17.00+`)**: `y_row = 168`
- **Player Level Digits (`C_player_level_num`)** in `CHU_UI_Common_01_v11.dds`:
  - `LV.` prefix: `(430, 0, 40, 36)`
  - Digits `'0'..'9'`: `x = 122 + d * 28`, `y = 0, w = 28, h = 36`, **kerning = `-8` px**.

### 3.3 Giant Result Score Digits — `CHU_UI_Result_score_NUM_01_v250.dds` (`1024×640`)
Source: `play/result/CHU_UI_Result_01_v10.srd :: L_Result_score`
- **Glyph Geometry**: Digits `'0'..'9'` have `w = 78, h = 106` at `x = 2 + d * 82` (`2, 84, 166, 248, 330, 412, 494, 576, 658, 740`), **kerning = `-12` px**. Comma `','` is at `x = 832, y = y_row + 36, w = 42, h = 70`.
- **5 Metallic Finish Rows (`y_row`)**:
  - Row 0 (`NUM_Score_Normal`, `< 975,000` / `< S`): `y_row = 2` (`crops[0..10]`)
  - Row 1 (`NUM_Score_Broze`, `975,000–999,999` / `S`–`S+`): `y_row = 112` (`crops[11..21]`)
  - Row 2 (`NUM_Score_Silver`, `1,000,000–1,004,999` / `SS`–`SS+`): `y_row = 222` (`crops[22..32]`)
  - Row 3 (`NUM_Score_Gold`, `1,005,000–1,008,999` / `SSS`): `y_row = 332` (`crops[33..43]`)
  - Row 4 (`NUM_Score_Platinum`, `1,009,000–1,010,000` / `SSS+`): `y_row = 442` (`crops[44..54]`)

### 3.4 Result Judge Counts, Fast/Late & 10-Tier Large Rating Digits — `CHU_UI_Result_score_NUM_00.dds` (`1024×1024`)
Source: `play/result/CHU_UI_Result_01_v10.srd`
- **Fast / Late / High-Score Delta Digits (`0..9`)**: `x = 5 + d * 28`, `y = 0, w = 22, h = 30`, **kerning = `-5` px** (`+` at `(285, 0, 24, 30)`, `-` at `(397, 0, 22, 30)`, `.` at `(339, 0, 22, 30)`).
- **4 Color-Coded Judge Breakdown Digit Rows (`0..9`)** — `x = d * 20` (`0..180`), `w = 20, h = 26`, **kerning = `-3` px**:
  - **JUSTICE CRITICAL** (`C_judge_00_num`): `y = 32` (`crops[11..20]`)
  - **JUSTICE**: `y = 60` (`crops[21..30]`)
  - **ATTACK**: `y = 88` (`crops[31..40]`)
  - **MISS**: `y = 116` (`crops[41..50]`)
- **10-Tier Large Result Rating Digit Rows (`0..9` + `.`)** — `x = d * 47` (`0..423`), `w = 46, h = 62`, **kerning = `-5` px**, decimal dot `'.'` at `(481, y_row + 34, 18, 24)`:
  - Green (`<4.0`): `y_row = 144` | Orange (`4.0–6.99`): `y_row = 206` | Red (`7.0–9.99`): `y_row = 268` | Purple (`10.0–11.99`): `y_row = 330`
  - Bronze (`12.0–13.24`): `y_row = 392` | Silver (`13.25–14.49`): `y_row = 454` | Gold (`14.50–15.24`): `y_row = 516`
  - Platinum (`15.25–15.99`): `y_row = 578` | Rainbow (`16.00–16.99`): `y_row = 640` | **Rainbow Kiwami (`17.00+`)**: `y_row = 702`

---

## 4. Pixel-Exact Composition Blueprints for All 7 Game UI Areas (`1920×1080`)

---

### Screen 1: Attract Title & Aime Entry (`TitleScreen` / Entry Overlay)
**Surfride Sources**: `advertise/CHU_UI_Advertise_00_v10.srd`, `advertiseInfo/CHU_UI_Advertise_common_00_v10.srd`, `entry/CHU_UI_Entry_00_v10.srd`, `common/commonBackGround/CHU_UI_Common_BK_00_v11.srd`

#### Layer Stack (Back to Front, `1920×1080`)
1. **Z0 — Scrolling Bright X-VERSE Sky Backdrop (Shared Reusable Widget `ArcadeXVerseSkyBackground`)**:
   - Base Sky Canvas: `CHU_UI_Common_BK_00_Mate.dds` (`1920×1080`, `Rect(0, 0, 1920, 1080)`), warm radiant yellow-to-white sky gradient (`#FFE100` -> `#FFF7CC` -> `#FFFFFF`).
   - Parallax Cloud Layer: `CHU_UI_Common_BK_00_Mate_cloud.dds` (`1920×1080`), seamlessly scrolling horizontally at `-28 px/s` (`alpha = 0.92`).
   - X-VERSE Prism Emblem Plate: `CHU_UI_Common_BK_00_x_verse_x.dds` (`1536×726`) centered at `(960, 500)` (`Rect(192, 137, 1536, 726)`), subtle breathing float `dy = ±8px` (`T = 5.0s`), plus floating geometric shards from `CHU_UI_Common_BK_01_Mate.dds` (`crops[0..7]`) and additive sun glow `CHU_UI_Common_BK_02_sun.dds` (`BlendMode.plus`, `alpha = 0.35`, top-center `(960, -120)`).
   - **Slanted Top & Bottom Parallelogram Structural Belts**:
     - Top Belt (`y = 0..84`): Slanted `-16°` X-VERSE yellow `#FFE100` & cyan `#00C8FF` parallelogram beam (`CHU_UI_Common_BK_03_Mate_a.dds` `crop[1]=(585, 6, 402, 90)`) + scrolling marquee strip `CHU_UI_Common_BK_03_Mate_a_looptext.dds` (`205×16` tiled across `1920px` at `+45 px/s`).
     - Bottom Belt (`y = 988..1080`): Inverse slanted `-16°` pure white `#FFFFFF` + `#FFE100` trim plate (`CHU_UI_Common_BK_03_Mate_a.dds` `crop[0]=(7, 4, 331, 104)`).
2. **Z1 — Top Arcade System Telemetry Ribbon (Authentic Arcade Style, NO Dev Pills)**:
   - Top-Left ALL.Net & Version Strip (`Rect(28, 16, 460, 44)`): Crisp white/charcoal slanted micro-tag from `CHU_UI_Advertise_chunilogo_BG.dds` `crop[23]=(2, 292, 364, 36)` showing `SDHD 2.50.00   ONLINE` (green dot `#00E676` when custom server active, amber `#FFB300` when local offline) + `FREE PLAY / EVENT MODE` (`crop[0]=(2, 371, 320, 30)`).
   - **NO** `"Rust Native FFI"` badge, **NO** `"Network & Pack"` button, **NO** `"Wi-Fi Slider"` button, **NO** `"Calibration"` button anywhere on Screen 1!
3. **Z2 — Official CHUNITHM X-VERSE Hero Logo Assembly (`Center = (960, 395)`)**:
   - Backing Shadow: `CHU_UI_Advertise_00_v250.dds` `crop[13]=(0, 687, 514, 271)` scaled `1.5×` at `(960, 400)`.
   - Left & Right Mecha Wings: `crop[24]=(1232, 180, 296, 166)` at `(620, 390)` and `crop[22]=(1232, 843, 257, 137)` at `(1300, 405)`, with additive glint sweep `CHU_UI_Advertise_00_eff_00.dds` `crop[2]=(749, 111, 646, 183)` (`BlendMode.plus`).
   - `CHUNITHM` Main Wordmark: `CHU_UI_Advertise_00_v250.dds` `crop[48]=(770, 0, 489, 88)` (`+ TM` `crop[27]=(660, 671, 23, 13)`) centered at `(960, 290)` (`scale = 1.25`).
   - `X-VERSE` (`C_Mate`) Main Emblem: `CHU_UI_Advertise_00_v250.dds` `crop[26]=(0, 303, 768, 300)` (with highlight layer `crop[18]=(0, 0, 768, 301)`) centered at `(960, 445)` (`768×300`).
   - Japanese Subtitle Ribbon (`C_logo_jpn`): `crop[37]=(0, 960, 329, 42)` centered at `(960, 585)`.
4. **Z3 — Pulsing `TOUCH TO START / AIME CARD` Attract Bar & Entry Modal**:
   - **Attract State**:
     - Center Pulsing Start Belt (`Rect(540, 690, 840, 96)`): High-contrast slanted `#FFE100` parallelogram plate with `#FFFFFF` outer frame (`4px`), `#00C8FF` left/right chevron arrows, and bold outlined `#182030` text `TOUCH SCREEN OR PRESS ENTER TO START` (`CHU_UI_Entry_00_v11.dds` `crop[66]=(1028, 496, 776, 68)`).
     - Corporate Logos Footer (`y = 890..1030`):
       - Left-Center: `CHU_UI_Advertise_Allnetlogo.dds` (`768×384` scaled to `210×105` at `center=(720, 955)`).
       - Right-Center: `CHU_UI_Advertise_segalogo.dds` (`1080×512` scaled to `240×114` at `center=(1200, 955)`).
       - Copyright Line: `CHU_UI_Advertise_00_v250.dds` `crop[71]=(0, 605, 658, 80)` scaled `0.85×` at `center=(960, 1032)`.
   - **Aime Card Entry Overlay (tapping Attract or switching profile)**:
     - Uses authentic `L_Entry_aime` geometry (`center=(960, 537)`, `984×690` bright white/yellow 9-slice window from `CHU_UI_Common_01_v11.dds` `crops[10..18]` at `(812..1022, 388..598)` — **bright white acrylic frame, NEVER dark `#070A14`!**).
     - Cabinet Reader Diagram: `CHU_UI_Entry_01_v10.dds` `crop[0]=(5, 4, 668, 380)` at `Rect(626, 335, 668, 380)` + animated Aime card tap sprite `CHU_UI_Entry_00_aime_v11.dds` `crop[0]=(0, 1, 511, 414)` scaled to `280×227` bobbing gently onto the reader (`dy = 0 -> 18px`, `1.2s` easeInOut) with expanding cyan/yellow 9-slice sonar rings `CHU_UI_Entry_00_v11.dds` `crops[3..29]` + Aime logo `crop[101]=(732, 102, 156, 36)`.
     - Action Pedals at bottom of Entry window (`y = 780..856`):
       1. **`TAP AIME / SELECT PROFILE`** (Yellow `#FFE100` slanted tactile plate, triggers `SfxKind.cardScan` + profile picker / active profile confirm -> triggers **Screen 2 Shutter** into Song Select).
       2. **`GUEST ENTRY`** (Cyan `#00C8FF` slanted tactile plate -> triggers **Screen 2 Shutter** into Song Select).
     - Top-Right Entry Countdown: `CHU_UI_Time_00_v10.dds` (`30` sec bitmap timer at `(1606, 59)`).

---

### Screen 2: Global Mechanical Shutter Transition (`ArcadeMechanicalShutter`)
**Surfride Sources**: `common/transition/CHU_UI_Transition_00_v10.srd`, `CHU_UI_Transition_v250.dds`, `CHU_UI_UnlockChallenge_shutter.dds`, `CHU_UI_Common_BK_00_Mate.dds`, `CHU_UI_Common_BK_03_Mate_a.dds`

Used globally across **every major state transition**: `Title/Entry -> Song Select`, `Song Select -> Gameplay Start`, `Gameplay Finish -> Result`, and `Result -> Song Select`.

#### Mechanical Door Geometry (`1920×1080`)
- **Left & Right Interlocking Angled Doors (`-16°` central chevron/diagonal seam at `x = 960`)**:
  - **Left Door (`Door_L`)**: Polygon `[ (0, 0), (1045, 0), (875, 1080), (0, 1080) ]` (overlaps center `x = 960` with an `85px` 16° slant tongue + `12px` cyan `#00C8FF` / `#182030` interlocking bevel tooth).
  - **Right Door (`Door_R`)**: Polygon `[ (1045, 0), (1920, 0), (1920, 1080), (875, 1080) ]`.
  - **Door Surface Texture**: Clips `CHU_UI_Common_BK_00_Mate.dds` (`1920×1080`) + subtle mechanical shutter ribbing from `CHU_UI_UnlockChallenge_shutter.dds` (`alpha = 0.18` multiply/overlay for brushed arcade door panel lines) + scatter triangles from `CHU_UI_Common_BK_02_Mate_a.dds` (`crops[19, 20, 26, 31, 33]`).
  - **Top & Bottom Hazard Clamps** (slide vertically `110px` inward as doors lock):
    - Top Clamp (`Rect(0, 0, 1920, 90)`): `CHU_UI_Common_BK_03_Mate_a.dds` `crops[12, 11, 1]` + scrolling `CHU_UI_Common_BK_03_Mate_a_looptext.dds` (`y = 72`).
    - Bottom Clamp (`Rect(0, 974, 1920, 106)`): `CHU_UI_Common_BK_03_Mate_a.dds` `crops[0, 9, 10]` + scrolling `CHU_UI_Common_BK_03_Mate_a_looptext.dds` (`y = 992`).
  - **Center Clasp Emblem (`C_ver_name` at `center=(960, 540)`)**:
    - Backing white/yellow diamond clasp plate (`480×112`, `-16°` parallelogram with `#FFE100` border) + **`CHU_UI_Transition_v250.dds`** `crop[0]=(0, 58, 399, 44)` (and `crop[1]=(0, 0, 268, 44)` sub-label) snapping to `scale 1.18 -> 1.00` on impact!

#### Exact Animation Curve & Frame Timing (`Total = 780ms`)
1. **Phase A — `CLOSE` (`0ms .. 280ms`, `280ms`)**:
   - Trigger `SfxKind.shutterClose` at `t = 0ms`.
   - `Door_L` translates from `dx = -1060` to `dx = 0`; `Door_R` translates from `dx = +1060` to `dx = 0`.
   - Curve: **`Cubic(0.22, 1.0, 0.36, 1.0)`** (fast pneumatic slam with crisp mechanical stop; add a `3px` micro-recoil at `250ms..280ms` as the seam locks).
2. **Phase B — `HOLD` (`280ms .. 460ms`, `180ms` minimum — awaits route/chart readiness if loading)**:
   - Underlying screen route swaps cleanly at `t = 290ms` while 100% occluded.
   - Center `CHU_UI_Transition_v250.dds` emblem flashes an additive white sheen sweep (`alpha 0.8 -> 0.0`).
3. **Phase C — `OPEN` (`460ms .. 780ms`, `320ms`)**:
   - Trigger `SfxKind.shutterOpen` at `t = 460ms`.
   - Center emblem scales `1.0 -> 0.85` (`alpha 1.0 -> 0.0` over `90ms`), clamps retract, and `Door_L`/`Door_R` retract to `dx = ∓1060` with **`Cubic(0.64, 0.0, 0.78, 0.0)`** (`easeInQuart` pneumatic release).

---

### Screen 3: Persistent Arcade Player Header Bar & UserBox / Play Prep Drawer
**Surfride Sources**: `common/playerData/CHU_UI_PlayerData_00_v10.srd`, `common/trophyRank/CHU_UI_Character_title_rank_00_v10.srd`, `common/time/CHU_UI_Time_00_v10.srd`, `common/commonAvatar/CHU_UI_Common_Avatar_Position_00.srd`, `play/userBox/CHU_UI_Userbox_00_v10.srd`

Mounted persistently across **Screen 4 (Song Select)**, **Screen 3 (UserBox / Prep Drawer)**, and **Screen 6 (Result)**!

#### 3A. Top Persistent Arcade Header Bar (`y = 0 .. 228` in `1920×1080`)
1. **Top-Left Player Nameplate & Identity Cluster (`Origin = (16, 8)`)** — exact `CHU_UI_PlayerData_00_v10.srd` local offsets:
   - **Nameplate Backdrop (`C_nameplate_dummy`)**: `Rect(16, 8, 576, 228)` displaying equipped `A000/namePlate/namePlateXXXXXXXX/CHU_UI_NamePlate_XXXXXXXX.dds` (`576×228`, fallback `CHU_UI_NamePlate_dummy.dds`). Tapping the Nameplate Cluster opens the **UserBox / Play Prep Drawer** (`SfxKind.confirm`).
   - **Team Emblem Strip (`C_teamemblem_base`)**: `Rect(134, 7, 440, 52)` (`CHU_UI_TeamEmblem_00_v14.dds` `crop[0]=(2, 2, 440, 52)`) with player/mode tag (`CHUNIMATE X-VERSE`).
   - **Trophy Honor Ribbon (`C_player_character_title_rank`)**: Centered at `(364, 72)`, rendered size `448×53` (scaled `0.737×` from `608×72` `CHU_UI_title_rank_00_v10.dds` `crop[rareType]` where `crop[k] = (0, k * 75, 608, 72)` for `k = 0..12`: `0=Normal Silver`, `1=Copper`, `2=Gold`, `3=Platinum`, `4=Rainbow`), displaying localized/JP trophy string from `A000/trophy/trophyXXXXXX/Trophy.xml`.
   - **Player Level & Name Plate (`y = 104..152`)**:
     - `LV.` sprite: `CHU_UI_Common_01_v11.dds` `(430, 0, 40, 36)` at `(159, 112)` + bitmap level digits `C_player_level_num` (`28×36`, `kern=-8`) at `(184, 108)`.
     - Player Name (`T_player_name`): Bold full-width/styled ink `#182030` on crisp white inner plate at `Rect(245, 88, 226, 46)`.
   - **Tiered Player Rating Badge (`C_base` + `L_CHU_UI_Common_Rating_00`)**:
     - Backing Plate: `CHU_UI_Common_rating_00_v13.dds` (`328×90` scaled `0.72×` to `236×65` inside nameplate slot at `center=(320, 156)`), using tier crop `[26..31]` + `ArcadeBitmapNumberText` from `CHU_UI_Common_01_v11.dds` (Section 3.2, e.g. `16.85` in Rainbow or `17.10` in Kiwami!).
   - **Equipped Character Square Icon (`C_character_dmy`)**:
     - Backing frame `CHU_UI_Common_01_v11.dds` `(384, 75, 88, 88)` + portrait `A000/ddsImage/ddsImageXXXXXX/CHU_UI_Character_XXXX_YY_02.dds` (`128×128` rendered at `96×96` at `center=(525, 136)`).
2. **Top-Center Screen Title Marquee (`L_Time_title`, `Center = (963, 98)`)**:
   - Top Accent Trim (`C_title_top`): `CHU_UI_Time_title_00_v11.dds` `crop[7]=(0, 664, 713, 33)` at `center=(962, 42)`.
   - Main Screen Title Plate (`C_title`): `CHU_UI_Time_title_00_v11.dds` `716×102` at `center=(963, 98)`:
     - Song Select uses `crop[0]=(0, 0, 716, 102)` (`MUSIC SELECT`); UserBox uses `crop[3]=(0, 306, 716, 102)`; Result uses `crop[4]=(716, 0, 717, 102)` (`RESULT`).
3. **Top-Right Countdown Timer, Track Counter & Penguin Avatar Rig (`x = 1480 .. 1920`)**:
   - **Countdown Timer (`L_Time`)**:
     - `TIME` Header Plate (`C_time_txt_00`): `CHU_UI_Time_title_00_v11.dds` `crop[12]=(1009, 510, 292, 56)` at `center=(1603, 48)`.
     - Bitmap Countdown (`C_time_num`): `CHU_UI_Time_00_v10.dds` (`72×94`, `kern=-18`, Section 3.1) at `top-center=(1606, 59)` (or `C_infinity` `(2, 196, 152, 84)` when timer freeze / free-play infinity is active).
     - Track Badge (`L_Track` at `center=(1605, 167)`): `C_Track_bace` `(155, 195, 176, 34)` + `C_Track_font` `(1, 476, 176, 34)` + `NUM_Track` (`20×24`, `kern=-6`) at `(1648, 167)` showing `TRACK 1`..`4`.
   - **Right-Side Chunithm Penguin Paper-Doll Avatar (`ArcadePenguinAvatar`, `Origin = (1790, 148)` at `scale = 0.34×` in Header, `0.78×` in UserBox)**:
     - Exact 16-Layer Surfride Paper-Doll Draw Order & Local Offsets (`CHU_UI_Common_Avatar_Position_00.srd :: L_Common_Avatar_00`, pivot-centered relative to rig `(0, 0)`):
       1. `PAT_back` (`A000/avatarAccessory/*0X7*`, `544×588`): `offset=(-3, -29)`, `piv=(272, 294)`
       2. `PAT_Skin_Foot_00` (`*0X4*` crop `(0, 408, 84, 104)`): `offset=(-48, 205)`, `piv=(56, 20)`
       3. `PAT_Skin_Foot_01` (`*0X4*` crop `(84, 408, 84, 104)`): `offset=(48, 205)`, `piv=(28, 20)`
       4. `DIS_Hair` (`CHU_UI_Common_Avatar_body_00` `(2, 156, 96, 164)`): `offset=(0, -152)`, `piv=(59, 164)`
       5. `PAT_Skin` (`*0X4*` crop `(0, 0, 256, 408)`): `offset=(-2, 16)`, `piv=(128, 204)`
       6. `Mouth` (`CHU_UI_Common_Avatar_body_00` `(84, 100, 100, 48)`): `offset=(-2, -70)`, `piv=(50, 24)`
       7. `PAT_Face` (`CHU_UI_Common_Avatar_face_00` crop `(0, 0, 224, 140)`): `offset=(-1, -105)`, `piv=(112, 70)`
       8. `Forehead` (`CHU_UI_Common_Avatar_body_00` `(101, 150, 64, 64)`): `offset=(-1, -142)`, `piv=(32, 32)`
       9. `PAT_Wear` (`*0X1*`, `516×436`): `offset=(-2.5, 56)`, `piv=(258, 218)`
       10. `PAT_FaceCover` (`*0X3*`, `232×208`): `offset=(-3, -78)`, `piv=(116, 104)`
       11. `PAT_Head` (`*0X2*`, `400×300`): `offset=(0.5, -167)`, `piv=(200, 150)`
       12. `Right_hand` (`CHU_UI_Common_Avatar_body_00` `(2, 2, 80, 152)`): `offset=(-105, -12)`, `piv=(68, 10)`
       13. `PAT_item00` (`*0X5*` crop `(0, 0, 200, 544)`): `offset=(-147, -2)`, `piv=(100, 272)`
       14. `left_hand` (`CHU_UI_Common_Avatar_body_00` `(2, 2, 80, 152)` mirrored): `offset=(99, -12)`, `piv=(12, 10)`
       15. `PAT_item01` (`*0X5*` crop `(200, 0, 200, 544)`): `offset=(141, -2)`, `piv=(100, 272)`
       16. `PAT_Front` (`*0X6*`, `520×400`): `offset=(-3, -19)`, `piv=(260, 200)`

#### 3B. UserBox & Play Prep Drawer (`PlayPrepDrawer` Overhaul)
Replaces the dark `#10172A` bottom sheet with an authentic **Bright X-VERSE Arcade Option & UserBox Console** (`Rect(120, 170, 1680, 860)` over translucent bright white/yellow frosted scrim):
- **Left Column (`x = 140..580`) — Character Bust & Skill Showcase**:
  - Character Bust Window: `CHU_UI_Userbox_00_v11.dds` frame + `A000/ddsImage/*/CHU_UI_Character_XXXX_YY_01.dds` (`512×512` cropped `(15, 15, 482, 338)` per `DMY_character_bust`) + Character selector carousel.
  - Skill Badge (`208×208` from `CHU_UI_SkillData_00.dds` `crop[0]=(4, 4, 208, 208)`).
- **Center Column (`x = 600..1320`) — Authentic Arcade Option Plates (`CHU_UI_Select_optionbox_00.dds` & `CHU_UI_Userbox_00_v11.dds`)**:
  - Category Tabs (`CHU_UI_Userbox_TabBox_00.dds` `crops[0..2]` `314×256` scaled to `220×64`): **`GAME OPTIONS`** | **`USER BOX (NAMEPLATE / TROPHY / STAGE)`** | **`AVATAR DRESS-UP`**.
  - **Game Options Tab**: Stepped tactile arcade `<` / `>` selector rows (`CHU_UI_Select_optionbox_00.dds` `crops[22..31]` `240×56` headers + `crops[11..21]` `40×56` bitmap speed digits!) for Note Speed (`1.0–16.0`), Track Cover (`0%–65%`), Mirror (`OFF/ON`), Ground Slider Height, Air Input Mode, Fast/Late HUD display, and Practice Speed/A-B Loop—zero Material `SwitchListTile` or `Slider`!
  - **UserBox Tab**: Live horizontal grid pickers wired to `ArcadeA000Catalog` for `A000/namePlate/` (`576×228`), `A000/trophy/`, `A000/stage/` (`960×450`), and `A000/frame/` (`764×140`).
- **Right Column (`x = 1340..1780`) — Live Full-Body Penguin Paper-Doll Preview (`scale = 0.72×`)** + 7-slot accessory switcher (`WEAR`, `HEAD`, `FACE`, `SKIN`, `ITEM`, `FRONT`, `BACK`) + giant yellow tactile **`OK / START`** button (`CHU_UI_Common_00_v10.dds` `crop[5]=(5, 152, 236, 70)`).

---

### Screen 4: Horizontal 3D Coverflow Song Select Lobby (`SongSelectScreen`)
**Surfride Sources**: `play/select/CHU_UI_Select_00_v10.srd`, `play/musicSort/CHU_UI_Sort_00_v12.srd`

**CRITICAL ARCHITECTURE RULE**: Real CHUNITHM is a **HORIZONTAL 3D Jacket Coverflow Carousel**, NEVER a vertical `ListView` of dark cards! Must scroll 2,245+ songs smoothly at 120fps using virtualized horizontal slot projection + 250ms debounced real song audio preview (`audioEngine.requestSongPreview`).

#### Pixel-Exact `1920×1080` Zone Map
1. **Zone A — Persistent Top Header (`y = 0..205`)**: Screen 3A Header Bar (`MUSIC SELECT` plate `CHU_UI_Time_title_00_v11.dds` `crop[0]`, Nameplate left, Countdown Timer + Penguin Avatar right).
2. **Zone B — Top Slanted Genre Tab Ribbon (`y = 212..298`, `L_Select_common_genre_box` & `L_Select_genre_pos`)**:
   - Horizontal Rail Line (`C_5line` at `y = 289`): `CHU_UI_select_00.dds` `crops[46..48]` `(975..994, 153, 19×38)` stretched across `x = 0..1920`.
   - 7 Visible Slanted Genre Tabs (`318×76` center active tab at `x = 960, y = 252`, flanking tabs pitched `256px` apart at `scale = 0.86`):
     - Tab Color Fill (`C_genre_base`): `CHU_UI_select_tag_base_v11.dds` `316×76` crops (`POPS & ANIME` `#00C8FF` `crop[0]=(4,4,316,76)`, `niconico` `#3B68FF` `crop[1]=(4,84,316,76)`, `東方Project` `#A83BFF` `crop[2]=(4,164,316,76)`, `VARIETY` `#27C957` `crop[3]=(4,244,316,76)`, `イロドリミドリ` `#FF5CA8` `crop[4]=(4,324,316,76)`, `ゲキマイ` `#FF8C1A` `crop[5]=(324,84,316,76)`, `ORIGINAL` `#FFE100` `crop[6]=(324,164,316,76)`, `ALL / LEVEL / VERSION` `crops[7..11]`).
     - Metallic Frame Overlay: `CHU_UI_select_genre_00.dds` `crop[11]=(0, 80, 322, 78)` (unselected brushed metal) or `crop[12]=(0, 160, 322, 78)` (selected gold frame) + top completion medal sockets `crops[19..21]` (`46×46`) & earned medals from `CHU_UI_select_genre_badge_00.dds`.
   - Top-Left Sort / Filter & Search Trigger (`Rect(36, 218, 240, 52)`): Uses `CHU_UI_select_tag_base_v11.dds` `crop[19]=(4, 618, 240, 40)` (`SORT / FILTER` modal styled with `CHU_UI_Sort_00_v12.dds` `346×408` plates).
3. **Zone C — Horizontal 3D Coverflow Carousel (`y = 304..868`, Center Focus `(960, 578)`)**:
   - **9 Visible Virtualized Slots (`offset Δ ∈ [-4.0 .. +4.0]`)** rendered back-to-front (`|Δ|` descending so `Δ = 0` sits on top):
     - **Center Focused Musicbox (`Δ = 0`, `Center = (960, 578)`, full Surfride `L_Select_music_box` `438×584` @ `scale = 1.00`)**:
       - Difficulty-Colored 3D Card Body (`C_music_box_base_00`): **`CHU_UI_Common_select_box_00.dds`** `438×584` crops:
         - `BASIC` (Green): `crop[0]=(0, 0, 438, 584)`
         - `ADVANCED` (Orange): `crop[1]=(442, 0, 438, 584)`
         - `EXPERT` (Red): `crop[2]=(884, 0, 438, 584)`
         - `MASTER` (Purple): `crop[3]=(1326, 0, 438, 584)`
         - `ULTIMA` (Black/Crimson): `crop[4]=(0, 588, 438, 584)` (plus `CHU_UI_Common_select_box_01.dds` ornate glow border)
         - `WORLD'S END`: `crop[5]=(442, 588, 438, 584)`
       - Outer Selection Highlight Rail (`C_base`): `CHU_UI_Select_musicbox_00.dds` `crops[0,1]` `(456, 420, 40×600)` expanded to `458×606` with pulsing `#FFE100` glow.
       - Jacket Artwork (`C_music_box_jacket_body`): **`300×300`** at local `(0, -101)` (`1080p Rect(810, 327, 300, 300)`), loaded asynchronously from `A000/music/musicXXXX/CHU_UI_Jacket_XXXX.dds` via `JacketTextureCache` (fallback `CHU_UI_Jacket_dummy.dds`).
       - Level Block (`C_level_base` at local `(-157, +83)` -> `center=(803, 661)`): `CHU_UI_Select_musicbox_00.dds` `crop[5]=(4, 378, 80, 88)` + Bitmap Level Digits `C_level_num` (`crops[9..18]` at `(4..364, 512, 40×52)`, `kern=-12`) + `+` sign `crop[19]=(404, 512, 26, 28)` at local `(-133, +73)`.
       - Song Title (`T_music_box_title` at local `(0, +138)`, `380×44` bold `#182030` / `#FFFFFF` contrast per card) & Artist (`T_music_box_artist` at local `(0, +166)`, `380×22`).
       - Bottom Embedded PB Score & BPM (`local y = +239..+268`): `C_score_num` (`CHU_UI_Select_musicbox_00.dds` `crops[30, 32..41]` at `(4..167, 488, 16×20)`, `kern=-4`) & `C_bpm_num` (`crops[20..29]` at `(4..111, 470, 12×14)`).
     - **Flanking Coverflow Cards (`|Δ| >= 1`)**:
       - Horizontal position: `x(Δ) = 960 + sign(Δ) * (275 + (|Δ| - 1) * 188)`
       - Scale: `scale(Δ) = max(0.62, 0.78 - (|Δ| - 1) * 0.07)`
       - 3D Perspective Y-Rotation (`Matrix4.identity()..setEntry(3, 2, 0.0012)..rotateY(sign(Δ) * -0.26)`): Compact jacket-forward card (`260×330` effective footprint) showing `300×300` Jacket, top difficulty color bar, corner level badge, title strip, and PB rank mini-medal (`CHU_UI_select_00.dds` `crops[62..69]` `88×20`).
       - Scrolling crosses integer slot boundaries -> fires `SfxKind.wheelTick`! Tapping a flanking card smoothly snaps it to `Δ = 0`; tapping the center card (or pressing **`START`**) launches Gameplay via Screen 2 Shutter!
   - **Left/Right Arcade Navigation Arrows (`L_Select_common_arrow`)**: `CHU_UI_Common_00_v10.dds` `crop[0]=(658, 20, 178, 90)` at `(88, 578)` and `(1832, 578)`.
4. **Zone D — Bottom HUD Strip: Difficulty 3D Tabs, Decimal Constant, PB Rank Stamp & Play Pedal (`y = 876..1064`)**:
   - **Bottom-Left Option & Prep Trigger (`Rect(36, 912, 340, 128)`)**: Bright slanted white/cyan mecha plate displaying current Speed (`SPD 9.5`), Mirror, and active Skill (`CHU_UI_select_00.dds` `crop[59]=(414, 2, 300, 86)`), tapping opens **Screen 3B Prep Drawer**.
   - **Bottom-Center-Right 5/6-Color 3D Difficulty Tabs (`Rect(420, 918, 920, 124)`)**:
     - Interactive angled 3D trapezoid tabs (`skewX = -0.25`, active tab pops upward `-18px` with `#FFFFFF` outer glow & inner level readout; switching fires `SfxKind.diffSwitch`):
       - `BASIC`: `#1FD164` (border `#0D7A35`)
       - `ADVANCED`: `#FF9900` (border `#9E5400`)
       - `EXPERT`: `#FF3355` (border `#990F29`)
       - `MASTER`: `#A633FF` (border `#591299`)
       - `ULTIMA`: `#1A1A24` body + `#FF1744` crimson neon rim (shown when song has Ultima)
       - `WORLD'S END`: Prismatic rainbow gradient + star rating (`CHU_UI_Select_musicbox_00.dds` `crops[47..56]`)
     - **Decimal Constant & Single-Song Rating Preview Pill** (docked directly above active difficulty tab at `Rect(980, 866, 360, 44)`): Crisp white/yellow chamfered tag showing `CONST 14.9   |   SSS+ → 17.05 (+0.03)`.
   - **Bottom-Right Personal Best Rank Stamp & `PLAY START` Tactile Pedal (`Rect(1370, 882, 514, 172)`)**:
     - Left half (`1370..1600`): Personal Best Rank Stamp from **`CHU_UI_Result_Rank_00.dds`** (scaled `0.48×`, e.g. `SSS+` `crop[15]=(0, 0, 460, 316)`) + FC/AJ mini-ribbon from `CHU_UI_Result_01_v16.dds` (`crops[2, 3, 48]`).
     - Right half (`1612..1884`): Vibrant X-VERSE **`START`** yellow `#FFE100` beveled arcade button (`CHU_UI_Common_00_v10.dds` / custom 3D mecha pedal, `272×148`) with animated chevron light sweep.

---

### Screen 5: Gameplay Top HUD (`GameplayStageView` Top Overlay)
**Surfride Sources**: `play/musicInfo/CHU_UI_Playing_00_v10.srd`, `play/musicInfoChara/CHU_UI_Playing_01_v10.srd`

Occupies strictly the upper sky/horizon region (`y = 0..190` in `1920×1080`) above the 3D 16-lane highway vanishing point so it NEVER occludes incoming Air/Tap notes, and coordinates seamlessly with `specs/authentic_stage_fx.md`.

#### Pixel-Exact `1920×1080` Placements
1. **Top-Left & Top-Right Difficulty Mecha Wings (`L_Playing_difficulty`)**:
   - Left Wing: `CHU_UI_playing_00_v11.dds` `crops[90..96]` `(0, y_diff, 598, 182)` at `Rect(0, 0, 598, 182)`.
   - Right Wing: `CHU_UI_playing_00_v11.dds` `crops[0..5, 89]` `(598, y_diff, 586, 182)` at `Rect(1334, 0, 586, 182)`, where `y_diff = 0 (BAS), 189 (ADV), 379 (EXP), 569 (MAS), 759 (ULT), 949 (WE)`.
   - Center Top Bar (`Base`): `CHU_UI_playing_00_v11.dds` `crop[129]=(2, 1330, 764, 36)` at `Rect(578, 0, 764, 36)` with live mini bitmap counters (`12×14`, `crops[12..21]` at `(1187..1313, 41)`, `kern=-2`):
     - `JC` at `(802, 20)` | `J` at `(968, 20)` | `A` at `(1135, 20)` | `M` at `(1286, 20)`.
2. **Top-Left Character & Skill Mini-Panel (`x = 18..430, y = 24..168`)**:
   - Framed by `CHU_UI_Playing_01_v16_00.dds` 9-slice (`crops[2..10]`, `(260..414, 0..154)`) + Character bust `A000/ddsImage/*_01.dds` (`210×126` clipped) + Skill emblem window `crop[11]=(260, 0, 154, 154)` scaled to `72×72`.
3. **Top-Center Clear Gauge & Bitmap Score (`L_Playing_gauge`, `Center = (960, 99)`)**:
   - Decorative Frame (`DMY_Frame`): Equipped `A000/frame/frameXXXXXXXX/CHU_UI_Frame_XXXXXXXX.dds` (`764×140`) at `center=(960, 106)`.
   - Clear Gauge Bar (`C_gauge_body_00`): `Rect(689, 70, 544, 58)` using `CHU_UI_playing_00_v11.dds` `crop[8]=(1190, 293, 544, 58)` (empty track) and clipped `crop[7]=(1190, 231, 544, 58)` (filled yellow-gold-rainbow gauge bar) + `CLEAR` golden block letters `crops[43..47]` `(1682..1937, 2, ~64×70)` lighting up once Clear threshold is crossed!
   - **Top HUD Bitmap Score (`C_score_num`)**: Centered/right-aligned at `(1150, 56)` using `CHU_UI_playing_00_v11.dds` `crops[108..117]` `(1186..1411, 124, 24×32)` + comma `crop[118]=(1439, 124, 12, 32)` (`kern=-4`), OR `chu_count_score.afb` bitmap digits per `specs/authentic_stage_fx.md` (single source of truth: **NO** duplicate plain-text score labels!).
   - **Center-Lane Combo Coordination**: The giant translucent combo counter (`chu_count_combo.afb`) and `JUSTICE CRITICAL` / `FAST` / `LATE` popups (`CHU_EF_Tap_text_v10.afb`) are rendered **in-lane on the 3D highway canvas** per `specs/authentic_stage_fx.md`—the Top HUD only shows the compact auxiliary `C_combo_num` (`24×32` at `(905, 56)`) or leaves center-lane combo unobstructed.
4. **Top-Right Song Jacket, Title & Level (`L_Playing_music`, `x = 1362..1900`)**:
   - Speed & Mirror Micro-Bar (`C_judge_base_01`): `CHU_UI_playing_00_v11.dds` `crop[6]=(1187, 2, 489, 36)` at `(1362, 0)` + `NUM_speed` (`12×14` digits at `(1532, 20)`).
   - Song Mini-Jacket (`C_music_jacket_body`): **`116×116`** at `center=(1431, 109)` (`Rect(1373, 51, 116, 116)`).
   - Song Title (`Rect(1502, 105, 250, 26)`) & Artist (`Rect(1502, 135, 250, 18)`) in crisp `#182030` / `#FFFFFF` outlined text.
   - Bitmap Chart Level (`C_music_level_normal_num`): `CHU_UI_playing_00_v11.dds` `crops[78..87]` `(1186..1456, 80, 28×42)` (`kern=-4`) at `center=(1798, 93)` + `+` `crop[88]=(1486, 80, 18, 18)` at `(1829, 74)`.
   - Discreet Pause Hit-Zone: Invisible/translucent `44×44` arcade corner trigger at `(24, 24)` (zero Material `IconButton(icon: Icon(Icons.pause))`).

---

### Screen 6: Bright Arcade Result Screen (`ResultScreen`)
**Surfride Sources**: `play/result/CHU_UI_Result_00_v10.srd`, `play/result/CHU_UI_Result_01_v10.srd`

**CRITICAL VISUAL SHIFT**: Real CHUNITHM Result Screen opens over the **bright sunlit X-VERSE prism sky** (`CHU_UI_Common_BK_00_Mate.dds` + `CHU_UI_effect_04_v16.dds` vertical light shafts `S_shine01..11` + `CHU_UI_Result_00_v16.dds` `CLEAR` prism burst) with crisp white/silver/yellow angled arcade data windows (`CHU_UI_Result_01_v16.dds`).

#### Pixel-Exact `1920×1080` Composition (Left-Portrait / Right-Telemetry Layout)
> Note: While `CHU_UI_Result_00_v10.srd` places solo 1P `C_chara_body` on the right or left depending on battle/solo camera flip, per our ChuniMate Visual Direction contract we anchor the **Large Full-Body Character Portrait on the Left (`x = -60..620`)** and the **Crisp White/Yellow Arcade Telemetry Console on the Right (`x = 520..1876`)** so every stat reads cleanly at 120fps on both landscape mobile and desktop!

1. **Z0 — Bright X-VERSE Sky + Vertical Sunbeams + Persistent Header (`y = 0..195`)**:
   - `ArcadeXVerseSkyBackground` + rotating sunbeams (`CHU_UI_effect_04_v16.dds` `crop[0]=(10, 0, 284, 508)`, `BlendMode.plus`, `alpha = 0.28`) + Top Header (`RESULT` plate `CHU_UI_Time_title_00_v11.dds` `crop[4]=(716, 0, 717, 102)` at `(963, 98)`).
2. **Z1 — Left Full-Body Character Portrait (`Rect(-40, 140, 760, 940)`)**:
   - Renders `A000/ddsImage/ddsImageXXXXXX/CHU_UI_Character_XXXX_YY_00.dds` (**`1080×1080`** scaled `0.88×`, breathing idle float `dy = ±5px`) feathered softly at bottom/edge via `CHU_Result_chara_mask_00_v10.dds`.
   - Top-Left Song Summary Strip (`Rect(40, 210, 520, 118)`): `104×104` Song Jacket + Difficulty Color Ribbon (`BAS`/`ADV`/`EXP`/`MAS`/`ULT`) + Song Title, Artist, and Decimal Constant (`14.9`).
3. **Z2 — Hero Giant Score & Slam-In Rank Window (`Rect(540, 218, 1320, 290)`)**:
   - **Main White/Yellow 9-Slice Score Frame (`C_score_base`)**: `CHU_UI_Result_01_v16.dds` `crops[176..184]` (`(0..619, 0..112)`, `centerSlice` `5×4` at `(242, 80)`) + corner mecha decals `C_deco_L` `crop[119]=(451, 865, 139, 79)` & `C_deco_R` `crop[165]=(1069, 309, 139, 76)` + `SCORE` header sprite `crop[116]=(451, 741, 154, 44)`.
   - **`NEW RECORD!!` Banner (`C_score_newreco_v250`)**: `CHU_UI_Result_score_00.dds` `crop[4]=(0, 0, 582, 39)` + `HIGH SCORE` plate `crop[5]=(0, 39, 403, 52)` + bitmap delta (`+3,450`) from `CHU_UI_Result_score_NUM_00.dds` (`22×30` digits).
   - **Giant 7-Digit Bitmap Score (`NUM_Score_*` at `Rect(584, 336, 576, 106)`)**:
     - Rendered via `ArcadeBitmapNumberText` from **`CHU_UI_Result_score_NUM_01_v250.dds`** (`78×106` digits + `42×70` comma, `kern = -12`, formatted `1,009,850`, Section 3.3 metallic row auto-selected by score tier; counts up `0 -> finalScore` over `520ms` `Curves.easeOutCubic`).
   - **Slam-In Rank Stamp (`L_Result_rank` at `Center = (1590, 348)`)**:
     - Backed by `C_rank_base` (`CHU_UI_Result_01_v16.dds` `crops[195..200]` `482×260`).
     - At `t = 480ms`, triggers `SfxKind.rankStamp` and slams in from `scale = 2.4 -> 0.94 -> 1.00` (`220ms` `Curves.easeOutBack`) with radial lightning burst (`CHU_UI_Result_Rank_00.dds` `crop[37]=(153, 871, 88, 142)`, `crop[44]=(0, 631, 239, 239)`):
       - **`SSS+` / `SSS`**: `CHU_UI_Result_Rank_00.dds` `crop[15]=(0, 0, 460, 316)` (+ `+` `crop[36]=(808, 228, 85, 86)` for `SSS+`!)
       - **`SS+` / `SS` / `S+` / `S`**: Composed from `S` glyph `crop[23]=(808, 39, 181, 188)` (×2 or ×1, `-26px` overlap) + `+` `crop[36]=(808, 228, 85, 86)`
       - **`AAA` / `AA` / `A`**: `A` glyph `crop[26]=(276, 679, 168, 174)` (×3 / ×2 / ×1)
       - **`BBB` / `BB` / `B`**: `B` glyph `crop[33]=(461, 830, 145, 166)` (×3 / ×2 / ×1)
       - **`C`**: `crop[27]=(461, 317, 155, 172)` | **`D`**: `crop[34]=(630, 490, 149, 165)`
   - **Clear & Honor Ribbons (`L_Result_sco_award` at `y = 456`)**:
     - Clear Stamp (`272×44`): `CHU_UI_Result_score_batch.dds` (`crop[5]=(4, 224, 272, 44)` `CLEAR`, `crop[0]=(4, 4, 272, 44)` `FAILED`, `crops[6..10]` `HARD`/`ABSOLUTE`/`CATASTROPHY`).
     - Combo Honor Stamp (`276×48`): `CHU_UI_Result_01_v16.dds` `crop[2]=(1349, 124, 276, 48)` (**`FULL COMBO`**), `crop[3]=(1629, 124, 276, 48)` (**`ALL JUSTICE`**), or `crop[48]=(1069, 176, 276, 48)` (**`ALL JUSTICE CRITICAL`**) + additive halo `crop[93]=(1069, 0, 294, 120)`.
4. **Z3 — Lower Telemetry Row (`y = 524..948`)**:
   - **Panel 1: Authentic Judge Breakdown Window (`Rect(540, 524, 380, 412)`)**:
     - Exact sprite `C_judge_window_v250`: **`CHU_UI_Result_01_v16.dds` `crop[108]=(623, 776, 314, 233)`** scaled `1.18×` + Max Combo header `combo_base_v250` (`crops[166..174]` at `(623..937, 701..772)`).
     - Renders **JUSTICE CRITICAL**, **JUSTICE**, **ATTACK**, **MISS** right-aligned bitmap counts via `CHU_UI_Result_score_NUM_00.dds` (`20×26` 4-color rows, Section 3.4) + embedded `FAST` (`#00B8FF`) and `LATE` (`#FF4D6D`) bitmap counts (`22×30` row `y=0`).
   - **Panel 2: Embedded 7-Bar Fast/Late Timing Bias Graph (`Rect(938, 524, 456, 412)`)**:
     - Framed by `CHU_UI_Result_01_v16.dds` **`graph_s` `crop[102]=(623, 0, 442, 318)`** + `NOTES` header `crop[117]=(451, 789, 150, 44)`!
     - Renders the authentic 7-column timing bias bar chart (`LATE Attack`, `LATE Justice`, `LATE JC`, `Center ±0ms JC`, `FAST JC`, `FAST Justice`, `FAST Attack` using `crops[11, 12, 13]` `#FF5252` / `#FFD740` / `#00C8FF` vertical bars + bitmap counts `NUM_Late_*` / `NUM_Fast_*`) plus compact Mean / StdDev ms readout and tactile 1-tap `APPLY OFFSET` arcade micro-plate at the bottom of the frame.
   - **Panel 3: Animated Tiered Rating & Single-Song Rating Delta (`Rect(1412, 524, 448, 412)`)**:
     - Framed by `C_rating_base` (`CHU_UI_Result_01_v16.dds` `crops[186..194]` `(0..482, 630..737)`) + `RATING` title `crop[120]=(451, 948, 139, 39)` + Up/Stay arrow `PAT_vec` `crops[125..127]=(1069, 485..832, 112×112)`.
     - Tiered Rating Plate `CHU_UI_Common_rating_00_v13.dds` (`328×90`) + **10-Tier `46×62` Bitmap Rating Digits** (`CHU_UI_Result_score_NUM_00.dds`, Section 3.4) + animated delta (`+0.04` in `22×30` bitmap digits; triggers `SfxKind.ratingUp` + sparkle burst when `delta > 0`) + Best30 / New20 summary toggle plate.
5. **Z4 — Bottom Arcade Action Pedals (`y = 964..1060`)**:
   - Right-aligned `RETRY` (Cyan `#00C8FF` slanted tactile plate, `240×74`) and **`NEXT / MUSIC SELECT`** (Yellow `#FFE100` slanted tactile plate, `320×74`, `CHU_UI_Common_00_v10.dds` `crop[5]=(5, 152, 236, 70)`), transitioning via **Screen 2 Mechanical Shutter**.

---

### Screen 7: Hidden Arcade `SYSTEM TEST MENU` (`ArcadeTestMenuScreen`)
**Surfride Reference**: `testMode/CHU_UI_TestMode_00_v10.srd` (`L_TestMode_top_menu`, `L_TestMode_network_test`, `L_TestMode_game_assignments`, `L_TestMode_game_system_information`)

#### Trigger & Isolation Rules
- **ZERO visible buttons or icons on Screens 1–6**.
- Entered ONLY via `ArcadeTestModeTrigger`:
  1. Hardware keyboard **`F1`** or **`1`** (Arcade Test Switch), OR
  2. Invisible **1.5-second continuous long-press** on the top-left `48×48` corner zone (with zero visual chrome during normal play).
- Entering Test Mode immediately silences BGM (`ArcadeBgmKind.testMenuSilent`).

#### Visual Specification (100% Sega ALLS UX CRT Maintenance Style)
- **Canvas**: Pure **`#000000`** black background + `CustomPaint` subtle horizontal CRT scanline overlay (`1px` `#FFFFFF` at `alpha = 0.035` every `4px` vertically).
- **Typography**: Crisp fixed-width monospace (`Consolas`, `JetBrains Mono`, `Courier New`, `monospace`), `22px` line grid on `1920×1080` (`14px–16px` scaled on mobile), zero drop-shadows, zero rounded cards, zero Material widgets:
  - Normal Text: Pure White **`#FFFFFF`**
  - Active Cursor Row (`-> ` prefix) & Section Title: Arcade Test Yellow **`#FFE100`**
  - Live Telemetry / Mounted OK Status: Diagnostic Cyan **`#00E5FF`** (and `GOOD` Green **`#00FF66`**)
  - Disconnected / Error / Unmounted Warning: Alert Red **`#FF3B30`**
- **Layout**:
  - Top Header (`y = 48..140`, centered):
    ```text
    CHUNITHM X-VERSE (v2.50)   SYSTEM TEST MENU
    ALLS UX / CLEAN-ROOM RUNTIME   [ENGINE: NATIVE FFI | SONGS: 2245 | VFS: 3 LAYERS]
    ```
  - Center Menu List (`x = 360..1560, y = 210..860`):
    1. `NETWORK / SEGATOOLS.INI`
    2. `CONTENT PACK / .CHUPACK UPGRADE`
    3. `WIRELESS SLIDER CONTROLLER`
    4. `AUDIO & JUDGE CALIBRATION`
    5. `GAME ASSIGNMENTS & VFS INFO`
    6. `EXIT TEST MODE`
  - Bottom Instruction Footer (`y = 960..1020`, centered `#FFE100`):
    `[UP/DOWN or 2(SERVICE)] SELECT   [ENTER or 1(TEST) or TAP] EXECUTE   [ESC] BACK`

---

## 5. Anti-AI-Slop Enforcement Checklist (Mandatory Gate Across Screens 1–6)

Every Wave 2 UI implementation PR/worker (`TitleScreen`, `ArcadeMechanicalShutter`, `PersistentPlayerHeader`, `PlayPrepDrawer`, `SongSelectScreen`, `GameplayStageView` HUD, `ResultScreen`) MUST pass **100% of the following hard prohibitions**:

- [ ] **FORBIDDEN WIDGETS (Zero Occurrences in Screens 1–6 & Screen 7)**:
  - ❌ `AppBar` / `SliverAppBar`
  - ❌ `Card`
  - ❌ `ListTile` / `SwitchListTile` / `CheckboxListTile`
  - ❌ `Chip` / `ActionChip` / `FilterChip` / `ChoiceChip`
  - ❌ `OutlinedButton`
  - ❌ `ElevatedButton` / `FilledButton`
  - ❌ `FloatingActionButton`
  - ❌ `Icons.*` / `Icon(Icons.…)` (Material icon glyphs are strictly banned; use authentic DDS sprite slices or clean geometric `CustomPaint` arcade chevrons!)
  - ❌ `BottomNavigationBar` / `NavigationBar` / `Drawer`
- [ ] **FORBIDDEN DARK BACKEND PALETTE ON SCREENS 1–6**:
  - ❌ `Color(0xFF070A14)` / `ChuniColors.bgDeep`
  - ❌ `Color(0xFF10172A)` / `ChuniColors.bgPanel`
  - ❌ `Color(0xFF162038)` / `ChuniColors.bgCard`
  - *(Note: Screen 5 Gameplay 3D Highway lane floor keeps its dark translucent track contrast over the `A000/stage` backdrop per `specs/authentic_stage_fx.md`, while Screens 1, 2, 3, 4, and 6 use the bright sunlit X-VERSE `#FFE100` / `#00C8FF` / `#FFFFFF` sky & plate palette!)*
- [ ] **FORBIDDEN GENERIC WEB / AI DASHBOARD PATTERNS**:
  - ❌ Vertical scrolling `SingleChildScrollView` page layouts on Title, Song Select, Gameplay, or Result.
  - ❌ Vertical `ListView` song list on Song Select (MUST be Horizontal 3D Jacket Coverflow).
  - ❌ Plain system `Text` for primary Score, Countdown Timer, Chart Level, Judge Counts, or Player Rating when `CHU_UI_*` DDS bitmap digit sheets are mounted.
  - ❌ Visible `"Rust Native FFI"`, `"Network & Pack"`, `"Wi-Fi Slider"`, `"Calibration"`, or settings gear buttons on Title or Song Select (all system tools live exclusively in Screen 7 `SYSTEM TEST MENU`).

### Automated Verification Snippet (PowerShell 5.1)
```powershell
$uiFiles = Get-ChildItem -Path "lib/ui","lib/features/test_menu" -Recurse -Filter "*.dart"
$banned = 'AppBar|(?<![A-Za-z])Card\(|ListTile|(?<![A-Za-z])Chip\(|OutlinedButton|ElevatedButton|FloatingActionButton|Icons\.|0xFF070A14|ChuniColors\.bgDeep'
Select-String -Path $uiFiles.FullName -Pattern $banned
# Expected output on overhauled UI files: 0 matches!
```
