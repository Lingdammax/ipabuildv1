# ChuniPort Core SDK — SEGA SurfRide `.srd` (`VTBF` / `vtc0`) Binary Container, Atlas Manifest & Virtual Sprite Resolution Specification (`v1.0`)

> **Status**: Frozen Executable Engineering Specification (100% Empirically Verified against Corpus)  
> **Target Crate**: `crates/chuni-surfride` (integrating with `chuni-types`, `chuni-vfs`, `chuni-media-img`, `chuni-pack`, `chuni-ffi`)  
> **Contract Alignment**: `E:/ChuniPort/contracts/ffi_contract.h` (`chuni_media_decode_image`), `specs/vfs_ffi_arch.md`, `E:/ChuniPort/dist/ui_atlas_manifest.json`  
> **Clean-Room Invariant**: Derived exclusively from empirical byte-level inspection of unencrypted data files under `E:/Game/mate/data/surfboard/` (`91` `.srd`, `91` `.h`, `359` `texture/*.dds` + `1` `testMode/*.dds`). Zero inspection, execution, or linking of `.exe`/`.dll`/`.asi` binaries.

---

## 1. Corpus Baseline & Architectural Role

### 1.1 Empirical Corpus Totals (`E:/Game/mate/data/surfboard/`)
Every byte, field type, index invariant, and edge case in this specification has been verified by prototype parser execution across 100% of the SurfRide UI corpus:

| Metric | Verified Count | Verification Status |
| :--- | ---: | :--- |
| `.srd` binary UI project files (`data/surfboard/**/*.srd`) | **91** (`41,424,548` bytes) | **100% parsed (`0` framing errors, `0` leftover bytes)** |
| Companion Shift-JIS `*.h` headers (`data/surfboard/**/*.h`) | **91** (`1-to-1` stem match) | **100% parsed (`131,428` enum constants, `0` errors)** |
| `.dds` UI atlas textures in `data/surfboard/texture/*.dds` | **359** (`353` `DXT5`, `5` `DXT1`, `1` `A8R8G8B8`) | **100% header + mip0 payload verified** |
| Extra local `.dds` outside `texture/` (`testMode/CHU_UI_TestMode_00_v10.dds`) | **1** (`64×64` `DXT1`, `2,176` B) | **Verified (distinct from `texture/` `DXT5` `4,224` B)** |
| Total `vtc0` chunks across 91 `.srd` files | **459,440** (`30` distinct 4-byte tags) | **100% valid pre-order tree (`subchunk_count` exact)** |
| Total `VTBF` TLV fields across 459,440 chunks | **4,734,675** | **100% exact byte-length match** |
| Total `SCN ` scenes / `LAYR` layers / `NODE` casts | **263** / **692** / **29,183** | **`0` count or cast-index bounds mismatches** |
| Total `TEXL` lists / `TEX ` descriptors / `CROP` rects | **87** / **1,525** / **30,050** | **`0` `CREF`/`CRE1` index out-of-bounds errors** |
| Cast draw payloads (`CIMG` / `CSLI` / `CNUM` / `CRFD` / `TEXT`) | **17,868** / **983** / **634** / **1,299** / **1,293** | **100% mapped to valid `NODE` indices** |
| Layer `ANIM`s / `MOT `s / `TRK `s / `KEY ` keyframes / `ANMS` sets | **3,811** / **67,571** / **150,327** / **535,707** / **939** | **100% parsed** |

### 1.2 Subsystem Integration Overview
```mermaid
flowchart LR
    VFS["chuni-vfs (LayeredVfs)<br/>surfboard/**/*.srd, *.h, texture/*.dds"] --> SRD["chuni-surfride<br/>SrdProject + SrdHeaderEnums + SurfRideAtlasIndex"]
    SRD --> MAN["E:/ChuniPort/dist/ui_atlas_manifest.json<br/>Scenes + Textures + Named/Indexed Crops + 7 UI Presets"]
    SRD --> FFI["chuni-ffi (VfsHandle::decode_image)<br/>sprite://srd/&lt;scene_or_tex&gt;/&lt;crop_name_or_idx&gt;"]
    IMG["chuni-media-img<br/>decode_dds_bytes + ImageCache"] --> SRD
    FFI --> RGBA["chuni_media_decode_image (Frozen C-ABI)<br/>Cropped RGBA8888 Sub-Image"]
```

---

## 2. Exact `.srd` (`VTBF` / `vtc0`) Binary Wire Format & Parsing Algorithm

### 2.1 File Header (`0x00..0x10`, 16 Bytes Fixed, Little-Endian)
Every `.srd` file begins with an identical 16-byte SEGA `VTBF` (`SRFF` = SurfRide File Format) header:

| Byte Offset | Size | Type | Constant Value | Description |
| :--- | ---: | :--- | :--- | :--- |
| `0x00` | `4` | `[u8; 4]` | `b"VTBF"` (`56 54 42 46`) | Container magic (`Value Tagged Binary Format`) |
| `0x04` | `4` | `u32` (LE) | `0x0000_0010` (`16`) | File header byte length (offset of first `vtc0` chunk) |
| `0x08` | `4` | `[u8; 4]` | `b"SRFF"` (`53 52 46 46`) | Sub-format magic (`SurfRide File Format`) |
| `0x0C` | `2` | `u16` (LE) | `0x0001` (`1`) | Format major version (`1`) |
| `0x0E` | `1` | `u8` | `0x00` | Reserved flags (`0`) |
| `0x0F` | `1` | `u8` | `b'L'` (`0x4C`) | Endianness indicator (`'L'` = Little-Endian; reject `'B'` with `ChuniError::Parse`) |

**Header Validation Rule**:
1. Require `bytes.len() >= 16`, `&bytes[0..4] == b"VTBF"`, and `&bytes[8..12] == b"SRFF"`.
2. Read `header_len = u32::from_le_bytes(bytes[4..8]) as usize`; require `header_len >= 16 && header_len <= bytes.len()`.
3. Require `bytes[15] == b'L'` (all 91 corpus files have `bytes[12..16] == [0x01, 0x00, 0x00, 0x4C]`).

### 2.2 `vtc0` Chunk Framing & Zero-Padding Pre-Order Tree Layout
Immediately starting at `offset = header_len` (`0x10`) and continuing contiguously to `bytes.len()` with **ZERO inter-chunk alignment or padding** (chunks frequently start on odd byte offsets after variable-length strings!), the file is a flat sequence of `vtc0` records:

| Relative Offset | Size | Type | Description |
| :--- | ---: | :--- | :--- |
| `+0x00` | `4` | `[u8; 4]` | Chunk sync magic: `b"vtc0"` (`76 74 63 30`) |
| `+0x04` | `4` | `u32` (LE) | `payload_len` — exact byte count immediately following `+0x08` (`>= 8`) |
| `+0x08` | `4` | `[u8; 4]` | 4-byte ASCII chunk tag (e.g. `b"SRCK"`, `b"PROJ"`, `b"SCN "`, `b"TEX "`, `b"CROP"`, `b"KEY "`) |
| `+0x0C` | `2` | `u16` (LE) | `subchunk_count` — exact number of direct child `vtc0` subtrees that follow this chunk in depth-first pre-order |
| `+0x0E` | `2` | `u16` (LE) | `field_count` — exact number of TLV items (including `0xFC`/`0xFE`/`0xFD` list markers) in `field_stream` |
| `+0x10` | `payload_len - 8` | `[u8]` | `field_stream` — contiguous sequence of `field_count` TLV fields; next `vtc0` starts at `+0x08 + payload_len` |

#### Exact Iterative Pre-Order Tree Reconstruction Algorithm (No Stack Overflow)
Every `.srd` file encodes a single rooted tree (`SRCK` -> `PROJ` -> ...) serialized in depth-first pre-order:
1. Scan chunks sequentially from `pos = header_len` while `pos < bytes.len()`:
   - Require `pos + 16 <= bytes.len()` and `&bytes[pos..pos+4] == b"vtc0"`.
   - Read `payload_len = u32::from_le_bytes(bytes[pos+4..pos+8]) as usize`; require `payload_len >= 8` and `pos + 8 + payload_len <= bytes.len()`.
   - Read `tag: [u8; 4]`, `subchunk_count: u16`, `field_count: u16`, and slice `field_stream = &bytes[pos+16 .. pos+8+payload_len]`.
   - Decode `field_count` TLV entries from `field_stream` (Section 2.3) and require `cursor == field_stream.len()` (exact byte consumption).
   - Advance `pos += 8 + payload_len`.
2. Reconstruct hierarchy iteratively using an explicit stack `Vec<(RawChunk, usize /* remaining_children */)>` capped at `MAX_TREE_DEPTH = 32` (actual max depth across all 91 files is `7`: `SRCK -> PROJ -> SCN -> LAYR -> CAST -> DATA -> CIMG -> CREF`, or `SRCK -> PROJ -> SCN -> LAYR -> ANIM -> MOT -> TRK -> KEY` = depth `8`):
   - When pushing a chunk with `subchunk_count == 0`, attach it immediately to its parent on top of the stack, decrementing the parent's `remaining_children` (cascading upward whenever a parent reaches `0`).
   - Require stack empty and exactly `1` root chunk (`tag == *b"SRCK"`) at `EOF`.

### 2.3 `VTBF` TLV Field Wire Encoding (`field_stream`)
Each of the `field_count` items inside `field_stream` starts with a 2-byte header:
- `field_id: u8` (`+0x00`)
- `type_desc: u8` (`+0x01`), partitioned into **modifier bits `type_desc & 0xC0`** and **base scalar type `base = type_desc & 0x3F`**.

#### 2.3.1 Big-Endian 2-Bit-Prefix Varint (Used by `type_desc == 0x02` Strings)
> [!IMPORTANT]
> SurfRide strings (`type_desc = 0x02`) do **NOT** use LEB128 or 7-bit MIDI VLQ. Empirically verified on multi-hundred-byte `CATR` and `TEXT` payloads (e.g. `129` -> `80 81`, `245` -> `80 F5`, `294` -> `81 26`, `810` -> `83 2A`), lengths use a **2-bit prefix Big-Endian variable-length integer**:

```rust
pub fn read_vtbf_be_varint(buf: &[u8], cursor: &mut usize) -> ChuniResult<usize> {
    let b0 = *buf.get(*cursor).ok_or_else(|| ChuniError::Parse("EOF in varint".into()))?;
    *cursor += 1;
    match b0 & 0xC0 {
        0x00 | 0x40 => Ok(b0 as usize), // 0xxxxxxx: 1 byte (0..=127)
        0x80 => {                       // 10xxxxxx yyyyyyyy: 2 bytes BE (128..=16383)
            let b1 = *buf.get(*cursor).ok_or_else(|| ChuniError::Parse("EOF in 2B varint".into()))?;
            *cursor += 1;
            Ok((((b0 & 0x3F) as usize) << 8) | (b1 as usize))
        }
        0xC0 => {                       // 11xxxxxx + 3 bytes BE (16384..=1073741823)
            if *cursor + 3 > buf.len() {
                return Err(ChuniError::Parse("EOF in 4B varint".into()));
            }
            let val = (((b0 & 0x3F) as usize) << 24)
                | ((buf[*cursor] as usize) << 16)
                | ((buf[*cursor + 1] as usize) << 8)
                | (buf[*cursor + 2] as usize);
            *cursor += 3;
            Ok(val)
        }
        _ => unreachable!(),
    }
}
```
**String Character Encoding**: Raw string bytes (`&buf[*cursor .. *cursor + len]`, no trailing NUL) are ASCII for identifiers/paths, **UTF-8** for localized `TEXT` casts (e.g. `"请注意"` in `CHU_UI_Advertise_00_v10.srd`) and `CATR` comments, with `encoding_rs::SHIFT_JIS` fallback if `std::str::from_utf8` fails.

#### 2.3.2 Base Scalar Types (`0x00 .. 0x3F`, `type_desc & 0xC0 == 0x00`)

| `base` | Wire Size | Rust Type | Wire Semantics & Corpus Verification |
| :--- | ---: | :--- | :--- |
| `0x00` | `0` B | Marker (`()`) | Struct-array control marker (`field_id` = `0xFC` begin, `0xFE` next element, `0xFD` end). Count: `65,758`. |
| `0x01` | `1` B | `bool` | `0x00 => false`, non-zero (`0x01`) `=> true`. Count: `33,305`. |
| `0x02` | `varint + N` | `String` | `len = read_vtbf_be_varint()`, followed by `len` UTF-8 / Shift-JIS bytes. Count: `191,239`. |
| `0x03` | `1` B | `i8` | Signed 8-bit integer (supported for completeness; `0` occurrences in corpus). |
| `0x04` | `1` B | `u8` | Unsigned 8-bit integer (e.g. blend/align enum flags). Count: `23,417`. |
| `0x05` | `2` B | `i16` (LE) | Signed 16-bit integer (`-1` = `0xFFFF` sentinel for null sibling/child/loop). Count: `204,651`. |
| `0x06` | `2` B | `u16` (LE) | Unsigned 16-bit integer (counts, dimensions, cast indices). Count: `1,036,237`. |
| `0x08` | `4` B | `i32` (LE) | Signed 32-bit integer (keyframe numbers, frame ranges, `-1` sentinels). Count: `1,054,969`. |
| `0x09` | `4` B | `u32` (LE) | Unsigned 32-bit integer / bitflags (`NODE` flags, `TEX ` wrap/filter flags). Count: `231,825`. |
| `0x0A` | `4` B | `f32` (LE) | IEEE-754 little-endian 32-bit float (widths, pivots, scales, keyframe values). Count: `1,435,393`. |
| `0x0B` | `4` B | `i32` (LE BAM) | **Binary Angular Measurement (`angle32`)**: `65536 == 360.0°` (`deg = bam as f32 * (360.0 / 65536.0)`, `rad = bam as f32 * (TAU / 65536.0)`). Verified: `CAM ` FOV `8191 ≈ 45.0°`, `TRS2` `54613 ≈ 300.0°`. Count: `70,863`. |
| `0x0C` | `4` B | `SrdColor` | **`[A, R, G, B]` 4-byte color** (`byte[0]=A, byte[1]=R, byte[2]=G, byte[3]=B`). Empirically verified on named colored casts (`C_red` = `[255, 255, 0, 0]`, `y_line_orange_01` = `[255, 255, 176, 0]`, `main_japan_blue` = `[255, 55, 176, 255]`, default illumination black = `[255, 0, 0, 0]`). Count: `212,273`. |
| `0x0D..0x0F` | `8` B | `i64`/`u64`/`f64` | 64-bit scalars (supported in generic reader for forward compatibility; `0` occurrences in corpus). |

#### 2.3.3 Fixed Vector Modifier (`0x40 .. 0x7F`, `type_desc & 0xC0 == 0x40`)
Followed by 1 byte `vec_sub: u8`, then `elem_count` consecutive elements of scalar type `base = type_desc & 0x3F` (`base` MUST be a fixed-size numeric scalar):
- `elem_count = match vec_sub { 0x00 => 2, 0x01 => 3, 0x02 => 4, 0x03 => 16, n => (n as usize) + 2 }`.
- **All 5 vector combinations present across the 91 files**:
  - `(0x45, 0x00)` -> `[i16; 2]` (`4` B payload; `75,943` occurrences — `CREF` / `CRE1` `(tex_index, crop_index)`!).
  - `(0x45, 0x02)` -> `[i16; 4]` (`8` B payload; `31,343` occurrences — `CROP` `(left, top, right, bottom)` + `TEXT` margins!).
  - `(0x4A, 0x00)` -> `[f32; 2]` (`8` B payload; `47,761` occurrences — `TRS2` 2D translation/scale, `TEXT`/`CNUM` scale!).
  - `(0x4A, 0x01)` -> `[f32; 3]` (`12` B payload; `12,740` occurrences — `TRS3` 3D translation/scale, `CAM ` eye/target!).
  - `(0x4B, 0x01)` -> `[i32; 3]` (`12` B payload; `6,266` occurrences — `TRS3` 3D BAM Euler rotation `(rx, ry, rz)`!).

#### 2.3.4 Dynamic Array Modifier (`0x80 .. 0xBF`, `type_desc & 0xC0 == 0x80`)
Followed by 1 byte `count_bits: u8` specifying the bit-width of the `(count - 1)` prefix, then `count` consecutive elements of scalar type `base = type_desc & 0x3F`:
- `count_bits == 0x08` (8-bit): read `max_idx: u8`, `count = (max_idx as usize) + 1`.
- `count_bits == 0x10` (16-bit): read `max_idx: u16` (LE), `count = (max_idx as usize) + 1`.
- `count_bits == 0x20` (32-bit): read `max_idx: u32` (LE), `count = (max_idx as usize) + 1`.
- **Corpus verification**: Occurs `692` times (once in every `LAYR` chunk) as `23 84 08 3F <64 bytes>`: `field_id = 0x23`, `type_desc = 0x84` (`Array<u8>`), `count_bits = 0x08`, `max_idx = 0x3F (63)` -> `64` `u8` bytes (`[u8; 64]` layer render/blend bitmask).

---

### 2.4 Complete Chunk Hierarchy & All 30 Chunk Schemas

```mermaid
flowchart TD
    SRCK["SRCK (91)"] --> PROJ["PROJ (91)"]
    PROJ --> SCN["SCN  (263)"]
    PROJ --> TEXL["TEXL (87)"]
    PROJ --> FONT["FONT (365)"]
    PROJ --> CAM1["CAM  (91)"]
    PROJ --> CATR1["CATR (55)"]
    TEXL --> TEX["TEX  (1,525)"]
    TEX --> CROP["CROP (1,524)"]
    SCN --> LAYR["LAYR (692)"]
    SCN --> ANMS["ANMS (939)"]
    SCN --> CAM2["CAM  (13)"]
    ANMS --> SANM["SANM (4,122)"]
    LAYR --> CAST["CAST (692)"]
    LAYR --> ANIM["ANIM (3,811)"]
    CAST --> NODE["NODE (692)"]
    CAST --> TRS["TRS2 (667) | TRS3 (25)"]
    CAST --> DATA["DATA (692)"]
    CAST --> CATL["CATL (692)"]
    CATL --> CATR2["CATR (29,138)"]
    DATA --> CIMG["CIMG (17,868)"]
    DATA --> CSLI["CSLI (983)"]
    DATA --> CNUM["CNUM (634)"]
    DATA --> CRFD["CRFD (1,299)"]
    CIMG --> CREF1["CREF (15,742)"]
    CIMG --> CRE1A["CRE1 (755)"]
    CIMG --> TEXT["TEXT (1,293)"]
    CSLI --> SLIC["SLIC (983)"]
    CSLI --> CREF2["CREF (945)"]
    CNUM --> CREF3["CREF (634)"]
    CNUM --> CRE1B["CRE1 (3)"]
    ANIM --> MOT["MOT  (67,571)"]
    ANIM --> CATR3["CATR (3,809)"]
    MOT --> TRK["TRK  (150,327)"]
    TRK --> KEY["KEY  (150,327)"]
```

