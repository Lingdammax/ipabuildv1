# ChuniPort Core SDK — Arcade Gameplay Graphics Containers (`.svo`, `.afb`, `.uvc`) & `chuni-arcade-gfx` Specification (`v1.0`)

> **Status**: Frozen Executable Engineering Specification (100% Empirically Verified)  
> **Target Crate**: `crates/chuni-arcade-gfx` (consumed by `crates/chuni-ffi` `chuni_media_decode_image` & `crates/chuni-pack`)  
> **Dependencies**: `chuni-types`, `chuni-media-img`, `encoding_rs`, `serde`, `serde_json`, `image`, `rayon`, `walkdir`  
> **Clean-Room Invariant**: Derived 100% from read-only inspection of unencrypted asset data under `E:/Game/mate/data/{svo,acroarts,uvc,dds}` and `E:/Game/mate/data/A000/stage/`. Zero inspection, execution, or linking of any binary under `E:/Game/mate/bin/`.

---

## 1. Empirical Corpus Verification Baseline

Every binary offset, stride, magic tag, DDS length calculation, VBO format, and UV keyframe formula in this specification has been empirically verified with **0 parse errors and 0 byte-length mismatches** across 100% of the local arcade data corpus:

| Container / Directory | File Count | Magic (`LE`) | Embedded Payloads Verified | DDS Pixel Format Breakdown | Parse / Size Mismatches |
| :--- | :---: | :---: | :--- | :--- | :---: |
| `data/svo/*.svo` | **457 / 457** | `b"AVTS"` (`0x53545641`) | `457` `YABX` (`stevia::Database`), **`760` `DDS ` textures**, `489` `VBO`s, `457` `IBO`s | `309` `A8R8G8B8`, `176` `DXT1`, `146` `DXT5`, `129` `R8G8B8` | **0** (`100%` exact match vs raw `DDS ` scan & DDS header math) |
| `data/acroarts/*.afb` (`63`) + `data/A000/stage/*/*.afb` (`230`) | **293 / 293** | `b"FILS"` (`0x534C4946`) | `293` `AFNC` effect graphs + `293` `AFRC` resource packs -> `1,530` sub-files (**`727` direct `.dds`**, **`665` embedded `.svo`** containing **`1,198` inner `.dds`**, **`138` embedded `.uvc`**) = **`1,925` total `DDS ` textures** | Direct (`727`): `312` `DXT5`, `269` `DXT1`, `107` `R8G8B8`, `39` `A8R8G8B8`<br>Inner SVO (`1,198`): `942` `DXT1`, `127` `DXT5`, `99` `R8G8B8`, `29` `A8R8G8B8`, `1` `DXT3` | **0** (`100%` exact match vs raw `DDS ` scan & DDS header math) |
| `data/uvc/*.uvc` (`8`) + `.afb`-embedded `.uvc` (`138`) | **146 / 146** | `b"CVU\x00"` (`0x00555643`) | `146` `YABX` (`uva::AnimDatabase` / `HMA0`), `146` string tables, `42` `UvOffsetAnimation` tables (**`83` UV curve tracks**), `91` Hermite `f32` streams, `132` Hermite `snorm16` streams, `8` dense `f32` streams, `3` dense `snorm16` streams | N/A (UV / transform animation & glyph slice tables) | **0** |
| `data/dds/*.dds` | **16 / 16** | `b"DDS "` (`0x20534444`) | `16` standalone hold/slide/air-hold ribbon & joint textures | `9` `A8R8G8B8`, `5` `DXT1`, `2` `DXT5` | **0** |

> **Total Verified DDS Textures**: `760 + 727 + 1,198 + 16 = 2,701` DDS payloads. Every pixel format (`A8R8G8B8`, `R8G8B8`, `DXT1`, `DXT3`, `DXT5`) is already decoded natively in pure safe Rust (`#![forbid(unsafe_code)]`) by `chuni_media_img::decode_dds_bytes`.

---

## 2. Exact Binary Wire Formats & Safe Extraction Algorithms

All multi-byte integers and IEEE-754 floats across `.svo`, `.afb`, `.uvc`, and `.dds` are **Little-Endian (`LE`)**.

### 2.1 `.svo` Container Format (`AVTS` — SEGA Stevia 3D Object Archive)

#### 2.1.1 File Header (`0x0000 .. 0x0080`, 128 Bytes)
```text
Offset  Size  Type       Field         Description / Invariant
------  ----  ---------  ------------  -----------------------------------------------------------
0x0000     4  [u8; 4]    magic         MUST equal b"AVTS" (0x41, 0x56, 0x54, 0x53)
0x0004     4  u32        entry_count   Number of 1024-byte directory entries (1..=64 in corpus)
0x0008   120  [u8; 120]  reserved      All zeros (0x00) across all 457 files
```

#### 2.1.2 Fixed-Stride Directory Table (`0x0080 .. 0x0080 + entry_count * 0x0400`)
Immediately at offset `0x0080`, `entry_count` consecutive **1024-byte (`0x400`)** records appear. For entry `i` (`0 <= i < entry_count`) at `base = 0x80 + i * 0x400`:

```text
Offset      Size  Type       Field        Description / Invariant
----------  ----  ---------  -----------  --------------------------------------------------------
base+0x000   512  [u8; 512]  raw_name     NUL-terminated ASCII/Shift-JIS string, zero-padded.
                                          Prefixed with "__HndToSvo__" in 100% of arcade files.
base+0x200     4  u32        entry_type   0 = YABX (stevia::Database reflection metadata)
                                          1 = DDS  (Embedded DirectDraw Surface texture, b"DDS ")
                                          2 = VBO  (Raw vertex buffer; format suffix in raw_name)
                                          3 = IBO  (Raw u16 triangle-strip index buffer)
base+0x204     4  u32        entry_index  Equals `i as u32` across all 457 files
base+0x208     4  u32        data_size    Exact byte length of payload (unpadded)
base+0x20C     4  u32        data_offset  Absolute file byte offset of payload (128-byte aligned)
base+0x210   496  [u8; 496]  reserved     All zeros (0x00) across all 457 files
```

- **Name Normalization Rule (`normalize_svo_entry_name`)**:
  1. Slice `raw_name` up to the first `0x00` byte and decode UTF-8 (fallback `SHIFT_JIS`).
  2. Strip leading `"__HndToSvo__"` if present (e.g. `"__HndToSvo__chu_notes_tap_01_v110.dds"` -> `"chu_notes_tap_01_v110.dds"`).
  3. Store both `clean_name` (with extension) and `stem` (without `.dds` / `.VBO` / `.IBO`, ASCII lowercased for case-insensitive lookup).

#### 2.1.3 Embedded 3D Mesh Buffers (`VBO` & `IBO`) & 3D AIR Chevron Rasterization
Across all `457` `.svo` files (`489` `VBO` entries and `457` `IBO` entries), the `VBO` vertex stride is uniquely determined by the double-underscore suffix at the end of `raw_name`:

| VBO Name Suffix | Count | Vertex Stride | Exact Binary Vertex Layout (`LE`) |
| :--- | :---: | :---: | :--- |
| `PNCT_0000.VBO` | `399` | **28 B** | `pos: [f32; 3]` (`0..12`), `normal_biased_u8: [u8; 4]` (`12..16`, `(b as f32 - 128.0)/127.0`), `color_rgba: [u8; 4]` (`16..20`, `[R, G, B, A]`), `uv0: [f32; 2]` (`20..28`) |
| `PNT_0000.VBO` | `57` | **24 B** | `pos: [f32; 3]` (`0..12`), `normal_biased_u8: [u8; 4]` (`12..16`), `uv0: [f32; 2]` (`16..24`) (implicit `color_rgba = [255, 255, 255, 255]`) |
| `PNCTT_0000.VBO` | `32` | **36 B** | `pos: [f32; 3]` (`0..12`), `normal_biased_u8: [u8; 4]` (`12..16`), `color_rgba: [u8; 4]` (`16..20`), `uv0: [f32; 2]` (`20..28`), `uv1: [f32; 2]` (`28..36`) |
| `PNC_0000.VBO` | `1` | **20 B** | `pos: [f32; 3]` (`0..12`), `normal_biased_u8: [u8; 4]` (`12..16`), `color_rgba: [u8; 4]` (`16..20`) (`ntt_airarch_bar.svo`, untextured vertex-colored arch bar) |

- **`IBO` (`entry_type == 3`)**: Packed `u16` (`LE`) **triangle strip** (`len % 2 == 0`). Consecutive triplets `(ibo[k], ibo[k+1], ibo[k+2])` where all three indices are distinct form valid triangles; duplicate indices (`i0 == i1 || i1 == i2 || i0 == i2`) are standard degenerate strip-restart connectors separating front/back shells.
- **CRITICAL ARCHITECTURAL NOTE FOR 3D AIR ARROWS (`ntt_airup_*`, `ntt_airuptilt_*`, `ntt_airdw_*`, `ntt_airdwtilt_*`)**:
  - In CHUNITHM's `.svo` AIR arrow models, `ntt_airup_00.dds` (`256×256`) is a **flat horizontal gradient bar** (`x=30..226, y=3..186`), NOT a pre-drawn chevron! The iconic 3D upward, downward, and diagonal left/right chevron arrow silhouette is produced by **UV shearing on the 3D `PNCT` mesh** (e.g., center spine `x=0` has `v = 0.755..0.005` while outer edges `x=±5.5` have `v = 0.596..-0.154`, with vertex alpha `0xF2 -> 0x33` fading the tail, and diagonal `tilt` shifting upper vertices along `+X` with `-X` mirror used for left-tilt).
  - Therefore, `SvoArchive::rasterize_mesh_sprite(&self, opts: &SvoMeshRenderOpts) -> ChuniResult<DecodedRgba>` MUST implement the deterministic pure-Rust software triangle-strip rasterizer (Section 2.4) so `sprite://arcade/note/air_up`, `air_down`, `air_up_left`, `air_up_right`, `air_down_left`, `air_down_right` (and pre-baked PNGs in `extracted_ui_kit/notes/`) yield authentic chevron arrow sprites rather than flat rectangles!

#### 2.1.4 Safe DDS Payload Boundary & Byte-Length Calculator (`calc_dds_byte_len`)
To validate directory `data_size` AND support safe zero-trust boundary calculation whenever scanning or slicing an embedded `DDS ` buffer at `buf[off..]`:

1. Verify `off + 128 <= buf.len()` and `&buf[off..off+4] == b"DDS "`.
2. Read `DDS_HEADER` (`buf[off+4 .. off+128]`):
   - `dw_size = u32_le(off + 4)` -> MUST equal `124`.
   - `dw_flags = u32_le(off + 8)`
   - `height = u32_le(off + 12)`, `width = u32_le(off + 16)` -> MUST be `1..=32768`.
   - `depth = u32_le(off + 24)`, `mip_map_count = u32_le(off + 28)`.
   - `pf_size = u32_le(off + 76)` (`32`), `pf_flags = u32_le(off + 80)`, `fourcc = &buf[off+84 .. off+88]`, `rgb_bit_count = u32_le(off + 88)`.
   - `caps2 = u32_le(off + 112)`.
3. Determine header size, compression mode `(is_block, block_bytes, bits_per_pixel)`, and `array_size`:
   - If `(pf_flags & 0x4) != 0 && fourcc == b"DX10"`:
     - Verify `off + 148 <= buf.len()`; `hdr_len = 148`.
     - `dxgi_format = u32_le(off + 128)`, `array_size = u32_le(off + 140).max(1)`.
     - `dxgi_format` mapping:
       - `70..=72` (`BC1`) | `79..=81` (`BC4`) -> `(true, 8, 0)`
       - `73..=78` (`BC2`/`BC3`) | `82..=84` (`BC5`) | `94..=99` (`BC6H`/`BC7`) -> `(true, 16, 0)`
       - `9..=14` (`RGBA16`) -> `(false, 0, 64)`
       - `24..=32` | `87..=93` (`RGBA8`/`BGRA8`/`R10G10B10A2`) -> `(false, 0, 32)`
       - `48..=59` | `85..=86` | `115` (`RG8`/`B5G6R5`/`B5G5R5A1`/`B4G4R4A4`/`R16`) -> `(false, 0, 16)`
       - `60..=65` (`R8`/`A8`) -> `(false, 0, 8)`
   - Else if `(pf_flags & 0x4) != 0`: (`hdr_len = 128`, `array_size = 1`)
     - `b"DXT1"` | `b"ATI1"` | `b"BC4U"` | `b"BC4S"` -> `(true, 8, 0)`
     - `b"DXT2"` | `b"DXT3"` | `b"DXT4"` | `b"DXT5"` | `b"ATI2"` | `b"BC5U"` | `b"BC5S"` -> `(true, 16, 0)`
     - `[36, 0, 0, 0]` (`D3DFMT_A16B16G16R16`) -> `(false, 0, 64)`
   - Else (uncompressed DX9 bitmask/luminance/alpha, `hdr_len = 128`, `array_size = 1`):
     - Require `rgb_bit_count` in `{8, 16, 24, 32}`; `(false, 0, rgb_bit_count)`.
4. Determine cubemap `faces`:
   - If `(caps2 & 0x0200) != 0` (`DDSCAPS2_CUBEMAP`): `let mask = (caps2 >> 10) & 0x3F; faces = if mask > 0 { mask.count_ones() } else { 6 };` else `faces = 1`.
5. Sum mipmap chain byte length (`levels = if mip_map_count > 0 { mip_map_count } else { 1 }`):
   ```rust
   let mut cw = width.max(1);
   let mut ch = height.max(1);
   let mut cd = if (dw_flags & 0x0080_0000) != 0 && depth > 0 { depth } else { 1 };
   let mut chain_bytes: usize = 0;
   for _ in 0..levels {
       let level_bytes = if is_block {
           let bw = (cw as usize).div_ceil(4).max(1);
           let bh = (ch as usize).div_ceil(4).max(1);
           bw * bh * block_bytes * (cd as usize)
       } else {
           let row_bytes = ((cw as usize) * (bpp as usize)).div_ceil(8);
           row_bytes * (ch as usize) * (cd as usize)
       };
       chain_bytes = chain_bytes.checked_add(level_bytes).ok_or(...)?;
       cw = (cw >> 1).max(1);
       ch = (ch >> 1).max(1);
       cd = (cd >> 1).max(1);
   }
   let total_dds_len = hdr_len + chain_bytes * (faces as usize) * (array_size as usize);
   ```
   - **Empirical Result**: `total_dds_len == entry.data_size` holds with **0 discrepancies across all 2,701 DDS textures** in `.svo`, `.afb`, and `data/dds/`. If a modded container ever has `total_dds_len <= available_slice`, slice `buf[off .. off + total_dds_len]`.

---

### 2.2 `.afb` Container Format (`FILS` -> `FILE` -> `AFNC` + `AFRC`)

SEGA AcroArts `.afb` files are hierarchical 32-byte-aligned chunk containers wrapping an effect scene graph (`AFNC`) and a typed resource bundle (`AFRC`) that recursively embeds `.dds` (`DDS `), `.svo` (`AVTS`), and `.uvc` (`CVU\x00`) files.

#### 2.2.1 Outer `FILS` Header (`0x0000 .. 0x0040`, 64 Bytes)
```text
Offset  Size  Type      Field           Description / Invariant
------  ----  --------  --------------  ----------------------------------------------------------
0x0000     4  [u8; 4]   magic           MUST equal b"FILS" (0x46, 0x49, 0x4C, 0x53)
0x0004     4  u32       body_size       Total byte size of all `FILE` chunks combined
0x0008     4  u32       hdr_size        Outer header size = 0x40 (64)
0x000C     8  [u8; 8]   reserved0       0
0x0014     4  u32       first_file_off  Byte offset of first `FILE` chunk (= 0x40)
0x0018     4  u32       tail_chunk_off  Byte offset of trailing `FLNM` chunk (= hdr_size + body_size)
0x001C     4  u32       reserved1       0
0x0020     4  u32       file_count      Number of `FILE` chunks (= 2 across all 293 .afb files)
0x0024     4  i32       sentinel        -1 (0xFFFF_FFFF)
0x0028     4  u32       file_hdr_size   0x20 (32)
0x002C    20  [u8; 20]  reserved2       0
```

#### 2.2.2 `FILE` Sub-Chunk Wrapper (`0x20` Bytes) & Tail Chunks (`FLNM`, `EOFC`)
Starting at `cur = first_file_off` (`0x40`), iterate `file_count` times:
```text
Offset    Size  Type      Field      Description / Invariant
--------  ----  --------  ---------  -------------------------------------------------------------
cur+0x00     4  [u8; 4]   magic      MUST equal b"FILE"
cur+0x04     4  u32       body_size  Inner chunk byte length
cur+0x08     4  u32       hdr_size   0x20 (32); inner chunk starts at `in_off = cur + hdr_size`
cur+0x0C    12  [u8; 12]  reserved   0
cur+0x18     4  u32       step_size  Advance offset to next chunk (`cur += step_size`; 32B aligned)
cur+0x1C     4  u32       reserved2  0
```
At `cur == tail_chunk_off`, optional 32-byte-header tail chunks `b"FLNM"` (filename metadata, `step_size = 0x40`) and `b"EOFC"` (end-of-file marker, `body_size = 0, hdr_size = 0x20`) conclude at `cur == file_len`.

#### 2.2.3 Inner Chunks (`AFNC` & `AFRC`)
Each `FILE` chunk wraps an inner chunk at `in_off = cur + file_hdr_size` whose first 32 bytes share the standard AcroArts chunk header (`tag: [u8; 4]`, `inner_body_size: u32`, `inner_hdr_size: u32 = 0x20`, `20` zero bytes):

1. **`b"AFNC"` (`FILE[0]`)**: AcroArts Function / Effect Node Graph (`u32_le(in_off + 0x20) == 0x77ED_9BB9`, `version = u32_le(in_off + 0x24) == 0x30`). Retain byte range `(in_off, inner_hdr_size + inner_body_size)` as metadata slice.
2. **`b"AFRC"` (`FILE[1]`)**: AcroArts Resource Container (`p_off = in_off + inner_hdr_size`):
   ```text
   Offset          Size  Type     Field             Description / Invariant
   --------------  ----  -------  ----------------  ------------------------------------------------
   p_off + 0x00       4  u32      afrc_magic        MUST equal 0x77ED_9BB9 (b9 9b ed 77)
   p_off + 0x04       4  u32      afrc_version      0x2C (44) across all 293 .afb files
   p_off + 0x08       4  u32      resource_count    Number of embedded sub-files (0..=38)
   p_off + 0x0C    16*N  [Entry]  entries[N]        Array of `resource_count` 16-byte descriptors
   ```
   Each 16-byte `AFRC` descriptor `entries[k]` at `e_off = p_off + 12 + k * 16` has **four `u32` offsets/lengths, ALL RELATIVE TO `in_off` (the `b"AFRC"` tag byte offset, NOT `p_off`!)**:
   ```text
   Offset       Size  Type  Field             Resolution Rule (relative to `in_off`!)
   -----------  ----  ----  ----------------  -----------------------------------------------------
   e_off + 0x0     4  u32   rel_data_offset   `abs_data_off = in_off + rel_data_offset`
   e_off + 0x4     4  u32   data_size         Exact byte size (`buf[abs_data_off .. +data_size]`)
   e_off + 0x8     4  u32   rel_src_path_off  NUL-terminated Shift-JIS/ASCII author path at `in_off + rel_src_path_off`
   e_off + 0xC     4  u32   rel_name_off      NUL-terminated Shift-JIS/ASCII filename at `in_off + rel_name_off`
   ```
   - **Polymorphic Sub-File Dispatch (`&buf[abs_data_off .. abs_data_off + 4]`)**:
     - `b"DDS "` (`727` occurrences): Direct DDS texture (`calc_dds_byte_len == data_size`). Exposed directly as `<res_name>` (and stem `<res_stem>`) in `AfbArchive`.
     - `b"AVTS"` (`665` occurrences in stage `.afb`s): Embedded `.svo` archive (`SvoArchive::parse(&buf[abs_data_off .. +data_size])`), containing `1,198` inner DDS textures! `AfbArchive` MUST parse embedded `SvoArchive`s so both direct textures AND nested SVO textures are addressable (`<tex_name>`, `<svo_stem>/<tex_name>`, or flat texture index `0..total_textures`).
     - `b"CVU\x00"` (`138` occurrences in stage `.afb`s): Embedded `.uvc` table (`UvcTable::parse(&buf[abs_data_off .. +data_size])`).

---

### 2.3 `.uvc` Container Format (`CVU\x00` — SEGA Yabukita `uva::AnimDatabase`)

#### 2.3.1 File Header (`0x0000 .. 0x0080`, 128 Bytes) & Stream Table (`0x0080 .. +stream_count * 0x0100`)
```text
Offset  Size  Type       Field         Description / Invariant
------  ----  ---------  ------------  -----------------------------------------------------------
0x0000     4  [u8; 4]    magic         MUST equal b"CVU\x00" (0x43, 0x56, 0x55, 0x00)
0x0004     4  u32        stream_count  Number of 256-byte stream descriptors (5..=9 in corpus)
0x0008   120  [u8; 120]  reserved      All zeros (0x00) across all 146 UVC buffers
```
For stream descriptor `i` (`0 <= i < stream_count`) at `base = 0x80 + i * 0x100` (`256` bytes per entry):
```text
Offset      Size  Type       Field         Description / Invariant
----------  ----  ---------  ------------  --------------------------------------------------------
base+0x000     4  u32        stream_type   Stream type ID in {0, 1, 2, 3, 4, 5, 6, 8, 9, 10}
base+0x004     4  u32        stream_index  Equals `i as u32`
base+0x008     4  u32        data_size     Exact active payload length (excluding 0xAA/0x00 align pad)
base+0x00C     4  u32        data_offset   Absolute byte offset in UVC buffer (128-byte aligned)
base+0x010   240  [u8; 240]  reserved      All zeros (0x00) across all 146 UVC buffers
```

#### 2.3.2 Complete Stream Type Catalog (Verified Across All 146 `.uvc` Buffers)