#### 2.4.1 Root, Project, Scene, Camera & Font Chunks (`SRCK`, `PROJ`, `SCN `, `CAM `, `FONT`)

1. **`SRCK`** (`subchunk_count = 1`, `field_count = 0`): Root SurfRide Chunk wrapper; single child is `PROJ`.
2. **`PROJ`** (91 chunks; children: `SCN `, `CAM `, optional `TEXL`, `FONT`*, optional `CATR`):
   | `field_id` | `type_desc` | Rust Type | Name | Description |
   | :--- | :--- | :--- | :--- | :--- |
   | `0x06` | `0x08` | `i32` | `format_rev` | Always `1` across all 91 files |
   | `0x00` | `0x06` | `u16` | `scene_count` | Number of child `SCN ` chunks (`1..=25`) |
   | `0x01` | `0x06` | `u16` | `camera_count` | Number of project-level `CAM ` chunks (always `1`) |
   | `0x05` | `0x06` | `u16` | `font_count` | Number of child `FONT` chunks (`0..=21`) |
   | `0x55` | `0x08` | `i32` | `start_frame` | Timeline start frame (always `0`) |
   | `0x56` | `0x08` | `i32` | `end_frame` | Project default timeline end frame (e.g. `100`, `800`, `1000`) |
   | `0x03` | `0x02` | `String` | `name` | Project stem name (e.g. `"CHU_UI_Advertise_00_v10"`) |

3. **`SCN `** (263 chunks; children: `LAYR`*, optional `CAM `, `ANMS`*):
   | `field_id` | `type_desc` | Rust Type | Name | Description |
   | :--- | :--- | :--- | :--- | :--- |
   | `0x03` | `0x02` | `String` | `name` | Scene name (`SCN[0]` matches project stem; `SCN[1..]` are embedded sub-scenes) |
   | `0x10` | `0x06` | `u16` | `layer_count` | Exact number of child `LAYR` chunks |
   | `0x11` | `0x06` | `u16` | `camera_count` | Number of scene-level `CAM ` chunks (`0` or `1`) |
   | `0x17` | `0x06` | `u16` | `anim_set_count` | Exact number of child `ANMS` chunks |
   | `0x04` | `0x0C` | `SrdColor` | `bg_color` | Editor canvas background `[A, R, G, B]` |
   | `0x40` | `0x06` | `u16` | `width` | Canvas width in pixels (`1920` across all 263 scenes) |
   | `0x41` | `0x06` | `u16` | `height` | Canvas height in pixels (`1080` across all 263 scenes) |

4. **`CAM `** (104 chunks; `sub = 0`, `fld = 5`):
   - `0x12` (`0x4A, sub=1`: `[f32; 3]`): `eye` (default `[0.0, 0.0, 1000.0]`)
   - `0x13` (`0x4A, sub=1`: `[f32; 3]`): `target` (default `[0.0, 0.0, 0.0]`)
   - `0x14` (`0x0B`: `i32` BAM): `fov_bam` (`8191` = `45.0°`)
   - `0x15` (`0x0A`: `f32`): `near_z` (`10.0`)
   - `0x16` (`0x0A`: `f32`): `far_z` (`100000.0`)

5. **`FONT`** (365 chunks; `sub = 0`, `fld = 3`):
   - `0x03` (`0x02`: `String`): `font_file` (e.g. `"RFO_SEGAKAKUGOTHIC_DB_24pt.rfz"`)
   - `0x70` (`0x09`: `u32`): `font_kind` (`1` or `2`)
   - `0x71` (`0x06`: `u16`): `font_flags` (`0`)

#### 2.4.2 Texture List, Texture & Crop Chunks (`TEXL`, `TEX `, `CROP`)

1. **`TEXL`** (87 chunks; at most 1 per `PROJ`; 4 pure-fill/LED `.srd` files have `0` `TEXL` chunks; children: `TEX `*):
   - `0x03` (`0x02`: `String`): `name` (always `"default"`)
   - `0x60` (`0x06`: `u16`): `texture_count` (exact number of child `TEX ` chunks)

2. **`TEX `** (1,525 chunks; children: `0` or `1` `CROP` chunk):
   | `field_id` | `type_desc` | Rust Type | Name | Description |
   | :--- | :--- | :--- | :--- | :--- |
   | `0x62` | `0x09` | `u32` | `flags` | Sampler/wrap bitflags: bit `0` (`0x001`) = `WRAP_REPEAT` (`0` = `CLAMP`), `0x010` = bilinear filter, `0x100` = alpha/premul mode (common values: `0x110` clamp, `0x111` repeat, `0x001` repeat, `0x000` clamp) |
   | `0x61` | `0x02` | `String` | `texture_stem` | DDS filename stem without `.dds` (e.g. `"CHU_UI_Advertise_00_v250"`). **Must resolve case-insensitively!** |
   | `0x40` | `0x06` | `u16` | `width` | Authoring texture width in pixels (e.g. `2048`) |
   | `0x41` | `0x06` | `u16` | `height` | Authoring texture height in pixels (e.g. `1024`) |
   | `0x63` | `0x06` | `u16` | `crop_count` | Number of crops in child `CROP` chunk. **Optional**: omitted when `subchunk_count == 0` (occurs once: `CHU_UI_Common_BK_cover_00` in `CHU_UI_Transition_00_v10.srd`)! |

3. **`CROP`** (1,524 chunks; `subchunk_count = 0`; `field_count = crop_count`; `30,050` total crops):
   - Contains `crop_count` consecutive repetitions of the **11-byte field**:
     - `field_id = 0x65` (`1` B)
     - `type_desc = 0x45` (`vec<i16>`, `1` B)
     - `vec_sub = 0x02` (`4` elements, `1` B)
     - `rect: [i16; 4]` (`8` B LE): **`[left, top, right, bottom]` in pixel coordinates (`right` and `bottom` are EXCLUSIVE)**.
   - **Mathematical Verification of Exclusive Bounds & UV Normalization**:
     - Across `8,876` unscaled 1:1 `CIMG` casts, `CIMG.width == (right - left) as f32` and `CIMG.height == (bottom - top) as f32` (`CIMG.pivot == (width / 2.0, height / 2.0)`).
     - **Pixel Dimensions**: `crop_w = right as i32 - left as i32`, `crop_h = bottom as i32 - top as i32`.
     - **Normalized UV Coordinates** against authoring `TEX .(width, height)`:
       ```rust
       let u0 = (left as f32) / (tex.width as f32);
       let v0 = (top as f32) / (tex.height as f32);
       let u1 = (right as f32) / (tex.width as f32);
       let v1 = (bottom as f32) / (tex.height as f32);
       ```
     - **Resolution-Independent Physical DDS Pixel Mapping**: When physical DDS `(dds_w, dds_h)` differs from `TEX .(width, height)` (only occurs on dummy `CHU_UI_DMY_AvatarFront` `544×588` vs `520×400`, or future HD texture packs), compute physical pixel bounds via `(u * dds_w as f32).round() as i32`; when `(dds_w, dds_h) == (tex.width, tex.height)` (all 355 non-dummy referenced textures), physical pixel bounds equal `(left, top, right, bottom)` identically.

#### 2.4.3 Layer, Cast Tree, Transform & Draw Data Chunks (`LAYR`, `CAST`, `NODE`, `TRS2`, `TRS3`, `DATA`, `CATL`, `CATR`)

1. **`LAYR`** (692 chunks; children: `1` `CAST` + `anim_count` `ANIM` chunks):
   - `0x03` (`0x02`: `String`): `name` (e.g. `"L_Advertise_title_Text"`)
   - `0x20` (`0x09`: `u32`): `flags` (`0x100` = 2D layer, `0x101` / `0x110` = masked/3D layer; `25` layers use `TRS3`)
   - `0x21` (`0x06`: `u16`): `cast_count` (exact number of elements in `NODE` and `TRS2`/`TRS3`)
   - `0x22` (`0x06`: `u16`): `anim_count` (exact number of sibling `ANIM` children under this `LAYR`)
   - `0x23` (`0x84`: `[u8; 64]`): `layer_mask` (`23 84 08 3F` + 64 bytes)

2. **`CAST`** (692 chunks; `sub = 4`, `fld = 0`): Grouping container with 4 children: `NODE`, `TRS2` (or `TRS3`), `DATA`, `CATL`.

3. **`NODE`** (692 chunks; `sub = 0`; `29,183` total cast nodes):
   - Wrapped in `0xFC` (begin), separated by `0xFE` (next), terminated by `0xFD` (end) -> `cast_count` records, each with 6 fields:
     - `0x03` (`0x02`: `String`): `name` (e.g. `"C_CHUNITHM"`, `"NUM_Score_Normal"`, `"PAT_base_left"`)
     - `0x30` (`0x09`: `u32`): `flags` (cast type & inheritance bitmask: bits encode Null/Normal/Image/Slice/Number/Reference cast type, TRS inheritance, color inheritance)
     - `0x32` (`0x08`: `i32`): `data_or_constraint_id` (usually `-1`, or target index)
     - `0xA0` (`0x08`: `i32`): `ext_flag` (`0` or `1`)
     - `0x3C` (`0x05`: `i16`): `first_child_idx` (`0-based` index in `NODE`, or `-1` if leaf)
     - `0x3D` (`0x05`: `i16`): `next_sibling_idx` (`0-based` index in `NODE`, or `-1` if last sibling)

4. **`TRS2`** (667 chunks; `sub = 0`; `22,917` 2D transforms — wrapped in `0xFC .. 0xFE .. 0xFD`, `1-to-1` with `NODE`):
   - `0x34` (`0x4A, sub=0`: `[f32; 2]`): `translation` `[x, y]` (top-left `(0, 0)` to `(1920, 1080)` canvas space, or parent-local space)
   - `0x35` (`0x0B`: `i32` BAM): `rotation_z_bam`
   - `0x36` (`0x4A, sub=0`: `[f32; 2]`): `scale` `[sx, sy]`
   - `0x3B` (`0x01`: `bool`): `visible` (`!hide_flag`)
   - `0x3A` (`0x0C`: `SrdColor`): `material_color` (`[A, R, G, B]` multiply tint)
   - `0x33` (`0x0C`: `SrdColor`): `illumination_color` (`[A, R, G, B]` additive color; `[255, 0, 0, 0]` = zero RGB add)
   - `0x3E` (`0x06`: `u16`): `display_flags`
   - `0x3F` (`0x06`: `u16`): `blend_or_priority` (always `1`)

5. **`TRS3`** (25 chunks; `sub = 0`; `6,266` 3D transforms — wrapped in `0xFC .. 0xFE .. 0xFD`, `1-to-1` with `NODE` on 3D layers):
   - `0x37` (`0x4A, sub=1`: `[f32; 3]`): `translation` `[x, y, z]`
   - `0x38` (`0x4B, sub=1`: `[i32; 3]` BAM): `rotation_xyz_bam` `[rx, ry, rz]`
   - `0x39` (`0x4A, sub=1`: `[f32; 3]`): `scale` `[sx, sy, sz]`
   - `0x3B` (`0x01`: `bool`): `visible`
   - `0x3A` (`0x0C`: `SrdColor`): `material_color`
   - `0x33` (`0x0C`: `SrdColor`): `illumination_color`