| `stream_type` | Presence | Exact Binary Layout (`LE`) | Purpose |
| :---: | :---: | :--- | :--- |
| **`0`** | `146/146` | `b"YABX"` reflection header + packed `b"HMA0"` `SceneProperty` block | Scene frame count, animation counts, and animation name |
| **`10`** | `146/146` | `u32` (`4` B, constant `0x0133_2C57`) | Format version / schema CRC |
| **`6`** | `146/146` | Concatenated NUL-terminated ASCII strings (`str_0\0str_1\0...`) | String pool; **last `3 * uv_anim_count` strings** are always `(target_name, uv_set, material_name)` triplets |
| **`9`** | `42/146` | `count: u32` + `count * 68` B (`UvOffsetAnimation` records) | UV offset & scale animation channels (`translate_u`, `translate_v`, `scale_u`, `scale_v`) |
| **`2`** | `91/146` | `count: u32` + `count * 12` B: `(value: f32, slope: f32, frame: u16, flags: u16)` | Sparse `f32` Hermite/Linear keyframes (`track_kind == 0`) |
| **`3`** | `132/146` | `count: u32` + `count * 8` B: `(slope: f32, val_snorm16: i16, frame_flags: u16)` | Sparse `snorm16` Hermite keyframes (`track_kind == 1`; `val = val_snorm16 as f32 / 32767.0`, `frame = frame_flags & 0x7FFF`) |
| **`4`** | `8/146` | `count: u32` + `count * 4` B: `[f32; count]` | Dense per-frame `f32` samples (`track_kind == 2`) |
| **`5`** | `3/146` | `count: u32` + `count * 2` B: `[i16; count]` | Dense per-frame `snorm16` samples (`track_kind == 3`; `val = sample as f32 / 32767.0`) |
| **`1`** | `123/146` | `count: u32` + `count * 172` B | 3D transform `SceneNode` descriptors |
| **`8`** | `3/146` | `count: u32` + `count * 280` B | Extended `SceneNode` bind-pose matrices |

#### 2.3.3 `Stream[0]` Packed `HMA0` Header & `Stream[9]` 68-Byte `UvOffsetAnimation` Record
1. **Locating `HMA0` in `Stream[0]`**: Scan `stream0_bytes` for `b"HMA0"` (`0x48, 0x4D, 0x41, 0x30`; present in 100% of `.uvc` files). At `hma` (unaligned packed offsets!):
   - `hma + 0x04`: `frame_count: u32` (e.g. `10` in `chu_mark_number_v10.uvc`, `50` in `ntt_dmg.uvc`)
   - `hma + 0x08`: `b_quaternion: u8`, `hma + 0x09`: `b_ignore_parent_scale: u8`
   - `hma + 0x0A`: `camera_count: u32`, `hma + 0x0E`: `camera_anim_count: u32`
   - `hma + 0x12`: `scene_node_count: u32`, `hma + 0x16`: `transform_anim_count: u32`
   - `hma + 0x1A`: `material_anim_count: u32`
   - `hma + 0x1E`: `uv_offset_anim_count: u32` (**always equals `count` in `Stream[9]`**, or `0` if `Stream[9]` is absent)
   - `hma + 0x22`: `custom_param_set_count: u16`
   - `hma + 0x24`: `name_buf_cap: u32`, `hma + 0x28`: `name_len: u16`, `hma + 0x2A`: `animation_name` (`name_len` ASCII bytes, trim trailing NUL).

2. **68-Byte `UvOffsetAnimation` Record (`Stream[9]`, `4 + i * 68`)**:
   ```text
   Offset  Size  Type          Field            Description
   ------  ----  ------------  ---------------  ---------------------------------------------------
   +0x00    12   TrackRef      translate_u      (track_kind: u32, start_idx: u32, key_count: u32)
   +0x0C    12   TrackRef      translate_v      (track_kind: u32, start_idx: u32, key_count: u32)
   +0x18    12   TrackRef      scale_u          (track_kind: u32, start_idx: u32, key_count: u32)
   +0x24    12   TrackRef      scale_v          (track_kind: u32, start_idx: u32, key_count: u32)
   +0x30     4   u32           channel_flags    Bitmask: 0x2000 = translate_u, 0x4000 = translate_v
   +0x34    16   [f32; 4]      defaults         Static [u_offset, v_offset, u_scale, v_scale]
   ```
   - When `track.key_count == 0`, the parameter uses `defaults[param_idx]` (`scale` defaults to `1.0`).
   - When `track.key_count > 0`, `track.track_kind` selects the curve stream: `0 -> Stream[2]`, `1 -> Stream[3]`, `2 -> Stream[4]`, `3 -> Stream[5]`, reading `track.start_idx .. track.start_idx + track.key_count`.
   - **String Binding**: Let `strings: Vec<&str>` be all NUL-terminated entries in `Stream[6]`. The slice `&strings[strings.len() - 3 * uv_anim_count ..]` gives `(target_name, uv_set, material_name)` for channel `i` at `[3*i, 3*i+1, 3*i+2]`.

3. **Empirical Breakdown of All 8 Standalone `data/uvc/*.uvc` Files**:
   | File Name | `frame_count` | Target / Material | Animated Channel & Exact Decoded Values |
   | :--- | :---: | :--- | :--- |
   | `chu_mark_number_v10.uvc` | `10` | `chu_combo_number_v10` (`UV0`) | `translate_u` (`Stream[5]` `snorm16` × 10): **`[0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]`** -> **10 equal `0.1`-wide horizontal digit cells (`0..=9`)**! |
   | `chu_mark_number_countup_v10.uvc` | `11` | `chu_mark_number_v10` | 3D pop-in bounce transform (`Stream[4]` `f32`: `y` bounce `0 -> -4.0 -> 0`, `scale` `1.0 -> 1.15 -> 1.0`) |
   | `ntt_ahact.uvc` | `21` | `ntt_ahact_eff` (`UV0`) | `translate_v` scroll `1.0 -> 2.0` (`Stream[2]` Hermite, 4 keys) for AIR-ACTION cube sweep |
   | `ntt_ahsdw.uvc` | `61` | `chu_notes_airhold_ring_wall_v110` | `translate_v` scroll `1.0 -> 4.0` (`Stream[2]`, 2 channels: `Others` + `UV0`) |
   | `ntt_airlad.uvc` | `21` | `ntt_airlad_effEx` (`UV0`) | `translate_v` scroll `1.0 -> 2.0` (`Stream[2]`, 4 keys) for AIR-CRUSH bar |
   | `ntt_airup.uvc` | `121` | `ntt_airup_04` / `ntt_airupadd_04` | `translate_v` scroll `1.0 -> 6.0` (`Stream[2]`, 3 channels) |
   | `ntt_dmg.uvc` | `50` | `chu_notes_dnt_biri04_v110` & `birief01_v110` | 4 scroll tracks (`Stream[3]` `0.0 -> 1.0`) + 4 8-frame lightning flipbook tracks (`Stream[5]` `snorm16`: **`[0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875]`**, 8 horizontal `256×128` frames across `2048×128`) |
   | `ntt_extap_nml.uvc` | `51` | `chu_notes_chara_effect_v110` | `translate_v` shimmer scroll `1.0 -> 2.0` (`Stream[2]`, 2 channels) for Gold ExTAP |

---

### 2.4 Pure-Rust `.svo` 3D Chevron Mesh Software Rasterizer (`rasterize_svo_mesh_sprite`)

To render `.svo` 3D AIR arrows into ready-to-composite 2D RGBA8888 sprites (`out_w × out_h`, default `256 × 256`):
1. Decode base texture (`entry_type == 1` whose name does NOT contain `"add"`, e.g. `ntt_airup_00.dds`) and optional additive overlay texture (name containing `"add"`, e.g. `ntt_airupadd_04.dds` / `ntt_airdwadd_04.dds`) via `chuni_media_img::decode_dds_bytes`.
2. Parse the primary `VBO` (`PNCT` 28B or `PNT` 24B) and `IBO` (`u16` strip). If `opts.mirror_x == true` (used for `air_up_left` and `air_down_left` from `ntt_airuptilt_*.svo` and `ntt_airdwtilt_*.svo`), negate vertex `x = -x`.
3. Project 3D `(x, y, z)` into 2D front-elevation view with arcade camera pitch `y_proj = y - 0.15 * z`. Fit bounding box `[min_x..max_x, min_y..max_y]` uniformly into `(out_w - 2*pad, out_h - 2*pad)` (`pad = 8.0` px, `+Y` pointing UP, i.e., `py = out_h*0.5 - (y_proj - cy)*scale`).
4. Iterate `k in 0 .. ibo.len().saturating_sub(2)`: skip degenerate triangles (`i0 == i1 || i1 == i2 || i0 == i2`) and zero-area projections. For each pixel center `(px + 0.5, py + 0.5)` inside the triangle's clamped AABB with barycentric weights `w0, w1, w2 >= -1e-4`:
   - Interpolate `(u, v)` clamped to `[0.0, 1.0]` and vertex RGBA color `(cr, cg, cb, ca)`.
   - Bilinearly sample `base_tex(u, v)`, multiply RGB by `(cr, cg, cb)` and alpha by `ca`.
   - If `add_tex` is present, sample `add_tex(u, v)` and add `add_rgb * ca` to RGB (clamped to `1.0`).
   - Write to output pixel if `sampled_alpha > dst_alpha` (cleanly resolving overlapping front/back shell strips without double-darkening).

---

## 3. Exact Inventory of the Four MUST-HAVE Gameplay Visual Kits

### 3.1 Kit A — Notes & Track (`data/svo/*.svo` + `data/dds/*.dds`)

> **[!IMPORTANT] Critical Width-vs-Denominator Naming Inversion in `.svo` vs Inner `.dds`!**  
> In `data/svo/`, the `.svo` filename suffix `_01` .. `_16` denotes **note width in lanes (`1..=16` lanes out of 16)**, whereas the embedded `.dds` texture suffix (`_16_v110`, `_08_v110`, `_05_v110`, `_04_v110`, `_02_v110`, `_01_v110`) denotes **track subdivision denominator (`1/16` = `64px` wide up to `1/1` = `1024px` wide)**! Standard default 4-lane CHUNITHM notes correspond to **`_04.svo` (`256×128`)**.

#### 3.1.1 Lane-Width Scaling Table (Applies Uniformly to `ntt_tap`, `ntt_extap`, `ntt_flick`, `ntt_hold`, `ntt_holdend`, `ntt_slide`, `ntt_slideend`, `ntt_ahtap`, `ntt_ahtapend`, `ntt_dmg`)
| Note Width (Lanes) | `.svo` Suffix | Inner `.dds` Suffix Pattern | Dimensions (`W×H`) | Tight Alpha Sub-Rect `(x, y, w, h)` (for `_04` 256×128) |
| :---: | :---: | :--- | :---: | :---: |
| `1` lane (`1/16`) | `_01.svo` | `chu_notes_<kind>_16_v110.dds` | `64 × 128` | `(2, 2, 60, 119)` |
| `2` lanes (`1/8`) | `_02.svo` | `chu_notes_<kind>_08_v110.dds` | `128 × 128` | `(2, 2, 124, 119)` |
| `3` lanes | `_03.svo` | `chu_notes_<kind>_05_v110.dds` | `256 × 128` | `(2, 2, 252, 119)` |
| **`4` lanes (Standard)** | **`_04.svo`** | **`chu_notes_<kind>_04_v110.dds`** | **`256 × 128`** | **`(2, 2, 252, 119)`** (`dmg`: `(0, 0, 256, 121)`) |
| `5..=6` lanes | `_05..06.svo` | `ntt_<kind>_06.dds` | `512 × 128` | `(2, 2, 508, 119)` |
| `7..=8` lanes (`1/2`) | `_07..08.svo` | `chu_notes_<kind>_02_v110.dds` | `512 × 128` | `(2, 2, 508, 119)` |
| `9..=16` lanes (`1/1`) | `_09..16.svo` | `chu_notes_<kind>_01_v110.dds` | `1024 × 128` | `(2, 2, 1020, 119)` |

#### 3.1.2 Complete Note & Track Asset Matrix
| Visual Element | Source Container(s) | Embedded / Direct `.dds` Texture(s) | Dimensions & Format | Extraction / Rendering Mode |
| :--- | :--- | :--- | :--- | :--- |
| **Red TAP** | `svo/ntt_tap_01..16.svo` | `chu_notes_tap_{16,08,05,04,02,01}_v110.dds`, `ntt_tap_06.dds` | `64..1024 × 128` `A8R8G8B8` | Direct DDS (`_04` = `256×128` canonical) |
| **Gold ExTAP** | `svo/ntt_extap_01..16.svo` (+ `ntt_extap_noeff_01..16.svo`) | `[0]` `chu_notes_chara_{16..01}_v110.dds`<br>`[1]` `chu_notes_chara_effect_v110.dds` | `64..1024 × 128` `A8R8G8B8`<br>`8 × 64` `DXT5` | Direct DDS (`[0]` base gold bar, `[1]` shimmer animated by `ntt_extap_nml.uvc`) |
| **FLICK** | `svo/ntt_flick_01..16.svo` | `chu_notes_flick_{16..01}_v110.dds`, `ntt_flick_06.dds` | `64..1024 × 128` `A8R8G8B8` | Direct DDS (silver/cyan center arrow bar) |
| **HOLD Head & End** | `svo/ntt_hold_01..16.svo`<br>`svo/ntt_holdend_01..16.svo` | `chu_notes_hold_{16..01}_v110.dds`<br>`chu_notes_hold_p_{16..01}_v110.dds` | `64..1024 × 128` `A8R8G8B8` | Direct DDS + `dds/chu_notes_holdjoint_v10.dds` (`128×128` `A8R8G8B8`) ribbon |
| **SLIDE Head & End** | `svo/ntt_slide_01..16.svo`<br>`svo/ntt_slideend_01..16.svo` | `chu_notes_slide_{16..01}_v110.dds`<br>`chu_notes_slide_p_{16..01}_v110.dds`, `ntt_slideend_04..14.dds` | `64..1024 × 128` `A8R8G8B8` | Direct DDS + `dds/chu_notes_slide_line_v10.dds` (`64×128`) & `chu_notes_slidejoint_v10.dds` (`128×128`) |
| **AIR-TAP Head & End** | `svo/ntt_ahtap_01..16.svo`<br>`svo/ntt_ahtapend_01..16.svo` | `chu_notes_airhold_{16..01}_v110.dds`<br>`chu_notes_airhold_p_{16..01}_v110.dds` | `64..1024 × 128` `A8R8G8B8` | Direct DDS (green-accented ground anchor note for AIR) |
| **AIR 3D UP Arrow** | `svo/ntt_airup_01..16.svo` (green)<br>`svo/ntt_airup_01..16_pnk.svo` (pink) | `ntt_airup_00.dds` + `ntt_airupadd_01..16.dds` | `64..1024 × 256` `A8R8G8B8` (`_pnk`: `DXT5`) + `DXT1` | **3D SVO Mesh Rasterize** (`mirror_x = false`) -> `256×256` chevron |
| **AIR 3D UP-RIGHT / UP-LEFT** | `svo/ntt_airuptilt_01..16.svo` (+ `_pnk.svo`) | `ntt_airup_00.dds` + `ntt_airupadd_01..16.dds` | `64..1024 × 256` `A8R8G8B8` + `DXT1` | **3D SVO Mesh Rasterize** (`mirror_x = false` -> **UP-RIGHT**; `mirror_x = true` -> **UP-LEFT**) |
| **AIR 3D DOWN Arrow** | `svo/ntt_airdw_01..16.svo` (magenta)<br>`svo/ntt_airdw_01..16_grn.svo` (green) | `ntt_airup_00.dds` + `ntt_airdwadd_01..16.dds` | `64..1024 × 256` `A8R8G8B8` (`_grn`: `DXT5`) + `DXT1` | **3D SVO Mesh Rasterize** (`mirror_x = false`) -> `256×256` downward chevron |
| **AIR 3D DOWN-RIGHT / DOWN-LEFT** | `svo/ntt_airdwtilt_01..16.svo` (+ `_grn.svo`) | `ntt_airup_00.dds` + `ntt_airdwadd_01..16.dds` | `64..1024 × 256` `A8R8G8B8` + `DXT1` | **3D SVO Mesh Rasterize** (`mirror_x = false` -> **DOWN-RIGHT**; `mirror_x = true` -> **DOWN-LEFT**) |
| **AIR-ACTION & AIR-HOLD / CRUSH** | `svo/ntt_ahact_01..16.svo`<br>`svo/ntt_airlad_01..16.svo`<br>`svo/ntt_airladtop_01..16.svo`<br>`svo/ntt_ahline*.svo`, `ntt_ahroof_*.svo` | `ntt_ahact_01..16.dds` (`64..1024×64` `R8G8B8`) + `ntt_ahact_eff.dds` (`8×64` `DXT1`)<br>`ntt_airlad_bar.dds` (`128×64` `A8R8G8B8`), `ntt_airlad_waku.dds` (`64×64` `R8G8B8`) | `A8R8G8B8` / `R8G8B8` / `DXT1` / `DXT5` | Direct DDS + `dds/ntt_ahline{,_pink,_sky}.dds` (`64×64`), `ntt_ahroof*.dds` (`64×8`), `chu_notes_airhold_slidejoint_v10.dds` (`128×128`), `ntt_airlad_line.dds` (`64×64`), `ntt_airtrain_04.dds` (`128×128`) |
| **DAMAGE Mine** | `svo/ntt_dmg_01..16.svo` | `[0]` `chu_notes_dmg_{16..01}_v110.dds`<br>`[1]` `chu_notes_dnt_biri04_v110.dds`<br>`[2]` `chu_notes_dnt_birief01_v110.dds` | `64..1024 × 128` `A8R8G8B8`<br>`1024 × 128` `DXT5`<br>`2048 × 128` `DXT5` (8× `256×128` frames via `ntt_dmg.uvc`) | Direct DDS (`[0]` dark purple hazard bar + `[2]` electric arc frame 0 `#crop=0,0,256,128`) |
| **Judge Line (Goal Line)** | `svo/chu_goalline_v10.svo` | `chu_goalline_v10.dds` | `32 × 32` `A8R8G8B8` | Direct DDS (horizontally tileable glowing yellow/gold receptor beam) |
| **Barline (10 Colors)** | `svo/chu_barline_<color>_v10.svo` (`blue`, `green`, `navy`, `olive`, `orange`, `purple`, `red`, `skyblue`, `white`, `yellow`) | `chu_barline_<color>_v10.dds` | `64 × 8` `A8R8G8B8` | Direct DDS (`chu_barline_white_v10` default measure line) |
| **16-Lane Field Lines (40 Files)** | `svo/chu_notesfield_line_<color>_{02,04,08,16}_v10.svo` (same 10 colors × 4 divisions) | `chu_notesfield_line_<color>_v10.dds` (`02/04/16`)<br>`ntf_line_<color>.dds` (`08`) | `64 × 64` `A8R8G8B8`<br>`16 × 64` `A8R8G8B8` | Direct DDS + `dds/chu_notes_fieldjoint_v10.dds` (`16×16` `DXT1`) |

---

### 3.2 Kit B — Judge Art Text & Fast/Late (`data/acroarts/CHU_EF_*text*.afb`, `Airhold_*.afb`)

CHUNITHM stores **two complementary sets** of authentic Judgement & Fast/Late textures:
1. **Primary Uncompressed `RGBA32` Master Atlas (`CHU_EF_Tap_text_v10.afb` -> `chu_ef_textset.dds`, `512×512 A8R8G8B8`)**: Zero DXT compression artifacts; contains all 4 judgements, standalone blue `FAST` & red `LATE`, and pre-composited 2-line/3-line judgement+timing stacks!
2. **Standalone Single-Sprite Textures (`CHU_EF_Airhold_Bounce_v10.afb`, `CHU_EF_Airhold_Normal_End_v10.afb`, `CHU_EF_Tap_textAirAction_v10.afb`)**: Individual `DXT5` / `RGBA32` textures per judgement.

#### 3.2.1 Exact Verified Sub-Rect Table for `CHU_EF_Tap_text_v10.afb` :: `chu_ef_textset.dds` (`512 × 512 A8R8G8B8`)
| Cell ID | Semantic Meaning | Visual Content & Color | Exact Tight Pixel Rect `(x, y, w, h)` | Padded Atlas Cell Rect `(x, y, w, h)` |
| :---: | :--- | :--- | :---: | :---: |
| `0` | `judge/miss` | **`MISS`** (metallic silver-gray) | `(50, 3, 144, 51)` | `(46, 0, 152, 56)` |
| `1` | `judge/justice` | **`JUSTICE`** (warm gold-orange) | `(255, 3, 247, 51)` | `(252, 0, 256, 56)` |
| `2` | `judge/attack` | **`ATTACK`** (emerald green) | `(9, 60, 225, 51)` | `(6, 57, 232, 56)` |
| `3` | `judge/justice_critical` | **`JUSTICE` / `CRITICAL`** (2-line bright gold) | `(255, 60, 247, 75)` | `(252, 57, 256, 80)` |
| `4` | `judge/attack_late` | **`ATTACK` + `LATE`** (2-line green + red) | `(9, 139, 225, 79)` | `(6, 137, 232, 83)` |
| `5` | `judge/justice_late` | **`JUSTICE` + `LATE`** (2-line gold + red) | `(255, 139, 247, 79)` | `(252, 137, 256, 83)` |
| `6` | `judge/attack_fast` | **`ATTACK` + `FAST`** (2-line green + blue) | `(9, 224, 225, 80)` | `(6, 221, 232, 85)` |
| `7` | `judge/justice_fast` | **`JUSTICE` + `FAST`** (2-line gold + blue) | `(255, 224, 247, 80)` | `(252, 221, 256, 85)` |
| `8a` | `judge/late` | **`LATE`** (standalone crimson red, `RGB≈(193,65,67)`) | **`(6, 309, 111, 36)`** | `(4, 307, 116, 40)` |
| `8b` | `judge/fast` | **`FAST`** (standalone sky blue, `RGB≈(60,127,190)`) | **`(129, 309, 110, 37)`** | `(126, 307, 116, 40)` |
| `9` | `judge/justice_critical_late` | **`JUSTICE` / `CRITICAL` + `LATE`** (3-line) | `(255, 309, 247, 97)` | `(252, 307, 256, 101)` |
| `10` | `judge/justice_critical_fast` | **`JUSTICE` / `CRITICAL` + `FAST`** (3-line) | `(255, 412, 247, 98)` | `(252, 410, 256, 102)` |