6. **`DATA`** (692 chunks; `fld = 0`; children: any mix of `CIMG`, `CSLI`, `CNUM`, `CRFD` — only casts with drawable/reference payloads appear here; transform-only Null/Group nodes have no entry in `DATA`):
   - **`CIMG`** (17,868 Image/Text Casts; children: optional `CREF`, optional `CRE1`, optional `TEXT`):
     - `0x51` (`0x06`: `u16`): `cast_index` (`0-based` index into `LAYR`'s `NODE` array!)
     - `0x49` (`0x09`: `u32`): `flags`
     - `0x40` (`0x0A`: `f32`): `width`, `0x41` (`0x0A`: `f32`): `height`
     - `0x42` (`0x0A`: `f32`): `pivot_x`, `0x43` (`0x0A`: `f32`): `pivot_y`
     - `0x4B` (`0x04`: `u8`): `blend_mode` (`0` normal, `4` alpha, `5`/`7` additive/screen, etc.)
     - `0x46` (`0x05`: `i16`): `active_crop_pat` (initial pattern index into `CREF`)
     - `0x4E` (`0x05`: `i16`): `active_crop1_pat` (initial pattern index into `CRE1`)
     - `0x4C` (`0x05`: `i16`): `uv_flip_flags`
     - `0x45` (`0x06`: `u16`, optional): `cref_count` (present iff child `CREF` exists)
     - `0x4D` (`0x06`: `u16`, optional): `cre1_count` (present iff child `CRE1` exists)
     - `0x44` (`0x0C`: `SrdColor`, **repeated 4 times**): `vertex_colors: [SrdColor; 4]` (TL, BL, TR, BR quad corner colors)
     - `0x83..0x86` (`0x0A`: `f32`): UV scroll / distortion params (`0.0`), `0xA1` (`0x09`: `u32`): `0`
   - **`CSLI`** (983 9-Slice Casts; children: `SLIC` + optional `CREF`):
     - `0x51` (`u16` `cast_index`), `0x80` (`u32` `flags`), `0x40..0x43` (`f32` `width`, `height`, `pivot_x`, `pivot_y`), `0x4B` (`u8` `blend_mode`), `0x45` (`u16`, optional `cref_count`), `0x44`×4 (`[SrdColor; 4]`), `0x81..0x82`, `0x84..0x85` (`u8` grid counts/flags), `0x33`×N (`SrdColor`).
     - Child **`SLIC`** (983 chunks; **NOTE: omits leading `0xFC`, uses `0xFE` separators and trailing `0xFD`!**): list of slice cells (`0x83: u32`, `0x40: u16 w`, `0x41: u16 h`, `0x46: i16 pat_idx`, `0x3A: SrdColor`, `0x44`×4 `[SrdColor; 4]`).
   - **`CNUM`** (634 Numeric Counter Casts; children: `CREF` + optional `CRE1`):
     - `0x51` (`u16` `cast_index`), `0x49` (`u32` `flags`), `0x40..0x43` (`f32` `width`, `height`, `pivot_x`, `pivot_y`), `0x4B` (`u8` `blend_mode`), `0x4C` (`i16`), `0x45` (`u16` `cref_count`, typically `10..14` for digits `'0'..'9'` + punctuation!), `0x4D` (`u16`, optional `cre1_count`), `0x44`×4 (`[SrdColor; 4]`), `0x80` (`u32` format flags), `0x78` (`u32`), `0x81` (`i32` max digits/value), `0x82` (`f32` tracking), `0x83..0x8B` (`i16` glyph advance/kerning/decimal config), `0x8C` (`[f32; 2]` decimal scale), `0x8D..0x94` (`i16` glyph indices for `+`, `-`, `,`, `.`).
   - **`CRFD`** (1,299 Reference-Scene Casts; `sub = 0`):
     - `0x51` (`0x06`: `u16`): `cast_index`
     - `0x80` (`0x02`: `String`): `ref_scene_name` (matches an embedded `SCN ` in the same `.srd`, e.g. `"CHU_UI_Common_Avatar_00"`)
     - `0x81` (`0x02`: `String`): `ref_layer_name` (e.g. `"L_Common_Avatar_00"`)
     - `0x82` (`0x06`: `u16`): `play_flags`
     - `0x83` (`0x02`: `String`): `initial_anim_name` (e.g. `"A_loop"` or `""`)
     - `0x84` (`0x0A`: `f32`): `initial_frame`
   - **`CREF`** (17,321 Primary Crop Reference arrays) & **`CRE1`** (758 Secondary/Mask Crop Reference arrays):
     - Contains `N` repetitions of `0x4A` (`0x45, sub=0`: `[i16; 2]`): **`(tex_index, crop_index)`**.
     - `(-1, -1)` represents an unassigned/null pattern slot (`187` occurrences); all other `75,756` pairs satisfy `0 <= tex_index < TEXL.textures.len()` and `0 <= crop_index < TEXL.textures[tex_index].crops.len()`.
   - **`TEXT`** (1,293 Text Cast configurations under `CIMG`):
     - `0x78` (`0x09`: `u32` `flags`), `0x79` (`0x05`: `i16` `font_index` into `PROJ.fonts`), `0x7A` (`0x02`: `String` `default_text`), `0x36` (`0x4A, sub=0`: `[f32; 2]` `font_scale`), `0x7B` (`0x45, sub=2`: `[i16; 4]` `padding`), `0x7C` (`0x05`: `i16` `char_spacing`), `0x41` (`0x05`: `i16` `line_spacing`).

7. **`CATL`** (692 chunks) & **`CATR`** (33,002 Custom Attribute chunks under `CATL`, `ANIM`, or `PROJ`):
   - Optional `0x51` (`0x06`: `u16` `cast_index` — present iff parent is `CATL`).
   - `0x0E` (`0x06`: `u16` `attr_count`), followed by `attr_count` pairs of:
     - `0x03` (`0x02`: `String` `key`, e.g. `"ExtParamData"`, `"SurfSlotData"`, `"FontParamData"`, `"AnimParamData"`, `"SlotTemplate0"`).
     - `0x0F` (`0x02`: `String` `value`, e.g. `"slot#0"`, `"blendMode#0,..."`, OR `0x08`: `i32` on `47` integer attributes).

#### 2.4.4 Animation & Timeline Chunks (`ANIM`, `MOT `, `TRK `, `KEY `, `ANMS`, `SANM`)

1. **`ANIM`** (3,811 chunks under `LAYR`; children: `MOT `* + optional `CATR`):
   - `0x50` (`0x06`: `u16` `motion_count`), `0x56` (`0x05`: `i16` `end_frame`, `-1` = empty/1-frame), `0x03` (`0x02`: `String` `name`, e.g. `"A_in"`, `"A_loop"`, `"A_out"`), `0x5F` (`0x09`: `u32` `loop_flag`, `1` = loop).
2. **`MOT `** (67,571 per-cast motions; children: `TRK `*):
   - `0x51` (`0x05`: `i16` `cast_index`), `0x52` (`0x06`: `u16` `track_count`).
3. **`TRK `** (150,327 property tracks; child: `1` `KEY `):
   - `0x53` (`0x06`: `u16` `track_property_type`, e.g. PosX/PosY/RotZ/ScaleX/ScaleY/CropIndex/Hide/MatColor/IllumColor), `0x57` (`0x06`: `u16` `key_count`), `0x54` (`0x09`: `u32` `interp_flags`), `0x58` (`0x08`: `i32` `first_frame`), `0x59` (`0x08`: `i32` `last_frame`).
4. **`KEY `** (150,327 keyframe arrays; `sub = 0`; `535,707` keyframes):
   - **Polymorphic Keyframe Rule (Verified across all 535,707 keyframes)**:
     - Every keyframe starts with `0x5A` (`0x08`: `i32` `frame`) and `0x5B` (`value`: `0x08` `i32`, `0x0A` `f32`, `0x0B` `i32` BAM, or `0x0C` `SrdColor`).
     - **If `0x5B` has `type_desc != 0x0C` (`i32` / `f32` / `BAM`)**: followed by `0x5C` (`0x06`: `u16` `curve_mode`), `0x5D` (`0x0A`: `f32` `in_tangent`), `0x5E` (`0x0A`: `f32` `out_tangent`) (`5` TLV fields per keyframe).
     - **If `0x5B` has `type_desc == 0x0C` (`SrdColor`)**: **NO** `0x5C`/`0x5D`/`0x5E` fields follow (`2` TLV fields per keyframe; verified `39,656` color keyframes = exact `535,707 - 496,051` difference!).
5. **`ANMS`** (939 scene animation sets under `SCN `; children: `SANM`*):
   - `0x03` (`0x02`: `String` `name`, e.g. `"AS_sega_in"`), `0x18` (`0x08`: `i32` `start_frame`), `0x19` (`0x08`: `i32` `end_frame`), `0x0E` (`0x08`: `i32` `layer_entry_count`).
   - Child **`SANM`** (4,122 chunks, `1-to-1` with `SCN.layers`): `0x03` (`0x02`: `String` `layer_anim_name` or `""`), `0x0F` (`0x01`: `bool` `enabled`).

---

### 2.5 All 9 Empirically Discovered Corpus Edge Cases (Mandatory Parser Handling)

| # | Corpus Edge Case | Exact Files / Count | Required `chuni-surfride` Behavior |
| :- | :--- | :--- | :--- |
| **E1** | `.srd` projects with **`0` `TEXL` chunks** | `4` files (`CHU_UI_Error_00_v10`, `CHU_LED_LightGate_00_v10`, `CHU_LED_Slider_00_v10`, `CHU_UI_System_00_v10`) | `SrdProject.texture_list` is `Option<SrdTextureList>` (or defaults to empty `textures: Vec::new()`); never require `TEXL` to exist. |
| **E2** | `TEX ` chunk with **`0` `CROP` children** & omitted `0x63` | `1` texture (`CHU_UI_Common_BK_cover_00` in `CHU_UI_Transition_00_v10.srd`) | Default `crop_count` (`0x63`) to `0` when absent; synthesize implicit `"full"` crop `(0, 0, width, height)` during sprite lookup. |
| **E3** | `CAST` using **`TRS3` instead of `TRS2`** | `25` layers across `91` files (`667 TRS2 + 25 TRS3 = 692`) | Model transform as `enum SrdTransform { Trs2(SrdTransform2D), Trs3(SrdTransform3D) }`. |
| **E4** | `SLIC` struct array **omits `0xFC` (`ARRAY_BEGIN`)** | All `983` `SLIC` chunks (`0xFE` separators + `0xFD` end, no `0xFC`) | Generic struct-list splitter ignores optional leading `0xFC`, splits on `0xFE`, and stops at `0xFD`. |
| **E5** | **Duplicate `TEX ` stems inside one `TEXL`** with different crop subsets | Multi-scene `.srd`s (e.g. `CHU_UI_Select_00_v10.srd` has `CHU_UI_Select_musicbox_00` twice: `68c` and `75c`; `Result_01` has `score_NUM_00` `229c` and `13c`) | Keep `TEXL.textures` as ordered `Vec<SrdTexture>` for `CREF(tex_idx, crop_idx)`. For global texture lookup in `SurfRideAtlasIndex`, use the **Primary Owner Union Rule** (Section 4.3). |
| **E6** | **Case mismatch** between `TEX .texture_stem` and `.dds` filename | `CHU_UI_Common_dialog_00_v10.srd` -> `"CHU_UI_common_dialog_00_v10"` vs `CHU_UI_Common_dialog_00_v10.dds` (`+` `CHU_UI_select_genre_00.dds`) | Normalize all `.srd` scene/project keys, `.dds` stems, and crop aliases with `.to_ascii_lowercase()`. |
| **E7** | **3 legacy unshipped `TEX ` references** + **11 `DMY` dimension diffs** | Missing: `CHU_UI_ranking_00_v11`, `CHU_UI_ranking_01_v11`, `CHU_UI_ListSelect_Ticket_Common_01`. Dim diff: `CHU_UI_DMY_AvatarFront` (`544×588` vs `520×400`) | Missing `.dds` is non-fatal during indexing (`dds_rel_path: None`, returns `ChuniError::NotFound` only if decoded). Scale crop UVs to physical DDS `(w, h)` when dimensions differ. |
| **E8** | **Wrapped (`< 0` or `> W,H`), zero-area (`40`), & inverted (`1`) crops** | `458` UV-wrapped effect/pattern crops (`Advertise_00_eff_00`, `pattern_00_v10`), `40` zero-width/height unused slots, `1` sentinel `(30080, 15840, 11, 12)` in `Result_02` | Fast-path slice when `0 <= x0 < x1 <= w && 0 <= y0 < y1 <= h` (`29,551` crops). For wrapped crops (`x0 < x1 && y0 < y1`), sample with `rem_euclid` (`flags & 1 != 0`) or `clamp`. Reject `x0 >= x1 || y0 >= y1` on decode with `ChuniError::InvalidArg`. |
| **E9** | **6 unreferenced theme-override `.dds` files** + **1 local `testMode` `.dds`** | `CHU_UI_Common_BK_00..03_x_verse_x.dds`, `BK_02_sun.dds`, `AvatarBox_02.dds` (`+` SEGA typo `CHU_UI_Comon_BK_00` vs `Common`); `testMode/CHU_UI_TestMode_00_v10.dds` | Index all 359 `texture/*.dds` (plus sibling `<srd_dir>/<stem>.dds` if present, preferring `texture/` unless explicitly requested); inherit theme-variant crop tables (`*_x_verse_x` <- `*_verse` / `*_Mate_a`) and always expose `"full"`. |

---

## 3. Shift-JIS `*.h` Enum Headers & ID Mapping Specification

### 3.1 File Encoding & Canonical Structure
Every `.srd` file `<dir>/<Proj>.srd` is paired with `<dir>/<Proj>.h` encoded in **Shift-JIS (`cp932`)** (`encoding_rs::SHIFT_JIS`), generated by `SurfrideExporter (Build : 25939)`. Every `.h` file contains **6 `enum` blocks** inside `namespace surfride { namespace header { ... } }`, optionally followed by `struct <Proj>Slot : public SrSlotDataBase`:

1. `enum <Proj>_Scenes` (`354` total entries = `263` real `SCN ` chunks + `91` trailing `Scene_<Proj>_ReferenceScene`):
   - Format: `Scene_<Proj>_<SceneName> = sr_scn_ofs * <1_based_scn_idx>,`
   - Maps to `SrdProject.scenes[scn_idx - 1]` for `1 <= scn_idx <= scenes.len()`, while `scn_idx == scenes.len() + 1` is always the virtual `ReferenceScene` container for `CRFD` instances.
2. `enum <Proj>_Layers` (`3,057` entries):
   - Format: `Layer_<Proj>_<SceneName>_<LayerName> = Scene_<Proj>_<SceneName> | sr_lyr_ofs * <1_based_lyr_idx>,`
   - Maps to `SrdScene.layers[lyr_idx - 1]` (entries under `ReferenceScene` enumerate expanded `CRFD` layer instances `*_ref0`, `*_ref1`, ...).
3. `enum <Proj>_Animations` (`17,692` entries):
   - Format: `Animation_<Proj>_<SceneName>_<LayerName>_<AnimName> = Layer_... | sr_anm_ofs * <1_based_anm_idx>,`
   - Maps to `SrdLayer.animations[anm_idx - 1]`.
4. `enum <Proj>_Casts` (`107,021` entries):
   - Format: `Cast_<Proj>_<SceneName>_<LayerName>_<AncestorPath>_<CastName> = Layer_... | sr_cst_ofs * <1_based_cast_idx>,`
   - **`cast_idx - 1` equals the exact `0-based` index in `SrdLayer.casts` (`NODE[cast_idx - 1]`)!** Notice that the identifier encodes the full hierarchical tree path from root cast to leaf cast (`C_pos_C_text_pos_T_title`), disambiguating sibling casts that share leaf names!
5. `enum <Proj>_Reference_Casts` (`2,365` entries):
   - Format: `Reference_Cast_<Proj>_<SceneName>_<LayerName>_<Path> = Layer_..._ReferenceScene_<RefLayer> | sr_cst_ofs * 0,`
6. `enum <Proj>_AnimationSets` (`939` entries — exact `1:1` match with all `939` `ANMS` chunks!):
   - Format: `AnimationSet_<Proj>_<SceneName>_<AnimSetName> = sr_sol_ofs * <1_based_scn_idx> | Scene_... | sr_set_ofs * <1_based_set_idx>,`
   - Maps to `SrdScene.anim_sets[set_idx - 1]`.
7. `struct <Proj>Slot : public SrSlotDataBase` (`4` slots in `CHU_UI_Advertise_00_v10.h`):
   - Public fields (`s32 PAT_*`, `f32 NUM_*`, `std::string TXT_*`, `surfride::TexturePtr DMY_*`) map `0-based` `datas[slot_idx]` to `CATR` `"SurfSlotData" => "slot#<slot_idx>"`.

### 3.2 SurfRide `Def.h` Packed 32-Bit Handle Constants & Semantic Crop Alias Derivation
In SEGA SurfRide `Def.h`, composite handle IDs pack 1-based indices into bitfields (standard shifts: `sr_cst_ofs = 0x0000_0001` bits `0..11` up to 4095 casts, `sr_anm_ofs = 0x0000_0001` in animation context, `sr_set_ofs = 0x0000_0001` in anim-set context, `sr_lyr_ofs = 0x0000_1000` bits `12..19`, `sr_scn_ofs = 0x0010_0000` bits `20..27`, `sr_sol_ofs = 0x1000_0000` bits `28..31`). `SrdHeaderEnums` parses the symbolic `sr_*_ofs * N` factors directly into structured `(scene_idx_1based, layer_idx_1based, item_idx_1based)` tuples without losing any precision even when `cast_count > 4095`.

**Deterministic Semantic Crop Naming Rule (Linking Casts & `.h` Paths to `CROP` Rects)**:
Because raw `CROP` chunks store only `[i16; 4]` pixel coordinates, semantic crop names are derived automatically by joining `DATA` (`CIMG` / `CSLI` / `CNUM`) -> `CREF` / `CRE1` `(tex_idx, crop_idx)` with `NODE[cast_index].name` (and `.h` hierarchical cast path):
- If a cast `C` has **1** `CREF` entry `(ti, ci)`: register alias `C.name` (e.g. `"C_CHUNITHM"`, `"C_ver_name"`, `"C_infinity"`) and layer-qualified `"<layer_name>/<cast_name>"`.
- If a cast `C` has **`M > 1`** `CREF` pattern entries `(ti, ci)` at pattern index `p` (`0..M`, e.g. `CNUM` digit table `0..9` or `PAT_*` multi-state sprite): register alias `format!("{}_{:02}", C.name, p)` (e.g. `"NUM_Score_Normal_00"`..`"09"`, `"C_time_num_00"`..`"09"`, `"PAT_base_left_00"`), plus unpadded `format!("{}_{}", C.name, p)` (`"C_time_num_0"`).

---

## 4. Exact Rust Public API for `crates/chuni-surfride`

### 4.1 Crate Layout & `Cargo.toml`
- Path: `crates/chuni-surfride` (add `"crates/chuni-surfride"` to workspace `members` and `chuni-surfride = { path = "crates/chuni-surfride" }` to `[workspace.dependencies]`).
- `#![forbid(unsafe_code)]`
- Dependencies: `chuni-types`, `chuni-media-img`, `chuni-vfs`, `serde`, `serde_json`, `encoding_rs`.

### 4.2 Public Data Structures & Methods (`crates/chuni-surfride/src/lib.rs`)

```rust
#![forbid(unsafe_code)]

use chuni_media_img::DecodedRgba;
use chuni_types::{ChuniError, ChuniResult};
use chuni_vfs::LayeredVfs;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

/// 4-channel SurfRide color (`tdesc = 0x0C`, wire order `[A, R, G, B]`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct SrdColor {
    pub a: u8,
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdProject {
    pub name: String,
    pub srd_rel_path: String,
    pub format_rev: i32,
    pub start_frame: i32,
    pub end_frame: i32,
    pub scenes: Vec<SrdScene>,
    pub texture_list: Option<SrdTextureList>,
    pub fonts: Vec<String>,
    pub custom_attrs: BTreeMap<String, String>,
}

impl SrdProject {
    /// Parse a raw `.srd` (`VTBF`/`vtc0`) binary buffer with zero-error tree & TLV validation.
    pub fn from_bytes(bytes: &[u8], srd_rel_path: impl Into<String>) -> ChuniResult<Self>;

    /// Enrich casts and crops with symbolic enum paths and slot bindings from companion `.h`.
    pub fn attach_header_enums(&mut self, enums: &SrdHeaderEnums);
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdScene {
    pub name: String,
    pub width: u16,
    pub height: u16,
    pub bg_color: SrdColor,
    pub layers: Vec<SrdLayer>,
    pub anim_sets: Vec<SrdAnimSet>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SrdTextureList {
    pub name: String,
    pub textures: Vec<SrdTexture>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CropWrapMode {
    Clamp,
    Repeat,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdTexture {
    pub index: usize,
    pub texture_stem: String,
    pub width: u16,
    pub height: u16,
    pub flags: u32,
    pub wrap_mode: CropWrapMode,
    pub crops: Vec<SrdCrop>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SrdCrop {
    pub index: usize,
    /// Exclusive right/bottom pixel coordinates `[left, top, right, bottom]` (`fid = 0x65`).
    pub left: i16,
    pub top: i16,
    pub right: i16,
    pub bottom: i16,
    /// Normalized UVs `[u0, v0, u1, v1]` relative to `SrdTexture.(width, height)`.
    pub uv: [f32; 4],
    /// Deterministic semantic aliases derived from referencing `NODE` casts (e.g. `C_CHUNITHM`).
    #[serde(default)]
    pub aliases: Vec<String>,
}

impl SrdCrop {
    pub fn pixel_width(&self) -> i32 {
        (self.right as i32) - (self.left as i32)
    }
    pub fn pixel_height(&self) -> i32 {
        (self.bottom as i32) - (self.top as i32)
    }
    pub fn is_valid_area(&self) -> bool {
        self.right > self.left && self.bottom > self.top
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdLayer {
    pub name: String,
    pub flags: u32,
    pub layer_mask: Vec<u8>,
    pub casts: Vec<SrdCast>,
    pub animations: Vec<SrdAnimation>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdCast {
    pub index: usize,
    pub name: String,
    pub header_enum_name: Option<String>,
    pub node_flags: u32,
    pub first_child_idx: Option<u16>,
    pub next_sibling_idx: Option<u16>,
    pub transform: SrdTransform,
    pub data: SrdCastData,
    pub slot_index: Option<i32>,
    pub custom_attrs: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SrdTransform {
    Trs2 {
        translation: [f32; 2],
        rotation_deg: f32,
        scale: [f32; 2],
        visible: bool,
        material_color: SrdColor,
        illumination_color: SrdColor,
    },
    Trs3 {
        translation: [f32; 3],
        rotation_deg: [f32; 3],
        scale: [f32; 3],
        visible: bool,
        material_color: SrdColor,
        illumination_color: SrdColor,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SrdCastData {
    Null,
    Image {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        active_crop_pat: i16,
        crop_refs: Vec<(i16, i16)>,
        mask_crop_refs: Vec<(i16, i16)>,
        vertex_colors: [SrdColor; 4],
        text: Option<SrdTextData>,
    },
    Slice {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        crop_refs: Vec<(i16, i16)>,
        slice_count: usize,
    },
    Number {
        width: f32,
        height: f32,
        pivot: [f32; 2],
        blend_mode: u8,
        max_digits: i32,
        crop_refs: Vec<(i16, i16)>,
    },
    Reference {
        ref_scene_name: String,
        ref_layer_name: String,
        initial_anim_name: String,
        initial_frame: f32,
    },
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdTextData {
    pub font_index: i16,
    pub default_text: String,
    pub font_scale: [f32; 2],
    pub padding: [i16; 4],
    pub char_spacing: i16,
    pub line_spacing: i16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdAnimation {
    pub name: String,
    pub end_frame: i16,
    pub is_loop: bool,
    pub motion_count: usize,
    pub track_count: usize,
    pub keyframe_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdAnimSet {
    pub name: String,
    pub start_frame: i32,
    pub end_frame: i32,
    pub layer_bindings: Vec<(String, bool)>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SrdHeaderEnums {
    pub project_name: String,
    pub scenes: Vec<(String, u32)>,
    pub layers: Vec<(String, u32, u32)>,
    pub animations: Vec<(String, u32)>,
    pub casts: Vec<(String, String, String, u32)>, // (enum_ident, scene_name, layer_name, 1-based cast_idx)
    pub reference_casts: Vec<String>,
    pub animation_sets: Vec<(String, u32, u32)>,
    pub slots: Vec<SrdSlotField>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SrdSlotField {
    pub index: usize,
    pub cpp_type: String,
    pub name: String,
}

impl SrdHeaderEnums {
    /// Decode Shift-JIS (or UTF-8) SurfrideExporter `.h` bytes and extract all 6 enum blocks + slots.
    pub fn from_shift_jis_bytes(bytes: &[u8]) -> ChuniResult<Self>;
}

/// Resolved crop specification ready for pixel extraction from a `.dds` texture.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResolvedSpriteCrop {
    pub texture_stem: String,
    pub dds_vfs_rel_path: String,
    pub authoring_tex_size: [u16; 2],
    pub wrap_mode: CropWrapMode,
    pub crop: SrdCrop,
}

/// Master index of all 91 `.srd` projects, `.h` enums, and 359+ `.dds` textures.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SurfRideAtlasIndex { /* deterministic case-insensitive lookup tables + manifest builder */ }

impl SurfRideAtlasIndex {
    /// Scan and index all `surfboard/**/*.srd`, `*.h`, and `surfboard/texture/*.dds` from a mounted `LayeredVfs`.
    pub fn from_vfs(vfs: &LayeredVfs) -> ChuniResult<Self>;

    /// Scan and index directly from a `data/surfboard` filesystem directory (used by tools/exporter/tests).
    pub fn from_surfboard_dir(surfboard_dir: &Path) -> ChuniResult<Self>;

    /// Load lightweight pre-indexed metadata directly from `ui_atlas_manifest.json` without re-parsing `.srd`s.
    pub fn from_manifest_json(json_bytes: &[u8]) -> ChuniResult<Self>;

    /// Export complete `ui_atlas_manifest.json` payload (Section 5 schema).
    pub fn to_manifest_json_pretty(&self) -> ChuniResult<String>;

    pub fn projects(&self) -> &[SrdProject];
    pub fn resolve_sprite_uri(&self, uri: &str) -> ChuniResult<ResolvedSpriteCrop>;

    /// Decode the backing `.dds` via `chuni-media-img` and extract the exact cropped RGBA8888 sub-image.
    pub fn decode_sprite_from_vfs(&self, vfs: &LayeredVfs, uri: &str) -> ChuniResult<DecodedRgba>;
}

/// Pure function extracting a cropped `DecodedRgba` sub-image with UV scaling and `Clamp`/`Repeat` wrapping.
pub fn extract_cropped_rgba(
    atlas: &DecodedRgba,
    spec: &ResolvedSpriteCrop,
) -> ChuniResult<DecodedRgba>;
```

### 4.3 Primary Owner Union Rule for Per-Texture Merged Crop Tables
Because multi-scene `.srd` projects duplicate imported sub-scene `TEX ` chunks with partial crop subsets (e.g., `CHU_UI_playing_00_v11` has `5` crops in `CHU_UI_LinkedVERSE_Navi_Position_00.srd` vs `144` crops in `CHU_UI_Playing_00_v10.srd`), `SurfRideAtlasIndex` builds each texture `T`'s canonical global crop table as follows:
1. Rank all `(project, tex_entry)` occurrences referencing `T` (case-insensitively) by:
   - **Key 1 (Stem Affinity, `bool` desc)**: `strip_version(project.name).eq_ignore_ascii_case(strip_version(T))` (where `strip_version` trims trailing `_v\d+` / `_\d+`).
   - **Key 2 (Crop Count, `usize` desc)**: `tex_entry.crops.len()` descending (`144 > 5`, `229 > 13`, `75 > 68`).
   - **Key 3 (Deterministic Path, asc)**: `(project.srd_rel_path, tex_entry.index)` ascending.
2. Seed `T`'s merged crop table with crops `0..K` of the #1 ranked **Primary Owner `TEX `**, keeping indices `0..K` 100% identical to the Primary Owner `.srd`.
3. Fold all remaining `tex_entry` occurrences in rank order:
   - If `(left, top, right, bottom)` matches an existing crop in `T`'s table, append any new `aliases` (deduplicated, preserving insertion order) so cross-scene cast names (e.g. both `NUM_Score_Normal_00` and `C_score_num_white_00` on `CHU_UI_Result_score_NUM_01_v250`) resolve to the exact same crop!
   - If `(left, top, right, bottom)` is not yet present, append it at the end (`index = current_len`).
4. **Theme-Variant Crop Inheritance (Exact-Dimension Match Rule)**: For the 6 standalone theme-override `.dds` files in `surfboard/texture/` with `0` direct `.srd` `TEX ` references, inherit a base template's crop table **iff physical `(dds_w, dds_h)` matches `(tex.width, tex.height)`**, and always expose `"full"` (and index `0` when `crops.is_empty()`):
   - `CHU_UI_Common_BK_01_x_verse_x` (`1024×1024`) $\leftarrow$ `CHU_UI_Common_BK_01_verse` (`1024×1024`, `14` distinct crops)
   - `CHU_UI_Common_BK_02_x_verse_x` (`1024×1024`) & `CHU_UI_Common_BK_02_sun` (`1024×1024`, `A8R8G8B8`) $\leftarrow$ `CHU_UI_Common_BK_02_verse` (`1024×1024`, `9` crops)
   - `CHU_UI_Common_BK_00_x_verse_x` (`1536×726`), `CHU_UI_Common_BK_03_x_verse_x` (`1024×1024`, vs `BK_03_Mate_a` `1024×512`), & `CHU_UI_Common_AvatarBox_02` (`512×512`): standalone full-sheet textures exposing `"full"` / index `0` -> `(0, 0, dds_w, dds_h)`.

---

## 5. Exact JSON Schema for `E:/ChuniPort/dist/ui_atlas_manifest.json`

### 5.1 Schema Structure
`E:/ChuniPort/dist/ui_atlas_manifest.json` MUST be written atomically (via `.tmp` + rename) with UTF-8 pretty JSON conforming to this exact structure:

```json
{
  "schema_version": "1.0",
  "generator": "chuni-surfride",
  "summary": {
    "srd_project_count": 91,
    "header_file_count": 91,
    "scene_count": 263,
    "layer_count": 692,
    "cast_count": 29183,
    "dds_texture_count": 359,
    "total_srd_tex_refs": 1525,
    "total_srd_crop_entries": 30050
  },
  "textures": [
    {
      "texture_stem": "CHU_UI_Advertise_00_v250",
      "dds_rel_path": "surfboard/texture/CHU_UI_Advertise_00_v250.dds",
      "width": 2048,
      "height": 1024,
      "pixel_format": "DXT5",
      "mip_count": 1,
      "file_size_bytes": 2097280,
      "wrap_mode": "clamp",
      "primary_owner_srd": "surfboard/advertise/CHU_UI_Advertise_00_v10.srd",
      "referencing_srds": ["surfboard/advertise/CHU_UI_Advertise_00_v10.srd"],
      "crops": [
        {
          "index": 48,
          "rect_px": [770, 0, 1259, 88],
          "size_px": [489, 88],
          "uv": [0.375977, 0.0, 0.614746, 0.085938],
          "valid_area": true,
          "aliases": ["C_CHUNITHM", "L_Advertise_title_Text/C_CHUNITHM"],
          "sprite_uri": "sprite://srd/CHU_UI_Advertise_00_v250/C_CHUNITHM"
        }
      ]
    }
  ],
  "scenes": [
    {
      "project_name": "CHU_UI_Advertise_00_v10",
      "srd_rel_path": "surfboard/advertise/CHU_UI_Advertise_00_v10.srd",
      "header_rel_path": "surfboard/advertise/CHU_UI_Advertise_00_v10.h",
      "canvas_size": [1920, 1080],
      "sub_scenes": ["CHU_UI_Advertise_00_v10"],
      "layers": ["L_Advertise_common_black", "L_Advertise_title_Text", "L_Advertise_sega"],
      "textures": ["CHU_UI_Advertise_00_v250", "CHU_UI_Advertise_00_eff_00"],
      "cast_count": 208,
      "crop_count": 130,
      "animation_count": 39,
      "anim_set_count": 19
    }
  ],
  "presets": {
    "advertise_title": { "...": "see Section 5.2" },
    "select": { "...": "see Section 5.2" },
    "playing": { "...": "see Section 5.2" },
    "result": { "...": "see Section 5.2" },
    "transition": { "...": "see Section 5.2" },
    "time": { "...": "see Section 5.2" },
    "player_data": { "...": "see Section 5.2" }
  }
}
```

### 5.2 Verified Key UI Scene Presets (`"presets"` Object Contract)
`ui_atlas_manifest.json` MUST populate `"presets"` with the 7 canonical arcade UI domains below, referencing verified on-disk `.srd` scenes, `.dds` textures, and exact crop coordinates:

| Preset Key | Canonical `.srd` File(s) | Key `.dds` Textures (`W×H`, Format) | Verified Canonical Sprite Crops (`rect_px = [L, T, R, B]`, `sprite://srd/...`) |
| :--- | :--- | :--- | :--- |
| **`advertise_title`** | `advertise/CHU_UI_Advertise_00_v10.srd`<br/>`advertiseInfo/CHU_UI_Advertise_common_00_v10.srd`<br/>`common/commonBackGround/CHU_UI_Common_BK_00_v11.srd` | `CHU_UI_Advertise_00_v250.dds` (`2048×1024`, `DXT5`)<br/>`CHU_UI_Common_BK_00_x_verse_x.dds` (`1536×726`, `DXT5`)<br/>`CHU_UI_Common_BK_00_verse.dds` (`1024×1024`, `DXT5`)<br/>`CHU_UI_Advertise_segalogo.dds` (`1080×512`, `DXT5`)<br/>`CHU_UI_Advertise_Allnetlogo.dds` (`768×384`, `DXT5`) | • Title CHUNITHM Wordmark: `CHU_UI_Advertise_00_v250` crop `48` (`C_CHUNITHM`, `[770, 0, 1259, 88]`, `489×88`)<br/>• Sub-Logo Emblem: crop `26` (`C_Mate`, `[0, 303, 768, 603]`, `768×300`)<br/>• JP Catchphrase Logo: crop `37` (`C_logo_jpn`, `[0, 960, 329, 1002]`, `329×42`)<br/>• Copyrights: crop `11` (`Copyrights_SEGA`, `[660, 641, 738, 669]`), crop `71` (`Copyrights_font`, `[0, 605, 658, 685]`)<br/>• X-VERSE Theme BG Plate: `sprite://srd/CHU_UI_Common_BK_00_x_verse_x/full` (`1536×726`) + `CHU_UI_Common_BK_00_verse` crops `0..55` |
| **`select`** | `play/select/CHU_UI_Select_00_v10.srd`<br/>`play/musicSort/CHU_UI_Sort_00_v12.srd` | `CHU_UI_Select_musicbox_00.dds` (`512×1024`, `DXT5`)<br/>`CHU_UI_select_genre_00.dds` (`512×256`, `DXT5`)<br/>`CHU_UI_Common_Select_genre_00_v10.dds` (`1024×1024`, `DXT5`)<br/>`CHU_UI_select_00.dds` (`1024×1024`, `DXT5`) | • MusicBox Card Frame & Level Box: `CHU_UI_Select_musicbox_00` crop `0` (`C_base_00`, `[456, 420, 490, 1020]`), crop `5` (`C_level_base`, `[4, 378, 84, 466]`, `80×88`), crops `9..18` (`C_level_num_00..09`, `40×52` level digits)<br/>• Genre Tab Frames: `CHU_UI_select_genre_00` crop `11` (`C_frame_metal_00`, `[0, 80, 322, 158]`, `322×78`), crop `12` (`C_frame_gold`, `[0, 160, 322, 238]`, `322×78`) |
| **`playing`** | `play/musicInfo/CHU_UI_Playing_00_v10.srd`<br/>`play/musicInfoChara/CHU_UI_Playing_01_v10.srd` | `CHU_UI_playing_00_v11.dds` (`2048×1368`, `DXT5`)<br/>`CHU_UI_Playing_02_v11.dds` (`1024×1024`, `DXT5`) | • Difficulty Top-Left HUD Headers (BASIC..WORLD'S END): `CHU_UI_playing_00_v11` crops `0..5` (`PAT_base_left_00..06`, `586×182` each at `x=598..1184`)<br/>• Judge Live Counter Base: crop `6` (`C_judge_base_01`, `[1187, 2, 1676, 38]`, `489×36`) & mini digits crops `12..21` (`NUM_jctirical_00..09`, `12×14`)<br/>• Clear Gauge Frame: crops `7..8` (`C_gauge_body_00_00..01`, `544×58`) |
| **`result`** | `play/result/CHU_UI_Result_00_v10.srd`<br/>`CHU_UI_Result_01_v10.srd`<br/>`CHU_UI_Result_02_v10.srd`<br/>`CHU_UI_Result_05_v10.srd`<br/>`play/totalResult/CHU_UI_TotalResult_00_v10.srd` | `CHU_UI_Result_00_v16.dds` (`1024×1024`, `DXT5`)<br/>`CHU_UI_Result_01_v16.dds` (`2048×1024`, `DXT5`)<br/>`CHU_UI_Result_Rank_00.dds` (`1024×1024`, `DXT5`)<br/>`CHU_UI_Result_score_NUM_01_v250.dds` (`1024×640`, `DXT5`) | • Clear Banner Glyphs: `CHU_UI_Result_00_v16` crops `0..4` (`C_success_txt_00..04`, height `212px`)<br/>• Full Combo / All Justice / Full Chain Badges: `CHU_UI_Result_01_v16` crop `2` (`C_sco_award_all_full_combo`, `[1349, 124, 1625, 172]`), crop `3` (`C_sco_award_all_perfect`, `[1629, 124, 1905, 172]`), crops `4..5` (`C_sco_award_full_chain_0..1`)<br/>• Rank Glyphs: `CHU_UI_Result_Rank_00` crop `25` (`S_00`, `[276, 502, 422, 678]`), `26` (`A_00`, `[276, 679, 444, 853]`), `28` (`B`, `[617, 317, 785, 487]`), `27` (`C_00`, `[461, 317, 616, 489]`), `34` (`D_00`, `[630, 490, 779, 655]`), `36` (`+`, `[808, 228, 893, 314]`), `50` (`C_new_icon1`, `[461, 0, 906, 38]`)<br/>• 5-Tier Score Digits (`78×106` `'0'..'9'` + `42×70` `','`): `CHU_UI_Result_score_NUM_01_v250` `0..10` (`Normal`/White), `11..21` (`Bronze`), `22..32` (`Silver`), `33..43` (`Gold`), `44..54` (`Platinum`/Rainbow) |
| **`transition`** | `common/transition/CHU_UI_Transition_00_v10.srd`<br/>`CHU_UI_LinkedVERSE_Transition_00.srd`<br/>`CHU_UI_MateGarden_Transition_00.srd` | `CHU_UI_Transition_v250.dds` (`512×120`, `DXT5`)<br/>`CHU_UI_Common_BK_00_Mate.dds` (`1920×1080`, `DXT5`)<br/>`CHU_UI_Common_BK_01_Mate.dds` (`1024×1024`, `DXT5`) | • Version Shutter Logo: `CHU_UI_Transition_v250` crop `0` (`C_ver_name`, `[0, 58, 399, 102]`, `399×44`), crop `1` (`[0, 0, 268, 44]`, `268×44`)<br/>• Shutter Background & Gate Parts: `CHU_UI_Common_BK_00_Mate` crop `0` (`bk_base`, `1920×1080`), `CHU_UI_Common_BK_01_Mate` crops `0..7` |
| **`time`** | `common/time/CHU_UI_Time_00_v10.srd` | `CHU_UI_Time_00_v10.dds` (`512×512`, `DXT5`)<br/>`CHU_UI_Time_title_00_v11.dds` (`1432×798`, `DXT5`) | • Countdown Digits `'0'..'9'`: `CHU_UI_Time_00_v10` crops `0..9` (`C_time_num_00..09`, `72×94` each)<br/>• Infinity Symbol: crop `10` (`C_infinity`, `[2, 196, 154, 280]`, `152×84`)<br/>• Track Badge & Digits: crop `11` (`C_Track_bace`, `[155, 195, 331, 229]`), crops `12..21` (`NUM_Track_00..09`, `20×24`)<br/>• Screen Header Titles: `CHU_UI_Time_title_00_v11` crops `0..16` (`C_title_0..`, `716×102`) |
| **`player_data`** | `common/playerData/CHU_UI_PlayerData_00_v10.srd` | `CHU_UI_Common_rating_00_v13.dds` (`340×1024`, `DXT5`)<br/>`CHU_UI_Common_01_v11.dds` (`1024×600`, `DXT5`) | • Rating Color Plates: `CHU_UI_Common_rating_00_v13` crop `0` (`C_base`, `[11, 4, 339, 94]`, `328×90`), crops `1, 2, 3, 6, 25` (`C_base_00..04`, `328×90` tiered rating frames)<br/>• Player Level Digits: `CHU_UI_Common_01_v11` crops `0..9` (`C_player_level_num_0..9`, `28×36`) |

---

## 6. Virtual Sprite Path Resolution Contract (`chuni_media_decode_image`)

### 6.1 Canonical URI Grammar
Without changing a single symbol in `E:/ChuniPort/contracts/ffi_contract.h`, `chuni_media_decode_image(handle, vfs_rel_path, ...)` (`VfsHandle::decode_image` in `crates/chuni-ffi/src/bridge.rs`) intercepts any `vfs_rel_path` beginning with `"sprite://srd/"` (case-insensitive scheme/host check):

```text
sprite://srd/<scene_or_tex>/<crop_name_or_idx>
```

- Strip optional `.srd` or `.dds` suffix from `<scene_or_tex>` if caller included one (e.g. `CHU_UI_Time_00_v10.dds` -> `CHU_UI_Time_00_v10`).
- Reject empty segments, `..`, or NUL bytes with `ChuniError::InvalidArg`.

### 6.2 Deterministic 2-Stage Target & Crop Lookup Algorithm

1. **Stage 1 — Resolve `<scene_or_tex>` (Case-Insensitive)**:
   - **Priority A (Texture Stem Match)**: If `<scene_or_tex>` matches a known `.dds` texture stem in `SurfRideAtlasIndex` (e.g. `CHU_UI_Result_score_NUM_01_v250`, `CHU_UI_Common_BK_00_x_verse_x`, `CHU_UI_Time_00_v10`), bind directly to that texture's merged crop table (Section 4.3).
   - **Priority B (`.srd` Project or Embedded `SCN ` Name Match)**: Otherwise, if `<scene_or_tex>` matches an `SrdProject.name` or embedded `SrdScene.name` (e.g. `CHU_UI_Advertise_00_v10`, `CHU_UI_Result_01_v10`, `CHU_UI_Select_00_v10`), bind to that `SrdProject`. (Note: When a `.srd` project shares the exact stem of a `.dds` texture — such as `CHU_UI_Time_00_v10` where both `.srd` and `.dds` are named `CHU_UI_Time_00_v10` — Priority A selects `CHU_UI_Time_00_v10.dds` for numeric indices `0..28`, AND if `<crop_name_or_idx>` is a cast alias belonging to another texture in `CHU_UI_Time_00_v10.srd` such as `C_title_0` on `CHU_UI_Time_title_00_v11.dds`, fallback automatically searches the matching `SrdProject`!).
   - Otherwise return `ChuniError::NotFound`.

2. **Stage 2 — Resolve `<crop_name_or_idx>`**:
   - **`"full"` (Case-Insensitive)**:
     - On a texture target (or project's primary texture `textures[0]`): returns synthetic full-texture crop `(0, 0, width, height)`, `uv = [0.0, 0.0, 1.0, 1.0]`.
   - **Explicit Qualified `"<tex_idx_or_stem>:<crop_idx>"`** (e.g. `sprite://srd/CHU_UI_Select_00_v10/18:9` or `CHU_UI_Time_title_00_v11:0`):
     - Resolves the specified texture entry within the project and its `0-based` `crop_idx`.
   - **Pure Base-10 Unsigned Integer `<idx>`** (`crop_token.parse::<usize>()`):
     - On a **Texture Target**: indexes `texture.crops[idx]` (or if `texture.crops.is_empty() && idx == 0`, returns `"full"`).
     - On a **Project/Scene Target**: indexes `project.textures[0].crops[idx]` if `idx < project.textures[0].crops.len()`, or if caller prefixed `flat_<idx>`, indexes across flattened project crops. (Prefer `tex_idx:crop_idx` or texture stem for multi-texture projects.)
   - **Semantic Crop Alias `<crop_name>`** (Case-Insensitive):
     - Exact match against registered `SrdCrop.aliases` (e.g. `C_CHUNITHM`, `NUM_Score_Normal_00`, `C_time_num_00`, `C_time_num_0`, `C_ver_name`, `L_Time/C_infinity`).
     - If not found and `<crop_name>` starts with `"crop_"` followed by digits (e.g. `"crop_48"`), parse `48` as numeric index.
     - Otherwise return `ChuniError::NotFound`.

### 6.3 Sub-Image Pixel Extraction & Disk Caching Rules (`extract_cropped_rgba`)
1. Read `.dds` bytes from `LayeredVfs::read_bytes(&spec.dds_vfs_rel_path)` (supporting both desktop sibling `data/surfboard/texture/*.dds` and mobile `.chupack` `surfboard/texture/*.dds`).
2. Decode full `.dds` atlas once into `DecodedRgba` via `chuni_media_img::decode_dds_bytes` (recommended: keep a bounded `parking_lot::Mutex<LruAtlasCache>` of e.g. 8 recently decoded DDS atlases inside `VfsHandle` so decoding 10 digit crops `0..9` from `CHU_UI_Result_score_NUM_01_v250.dds` decodes the `1024×640` `DXT5` sheet **once** in `< 2 ms`!).
3. Compute target pixel box `(x0, y0, x1, y1)`:
   - Reject `!spec.crop.is_valid_area()` (`right <= left || bottom <= top`) with `ChuniError::InvalidArg`.
   - If `(atlas.width, atlas.height) == (spec.authoring_tex_size[0] as u32, spec.authoring_tex_size[1] as u32)`:
     `(x0, y0, x1, y1) = (crop.left as i32, crop.top as i32, crop.right as i32, crop.bottom as i32)`.
   - Else scale proportionally via `spec.crop.uv` and ensure `x1 > x0 && y1 > y0`.
   - Cap output dimensions `out_w = (x1 - x0) as u32`, `out_h = (y1 - y0) as u32` at `4096 × 4096`.
4. Copy RGBA8888 pixels:
   - **Fast In-Bounds Path (`0 <= x0 && x1 <= atlas.width as i32 && 0 <= y0 && y1 <= atlas.height as i32`)**: tight row-by-row `copy_from_slice` of `out_w * 4` bytes per scanline.
   - **Wrapped / Out-of-Bounds Path**: for each `(dx, dy)` in `0..out_w × 0..out_h`, map `sx = x0 + dx as i32`, `sy = y0 + dy as i32` via `sx.rem_euclid(w)` (`CropWrapMode::Repeat`) or `sx.clamp(0, w - 1)` (`CropWrapMode::Clamp`).
5. Validate `out.validate()?` and optionally cache the cropped sprite in `ImageCache` keyed by `SHA-256("sprite:v1:" + canonical_lower_uri + ":" + dds_len)`.

---

## 7. Complete Empirical Verification Summary (100% of Corpus)

### 7.1 Aggregate Corpus Audit Metrics
- **`.srd` Files Verified**: `91 / 91` (`41,424,548` bytes, `459,440` `vtc0` chunks, `4,734,675` TLV fields, `0` errors).
- **`.h` Header Files Verified**: `91 / 91` (`131,428` enum entries across `6` enum classes per file, `0` parse errors).
- **`.dds` Atlas Files Verified**: `359 / 359` in `data/surfboard/texture/` (`304,760,176` bytes; `353` `DXT5`, `5` `DXT1`, `1` `A8R8G8B8`) + `1 / 1` in `data/surfboard/testMode/` (`2,176` bytes, `DXT1`).


### 7.2 Complete Empirical Verification Table — All 91 `.srd` Projects & Companion `.h` Headers

| # | Relative Path (`data/surfboard/...`) | Bytes | `vtc0` Chunks | `SCN ` | `TEXL` | `TEX ` | `CROP` Rects | `LAYR` | `NODE` Casts | `CIMG` / `CSLI` / `CNUM` / `CRFD` | `ANIM` / `ANMS` | `.h` Enums / Slots |
| --: | :--- | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: |
| 1 | `advertise/CHU_UI_Advertise_00_v10.srd` | 173,206 | 1,736 | 1 | 1 | 14 | 130 | 12 | 208 | 150/5/0/0 | 39/19 | 280 / 4 |
| 2 | `advertiseInfo/CHU_UI_Advertise_common_00_v10.srd` | 41,265 | 363 | 1 | 1 | 2 | 144 | 7 | 57 | 28/5/3/0 | 22/0 | 88 / 0 |
| 3 | `avatarCutin/CHU_UI_Entry_AvatarCutIn_00.srd` | 926,378 | 13,561 | 2 | 1 | 19 | 308 | 5 | 358 | 213/3/0/3 | 63/0 | 736 / 0 |
| 4 | `common/beltMessage/CHU_UI_Common_waiting_00_v10.srd` | 256,261 | 2,118 | 1 | 1 | 2 | 37 | 2 | 159 | 137/0/0/0 | 6/0 | 169 / 0 |
| 5 | `common/button/CHU_UI_Common_01_v10.srd` | 132,123 | 1,631 | 3 | 1 | 5 | 141 | 8 | 126 | 39/11/0/36 | 54/0 | 860 / 0 |
| 6 | `common/commonAvatar/CHU_UI_Common_Avatar_Position_00.srd` | 858,522 | 13,347 | 2 | 1 | 16 | 369 | 4 | 220 | 139/2/1/3 | 71/0 | 605 / 0 |
| 7 | `common/commonBackGround/CHU_UI_Common_BK_00_v11.srd` | 2,236,544 | 13,328 | 1 | 1 | 29 | 446 | 7 | 1988 | 1333/51/0/8 | 18/10 | 2,917 / 0 |
| 8 | `common/commonDialog/CHU_UI_Common_dialog_01_v10.srd` | 19,931 | 212 | 1 | 1 | 1 | 20 | 3 | 19 | 8/5/0/0 | 11/0 | 35 / 0 |
| 9 | `common/commonEmoneyDialog/CHU_UI_Common_dialog_Emoney_00.srd` | 52,886 | 457 | 1 | 1 | 3 | 71 | 3 | 69 | 33/4/4/11 | 8/0 | 227 / 0 |
| 10 | `common/commonGetDialog/CHU_UI_Common_Get_dialog_00.srd` | 427,942 | 4,577 | 4 | 1 | 27 | 375 | 5 | 454 | 287/11/6/4 | 29/13 | 601 / 0 |
| 11 | `common/commonPopup/CHU_UI_Common_Popup_00.srd` | 84,634 | 563 | 3 | 1 | 15 | 367 | 12 | 101 | 58/0/6/12 | 20/0 | 387 / 0 |
| 12 | `common/dailyBonus/CHU_UI_Common_DailyBonus_00.srd` | 22,195 | 258 | 1 | 1 | 2 | 35 | 2 | 19 | 13/0/1/2 | 6/0 | 73 / 0 |
| 13 | `common/movie/CHU_UI_Common_movie_00.srd` | 4,685 | 68 | 1 | 1 | 1 | 1 | 1 | 5 | 2/0/0/0 | 3/0 | 11 / 0 |
| 14 | `common/musicConfirmDialog/CHU_UI_OnlineMatching_Dialog_00.srd` | 160,425 | 1,336 | 2 | 1 | 17 | 270 | 2 | 151 | 120/4/3/1 | 15/14 | 342 / 0 |
| 15 | `common/netBattleConfirmDialog/CHU_UI_OnlineMatching_RankDialog_00.srd` | 1,205,838 | 16,924 | 9 | 1 | 50 | 971 | 17 | 598 | 355/18/15/40 | 138/13 | 2,562 / 0 |
| 16 | `common/playerData/CHU_UI_PlayerData_00_v10.srd` | 97,372 | 808 | 3 | 1 | 11 | 328 | 3 | 120 | 70/5/10/2 | 10/2 | 176 / 0 |
| 17 | `common/sysDialog/CHU_UI_Common_dialog_00_v10.srd` | 261,330 | 4,026 | 1 | 1 | 4 | 141 | 7 | 204 | 96/23/3/0 | 53/0 | 266 / 0 |
| 18 | `common/sysInfo/CHU_UI_Common_00_v10.srd` | 6,285 | 48 | 1 | 1 | 1 | 7 | 1 | 10 | 6/0/0/0 | 2/0 | 15 / 0 |
| 19 | `common/time/CHU_UI_Time_00_v10.srd` | 17,187 | 208 | 1 | 1 | 2 | 46 | 4 | 19 | 7/0/2/0 | 22/1 | 48 / 0 |
| 20 | `common/tips/CHU_UI_Tips_dialog_00_v10.srd` | 39,350 | 223 | 1 | 1 | 2 | 43 | 1 | 57 | 39/2/1/0 | 4/0 | 64 / 0 |
| 21 | `common/transition/CHU_UI_LinkedVERSE_Transition_00.srd` | 744,660 | 8,245 | 1 | 1 | 6 | 80 | 1 | 711 | 451/0/0/0 | 2/0 | 716 / 0 |
| 22 | `common/transition/CHU_UI_MateGarden_Transition_00.srd` | 122,231 | 1,444 | 1 | 1 | 4 | 121 | 1 | 91 | 80/0/0/0 | 2/0 | 96 / 0 |
| 23 | `common/transition/CHU_UI_Transition_00_v10.srd` | 138,673 | 925 | 1 | 1 | 9 | 66 | 1 | 267 | 103/47/0/0 | 4/0 | 274 / 0 |
| 24 | `common/trophyRank/CHU_UI_Character_title_rank_00_v10.srd` | 68,744 | 849 | 1 | 1 | 8 | 52 | 7 | 73 | 28/0/0/12 | 18/14 | 670 / 0 |
| 25 | `entry/CHU_UI_Entry_00_v10.srd` | 354,817 | 4,339 | 4 | 1 | 17 | 482 | 17 | 348 | 177/48/10/6 | 73/47 | 683 / 0 |
| 26 | `entryload/CHU_UI_Entry_load_00_v10.srd` | 43,126 | 492 | 1 | 1 | 2 | 15 | 1 | 51 | 23/1/0/0 | 4/0 | 58 / 0 |
| 27 | `error/CHU_UI_Error_00_v10.srd` | 11,906 | 63 | 1 | 0 | 0 | 0 | 1 | 17 | 15/0/0/0 | 1/0 | 21 / 0 |
| 28 | `initialize/CHU_UI_Initialize_00_v10.srd` | 31,826 | 214 | 1 | 1 | 1 | 1 | 4 | 83 | 25/0/0/20 | 6/0 | 235 / 0 |
| 29 | `led/lightGate/CHU_LED_LightGate_00_v10.srd` | 4,389 | 83 | 1 | 0 | 0 | 0 | 1 | 2 | 1/0/0/0 | 14/0 | 19 / 0 |
| 30 | `led/touchSlider/CHU_LED_Slider_00_v10.srd` | 98,905 | 2,204 | 1 | 0 | 0 | 0 | 3 | 100 | 2/0/0/62 | 32/0 | 1,749 / 0 |
| 31 | `loginbonus/CHU_UI_LoginBonus_00_v15.srd` | 311,447 | 2,774 | 5 | 1 | 21 | 303 | 6 | 464 | 208/30/30/27 | 28/13 | 3,527 / 0 |
| 32 | `musicRanking/CHU_UI_Ranking_00_v10.srd` | 131,229 | 1,622 | 1 | 1 | 4 | 102 | 4 | 145 | 100/9/2/11 | 18/11 | 325 / 0 |
| 33 | `nameentry/CHU_UI_NameEntry_00_v10.srd` | 162,721 | 2,926 | 1 | 1 | 2 | 51 | 9 | 108 | 19/11/0/30 | 74/14 | 606 / 0 |
| 34 | `play/avatarAccessoryGacha/CHU_UI_OnlineMatching_AvatarGauge_00.srd` | 182,170 | 1,428 | 1 | 1 | 13 | 326 | 2 | 187 | 115/14/0/3 | 18/0 | 395 / 0 |
| 35 | `play/battleReward/CHU_UI_OnlineMatching_PlayReward_00.srd` | 175,664 | 2,153 | 5 | 1 | 22 | 317 | 7 | 160 | 102/3/7/6 | 36/13 | 453 / 0 |
| 36 | `play/characterDetail/CHU_UI_Character_Detail_00_v10.srd` | 52,125 | 576 | 1 | 1 | 5 | 30 | 9 | 69 | 33/0/1/11 | 27/3 | 308 / 0 |
| 37 | `play/courseInfo/CHU_UI_CourseData_00_v11.srd` | 35,801 | 185 | 1 | 1 | 2 | 107 | 1 | 65 | 32/7/4/0 | 3/0 | 71 / 0 |
| 38 | `play/gameContinue/CHU_UI_Continue_00_v10.srd` | 712,797 | 5,361 | 5 | 1 | 25 | 486 | 6 | 362 | 272/4/5/4 | 30/13 | 621 / 0 |
| 39 | `play/gameOver/CHU_UI_Gameover_00_v10.srd` | 849,326 | 13,043 | 2 | 1 | 14 | 237 | 4 | 227 | 151/2/0/1 | 62/2 | 329 / 0 |
| 40 | `play/linkedVerse/CHU_UI_LinkedVERSE_Data_00.srd` | 12,541 | 93 | 1 | 1 | 2 | 41 | 1 | 16 | 7/2/3/0 | 4/0 | 23 / 0 |
| 41 | `play/linkedVerse/CHU_UI_LinkedVERSE_dialog_00.srd` | 78,238 | 659 | 1 | 1 | 5 | 113 | 3 | 86 | 62/8/0/0 | 13/0 | 104 / 0 |
| 42 | `play/linkedVerse/CHU_UI_LinkedVERSE_EntryDialog_00.srd` | 1,068,010 | 15,481 | 8 | 1 | 51 | 1031 | 13 | 426 | 262/10/7/20 | 106/13 | 1,291 / 0 |
| 43 | `play/linkedVerse/CHU_UI_LinkedVERSE_Gate_00.srd` | 5,459,069 | 41,914 | 1 | 1 | 38 | 1492 | 7 | 2281 | 1371/68/4/58 | 61/24 | 29,202 / 0 |
| 44 | `play/linkedVerse/CHU_UI_LinkedVERSE_Navi_Position_00.srd` | 104,876 | 1,343 | 1 | 1 | 9 | 176 | 9 | 102 | 48/7/2/14 | 31/0 | 251 / 0 |
| 45 | `play/listSelect/CHU_UI_ListSelect_Common_00.srd` | 166,711 | 2,696 | 2 | 1 | 8 | 74 | 12 | 115 | 49/10/3/5 | 47/8 | 297 / 0 |
| 46 | `play/mapInfo/CHU_UI_MapData_00_v11.srd` | 123,239 | 1,383 | 5 | 1 | 22 | 342 | 6 | 137 | 84/0/10/8 | 21/13 | 463 / 0 |
| 47 | `play/mateGarden/CHU_UI_MateGarden_00.srd` | 720,695 | 6,193 | 6 | 1 | 44 | 567 | 20 | 1006 | 594/32/11/121 | 76/15 | 2,912 / 0 |
| 48 | `play/mateGarden/CHU_UI_MateGarden_dialog_00.srd` | 23,443 | 199 | 1 | 1 | 2 | 65 | 2 | 28 | 14/8/0/0 | 8/0 | 39 / 0 |
| 49 | `play/mateGarden/CHU_UI_MateGarden_Icon_00.srd` | 4,858 | 67 | 1 | 1 | 1 | 9 | 1 | 4 | 2/0/0/0 | 3/0 | 10 / 0 |
| 50 | `play/mateGarden/CHU_UI_MateGarden_rank_00.srd` | 50,461 | 445 | 1 | 1 | 4 | 86 | 1 | 56 | 40/2/2/0 | 10/2 | 71 / 0 |
| 51 | `play/mission/CHU_UI_Mission_00.srd` | 701,527 | 6,506 | 7 | 1 | 40 | 799 | 21 | 905 | 542/51/12/52 | 105/27 | 5,026 / 0 |
| 52 | `play/musicInfo/CHU_UI_Playing_00_v10.srd` | 2,054,924 | 23,951 | 3 | 1 | 50 | 1078 | 23 | 1584 | 1066/24/38/25 | 133/2 | 3,103 / 0 |
| 53 | `play/musicInfoChara/CHU_UI_Playing_01_v10.srd` | 873,967 | 12,658 | 6 | 1 | 37 | 861 | 10 | 341 | 196/9/13/12 | 84/3 | 1,595 / 0 |
| 54 | `play/musicSort/CHU_UI_Sort_00_v12.srd` | 56,901 | 347 | 1 | 1 | 2 | 34 | 1 | 76 | 29/26/0/0 | 5/0 | 84 / 0 |
| 55 | `play/musicSupport/CHU_UI_Support_info_00_v10.srd` | 230,126 | 2,510 | 1 | 1 | 3 | 48 | 1 | 105 | 63/11/0/0 | 8/0 | 116 / 0 |
| 56 | `play/musicTutorial/CHU_UI_Tutorial_00_v10.srd` | 493,388 | 7,451 | 1 | 1 | 7 | 221 | 9 | 307 | 195/27/0/0 | 120/0 | 438 / 0 |
| 57 | `play/netBattleNextMusic/CHU_UI_OnlineMatching_InfoNext_00.srd` | 1,091,451 | 15,406 | 4 | 1 | 30 | 528 | 7 | 463 | 329/8/3/11 | 95/14 | 2,333 / 0 |
| 58 | `play/netBattleVs/CHU_UI_OnlineMatching_VS_00.srd` | 1,210,361 | 16,577 | 5 | 1 | 32 | 766 | 13 | 609 | 386/27/8/27 | 114/2 | 4,047 / 0 |
| 59 | `play/playerInfo/CHU_UI_Player_00_v10.srd` | 3,948 | 62 | 1 | 1 | 1 | 1 | 1 | 3 | 1/0/0/0 | 4/2 | 12 / 0 |
| 60 | `play/result/CHU_UI_OnlineMatching_MidtermResult_00.srd` | 890,424 | 13,493 | 2 | 1 | 16 | 238 | 6 | 266 | 178/2/0/7 | 69/0 | 2,158 / 0 |
| 61 | `play/result/CHU_UI_Result_00_v10.srd` | 190,083 | 2,473 | 1 | 1 | 9 | 49 | 3 | 136 | 96/1/0/0 | 21/11 | 173 / 0 |
| 62 | `play/result/CHU_UI_Result_01_v10.srd` | 2,709,093 | 36,803 | 8 | 1 | 50 | 1505 | 30 | 1377 | 777/39/108/53 | 285/15 | 6,693 / 0 |
| 63 | `play/result/CHU_UI_Result_02_v10.srd` | 1,176,416 | 12,243 | 6 | 1 | 57 | 784 | 34 | 1123 | 635/19/22/114 | 145/34 | 7,374 / 0 |
| 64 | `play/result/CHU_UI_Result_05_v10.srd` | 154,691 | 1,279 | 1 | 1 | 7 | 56 | 2 | 195 | 144/1/0/0 | 2/1 | 202 / 0 |
| 65 | `play/resultBattle/CHU_UI_OnlineMatching_Result_00.srd` | 1,902,809 | 21,486 | 6 | 1 | 35 | 935 | 16 | 937 | 630/32/16/42 | 127/2 | 6,713 / 0 |
| 66 | `play/resultBattleRank/CHU_UI_OnlineMatching_Result_01.srd` | 1,411,685 | 17,820 | 4 | 1 | 54 | 1427 | 15 | 727 | 449/29/8/37 | 116/0 | 2,256 / 0 |
| 67 | `play/resultCourse/CHU_UI_CourseResult_00_v11.srd` | 1,341,342 | 16,762 | 4 | 1 | 45 | 870 | 14 | 712 | 486/4/15/6 | 64/6 | 1,387 / 0 |
| 68 | `play/resultDuel/CHU_UI_Duel_00_v13.srd` | 559,856 | 6,269 | 6 | 1 | 31 | 583 | 16 | 568 | 399/7/14/6 | 60/30 | 921 / 0 |
| 69 | `play/resultQuest/CHU_UI_QuestResult_00_v12.srd` | 145,907 | 1,757 | 6 | 1 | 27 | 381 | 6 | 143 | 93/1/8/5 | 25/13 | 408 / 0 |
| 70 | `play/select/CHU_UI_Select_00_v10.srd` | 1,698,563 | 16,172 | 25 | 1 | 114 | 2596 | 61 | 1692 | 976/51/85/153 | 323/188 | 11,368 / 0 |
| 71 | `play/selectCourse/CHU_UI_CourseSelect_00_v11.srd` | 303,178 | 3,235 | 5 | 1 | 27 | 567 | 12 | 380 | 201/30/11/24 | 46/21 | 981 / 0 |
| 72 | `play/selectMap/CHU_UI_ListSelect_Map_Detail_00.srd` | 394,735 | 3,766 | 6 | 1 | 30 | 424 | 12 | 527 | 299/4/8/43 | 47/49 | 4,893 / 0 |
| 73 | `play/selectMap/CHU_UI_ListSelect_Map_Dialog_00.srd` | 238,449 | 2,728 | 6 | 1 | 28 | 331 | 11 | 281 | 129/8/8/42 | 47/31 | 4,376 / 0 |
| 74 | `play/selectMap/CHU_UI_ListSelect_Map_MainLine_00.srd` | 123,197 | 1,653 | 5 | 1 | 20 | 289 | 5 | 114 | 69/4/5/4 | 29/13 | 371 / 0 |
| 75 | `play/selectMap/CHU_UI_ListSelect_Map_SubLine_00.srd` | 116,428 | 1,508 | 5 | 1 | 20 | 294 | 5 | 113 | 69/3/5/4 | 26/31 | 385 / 0 |
| 76 | `play/selectMap/CHU_UI_ListSelect_Map_TabBox_00.srd` | 4,543 | 72 | 1 | 1 | 2 | 5 | 1 | 3 | 2/0/0/0 | 2/18 | 26 / 0 |
| 77 | `play/selectSkill/CHU_UI_ListSelect_Skill_Detail_00.srd` | 23,017 | 187 | 3 | 1 | 8 | 150 | 3 | 29 | 18/0/3/2 | 2/32 | 115 / 0 |
| 78 | `play/selectSkill/CHU_UI_ListSelect_Skill_MainLine_00.srd` | 23,269 | 178 | 2 | 1 | 6 | 167 | 2 | 30 | 16/3/3/1 | 4/0 | 52 / 0 |
| 79 | `play/selectSkill/CHU_UI_ListSelect_Skill_SubLine_00.srd` | 19,663 | 159 | 2 | 1 | 16 | 212 | 2 | 24 | 14/1/3/1 | 1/18 | 61 / 0 |
| 80 | `play/selectTicket/CHU_UI_ListSelect_Ticket_Detail_00.srd` | 90,365 | 847 | 3 | 1 | 30 | 450 | 3 | 108 | 60/10/13/6 | 12/13 | 353 / 0 |
| 81 | `play/selectTicket/CHU_UI_ListSelect_Ticket_Dialog_00.srd` | 98,527 | 1,054 | 3 | 1 | 31 | 452 | 3 | 105 | 57/10/13/6 | 16/13 | 354 / 0 |
| 82 | `play/selectTicket/CHU_UI_ListSelect_Ticket_MainLine_00.srd` | 56,288 | 550 | 3 | 1 | 10 | 270 | 3 | 63 | 38/3/9/2 | 6/13 | 142 / 0 |
| 83 | `play/selectTicket/CHU_UI_ListSelect_Ticket_SubLine_00.srd` | 53,321 | 524 | 3 | 1 | 10 | 273 | 3 | 59 | 36/1/9/2 | 6/13 | 138 / 0 |
| 84 | `play/taikaiPlay/CHU_UI_TournamentMode_00_v14.srd` | 48,212 | 453 | 1 | 1 | 8 | 62 | 3 | 69 | 34/5/0/8 | 18/3 | 283 / 0 |
| 85 | `play/totalResult/CHU_UI_TotalResult_00_v10.srd` | 970,845 | 8,168 | 7 | 1 | 42 | 977 | 23 | 974 | 620/30/30/35 | 109/24 | 3,714 / 0 |
| 86 | `play/unlockChallengeInfo/CHU_UI_UnlockChallenge_Data_00.srd` | 15,731 | 124 | 1 | 1 | 1 | 64 | 2 | 21 | 10/1/4/0 | 6/0 | 31 / 0 |
| 87 | `play/unlockChallengeInfo/CHU_UI_UnlockChallenge_dialog_00.srd` | 12,338 | 109 | 1 | 1 | 2 | 29 | 1 | 14 | 9/3/0/0 | 4/0 | 21 / 0 |
| 88 | `play/userBox/CHU_UI_Userbox_00_v10.srd` | 295,109 | 4,114 | 2 | 1 | 21 | 250 | 16 | 257 | 126/26/4/26 | 73/20 | 909 / 0 |
| 89 | `shader/CHU_UI_Shader_ExtParam_00_v12.srd` | 34,515 | 151 | 1 | 1 | 1 | 1 | 1 | 56 | 54/0/0/0 | 0/0 | 59 / 0 |
| 90 | `system/CHU_UI_System_00_v10.srd` | 3,037 | 26 | 1 | 0 | 0 | 0 | 1 | 5 | 3/0/0/0 | 1/0 | 9 / 0 |
| 91 | `testMode/CHU_UI_TestMode_00_v10.srd` | 533,262 | 2,618 | 1 | 1 | 1 | 1 | 25 | 953 | 731/0/0/2 | 25/0 | 1,467 / 0 |
| **Total** | **91 `.srd` + 91 `.h` files** | **41,424,548** | **459,440** | **263** | **87** | **1,525** | **30,050** | **692** | **29,183** | **17,868/983/634/1,299** | **3,811/939** | **131,428 / 4** |

### 7.3 Complete Empirical Verification Table — All 359 `.dds` Textures in `data/surfboard/texture/` (+ 1 `testMode` DDS)

| # | Texture Filename (`texture/*.dds`) | Dimensions (`W×H`) | Format | Mips | Bytes | Ref `.srd`s | Max Single-`TEX` Crops | Distinct Crop Rects |
| --: | :--- | :---: | :---: | --: | --: | --: | --: | --: |
| 1 | `CHU_Result_chara_mask_00_v10.dds` | `1080×4` | `DXT5` | 1 | 4,448 | 1 | 1 | 1 |
| 2 | `CHU_Result_emote_mask_00_v10.dds` | `1080×1080` | `DXT5` | 1 | 1,166,528 | 1 | 1 | 1 |
| 3 | `CHU_UI_Achievement_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 146 | 150 |
| 4 | `CHU_UI_Achievement_trophy_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 4 | 4 |
| 5 | `CHU_UI_Achievement_trophy_01.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 3 | 3 |
| 6 | `CHU_UI_Achievement_trophy_02.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 2 | 2 |
| 7 | `CHU_UI_Advertise_00_eff_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 12 | 12 |
| 8 | `CHU_UI_Advertise_00_v250.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 81 | 81 |
| 9 | `CHU_UI_Advertise_Allnetlogo.dds` | `768×384` | `DXT5` | 1 | 295,040 | 1 | 1 | 1 |
| 10 | `CHU_UI_Advertise_chunilogo_BG.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 39 | 39 |
| 11 | `CHU_UI_Advertise_segalogo.dds` | `1080×512` | `DXT5` | 1 | 553,088 | 1 | 1 | 1 |
| 12 | `CHU_UI_Banner_dummy_v11.dds` | `728×136` | `DXT5` | 1 | 99,136 | 1 | 1 | 1 |
| 13 | `CHU_UI_Banner_mask_v11.dds` | `728×272` | `DXT5` | 1 | 198,144 | 1 | 2 | 2 |
| 14 | `CHU_UI_BonusTrack_00_v10.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 12 | 12 |
| 15 | `CHU_UI_bonustrack_banner_00.dds` | `720×266` | `DXT5` | 1 | 193,088 | 1 | 1 | 1 |
| 16 | `CHU_UI_Category_00.dds` | `256×256` | `DXT5` | 1 | 65,664 | 1 | 6 | 6 |
| 17 | `CHU_UI_CategoryDetail_00_v12.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 190 | 190 |
| 18 | `CHU_UI_Chara_detail_mask_00.dds` | `1080×4` | `DXT5` | 1 | 4,448 | 6 | 1 | 2 |
| 19 | `CHU_UI_chara_window_00_v11.dds` | `64×64` | `DXT5` | 1 | 4,224 | 1 | 18 | 18 |
| 20 | `CHU_UI_Character_dummy_00_00.dds` | `1080×1080` | `DXT5` | 1 | 1,166,528 | 12 | 4 | 6 |
| 21 | `CHU_UI_Character_dummy_00_01.dds` | `512×512` | `DXT5` | 1 | 262,272 | 23 | 1 | 4 |
| 22 | `CHU_UI_Character_dummy_00_02.dds` | `128×128` | `DXT5` | 1 | 16,512 | 30 | 1 | 1 |
| 23 | `CHU_UI_Character_title_rank_dummy_00.dds` | `608×72` | `DXT5` | 1 | 43,904 | 5 | 1 | 1 |
| 24 | `CHU_UI_Character_title_rank_dummy_01.dds` | `270×32` | `DXT5` | 1 | 8,832 | 5 | 1 | 1 |
| 25 | `CHU_UI_CharacterDetail_00_v14.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 22 | 22 |
| 26 | `CHU_UI_Common_00_v10.dds` | `1280×1024` | `DXT5` | 1 | 1,310,848 | 2 | 86 | 86 |
| 27 | `CHU_UI_Common_01_v11.dds` | `1024×600` | `DXT5` | 1 | 614,528 | 39 | 93 | 224 |
| 28 | `CHU_UI_Common_Avatar_body_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 15 | 10 | 10 |
| 29 | `CHU_UI_Common_Avatar_effect_00.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 15 | 101 | 131 |
| 30 | `CHU_UI_Common_Avatar_effect_01.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 3 | 32 | 32 |
| 31 | `CHU_UI_Common_Avatar_effect_02.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 11 | 46 | 46 |
| 32 | `CHU_UI_Common_Avatar_face_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 15 | 22 | 22 |
| 33 | `CHU_UI_Common_Avatar_Lite.dds` | `256×256` | `DXT5` | 1 | 65,664 | 3 | 2 | 2 |
| 34 | `CHU_UI_Common_Avatar_Position_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 1 | 1 |
| 35 | `CHU_UI_Common_AvatarBox_00.dds` | `864×1024` | `DXT5` | 1 | 884,864 | 1 | 11 | 11 |
| 36 | `CHU_UI_Common_AvatarBox_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 14 | 14 |
| 37 | `CHU_UI_Common_AvatarBox_02.dds` | `512×512` | `DXT5` | 1 | 262,272 | 0 | 0 | 0 |
| 38 | `CHU_UI_Common_base_00.dds` | `64×128` | `DXT5` | 1 | 8,320 | 6 | 4 | 9 |
| 39 | `CHU_UI_Common_batch_00.dds` | `512×300` | `DXT5` | 1 | 153,728 | 4 | 29 | 32 |
| 40 | `CHU_UI_Common_BK_00_Mate.dds` | `1920×1080` | `DXT1` | 1 | 1,036,928 | 2 | 1 | 1 |
| 41 | `CHU_UI_Common_BK_00_Mate_cloud.dds` | `1920×1080` | `DXT5` | 1 | 2,073,728 | 2 | 1 | 1 |
| 42 | `CHU_UI_Common_BK_00_verse.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 5 | 56 | 62 |
| 43 | `CHU_UI_Common_BK_00_x_verse_x.dds` | `1536×726` | `DXT5` | 1 | 1,118,336 | 0 | 0 | 0 |
| 44 | `CHU_UI_Common_BK_01_Mate.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 8 | 8 |
| 45 | `CHU_UI_Common_BK_01_verse.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 13 | 14 |
| 46 | `CHU_UI_Common_BK_01_x_verse_x.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 0 | 0 | 0 |
| 47 | `CHU_UI_Common_BK_02_Mate_a.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 36 | 36 |
| 48 | `CHU_UI_Common_BK_02_sun.dds` | `1024×1024` | `A8R8G8B8` | 1 | 4,194,432 | 0 | 0 | 0 |
| 49 | `CHU_UI_Common_BK_02_verse.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 9 | 9 |
| 50 | `CHU_UI_Common_BK_02_x_verse_x.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 0 | 0 | 0 |
| 51 | `CHU_UI_Common_BK_03_Mate_a.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 15 | 15 |
| 52 | `CHU_UI_Common_BK_03_Mate_a_looptext.dds` | `205×16` | `DXT5` | 1 | 3,456 | 2 | 1 | 1 |
| 53 | `CHU_UI_Common_BK_03_x_verse_x.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 0 | 0 | 0 |
| 54 | `CHU_UI_Common_BK_cover_00.dds` | `1920×1080` | `DXT1` | 1 | 1,036,928 | 3 | 1 | 1 |
| 55 | `CHU_UI_Common_BK_Japan_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 117 | 121 |
| 56 | `CHU_UI_Common_BK_LV_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 39 | 39 |
| 57 | `CHU_UI_Common_BK_LV_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 12 | 12 |
| 58 | `CHU_UI_Common_BK_LV_02.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 29 | 29 |
| 59 | `CHU_UI_Common_BK_LV_03.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 7 | 13 |
| 60 | `CHU_UI_Common_BK_LV_04.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 12 | 12 |
| 61 | `CHU_UI_Common_BK_LV_BG_00b.dds` | `2048×1536` | `DXT5` | 1 | 3,145,856 | 2 | 9 | 9 |
| 62 | `CHU_UI_Common_BK_LV_gateBG_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 63 | `CHU_UI_Common_BK_LV_gateBG_02.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 64 | `CHU_UI_Common_BK_LV_gateBG_03.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 65 | `CHU_UI_Common_BK_LV_gateBG_04.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 66 | `CHU_UI_Common_BK_LV_gateBG_05.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 67 | `CHU_UI_Common_BK_LV_gateBG_06.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 68 | `CHU_UI_Common_BK_Tip_line.dds` | `64×64` | `DXT5` | 1 | 4,224 | 2 | 1 | 1 |
| 69 | `CHU_UI_Common_Bonus_icon_00.dds` | `244×504` | `DXT5` | 1 | 123,104 | 3 | 10 | 10 |
| 70 | `CHU_UI_Common_Chat_00.dds` | `1152×1024` | `DXT5` | 1 | 1,179,776 | 28 | 20 | 20 |
| 71 | `CHU_UI_Common_Chat_01.dds` | `1152×1024` | `DXT5` | 1 | 1,179,776 | 28 | 20 | 20 |
| 72 | `CHU_UI_Common_DailyBonus_00.dds` | `1024×256` | `DXT5` | 1 | 262,272 | 3 | 25 | 25 |
| 73 | `CHU_UI_Common_dialog_00_v10.dds` | `512×128` | `DXT5` | 1 | 65,664 | 3 | 6 | 6 |
| 74 | `CHU_UI_Common_dialog_Emoney_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 36 | 36 |
| 75 | `CHU_UI_Common_dialog_Emoney_BrandLogo.dds` | `640×256` | `DXT5` | 1 | 163,968 | 1 | 26 | 26 |
| 76 | `CHU_UI_Common_dialog_LV.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 9 | 67 | 73 |
| 77 | `CHU_UI_Common_dialog_MateGarden.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 64 | 64 |
| 78 | `CHU_UI_Common_emblem_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 9 | 13 | 27 |
| 79 | `CHU_UI_Common_Get_dialog_00.dds` | `512×128` | `DXT5` | 1 | 65,664 | 2 | 1 | 1 |
| 80 | `CHU_UI_Common_Get_dialog_UnlockChallenge_base.dds` | `512×512` | `DXT5` | 1 | 262,272 | 3 | 14 | 14 |
| 81 | `CHU_UI_Common_icon_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 5 | 8 | 8 |
| 82 | `CHU_UI_Common_LocalMatchingInfo_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 2 | 14 | 14 |
| 83 | `CHU_UI_Common_LV_ChatBase_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 2 | 2 |
| 84 | `CHU_UI_Common_LV_life_num.dds` | `250×124` | `DXT5` | 1 | 31,376 | 4 | 10 | 10 |
| 85 | `CHU_UI_Common_MapArea_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 5 | 24 | 24 |
| 86 | `CHU_UI_Common_MateGarden_Icon.dds` | `512×512` | `DXT5` | 1 | 262,272 | 3 | 9 | 9 |
| 87 | `CHU_UI_Common_OM_ChatBase_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 3 | 2 |
| 88 | `CHU_UI_Common_OM_rating_emblem_00.dds` | `256×128` | `DXT5` | 1 | 32,896 | 3 | 17 | 17 |
| 89 | `CHU_UI_Common_pattern_00.dds` | `96×96` | `DXT5` | 1 | 9,344 | 1 | 4 | 4 |
| 90 | `CHU_UI_Common_Popup_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 13 | 13 |
| 91 | `CHU_UI_Common_Ranking_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 3 | 8 | 8 |
| 92 | `CHU_UI_Common_rating_00_v13.dds` | `340×1024` | `DXT5` | 1 | 348,288 | 7 | 33 | 44 |
| 93 | `CHU_UI_Common_Reward_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 23 | 30 | 33 |
| 94 | `CHU_UI_Common_select_box_00.dds` | `2048×2352` | `DXT5` | 1 | 4,817,024 | 4 | 7 | 20 |
| 95 | `CHU_UI_Common_select_box_01.dds` | `2400×2400` | `DXT5` | 1 | 5,760,128 | 4 | 15 | 18 |
| 96 | `CHU_UI_Common_Select_genre_00_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 30 | 30 |
| 97 | `CHU_UI_Common_ticket_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 23 | 26 | 27 |
| 98 | `CHU_UI_Common_Transition_CropMask_01.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 2 | 2 |
| 99 | `CHU_UI_Common_txt_00_v11.dds` | `1344×1056` | `DXT5` | 1 | 1,419,392 | 12 | 75 | 90 |
| 100 | `CHU_UI_Common_txt_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 20 | 32 |
| 101 | `CHU_UI_Common_waiting_00_v10.dds` | `256×256` | `DXT5` | 1 | 65,664 | 1 | 15 | 15 |
| 102 | `CHU_UI_Comon_BK_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 27 | 27 |
| 103 | `CHU_UI_Continue_00_v16.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 28 | 28 |
| 104 | `CHU_UI_copyright_dummy_00.dds` | `512×64` | `DXT5` | 1 | 32,896 | 1 | 1 | 1 |
| 105 | `CHU_UI_CourseResult_00_v11.dds` | `2048×1200` | `DXT5` | 1 | 2,457,728 | 2 | 95 | 99 |
| 106 | `CHU_UI_CourseSelect_00_v11.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 3 | 185 | 236 |
| 107 | `CHU_UI_danger_skill_come_v10.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 4 | 5 |
| 108 | `CHU_UI_DMY_AvatarBack.dds` | `544×588` | `DXT5` | 1 | 320,000 | 13 | 1 | 1 |
| 109 | `CHU_UI_DMY_AvatarFace.dds` | `232×208` | `DXT5` | 1 | 48,384 | 15 | 1 | 2 |
| 110 | `CHU_UI_DMY_AvatarFront.dds` | `520×400` | `DXT5` | 1 | 208,128 | 11 | 1 | 1 |
| 111 | `CHU_UI_DMY_AvatarHead.dds` | `400×300` | `DXT5` | 1 | 120,128 | 15 | 2 | 3 |
| 112 | `CHU_UI_DMY_AvatarIcon_00.dds` | `128×128` | `DXT5` | 1 | 16,512 | 24 | 1 | 1 |
| 113 | `CHU_UI_DMY_AvatarItem.dds` | `400×544` | `DXT5` | 1 | 217,728 | 13 | 2 | 2 |
| 114 | `CHU_UI_DMY_AvatarSkin.dds` | `256×512` | `DXT5` | 1 | 131,200 | 15 | 4 | 4 |
| 115 | `CHU_UI_DMY_AvatarWear.dds` | `516×436` | `DXT5` | 1 | 225,104 | 15 | 2 | 2 |
| 116 | `CHU_UI_DMY_Frame_00.dds` | `128×128` | `DXT5` | 1 | 16,512 | 2 | 1 | 1 |
| 117 | `CHU_UI_DMY_JASRAC.dds` | `216×20` | `DXT5` | 1 | 4,448 | 1 | 1 | 1 |
| 118 | `CHU_UI_DMY_ListSelect_Detail_00.dds` | `680×480` | `DXT5` | 1 | 326,528 | 1 | 1 | 1 |
| 119 | `CHU_UI_DMY_ListSelect_MainLine_00.dds` | `760×160` | `DXT5` | 1 | 121,728 | 1 | 1 | 1 |
| 120 | `CHU_UI_DMY_ListSelect_SubLine_00.dds` | `608×128` | `DXT5` | 1 | 77,952 | 1 | 1 | 1 |
| 121 | `CHU_UI_DMY_ListSelect_Tab_00.dds` | `308×64` | `DXT5` | 1 | 19,840 | 1 | 1 | 1 |
| 122 | `CHU_UI_Duel_00_v13.dds` | `1152×1024` | `DXT5` | 1 | 1,179,776 | 2 | 105 | 187 |
| 123 | `CHU_UI_Duel_txt_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 16 | 16 |
| 124 | `CHU_UI_effect_00_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 45 | 44 | 196 |
| 125 | `CHU_UI_effect_00_v16.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 10 | 31 | 31 |
| 126 | `CHU_UI_effect_00_v16_OM.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 4 | 31 | 31 |
| 127 | `CHU_UI_effect_01_v16.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 4 | 58 | 58 |
| 128 | `CHU_UI_effect_01_v16_OM.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 5 | 58 | 58 |
| 129 | `CHU_UI_effect_02_v16.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 30 | 30 |
| 130 | `CHU_UI_effect_02_v16_OM.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 60 | 60 |
| 131 | `CHU_UI_effect_03_v10.dds` | `384×256` | `DXT5` | 1 | 98,432 | 1 | 12 | 12 |
| 132 | `CHU_UI_effect_03_v16.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 20 | 21 | 42 |
| 133 | `CHU_UI_effect_04_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 4 | 34 | 63 |
| 134 | `CHU_UI_effect_04_v16.dds` | `744×508` | `DXT5` | 1 | 378,080 | 29 | 5 | 5 |
| 135 | `CHU_UI_effect_04_v16_OM.dds` | `744×508` | `DXT5` | 1 | 378,080 | 2 | 4 | 4 |
| 136 | `CHU_UI_effect_05_v10.dds` | `512×128` | `DXT5` | 1 | 65,664 | 7 | 9 | 15 |
| 137 | `CHU_UI_effect_05_v16.dds` | `1024×2176` | `DXT5` | 1 | 2,228,352 | 3 | 60 | 60 |
| 138 | `CHU_UI_effect_07_v10.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 14 | 32 | 32 |
| 139 | `CHU_UI_effect_08_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 1 | 1 |
| 140 | `CHU_UI_effect_10_v11.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 128 | 128 |
| 141 | `CHU_UI_effect_11_v11.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 37 | 5 | 14 |
| 142 | `CHU_UI_Emote_dummy_00_00.dds` | `2048×1080` | `DXT5` | 1 | 2,211,968 | 2 | 1 | 1 |
| 143 | `CHU_UI_Entry_00_aime_v11.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 1 | 1 |
| 144 | `CHU_UI_Entry_00_v11.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 4 | 115 | 154 |
| 145 | `CHU_UI_Entry_00_v16_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 44 | 44 |
| 146 | `CHU_UI_Entry_01_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 19 | 19 |
| 147 | `CHU_UI_Entry_02_v10.dds` | `256×256` | `DXT5` | 1 | 65,664 | 1 | 12 | 12 |
| 148 | `CHU_UI_Entry_AvatarCutIn_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 3 | 3 |
| 149 | `CHU_UI_Gameover_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 13 | 13 |
| 150 | `CHU_UI_Genkaitoppa_00_v11.dds` | `1024×640` | `DXT5` | 1 | 655,488 | 1 | 52 | 52 |
| 151 | `CHU_UI_Information_dummy_v10.dds` | `4×4` | `DXT5` | 1 | 144 | 2 | 1 | 1 |
| 152 | `CHU_UI_Initialize_00_v10.dds` | `64×64` | `DXT5` | 1 | 4,224 | 1 | 1 | 1 |
| 153 | `CHU_UI_Jacket_dummy.dds` | `300×300` | `DXT5` | 1 | 90,128 | 30 | 1 | 2 |
| 154 | `CHU_UI_LinkedVERSE_badge_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 36 | 72 |
| 155 | `CHU_UI_LinkedVERSE_BK_cover_00.dds` | `1920×1080` | `DXT5` | 1 | 2,073,728 | 1 | 1 | 1 |
| 156 | `CHU_UI_LinkedVERSE_Card_02.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 185 | 184 |
| 157 | `CHU_UI_LinkedVERSE_Card_03.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 185 | 184 |
| 158 | `CHU_UI_LinkedVERSE_Card_04.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 29 | 28 |
| 159 | `CHU_UI_LinkedVERSE_Card_05.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 29 | 28 |
| 160 | `CHU_UI_LinkedVERSE_Card_05_eff.dds` | `1800×1898` | `DXT5` | 1 | 3,420,128 | 1 | 15 | 15 |
| 161 | `CHU_UI_LinkedVERSE_Card_06.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 29 | 28 |
| 162 | `CHU_UI_LinkedVERSE_Card_07.dds` | `1784×1884` | `DXT5` | 1 | 3,361,184 | 1 | 39 | 38 |
| 163 | `CHU_UI_LinkedVERSE_Data_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 31 | 31 |
| 164 | `CHU_UI_LinkedVERSE_Dialog_info.dds` | `1152×648` | `DXT5` | 1 | 746,624 | 1 | 1 | 1 |
| 165 | `CHU_UI_LinkedVERSE_Dialog_noise.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 49 | 49 |
| 166 | `CHU_UI_LinkedVERSE_Dialog_noise_eff_01.dds` | `256×512` | `DXT5` | 1 | 131,200 | 1 | 3 | 3 |
| 167 | `CHU_UI_LinkedVERSE_Dialog_noise_eff_02.dds` | `256×512` | `DXT5` | 1 | 131,200 | 1 | 3 | 3 |
| 168 | `CHU_UI_LinkedVERSE_entry_image_00.dds` | `964×292` | `DXT5` | 1 | 281,616 | 1 | 1 | 1 |
| 169 | `CHU_UI_LinkedVERSE_EntryDialog_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 52 | 52 |
| 170 | `CHU_UI_LinkedVERSE_Gate_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 62 | 62 |
| 171 | `CHU_UI_LinkedVERSE_Gate_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 17 | 17 |
| 172 | `CHU_UI_LinkedVERSE_Gate_Line_01.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 173 | `CHU_UI_LinkedVERSE_Gate_Line_02.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 174 | `CHU_UI_LinkedVERSE_Gate_Line_03.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 175 | `CHU_UI_LinkedVERSE_Gate_Line_04.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 176 | `CHU_UI_LinkedVERSE_Gate_Line_05.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 177 | `CHU_UI_LinkedVERSE_Gate_Line_06.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 72 | 72 |
| 178 | `CHU_UI_LinkedVERSE_Gate_Line_07.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 1 | 36 | 36 |
| 179 | `CHU_UI_LinkedVERSE_Gate_Line_noise_eff_00.dds` | `964×900` | `DXT5` | 1 | 867,728 | 1 | 2 | 2 |
| 180 | `CHU_UI_LinkedVERSE_Gate_noise.dds` | `32×32` | `DXT5` | 1 | 1,152 | 1 | 4 | 4 |
| 181 | `CHU_UI_LinkedVERSE_Gate_noise_eff_01.dds` | `256×760` | `DXT5` | 1 | 194,688 | 1 | 3 | 3 |
| 182 | `CHU_UI_LinkedVERSE_Gate_noise_eff_02.dds` | `256×760` | `DXT5` | 1 | 194,688 | 1 | 3 | 3 |
| 183 | `CHU_UI_LinkedVERSE_Gate_noise_glitch.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 19 | 18 |
| 184 | `CHU_UI_LinkedVERSE_LinkSTART.dds` | `512×256` | `DXT5` | 1 | 131,200 | 3 | 2 | 2 |
| 185 | `CHU_UI_LinkedVERSE_NaviCutIn_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 42 | 42 |
| 186 | `CHU_UI_LinkedVERSE_NowLinking.dds` | `2048×512` | `DXT5` | 1 | 1,048,704 | 2 | 22 | 25 |
| 187 | `CHU_UI_LinkedVERSE_Playing_hideUI_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 27 | 27 |
| 188 | `CHU_UI_LinkedVERSE_Playing_hideUI_01.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 2 | 16 | 16 |
| 189 | `CHU_UI_LinkedVERSE_Select_musicbox_cover.dds` | `512×512` | `DXT5` | 1 | 262,272 | 3 | 23 | 23 |
| 190 | `CHU_UI_LinkedVERSE_Select_musicbox_cover_glitch.dds` | `256×256` | `DXT1` | 1 | 32,896 | 4 | 13 | 17 |
| 191 | `CHU_UI_LinkedVERSE_Select_musicbox_noise_eff.dds` | `32×512` | `DXT1` | 1 | 8,320 | 3 | 6 | 6 |
| 192 | `CHU_UI_LinkedVERSE_ver_01.dds` | `868×904` | `DXT5` | 1 | 784,800 | 1 | 100 | 100 |
| 193 | `CHU_UI_LinkedVERSE_ver_02.dds` | `432×452` | `DXT5` | 1 | 195,392 | 1 | 20 | 20 |
| 194 | `CHU_UI_ListSelect_Common_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 15 | 56 | 61 |
| 195 | `CHU_UI_ListSelect_Map_Detail_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 58 | 58 |
| 196 | `CHU_UI_ListSelect_Map_Detail_hide_alert_cut_line.dds` | `30×28` | `DXT5` | 1 | 1,024 | 1 | 3 | 3 |
| 197 | `CHU_UI_ListSelect_Map_Detail_hide_alert_Tip.dds` | `104×94` | `DXT5` | 1 | 10,112 | 1 | 3 | 3 |
| 198 | `CHU_UI_ListSelect_Map_Detail_hide_chain_Tip.dds` | `60×126` | `DXT5` | 1 | 7,808 | 1 | 12 | 12 |
| 199 | `CHU_UI_ListSelect_Map_Dialog_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 14 | 14 |
| 200 | `CHU_UI_ListSelect_Map_Dialog_hidecove.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 201 | `CHU_UI_ListSelect_Map_TabBox_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 4 | 4 |
| 202 | `CHU_UI_ListSelect_Skill_Common_00.dds` | `512×1024` | `DXT5` | 1 | 524,416 | 2 | 22 | 22 |
| 203 | `CHU_UI_ListSelect_Ticket_Common_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 4 | 33 | 41 |
| 204 | `CHU_UI_ListSelect_Ticket_Detail_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 9 | 9 |
| 205 | `CHU_UI_ListSelect_Ticket_Dialog_00.dds` | `64×64` | `DXT5` | 1 | 4,224 | 1 | 10 | 10 |
| 206 | `CHU_UI_LMateGarden_Dialog_info.dds` | `1152×648` | `DXT5` | 1 | 746,624 | 1 | 1 | 1 |
| 207 | `CHU_UI_LoginBonus_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 32 | 32 |
| 208 | `CHU_UI_LVRS_playing.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 8 | 8 |
| 209 | `CHU_UI_LVRS_Playing_action_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 27 | 27 |
| 210 | `CHU_UI_LVRS_Playing_action_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 27 | 27 |
| 211 | `CHU_UI_LVRS_Playing_action_02.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 14 | 14 |
| 212 | `CHU_UI_map_dummy_00_v10.dds` | `1220×680` | `DXT5` | 1 | 829,728 | 3 | 2 | 4 |
| 213 | `CHU_UI_MapData_00_v11.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 99 | 99 |
| 214 | `CHU_UI_MapIcon_dummy.dds` | `256×256` | `DXT5` | 1 | 65,664 | 24 | 3 | 3 |
| 215 | `CHU_UI_Mate_dummy.dds` | `400×256` | `DXT5` | 1 | 102,528 | 24 | 1 | 1 |
| 216 | `CHU_UI_MateGarden_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 74 | 74 |
| 217 | `CHU_UI_MateGarden_01.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 28 | 28 |
| 218 | `CHU_UI_MateGarden_02.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 10 | 10 |
| 219 | `CHU_UI_MateGarden_bg_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 1 | 1 |
| 220 | `CHU_UI_MateGarden_bg_01.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 23 | 23 |
| 221 | `CHU_UI_MateGarden_bg_02.dds` | `208×16` | `DXT5` | 1 | 3,456 | 1 | 3 | 3 |
| 222 | `CHU_UI_MateGarden_count_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 23 | 23 |
| 223 | `CHU_UI_MateGarden_count_01.dds` | `100×190` | `DXT5` | 1 | 19,328 | 3 | 2 | 4 |
| 224 | `CHU_UI_MateGarden_count_02.dds` | `12×12` | `DXT5` | 1 | 272 | 1 | 1 | 1 |
| 225 | `CHU_UI_MateGarden_count_line_00.dds` | `140×140` | `DXT5` | 1 | 19,728 | 1 | 1 | 1 |
| 226 | `CHU_UI_MateGarden_emote_mask_00.dds` | `1080×1080` | `DXT1` | 1 | 583,328 | 1 | 1 | 1 |
| 227 | `CHU_UI_MateGarden_rank_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 28 | 28 |
| 228 | `CHU_UI_MateGarden_Transition_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 75 | 75 |
| 229 | `CHU_UI_MateGarden_Transition_01.dds` | `2048×512` | `DXT5` | 1 | 1,048,704 | 1 | 1 | 1 |
| 230 | `CHU_UI_MateGarden_yell_eff_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 13 | 13 |
| 231 | `CHU_UI_MateGarden_yell_eff_01.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 1 | 10 | 10 |
| 232 | `CHU_UI_Mission_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 75 | 75 |
| 233 | `CHU_UI_Mission_Box_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 39 | 39 |
| 234 | `CHU_UI_Movie_common_dummy.dds` | `1920×1080` | `DXT5` | 1 | 2,073,728 | 1 | 1 | 1 |
| 235 | `CHU_UI_Movie_dummy.dds` | `720×408` | `DXT5` | 1 | 293,888 | 2 | 1 | 2 |
| 236 | `CHU_UI_NameEntry_00_v11.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 32 | 32 |
| 237 | `CHU_UI_NamePlate_dummy.dds` | `576×228` | `DXT5` | 1 | 131,456 | 25 | 1 | 1 |
| 238 | `CHU_UI_OnlineMatching_AvatarGauge_00.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 93 | 93 |
| 239 | `CHU_UI_OnlineMatching_AvatarGauge_00_back.dds` | `964×272` | `DXT5` | 1 | 262,336 | 1 | 4 | 4 |
| 240 | `CHU_UI_OnlineMatching_Dialog_00_back.dds` | `964×272` | `DXT5` | 1 | 262,336 | 3 | 1 | 1 |
| 241 | `CHU_UI_OnlineMatching_InfoNext_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 41 | 41 |
| 242 | `CHU_UI_OnlineMatching_LV_00.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 3 | 65 | 65 |
| 243 | `CHU_UI_OnlineMatching_LV_Mask.dds` | `48×80` | `DXT5` | 1 | 3,968 | 11 | 6 | 6 |
| 244 | `CHU_UI_OnlineMatching_MidtermResult_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 10 | 10 |
| 245 | `CHU_UI_OnlineMatching_PlayReward_00_DXT5.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 4 | 38 | 38 |
| 246 | `CHU_UI_OnlineMatching_RankBoard_00_ num.dds` | `512×512` | `DXT5` | 1 | 262,272 | 4 | 11 | 11 |
| 247 | `CHU_UI_OnlineMatching_RankBoard_00_DXT5.dds` | `2048×2048` | `DXT5` | 1 | 4,194,432 | 3 | 118 | 118 |
| 248 | `CHU_UI_OnlineMatching_RankBoard_00_fireNum.dds` | `512×512` | `DXT5` | 1 | 262,272 | 3 | 11 | 11 |
| 249 | `CHU_UI_OnlineMatching_RankBoard_00_GaugeBorder.dds` | `128×128` | `DXT5` | 1 | 16,512 | 3 | 6 | 6 |
| 250 | `CHU_UI_OnlineMatching_RankDialog_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 17 | 17 |
| 251 | `CHU_UI_OnlineMatching_Ranking_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 117 | 117 |
| 252 | `CHU_UI_OnlineMatching_Ranking_event_banner.dds` | `730×140` | `DXT5` | 1 | 102,608 | 2 | 1 | 1 |
| 253 | `CHU_UI_OnlineMatching_Ranking_NUM_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 2 | 36 | 36 |
| 254 | `CHU_UI_OnlineMatching_Result_00.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 2 | 89 | 89 |
| 255 | `CHU_UI_OnlineMatching_Result_00_Confetti_s.dds` | `636×412` | `DXT5` | 1 | 262,160 | 2 | 40 | 40 |
| 256 | `CHU_UI_OnlineMatching_Result_00_score_NUM.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 40 | 40 |
| 257 | `CHU_UI_OnlineMatching_Result_01.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 27 | 27 |
| 258 | `CHU_UI_OnlineMatching_Result_01_bias.dds` | `128×128` | `DXT5` | 1 | 16,512 | 3 | 3 | 3 |
| 259 | `CHU_UI_OnlineMatching_title_grade_L_00.dds` | `1292×2048` | `DXT5` | 1 | 2,646,144 | 7 | 50 | 50 |
| 260 | `CHU_UI_OnlineMatching_title_grade_S_00.dds` | `652×1024` | `DXT5` | 1 | 667,776 | 7 | 50 | 50 |
| 261 | `CHU_UI_OnlineMatching_VS_00.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 3 | 114 | 114 |
| 262 | `CHU_UI_pattern_00_v10.dds` | `70×128` | `DXT5` | 1 | 9,344 | 2 | 6 | 7 |
| 263 | `CHU_UI_pattern_00_v240.dds` | `32×6` | `DXT5` | 1 | 384 | 1 | 1 | 1 |
| 264 | `CHU_UI_pattern_02_v10.dds` | `4×4` | `DXT5` | 1 | 144 | 2 | 2 | 3 |
| 265 | `CHU_UI_pattern_03_v10.dds` | `50×50` | `DXT5` | 1 | 2,832 | 1 | 4 | 4 |
| 266 | `CHU_UI_pattern_04_v10.dds` | `3×3` | `DXT5` | 1 | 144 | 1 | 2 | 2 |
| 267 | `CHU_UI_pattern_09_v10.dds` | `80×80` | `DXT5` | 1 | 6,528 | 2 | 5 | 7 |
| 268 | `CHU_UI_pattern_10_v16.dds` | `4×4` | `DXT5` | 1 | 144 | 9 | 3 | 7 |
| 269 | `CHU_UI_pattern_12.dds` | `96×96` | `DXT5` | 1 | 9,344 | 5 | 4 | 12 |
| 270 | `CHU_UI_penguin_00_v11.dds` | `512×228` | `DXT5` | 1 | 116,864 | 2 | 39 | 50 |
| 271 | `CHU_UI_PlayerData_dummy_00.dds` | `576×228` | `DXT5` | 1 | 131,456 | 1 | 1 | 1 |
| 272 | `CHU_UI_Playing_00_LV_dna.dds` | `1536×796` | `DXT5` | 1 | 1,222,784 | 1 | 60 | 60 |
| 273 | `CHU_UI_playing_00_UnlockChallenge_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 32 | 32 |
| 274 | `CHU_UI_playing_00_v11.dds` | `2048×1368` | `DXT5` | 1 | 2,801,792 | 2 | 144 | 144 |
| 275 | `CHU_UI_Playing_01_v10_01.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 30 | 30 |
| 276 | `CHU_UI_Playing_01_v16_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 12 | 12 |
| 277 | `CHU_UI_Playing_02_v11.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 88 | 95 |
| 278 | `CHU_UI_Playing_info_LVRS.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 17 | 17 |
| 279 | `CHU_UI_Playing_MatchingPlayerData_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 67 | 67 |
| 280 | `CHU_UI_Playing_MatchingPlayerData_Lite.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 64 | 64 |
| 281 | `CHU_UI_Playing_MatchingPlayerData_Lite_LV.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 69 | 69 |
| 282 | `CHU_UI_Playing_MatchingPlayerData_LV_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 2 | 14 | 14 |
| 283 | `CHU_UI_quest_00_v12.dds` | `800×512` | `DXT5` | 1 | 409,728 | 3 | 34 | 36 |
| 284 | `CHU_UI_Result_00_v16.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 9 | 9 |
| 285 | `CHU_UI_Result_01_v16.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 201 | 201 |
| 286 | `CHU_UI_Result_01_v16_02.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 9 | 9 |
| 287 | `CHU_UI_Result_05.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 13 | 13 |
| 288 | `CHU_UI_result_map_00_v11.dds` | `1364×1088` | `DXT5` | 1 | 1,484,160 | 3 | 69 | 69 |
| 289 | `CHU_UI_Result_pat.dds` | `42×42` | `DXT5` | 1 | 2,064 | 1 | 4 | 4 |
| 290 | `CHU_UI_Result_Rank_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 51 | 51 |
| 291 | `CHU_UI_Result_score_00.dds` | `1024×256` | `DXT5` | 1 | 262,272 | 2 | 7 | 7 |
| 292 | `CHU_UI_Result_score_batch.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 11 | 11 |
| 293 | `CHU_UI_Result_score_NUM_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 3 | 229 | 232 |
| 294 | `CHU_UI_Result_score_NUM_01.dds` | `1024×640` | `DXT5` | 1 | 655,488 | 1 | 55 | 55 |
| 295 | `CHU_UI_Result_score_NUM_01_v250.dds` | `1024×640` | `DXT5` | 1 | 655,488 | 2 | 55 | 55 |
| 296 | `CHU_UI_RewardData_00_v11.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 21 | 29 | 46 |
| 297 | `CHU_UI_rights_dummy.dds` | `512×48` | `DXT5` | 1 | 24,704 | 1 | 1 | 1 |
| 298 | `CHU_UI_select_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 87 | 92 |
| 299 | `CHU_UI_Select_characterbox_00.dds` | `512×128` | `DXT5` | 1 | 65,664 | 1 | 4 | 4 |
| 300 | `CHU_UI_Select_CourseBox_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 4 | 4 |
| 301 | `CHU_UI_Select_favoritebox_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 43 | 43 |
| 302 | `CHU_UI_select_genre_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 2 | 22 | 22 |
| 303 | `CHU_UI_select_genre_badge_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 2 | 18 | 18 |
| 304 | `CHU_UI_Select_headphonebox_00.dds` | `512×768` | `DXT5` | 1 | 393,344 | 1 | 5 | 5 |
| 305 | `CHU_UI_Select_LinkedVERSEbox_00.dds` | `512×1024` | `DXT5` | 1 | 524,416 | 1 | 27 | 27 |
| 306 | `CHU_UI_Select_localmatchingbox_00.dds` | `2048×1180` | `DXT5` | 1 | 2,416,768 | 1 | 27 | 27 |
| 307 | `CHU_UI_Select_musicbox_00.dds` | `512×1024` | `DXT5` | 1 | 524,416 | 3 | 75 | 75 |
| 308 | `CHU_UI_Select_OnlineMatchingBox_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 309 | `CHU_UI_Select_optionbox_00.dds` | `2560×2048` | `DXT5` | 1 | 5,243,008 | 1 | 178 | 213 |
| 310 | `CHU_UI_Select_recommendbox_00.dds` | `2048×1024` | `DXT5` | 1 | 2,097,280 | 1 | 8 | 8 |
| 311 | `CHU_UI_Select_skillbox_00.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 2 | 6 | 6 |
| 312 | `CHU_UI_Select_skillboxbase_00.dds` | `512×644` | `DXT5` | 1 | 329,856 | 2 | 3 | 3 |
| 313 | `CHU_UI_select_tag_base_v11.dds` | `964×664` | `DXT5` | 1 | 640,224 | 2 | 24 | 24 |
| 314 | `CHU_UI_SkillData_00.dds` | `1024×2048` | `DXT5` | 1 | 2,097,280 | 31 | 70 | 70 |
| 315 | `CHU_UI_SkillData_01.dds` | `512×1024` | `DXT5` | 1 | 524,416 | 31 | 17 | 17 |
| 316 | `CHU_UI_Sort_00_v12.dds` | `1320×512` | `DXT5` | 1 | 675,968 | 1 | 25 | 25 |
| 317 | `CHU_UI_Stage_dummy.dds` | `960×450` | `DXT5` | 1 | 434,048 | 24 | 1 | 1 |
| 318 | `CHU_UI_support_info_00_v10.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 13 | 13 |
| 319 | `CHU_UI_support_info_01_v10.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 27 | 27 |
| 320 | `CHU_UI_support_info_02_v10.dds` | `256×512` | `DXT5` | 1 | 131,200 | 2 | 8 | 16 |
| 321 | `CHU_UI_Systemvoice_dummy.dds` | `400×256` | `DXT5` | 1 | 102,528 | 24 | 1 | 1 |
| 322 | `CHU_UI_TeamEmblem_00_v14.dds` | `512×800` | `DXT5` | 1 | 409,728 | 7 | 17 | 17 |
| 323 | `CHU_UI_TeamEmblem_01_v14.dds` | `800×1024` | `DXT5` | 1 | 819,328 | 1 | 8 | 8 |
| 324 | `CHU_UI_TestMode_00_v10.dds` | `64×64` | `DXT5` | 1 | 4,224 | 1 | 1 | 1 |
| 325 | `CHU_UI_Time_00_v10.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 29 | 29 |
| 326 | `CHU_UI_Time_title_00_v11.dds` | `1432×798` | `DXT5` | 1 | 1,145,728 | 1 | 17 | 17 |
| 327 | `CHU_UI_tips_dialog_txt_00_v10.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 31 | 31 |
| 328 | `CHU_UI_title_rank_00_v10.dds` | `768×1024` | `DXT5` | 1 | 786,560 | 1 | 13 | 13 |
| 329 | `CHU_UI_title_rank_01_v10.dds` | `384×512` | `DXT5` | 1 | 196,736 | 1 | 14 | 14 |
| 330 | `CHU_UI_title_rank_02.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 6 | 6 |
| 331 | `CHU_UI_title_rank_03.dds` | `384×256` | `DXT5` | 1 | 98,432 | 1 | 6 | 6 |
| 332 | `CHU_UI_title_rank_effect_00.dds` | `608×40` | `DXT5` | 1 | 24,448 | 1 | 2 | 2 |
| 333 | `CHU_UI_title_rank_effect_01.dds` | `128×32` | `DXT5` | 1 | 4,224 | 1 | 3 | 3 |
| 334 | `CHU_UI_title_rank_effect_02.dds` | `256×256` | `DXT5` | 1 | 65,664 | 1 | 5 | 5 |
| 335 | `CHU_UI_TotalResult_00_v11.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 108 | 108 |
| 336 | `CHU_UI_TotalResult_OM_PlayReward_DXT5.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 56 | 56 |
| 337 | `CHU_UI_TournamentMode_00_v14.dds` | `256×256` | `DXT5` | 1 | 65,664 | 1 | 27 | 27 |
| 338 | `CHU_UI_TournamentMode_01_v14.dds` | `128×64` | `DXT5` | 1 | 8,320 | 1 | 2 | 2 |
| 339 | `CHU_UI_Transition_v250.dds` | `512×120` | `DXT5` | 1 | 61,568 | 1 | 2 | 2 |
| 340 | `CHU_UI_Trophy_dummy.dds` | `608×148` | `DXT5` | 1 | 90,112 | 1 | 3 | 3 |
| 341 | `CHU_UI_tutorial_00_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 103 | 103 |
| 342 | `CHU_UI_tutorial_01_v10.dds` | `1024×1412` | `DXT5` | 1 | 1,446,016 | 1 | 52 | 52 |
| 343 | `CHU_UI_tutorial_02_v10.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 25 | 25 |
| 344 | `CHU_UI_tutorial_03_v10.dds` | `1024×1248` | `DXT5` | 1 | 1,278,080 | 1 | 22 | 22 |
| 345 | `CHU_UI_UnlockChallenge_Data_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 2 | 64 | 64 |
| 346 | `CHU_UI_UnlockChallenge_dialog_00.dds` | `512×512` | `DXT5` | 1 | 262,272 | 1 | 15 | 15 |
| 347 | `CHU_UI_UnlockChallenge_penguin_body.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 348 | `CHU_UI_UnlockChallenge_penguin_parts.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 24 | 24 |
| 349 | `CHU_UI_UnlockChallenge_playing.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 6 | 6 |
| 350 | `CHU_UI_UnlockChallenge_shutter.dds` | `1920×1080` | `DXT5` | 1 | 2,073,728 | 1 | 1 | 1 |
| 351 | `CHU_UI_UnLockChallenge_txt.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 12 | 12 |
| 352 | `CHU_UI_Userbox_00_random_info.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 2 | 2 |
| 353 | `CHU_UI_Userbox_00_v11.dds` | `1024×1024` | `DXT5` | 1 | 1,048,704 | 1 | 49 | 49 |
| 354 | `CHU_UI_Userbox_MateGarden_00.dds` | `512×256` | `DXT5` | 1 | 131,200 | 1 | 12 | 12 |
| 355 | `CHU_UI_Userbox_MateGarden_panell.dds` | `60×60` | `DXT5` | 1 | 3,728 | 1 | 2 | 2 |
| 356 | `CHU_UI_Userbox_TabBox_00.dds` | `1024×512` | `DXT5` | 1 | 524,416 | 1 | 3 | 3 |
| 357 | `Qr_code_dummy.dds` | `200×200` | `DXT5` | 1 | 40,128 | 1 | 1 | 1 |
| 358 | `UI_OnlineMatching_MidtermResult_Dot.dds` | `12×12` | `DXT5` | 1 | 272 | 1 | 2 | 2 |
| 359 | `UI_TotalResult_OM_PlayReward_PAT_00.dds` | `128×128` | `DXT5` | 1 | 16,512 | 1 | 2 | 2 |
| **360*** | `testMode/CHU_UI_TestMode_00_v10.dds` *(extra outside `texture/`)* | `64×64` | `DXT1` | 1 | 2,176 | *(local)* | — | — |
| **Total** | **359 `texture/*.dds` (+1 `testMode/*.dds`)** | — | **353 DXT5, 5 DXT1, 1 A8R8G8B8** | — | **304,760,176 (+2,176)** | — | — | — |