#### 3.2.2 Companion Standalone Judge Textures
- **`CHU_EF_Tap_text_v10.afb` :: `chu_ef_textset_v10_heaven.dds`** (`268 × 88 A8R8G8B8`): Rainbow/platinum **`JUSTICE HEAVEN`** (`tight=(10, 4, 251, 77)`).
- **`CHU_EF_Airhold_Bounce_v10.afb`** (`11` `DXT5` textures):
  - `CHU_EF_Text_Justice_C_v10.dds` (`264×96`, tight `(4, 4, 255, 87)`), `CHU_EF_Text_Justice_v10.dds` (`264×60`, tight `(4, 3, 255, 55)`), `CHU_EF_Text_Attack_v10.dds` (`216×64`, tight `(3, 4, 208, 55)`), `CHU_EF_Text_03_Miss_v10.dds` (`104×48`, tight `(2, 3, 99, 41)`), `CHU_EF_Text_Justice_Fast_v10.dds` (`264×96`), `CHU_EF_Text_Justice_Late_v10.dds` (`264×96`), `CHU_EF_Text_Attack_Fast_v10.dds` (`216×88`), `CHU_EF_Text_Attack_Late_v10.dds` (`216×88`).
- **`CHU_EF_Airhold_Normal_End_v10.afb`** (`5` `DXT5`/`DXT1` textures):
  - `CHU_EF_Text_00_JCritical_v10.dds` (`272×104`, tight `(2, 4, 267, 97)`), `CHU_EF_Text_01_Critical_v10.dds` (`280×64`, tight `(3, 5, 272, 54)`), `CHU_EF_Text_02_Attack_v10.dds` (`168×64`, tight `(2, 6, 163, 53)`), `CHU_EF_Text_03_Miss_v10.dds` (`104×48`).
- **`CHU_EF_Tap_textAirAction_v10.afb`**:
  - `CHU_EF_Text_AirAction_v10.dds` (`512×384 A8R8G8B8`, `2×2` `256×192` cells: top gold AIR-ACTION emblem, bottom green ATTACK emblem) & `CHU_EF_Text_AirActionFL.dds` (`512×384 A8R8G8B8`, top-left `(0, 0, 256, 192)` `FAST` emblem, top-right `(256, 0, 256, 192)` `LATE` emblem).

---

### 3.3 Kit C — Bitmap Digits (`chu_count_combo.afb`, `chu_count_score.afb`, `chu_count_chain.afb`, `chu_mark_number_v10.uvc`)

Every 10-digit horizontal strip in CHUNITHM follows the exact **`u_step = 0.1` (`10` equal cells across texture width `W`, matching `chu_mark_number_v10.uvc` `[0.0, 0.1, ..., 0.9]`)** layout! For proportional or monospace layout, **both** the fixed uniform cell rect (`x = round(d * W / 10)`, `w = round((d+1)*W/10) - x`, `y = 0`, `h = H`) **and** the empirically measured tight non-zero alpha glyph rect are documented below:

#### 3.3.1 Big Translucent Metallic Gold COMBO Digits (`chu_count_combo.afb` :: `chu_count_number_combo_v110.dds`, `2048 × 128 DXT5`) & Red CHAIN Digits (`chu_count_chain.afb` :: `chu_count_number_red_v110.dds`, `2048 × 128 DXT5`)
> Note: `chu_count_number_red_v110.dds` has a 1px vertical wrap artifact at `x=0` and `x=2047`; when slicing uniform cells on `chu_count_number_red_v110.dds`, inset `x=0 -> x=1 (w=204)` for digit `0` and `w=204 (x=1843..2047)` for digit `9` (or use the tight rects below, which are identical across both textures).

| Digit `d` | Uniform Monospace Cell `(x, y, w, h)` (`204.8 px` stride) | Exact Tight Alpha Glyph Rect `(x, y, w, h)` | Normalized UVC Span `[u0, u1]` |
| :---: | :---: | :---: | :---: |
| **`0`** | `(0, 0, 205, 128)` (`red`: `(1, 0, 204, 128)`) | `(29, 7, 144, 115)` | `[0.00, 0.10]` |
| **`1`** | `(205, 0, 205, 128)` | `(264, 8, 68, 114)` | `[0.10, 0.20]` |
| **`2`** | `(410, 0, 204, 128)` | `(440, 7, 144, 115)` | `[0.20, 0.30]` |
| **`3`** | `(614, 0, 205, 128)` | `(644, 7, 144, 115)` | `[0.30, 0.40]` |
| **`4`** | `(819, 0, 205, 128)` | `(846, 6, 151, 116)` | `[0.40, 0.50]` |
| **`5`** | `(1024, 0, 205, 128)` | `(1054, 7, 144, 116)` | `[0.50, 0.60]` |
| **`6`** | `(1229, 0, 205, 128)` | `(1255, 7, 147, 116)` | `[0.60, 0.70]` |
| **`7`** | `(1434, 0, 204, 128)` | `(1463, 6, 145, 116)` | `[0.70, 0.80]` |
| **`8`** | `(1638, 0, 205, 128)` | `(1666, 7, 149, 115)` | `[0.80, 0.90]` |
| **`9`** | `(1843, 0, 205, 128)` (`red`: `(1843, 0, 204, 128)`) | `(1871, 7, 147, 115)` | `[0.90, 1.00]` |

#### 3.3.2 White Comma-Separated SCORE Digits (`chu_count_score.afb` :: `chu_count_number_white_v110.dds`, `1024 × 64 DXT5`, & High-Res `chu_count_score_s.afb` :: `chu_count_number_white_v110.dds`, `2048 × 64 DXT5`)
| Digit / Glyph | `1024 × 64` Uniform Cell `(x, y, w, h)` | `1024 × 64` Tight Rect `(x, y, w, h)` | `2048 × 64` (`score_s`) Tight Rect `(x, y, w, h)` |
| :---: | :---: | :---: | :---: |
| **`0`** | `(0, 0, 102, 64)` | `(14, 3, 73, 58)` | `(29, 3, 144, 58)` |
| **`1`** | `(102, 0, 103, 64)` | `(132, 4, 34, 57)` | `(264, 4, 68, 57)` |
| **`2`** | `(205, 0, 102, 64)` | `(220, 3, 72, 58)` | `(440, 3, 144, 58)` |
| **`3`** | `(307, 0, 103, 64)` | `(322, 3, 72, 58)` | `(644, 3, 144, 58)` |
| **`4`** | `(410, 0, 102, 64)` | `(423, 3, 76, 58)` | `(846, 3, 151, 58)` |
| **`5`** | `(512, 0, 102, 64)` | `(527, 3, 72, 59)` | `(1054, 3, 144, 59)` |
| **`6`** | `(614, 0, 103, 64)` | `(627, 3, 74, 59)` | `(1255, 3, 147, 59)` |
| **`7`** | `(717, 0, 102, 64)` | `(731, 3, 73, 58)` | `(1463, 3, 145, 58)` |
| **`8`** | `(819, 0, 103, 64)` | `(833, 3, 75, 58)` | `(1666, 3, 149, 58)` |
| **`9`** | `(922, 0, 102, 64)` | `(935, 3, 74, 58)` | `(1871, 3, 147, 58)` |
| **`,` (Comma)** | `chu_count_number_comma_v110.dds` (`64 × 64 DXT5`) -> full `(0, 0, 64, 64)` | `(13, 3, 38, 58)` | `(13, 3, 38, 58)` |

#### 3.3.3 Counter Header Word Textures (`COMBO`, `SCORE`, `CHAIN`, `BORDER`)
- `chu_count_combo.afb` :: `chu_count_text_combo_v110.dds` (`512 × 64 DXT5`): full word **`COMBO`** `(4, 2, 504, 60)` (individual letters: `C=(4,2,99,60)`, `O=(105,2,99,60)`, `M=(209,2,95,60)`, `B=(312,2,93,60)`, `O=(409,2,99,60)`).
- `chu_count_score.afb` :: `chu_count_text_score_v110.dds` (`512 × 64 DXT5`): full word **`SCORE`** `(5, 1, 503, 62)` (letters: `S=(5,1,95,61)`, `C=(105,2,96,60)`, `O=(206,1,102,61)`, `R=(317,1,91,61)`, `E=(418,2,90,61)`).
- `chu_count_chain.afb` :: `chu_count_text_chain_v110.dds` (`512 × 64 DXT5`): full word **`CHAIN`** `(6, 2, 496, 60)` (letters: `C=(6,2,98,60)`, `H=(122,2,96,60)`, `A=(232,2,104,60)`, `I=(352,2,29,60)`, `N=(403,2,99,60)`).
- `chu_count_border.afb` :: `chu_count_border.dds` (`512 × 256 DXT5`): **`BORDER`** badge `(51, 2, 410, 246)`.

---

### 3.4 Kit D — KeyBeams & Hit Particles (`data/acroarts/CHU_EF_*.afb`, `chu_ef_*.afb`)

| VFX Category | Source `.afb` File | Embedded `.dds` Texture(s) | Dimensions & Format | Grid / Sub-Rect Layout |
| :--- | :--- | :--- | :--- | :--- |
| **Tap Lane KeyBeam** | `CHU_EF_Tap_KeyBeam_v10.afb` | `CHU_EF_Field_Line_v10.dds` | `16 × 128 A8R8G8B8` | Full-bleed vertical gradient flash beam (`(0, 0, 16, 128)`), scaled to touched lane width |
| **AirBounce Lane KeyBeam** | `CHU_EF_AirBounce_KeyBeam_v10.afb` (also `Sonicwave01`) | `CHU_EF_Field_Line_03_v10.dds` | `64 × 128 DXT5` | Full-bleed soft vertical beam (`(0, 0, 64, 128)`) |
| **Tap Hit Burst Flipbooks (v20)** | `CHU_EF_Tap_reaction_v20.afb` | `Tap_Reaction_JusticeCritical_v10.dds`<br>`Tap_Reaction_Justice_v10.dds`<br>`Tap_Reaction_Attack_v10.dds` | `4096 × 4096 DXT1` (×3) | **`8 × 8` grid of `512 × 512` frames** (row-major `r*8 + c`):<br>• `JusticeCritical`: frames `0..=27` (`28` active frames)<br>• `Justice`: frames `0..=24` (`25` active frames)<br>• `Attack`: frames `0..=24` (`25` active frames)<br>(Additive black-background blend; representative peak burst = frame `4` `(2048, 0, 512, 512)`) |
| **Flick Hit Burst Flipbooks (v20)** | `CHU_EF_Flick_reaction_v20.afb` | `Flick_Reaction_JusticeCritical_v10.dds`<br>`Flick_Reaction_Justice_v10.dds`<br>`Flick_Reaction_Attack_v10.dds` | `4096 × 4096 DXT1` (×3) | **`8 × 8` grid of `512 × 512` frames** (row-major):<br>• `JusticeCritical`: `43` active frames (`0..=42`)<br>• `Justice`: `39` active frames (`0..=38`)<br>• `Attack`: `34` active frames (`0..=33`) |
| **Tap / Flick Particle Sprites (v10 & Bombs)** | `CHU_EF_Tap_reaction_v10.afb`<br>`CHU_EF_Tap_bomb_v10.afb`<br>`CHU_EF_Flick_reaction_v10.afb`<br>`CHU_EF_Flick_bomb_v10.afb` | `CHU_EF_Normal_02_Center_Light_v10.dds` (`128×128 A8R8G8B8`), `chu_ef_tap_uzu{Jcr,Jst,Atk}.dds` (`256×256 DXT1`), `CHU_EF_Cross_Flare_{Yellow,Orange,Green}_00_v10.dds` (`128×128 DXT5`), `chu_ef_flick_arrow.dds` (`256×128 R8G8B8`), `CHU_EF_Flick_bomb_star01..02.dds` (`512×512 DXT1`) | `128×128` .. `512×512` | Individual standalone additive/alpha particle sprites (`1:1` full texture) |
| **Slide / Hold Keep Aura** | `CHU_EF_Slide_Keep_v10.afb` | `CHU_EF_Glow_Ring_01_v10.dds` (`512×512 DXT1`), `chu_ef_slidekeep_lightball.dds` (`128×128 R8G8B8`), `chu_ef_slidekeep_lightning.dds` (`512×512 DXT1`) | `128×128` / `512×512` | Continuous hold/slide receptor ring & electric spark |
| **Air Up / Down Hit Bomb** | `chu_ef_air_bomb_01..16.afb`<br>`chu_ef_airdown_bomb_01..16.afb`<br>`CHU_EF_AirBounce_BombFin_v10.afb`<br>`chu_ef_airlad_bombfin.afb` | `CHU_EF_Normal_01_Horizontal_b_v10.dds` (`144×144 DXT1`), `chu_ef_airbomb_belt.dds` (`128×128 R8G8B8`), `chu_ef_dia_df.dds` (`512×512 DXT1`), `chu_ef_rainbow.dds` (`128×512 DXT1`), `chu_ef_airlad_spark.dds` (`1024×1024 DXT1`) | `128×128` .. `1024×1024` | Air slash & diamond burst particles |
| **Damage Lightning & ExTap Aura** | `chu_ef_dmg_notes_lightning_v110.afb`<br>`chu_ef_exnt_nml.afb` | `chu_ef_lightning_01_v110.dds` (`512×128 DXT1`), `CHU_EF_exnt_nml_awa01..02.dds` (`512×1024 DXT1`), `CHU_EF_Glow_Ring_Glay_00_v10.dds` (`128×128 DXT5`) | `128×128` .. `512×1024` | Damage shock & ExTap golden bubble/glow particles |

---

## 4. Canonical Rust Public API (`crates/chuni-arcade-gfx`)

`crates/chuni-arcade-gfx` MUST set `#![forbid(unsafe_code)]` and expose the following clean, zero-copy-slice + `chuni-media-img`-backed public API:

```rust
#![forbid(unsafe_code)]

use chuni_media_img::DecodedRgba;
use chuni_types::{ChuniError, ChuniResult};
use serde::{Deserialize, Serialize};
use std::path::Path;

/// Calculate exact byte length of an embedded or standalone `DDS ` payload from its header.
pub fn calc_dds_byte_len(buf: &[u8], dds_offset: usize) -> ChuniResult<usize>;

/// Pixel or normalized UV sub-rectangle & post-processing specification.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum SpriteCropSpec {
    /// Full texture without cropping.
    Full,
    /// Pixel sub-rectangle `(x, y, width, height)` clamped safely to texture bounds.
    PixelRect { x: u32, y: u32, w: u32, h: u32 },
    /// Normalized UV rectangle `[u0, v0, u1, v1]` in `0.0..=1.0`.
    UvRect { u0: f32, v0: f32, u1: f32, v1: f32 },
    /// Uniform grid flipbook tile (`cols x rows`, 0-based row-major `frame_idx`).
    GridTile { cols: u32, rows: u32, frame_idx: u32 },
    /// UVC glyph/frame index (`0..frame_count`) evaluated from a `UvcTable`.
    UvcGlyph { channel_idx: usize, frame_idx: u32 },
}

/// Apply a `SpriteCropSpec` (and optional black-to-alpha conversion for additive DXT1 VFX) to `DecodedRgba`.
pub fn crop_decoded_rgba(
    img: &DecodedRgba,
    crop: &SpriteCropSpec,
    uvc: Option<&UvcTable>,
) -> ChuniResult<DecodedRgba>;

// ==================== 1. SVO (`AVTS`) ====================

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SvoEntryKind {
    YabxDatabase, // 0
    DdsTexture,   // 1
    VertexBuffer, // 2
    IndexBuffer,  // 3
    Unknown(u32),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SvoEntryMeta {
    pub index: usize,
    pub kind: SvoEntryKind,
    pub raw_name: String,
    pub clean_name: String,
    pub stem_lower: String,
    pub data_offset: usize,
    pub data_size: usize,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct SvoMeshRenderOpts {
    pub out_width: u32,
    pub out_height: u32,
    pub mirror_x: bool,
    pub camera_pitch: f32, // default 0.15
}

impl Default for SvoMeshRenderOpts {
    fn default() -> Self {
        Self { out_width: 256, out_height: 256, mirror_x: false, camera_pitch: 0.15 }
    }
}

/// Zero-copy parsed `.svo` (`AVTS`) container indexing an in-memory byte buffer.
#[derive(Debug, Clone)]
pub struct SvoArchive<'a> {
    data: &'a [u8],
    entries: Vec<SvoEntryMeta>,
    texture_entry_indices: Vec<usize>,
}

impl<'a> SvoArchive<'a> {
    pub fn parse(data: &'a [u8]) -> ChuniResult<Self>;
    pub fn entries(&self) -> &[SvoEntryMeta];
    pub fn texture_count(&self) -> usize;
    /// Zero-copy slice of any entry's raw payload.
    pub fn entry_bytes(&self, entry_idx: usize) -> ChuniResult<&'a [u8]>;
    /// Lookup embedded `DDS ` slice by 0-based texture index OR case-insensitive name/stem.
    pub fn find_dds_bytes(&self, name_or_tex_idx: &str) -> ChuniResult<(&SvoEntryMeta, &'a [u8])>;
    /// Decode embedded `DDS ` texture to `DecodedRgba` via `chuni_media_img::decode_dds_bytes`.
    pub fn decode_texture(&self, name_or_tex_idx: &str) -> ChuniResult<DecodedRgba>;
    /// Software-rasterize the `.svo` 3D `VBO` + `IBO` + `DDS` (+ additive overlay) into a 2D RGBA8888 sprite.
    pub fn rasterize_mesh_sprite(&self, opts: &SvoMeshRenderOpts) -> ChuniResult<DecodedRgba>;
}

// ==================== 2. AFB (`FILS` / `AFRC`) ====================

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum AfbResourceKind {
    Dds,
    EmbeddedSvo,
    EmbeddedUvc,
    Unknown([u8; 4]),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AfbResourceMeta {
    pub index: usize,
    pub name: String,
    pub stem_lower: String,
    pub author_source_path: String,
    pub kind: AfbResourceKind,
    pub data_offset: usize,
    pub data_size: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AfbTextureRef {
    pub flat_tex_index: usize,
    pub resource_index: usize,
    /// `None` for direct `DDS `; `Some(svo_tex_idx)` for textures inside an embedded `.svo`.
    pub inner_svo_tex_index: Option<usize>,
    pub name: String,
    pub qualified_name: String, // e.g. "chu_ef_textset.dds" or "nf_side.svo/tex0.dds"
    pub stem_lower: String,
    pub dds_offset: usize,
    pub dds_size: usize,
}

/// Zero-copy parsed `.afb` (`FILS`) container supporting direct `.dds`, nested `.svo`, and nested `.uvc`.
#[derive(Debug, Clone)]
pub struct AfbArchive<'a> {
    data: &'a [u8],
    afnc_range: Option<(usize, usize)>,
    resources: Vec<AfbResourceMeta>,
    textures: Vec<AfbTextureRef>,
}

impl<'a> AfbArchive<'a> {
    pub fn parse(data: &'a [u8]) -> ChuniResult<Self>;
    pub fn resources(&self) -> &[AfbResourceMeta];
    pub fn textures(&self) -> &[AfbTextureRef];
    pub fn afnc_bytes(&self) -> Option<&'a [u8]>;
    pub fn resource_bytes(&self, res_idx: usize) -> ChuniResult<&'a [u8]>;
    /// Zero-copy `DDS ` lookup by flat texture index (`"0"`), texture name/stem, or `"<svo_stem>/<tex_stem>"`.
    pub fn find_dds_bytes(&self, name_or_idx: &str) -> ChuniResult<(&AfbTextureRef, &'a [u8])>;
    pub fn decode_texture(&self, name_or_idx: &str) -> ChuniResult<DecodedRgba>;
}

// ==================== 3. UVC (`CVU\0`) ====================

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct UvcSliceRect {
    pub index: u32,
    pub u0: f32,
    pub v0: f32,
    pub u1: f32,
    pub v1: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UvcAnimChannel {
    pub index: usize,
    pub target_name: String,
    pub uv_set: String,
    pub material_name: String,
    pub channel_flags: u32,
    pub default_uv_offset_scale: [f32; 4], // [u_off, v_off, u_scale, v_scale]
    pub u_offsets_per_frame: Vec<f32>,
    pub v_offsets_per_frame: Vec<f32>,
    pub u_scales_per_frame: Vec<f32>,
    pub v_scales_per_frame: Vec<f32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UvcTable {
    pub animation_name: String,
    pub frame_count: u32,
    pub version_crc: u32,
    pub strings: Vec<String>,
    pub channels: Vec<UvcAnimChannel>,
}

impl UvcTable {
    pub fn parse(data: &[u8]) -> ChuniResult<Self>;
    /// Evaluate normalized `[u0, v0, u1, v1]` slice rect for `(channel_idx, frame_idx)`.
    /// When `u_offsets_per_frame` is a discrete step table of `N` monotonic steps across `[0, 1)`
    /// (such as `chu_mark_number_v10.uvc` `[0.0, 0.1, ..., 0.9]` or `ntt_dmg.uvc` `[0.0, 0.125, ..., 0.875]`)
    /// and `default_u_scale == 1.0`, `cell_u_width` is inferred as `1.0 / unique_steps.len() as f32`
    /// (`0.1` for 10 digits, `0.125` for 8 lightning frames) so `#uvc=<glyph>` crops exact single glyphs!
    pub fn slice_rect(&self, channel_idx: usize, frame_idx: u32) -> ChuniResult<UvcSliceRect>;
    pub fn slice_rect_by_name_or_idx(&self, entry_name_or_idx: &str) -> ChuniResult<UvcSliceRect>;
}

// ==================== 4. UNIFIED INDEX & VIRTUAL URI RESOLVER ====================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArcadeGfxIndex {
    pub manifest: Option<ArcadeGfxManifest>,
}

impl ArcadeGfxIndex {
    /// Construct index, opportunistically loading `extracted_ui_kit/arcade_gfx_manifest.json` from VFS if present.
    pub fn from_vfs_reader(read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>) -> Self;
    /// Resolve and decode `sprite://svo/...`, `sprite://afb/...`, `sprite://uvc/...`, or `sprite://arcade/...`.
    pub fn resolve_and_decode(
        &self,
        uri: &str,
        read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
    ) -> ChuniResult<DecodedRgba>;
}

/// Stateless convenience entrypoint for `crates/chuni-ffi` (`VfsHandle::decode_image`).
pub fn resolve_and_decode_arcade_sprite(
    uri: &str,
    read_vfs_bytes: impl Fn(&str) -> ChuniResult<Vec<u8>>,
) -> ChuniResult<DecodedRgba>;
```

---

## 5. Virtual Sprite URI Resolution Contract (`chuni_media_decode_image`)

When `vfs_rel_path` passed to `chuni_media_decode_image` starts with `sprite://`, `VfsHandle::decode_image` dispatches `sprite://srd/...` to `chuni-surfride` and dispatches `sprite://svo/...`, `sprite://afb/...`, `sprite://uvc/...`, and `sprite://arcade/...` to `chuni-arcade-gfx`.

### 5.1 URI Grammar & Fragment Modifiers

All four schemes accept optional `#`-separated fragment modifiers (`#mod1&mod2` or single `#mod`):
- `#crop=<x>,<y>,<w>,<h>`: Pixel crop (`u32`), clamped to `[0..img.width, 0..img.height]` (error if resulting `w == 0 || h == 0`).
- `#uv=<u0>,<v0>,<u1>,<v1>`: Normalized `[0.0..=1.0]` UV crop (`x = (u0 * W).round()`, `w = ((u1 - u0) * W).round()`).
- `#tile=<cols>x<rows>:<frame_idx>`: Uniform grid flipbook slice (e.g. `#tile=8x8:4` slices `512×512` frame 4 from a `4096×4096` reaction sheet).
- `#uvc=<glyph>` or `#uvc=<uvc_stem>:<glyph>`: Loads `uvc/<uvc_stem>.uvc` (defaulting to `chu_mark_number_v10` when `<uvc_stem>` is omitted and `<glyph>` is `0..=9`), evaluates `UvcTable::slice_rect(0, glyph)`, and crops the texture!
- `#mesh` or `#mesh=mirror_x`: (`sprite://svo/...` only) Invokes `SvoArchive::rasterize_mesh_sprite` (`mirror_x = true` when `=mirror_x`).
- `#luma_alpha`: Converts additive black-background `DXT1`/`R8G8B8` VFX sprites (such as `Tap_Reaction_*`, `Flick_Reaction_*`, `chu_ef_flick_arrow.dds`) to premultiplied/straight alpha via `a = max(r, g, b)` when requested by 2D compositors without additive blend modes.

### 5.2 Exact Scheme Resolution Rules

1. **`sprite://svo/<svo_stem>/<tex_name_or_idx>[#<fragment>]`**:
   - Reads `svo/<svo_stem>.svo` via `read_vfs_bytes` (accepting `<svo_stem>` with or without `.svo`).
   - If `#mesh` / `#mesh=mirror_x` is present (or `<tex_name_or_idx> == "mesh"` / `"mesh_mirror_x"`), renders the 3D mesh sprite via `SvoArchive::rasterize_mesh_sprite`, then applies any `#crop`.
   - Otherwise calls `SvoArchive::decode_texture(<tex_name_or_idx>)` (matching 0-based texture index `"0"`, `"1"`, or case-insensitive clean name / stem) and applies fragment crop.

2. **`sprite://afb/<afb_stem>/<tex_name_or_idx>[#<fragment>]`**:
   - Probes `acroarts/<afb_stem>.afb` first; if `NotFound` and `<afb_stem>` contains `/` (e.g. `stage/stage000000/nf_worldsend_0001_noise`), probes `<afb_stem>.afb` in VFS.
   - Calls `AfbArchive::decode_texture(<tex_name_or_idx>)` (matching 0-based flat texture index, case-insensitive `.dds` filename/stem, or `"<embedded_svo_stem>/<tex_stem>"`) and applies fragment crop.

3. **`sprite://uvc/<uvc_stem>/<entry_name_or_idx>[#tex=<target_uri_or_vfs_path>]`**:
   - Reads `uvc/<uvc_stem>.uvc` and parses `UvcTable`.
   - Resolves `UvcSliceRect` for `<entry_name_or_idx>` (`"0"`..`"9"` for `chu_mark_number_v10`, `"0"`..`"7"` for `ntt_dmg`, or `"<channel_idx>:<frame_idx>"`).
   - Loads target base texture from `#tex=...` if provided; otherwise uses the canonical paired texture for `<uvc_stem>`:
     - `chu_mark_number_v10` / `chu_mark_number_countup_v10` -> `acroarts/chu_count_combo.afb` :: `chu_count_number_combo_v110.dds`
     - `ntt_dmg` -> `svo/ntt_dmg_04.svo` :: `chu_notes_dnt_birief01_v110.dds`
     - `ntt_extap_nml` -> `svo/ntt_extap_04.svo` :: `chu_notes_chara_effect_v110.dds`
     - `ntt_ahact` -> `svo/ntt_ahact_04.svo` :: `ntt_ahact_eff.dds`
     - `ntt_ahsdw` -> `svo/ntt_ahsdw_04.svo` :: `chu_notes_airhold_ring_wall_v110.dds`
     - `ntt_airlad` -> `svo/ntt_airlad_04.svo` :: `ntt_airlad_effEx.dds`
     - `ntt_airup` -> `svo/ntt_airup_04.svo` :: `ntt_airup_00.dds`
   - Crops base texture by `UvcSliceRect` `[u0, v0, u1, v1]` and returns `DecodedRgba`.

4. **`sprite://arcade/<semantic_key>[#<fragment>]`** (**Zero-Latency Dual-Path Resolution!**):
   - **Fast Path 1 (Mobile `.chupack` & Pre-Extracted Kit)**: Looks up `<semantic_key>` in `extracted_ui_kit/arcade_gfx_manifest.json` (or deterministic path `extracted_ui_kit/<png_rel_path>`) via `read_vfs_bytes`. Because mobile `.chupack` archives bundle `extracted_ui_kit/**` while omitting bulky raw `.svo`/`.afb` files, this guarantees **100% mobile `.chupack` compatibility and sub-millisecond PNG decode**!
   - **Live Fallback Path 2 (Raw Arcade `E:/Game/mate/data/` Mount)**: If `extracted_ui_kit/<png_rel_path>` is not present in the mounted VFS, translates `<semantic_key>` via the compiled-in canonical routing table (Section 5.3) to its exact `sprite://svo/...`, `sprite://afb/...`, or `dds/...` source + crop/mesh rule and decodes live from the raw arcade containers!

### 5.3 Canonical `sprite://arcade/<semantic_key>` Routing Table

All semantic keys below MUST be supported out-of-the-box (and pre-exported to `E:/ChuniPort/dist/extracted_ui_kit/`):

| Semantic Key (`sprite://arcade/...`) | Canonical Live Source Resolution | Output Size (`W×H`) | Exported PNG Relative Path (`extracted_ui_kit/...`) |
| :--- | :--- | :---: | :--- |
| **Kit A: Notes & Track** | | | |
| `note/tap` (alias `note/tap/w04`) | `sprite://svo/ntt_tap_04/0` | `256 × 128` | `notes/note_tap_w04.png` |
| `note/tap/w01`, `w02`, `w08`, `w16` | `sprite://svo/ntt_tap_{01,02,08,16}/0` | `64..1024 × 128` | `notes/note_tap_w{01,02,08,16}.png` |
| `note/extap` (alias `note/extap/w04`) | `sprite://svo/ntt_extap_04/chu_notes_chara_04_v110` | `256 × 128` | `notes/note_extap_w04.png` |
| `note/extap/w01`, `w02`, `w08`, `w16` | `sprite://svo/ntt_extap_{01,02,08,16}/0` (`_05..06` note: match `chara_*` or `ntt_extap_*`, not `effect`) | `64..1024 × 128` | `notes/note_extap_w{01,02,08,16}.png` |
| `note/extap_effect` | `sprite://svo/ntt_extap_04/chu_notes_chara_effect_v110` | `8 × 64` | `notes/note_extap_effect.png` |
| `note/flick` (alias `note/flick/w04`) | `sprite://svo/ntt_flick_04/0` | `256 × 128` | `notes/note_flick_w04.png` |
| `note/flick/w01`, `w02`, `w08`, `w16` | `sprite://svo/ntt_flick_{01,02,08,16}/0` | `64..1024 × 128` | `notes/note_flick_w{01,02,08,16}.png` |
| `note/hold` / `note/hold_end` | `sprite://svo/ntt_hold_04/0` / `sprite://svo/ntt_holdend_04/0` | `256 × 128` | `notes/note_hold_w04.png`, `notes/note_hold_end_w04.png` |
| `note/hold_ribbon` | `dds/chu_notes_holdjoint_v10.dds` | `128 × 128` | `notes/note_hold_ribbon.png` |
| `note/slide` / `note/slide_end` | `sprite://svo/ntt_slide_04/0` / `sprite://svo/ntt_slideend_04/0` | `256 × 128` | `notes/note_slide_w04.png`, `notes/note_slide_end_w04.png` |
| `note/slide_ribbon` / `note/slide_line` | `dds/chu_notes_slidejoint_v10.dds` / `dds/chu_notes_slide_line_v10.dds` | `128×128` / `64×128` | `notes/note_slide_ribbon.png`, `notes/note_slide_line.png` |
| `note/air_tap` / `note/air_tap_end` | `sprite://svo/ntt_ahtap_04/0` / `sprite://svo/ntt_ahtapend_04/0` | `256 × 128` | `notes/note_air_tap_w04.png`, `notes/note_air_tap_end_w04.png` |
| `note/air_up` | `sprite://svo/ntt_airup_04/mesh` | `256 × 256` | `notes/note_air_up.png` |
| `note/air_up_left` | `sprite://svo/ntt_airuptilt_04/mesh_mirror_x` | `256 × 256` | `notes/note_air_up_left.png` |
| `note/air_up_right` | `sprite://svo/ntt_airuptilt_04/mesh` | `256 × 256` | `notes/note_air_up_right.png` |
| `note/air_down` | `sprite://svo/ntt_airdw_04/mesh` | `256 × 256` | `notes/note_air_down.png` |
| `note/air_down_left` | `sprite://svo/ntt_airdwtilt_04/mesh_mirror_x` | `256 × 256` | `notes/note_air_down_left.png` |
| `note/air_down_right` | `sprite://svo/ntt_airdwtilt_04/mesh` | `256 × 256` | `notes/note_air_down_right.png` |
| `note/air_action` | `sprite://svo/ntt_ahact_04/ntt_ahact_04` | `256 × 64` | `notes/note_air_action_w04.png` |
| `note/air_hold_line` / `note/air_crush_bar` | `dds/ntt_ahline.dds` / `sprite://svo/ntt_airlad_04/ntt_airlad_bar` | `64×64` / `128×64` | `notes/note_air_hold_line.png`, `notes/note_air_crush_bar.png` |
| `note/damage` (alias `note/damage/w04`) | `sprite://svo/ntt_dmg_04/chu_notes_dmg_04_v110` | `256 × 128` | `notes/note_damage_w04.png` |
| `note/damage_spark` | `sprite://uvc/ntt_dmg/4:0` (`256×128` frame 0 of `birief01`) | `256 × 128` | `notes/note_damage_spark.png` |
| `track/goalline` | `sprite://svo/chu_goalline_v10/0` | `32 × 32` | `track/goalline.png` |
| `track/barline` (+ `track/barline/<color>`) | `sprite://svo/chu_barline_white_v10/0` (all 10 colors supported) | `64 × 8` | `track/barline_white.png` (+ `barline_<color>.png`) |
| `track/laneline` (+ `track/laneline/<color>`) | `sprite://svo/chu_notesfield_line_white_16_v10/0` (all 10 colors) | `64 × 64` | `track/laneline_white_16.png` |
| `track/fieldjoint` | `dds/chu_notes_fieldjoint_v10.dds` | `16 × 16` | `track/fieldjoint.png` |
| **Kit B: Judge Art Text & Fast/Late** | | | |
| `judge/justice_critical` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75` | `247 × 75` | `judge/justice_critical.png` |
| `judge/justice_heaven` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset_v10_heaven#crop=10,4,251,77` | `251 × 77` | `judge/justice_heaven.png` |
| `judge/justice` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,3,247,51` | `247 × 51` | `judge/justice.png` |
| `judge/attack` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=9,60,225,51` | `225 × 51` | `judge/attack.png` |
| `judge/miss` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=50,3,144,51` | `144 × 51` | `judge/miss.png` |
| `judge/fast` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=129,309,110,37` | `110 × 37` | `judge/fast.png` |
| `judge/late` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=6,309,111,36` | `111 × 36` | `judge/late.png` |
| `judge/justice_critical_fast` / `_late` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,412,247,98` / `#crop=255,309,247,97` | `247×98` / `247×97` | `judge/justice_critical_fast.png`, `judge/justice_critical_late.png` |
| `judge/justice_fast` / `_late` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,224,247,80` / `#crop=255,139,247,79` | `247×80` / `247×79` | `judge/justice_fast.png`, `judge/justice_late.png` |
| `judge/attack_fast` / `_late` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=9,224,225,80` / `#crop=9,139,225,79` | `225×80` / `225×79` | `judge/attack_fast.png`, `judge/attack_late.png` |
| `judge/atlas_full` | `sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset` | `512 × 512` | `judge/chu_ef_textset_full.png` |
| **Kit C: Bitmap Digits (`d` in `0..=9`)** | | | |
| `digit/combo/<d>` (`0`..`9`) | `sprite://afb/chu_count_combo/chu_count_number_combo_v110#uvc=<d>` (`205×128` uniform cell; tight rects in manifest!) | `205 × 128` (`204` for `2,7`) | `digits/combo/digit_<d>.png` |
| `digit/combo/sheet` & `digit/combo/label` | `sprite://afb/chu_count_combo/0` & `sprite://afb/chu_count_combo/1` | `2048×128` & `512×64` | `digits/combo/sheet.png`, `digits/combo/label_combo.png` |
| `digit/score/<d>` (`0`..`9`) | `sprite://afb/chu_count_score/chu_count_number_white_v110#uvc=<d>` (`102..103×64` uniform cell) | `102 × 64` (`103` for `1,3,6,8`) | `digits/score/digit_<d>.png` |
| `digit/score/comma` | `sprite://afb/chu_count_score/chu_count_number_comma_v110` | `64 × 64` | `digits/score/comma.png` |
| `digit/score/sheet` & `digit/score/label` | `sprite://afb/chu_count_score/1` & `sprite://afb/chu_count_score/0` | `1024×64` & `512×64` | `digits/score/sheet.png`, `digits/score/label_score.png` |
| `digit/chain/<d>` (`0`..`9`) | `sprite://afb/chu_count_chain/chu_count_number_red_v110#crop=...` (1px edge-trimmed uniform cells) | `204..205 × 128` | `digits/chain/digit_<d>.png` |
| `digit/chain/sheet` & `digit/chain/label` | `sprite://afb/chu_count_chain/1` & `sprite://afb/chu_count_chain/0` | `2048×128` & `512×64` | `digits/chain/sheet.png`, `digits/chain/label_chain.png` |
| **Kit D: KeyBeams & Hit Particles** | | | |
| `vfx/tap_keybeam` | `sprite://afb/CHU_EF_Tap_KeyBeam_v10/0` | `16 × 128` | `vfx/tap_keybeam.png` |
| `vfx/air_keybeam` | `sprite://afb/CHU_EF_AirBounce_KeyBeam_v10/0` | `64 × 128` | `vfx/air_keybeam.png` |
| `vfx/tap_burst_jc` (peak frame) | `sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_JusticeCritical_v10#tile=8x8:4&luma_alpha` | `512 × 512` | `vfx/tap_burst_jc_f04.png` (+ `vfx/tap_burst_jc_strip8.png` 8-frame `2048×512` contact strip) |
| `vfx/tap_burst_justice` | `sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_Justice_v10#tile=8x8:4&luma_alpha` | `512 × 512` | `vfx/tap_burst_justice_f04.png` |
| `vfx/tap_burst_attack` | `sprite://afb/CHU_EF_Tap_reaction_v20/Tap_Reaction_Attack_v10#tile=8x8:4&luma_alpha` | `512 × 512` | `vfx/tap_burst_attack_f04.png` |
| `vfx/flick_burst_jc` | `sprite://afb/CHU_EF_Flick_reaction_v20/Flick_Reaction_JusticeCritical_v10#tile=8x8:6&luma_alpha` | `512 × 512` | `vfx/flick_burst_jc_f06.png` |
| `vfx/cross_flare_yellow` / `_orange` / `_green` | `sprite://afb/CHU_EF_Tap_bomb_v10/{0,1,2}` | `128 × 128` | `vfx/cross_flare_{yellow,orange,green}.png` |
| `vfx/slide_keep_ring` / `vfx/slide_keep_spark` | `sprite://afb/CHU_EF_Slide_Keep_v10/0` (`#luma_alpha`) / `.../2` (`#luma_alpha`) | `512 × 512` | `vfx/slide_keep_ring.png`, `vfx/slide_keep_spark.png` |
| `vfx/air_bomb_ring` / `vfx/air_bomb_rainbow` | `sprite://afb/chu_ef_air_bomb_04/0` (`#luma_alpha`) / `sprite://afb/CHU_EF_AirBounce_BombFin_v10/chu_ef_rainbow#luma_alpha` | `144×144` / `128×512` | `vfx/air_bomb_ring.png`, `vfx/air_bomb_rainbow.png` |

---

## 6. Pre-Exported Gameplay UI Kit Layout & `arcade_gfx_manifest.json` Schema

> **[!NOTE] Coexistence with `chuni-surfride`**  
> `crates/chuni-surfride` exports general 2D UI scene sprites under `E:/ChuniPort/dist/extracted_ui_kit/ui/**`. `crates/chuni-arcade-gfx` MUST write **only** to `E:/ChuniPort/dist/extracted_ui_kit/{notes,track,judge,digits,vfx}/**` and `E:/ChuniPort/dist/extracted_ui_kit/arcade_gfx_manifest.json` (using atomic `.tmp` write-then-rename), never deleting or overwriting `extracted_ui_kit/ui/`.

### 6.1 Directory Tree under `E:/ChuniPort/dist/extracted_ui_kit/`
```text
E:/ChuniPort/dist/extracted_ui_kit/
├── arcade_gfx_manifest.json        # Authoritative manifest hashed by CORE_READY_V2_AUTHENTIC.json
├── notes/                          # Red TAP, Gold ExTAP, FLICK, HOLD, SLIDE, 6-way 3D AIR chevrons, AIR-HOLD, DAMAGE
├── track/                          # goalline.png, 10 barline_<color>.png, 10 laneline_<color>_16.png, fieldjoint.png
├── judge/                          # chu_ef_textset_full.png + 12 lossless cropped RGBA PNGs (JC, Heaven, Justice, Attack, Miss, Fast, Late, combos)
├── digits/
│   ├── combo/                      # sheet.png, label_combo.png, digit_0.png .. digit_9.png
│   ├── score/                      # sheet.png, label_score.png, comma.png, digit_0.png .. digit_9.png
│   └── chain/                      # sheet.png, label_chain.png, digit_0.png .. digit_9.png
└── vfx/                            # tap_keybeam.png, air_keybeam.png, tap/flick bursts, flares, slide_keep, air_bomb
```

### 6.2 `arcade_gfx_manifest.json` Exact Rust / JSON Schema

```rust
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArcadeGfxManifest {
    pub schema_version: u32, // 1
    pub generator: String,   // "chuni-arcade-gfx"
    pub corpus_stats: ArcadeCorpusVerificationStats,
    pub sprites: Vec<ExportedArcadeSpriteEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ArcadeCorpusVerificationStats {
    pub svo_files_verified: usize,            // 457
    pub svo_embedded_dds_verified: usize,     // 760
    pub afb_files_verified: usize,            // 293 (63 acroarts + 230 stage)
    pub afb_total_dds_verified: usize,        // 1925 (727 direct + 1198 embedded SVO)
    pub uvc_files_verified: usize,            // 8 standalone (+ 138 embedded = 146 total)
    pub standalone_dds_files_verified: usize, // 16
    pub exported_png_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExportedArcadeSpriteEntry {
    /// Semantic shortcut key, e.g. "note/tap", "note/air_up", "judge/justice_critical", "digit/combo/0".
    pub semantic_key: String,
    /// Full virtual URI accepted by `chuni_media_decode_image`, e.g. "sprite://arcade/judge/justice_critical".
    pub uri: String,
    /// Live container fallback URI, e.g. "sprite://afb/CHU_EF_Tap_text_v10/chu_ef_textset#crop=255,60,247,75".
    pub source_uri: String,
    /// Kit category: "notes" | "track" | "judge" | "digits" | "vfx".
    pub kit: String,
    /// Relative path inside `extracted_ui_kit/`, e.g. "judge/justice_critical.png".
    pub png_rel_path: String,
    pub width: u32,
    pub height: u32,
    /// Original source DDS pixel format ("A8R8G8B8", "R8G8B8", "DXT1", "DXT5").
    pub source_pixel_format: String,
    /// Tight non-transparent pixel bounding box `[x, y, w, h]` inside the exported PNG (essential for proportional kerning of `digit/combo/1`!).
    pub tight_alpha_rect: [u32; 4],
    pub png_size_bytes: u64,
    pub sha256: String,
}
```

### 6.3 Required Verification Suite for `crates/chuni-arcade-gfx`
1. **100% Real-Corpus Sweep Test**: Parse all `457` `data/svo/*.svo` (`760` DDS), all `293` `.afb` (`63` `data/acroarts/*.afb` + `230` `data/A000/stage/*/*.afb`, `1,925` DDS), all `8` `data/uvc/*.uvc` (+ `138` embedded `.uvc`), and all `16` `data/dds/*.dds` with `0` errors and `0` `calc_dds_byte_len` mismatches.
2. **All 4 Visual Kits Export & Decode Test**: Verify every `ExportedArcadeSpriteEntry` in `arcade_gfx_manifest.json` exists on disk, decodes cleanly to non-zero RGBA8888, matches its SHA-256 & dimensions, and resolves identically via `chuni_media_decode_image("sprite://arcade/<semantic_key>")` in both pre-baked `.chupack` mode and raw arcade directory mode.
