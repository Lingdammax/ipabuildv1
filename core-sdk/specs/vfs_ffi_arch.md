# ChuniPort Core SDK — Layered VFS, Zero-Leak C-ABI FFI & Pluggable Media/Sync Architecture Specification (`v1.0`)

> **Status**: Frozen Executable Engineering Specification  
> **Contract Alignment**: `E:/ChuniPort/contracts/ffi_contract.h`, `crates/chuni-types/src/lib.rs`, `E:/ChuniPort/contracts/audio_decoder.json`, `specs/corpus_audit.json`  
> **Target Crates & Tools**: `chuni-vfs`, `chuni-media-img`, `chuni-media-audio`, `chuni-net`, `chuni-pack`, `chuni-ffi`, `tools/chuni-packer`, `tools/chuni-sync-server`  
> **Clean-Room Invariant**: Strictly plaintext/open-format driven. Zero execution, linking, inspection, or packaging of `.exe`/`.dll`/`.asi` binaries; zero modification to `E:/Game/mate`.

---

## 1. Cross-Major-Version Layered Overlay VFS & Zero-Hardcode Hot Upgrade (`crates/chuni-vfs`)

### 1.1 Empirical Corpus Baseline (`specs/corpus_audit.json`)
All algorithms in `chuni-vfs` MUST satisfy the real-disk invariants audited across `A000 + A001 + A900`:
- **Layer Distribution**:
  - `data/A000`: `data.conf` -> `CHUNITHM 2.50.00`, `1,699` `Music.xml`, `1,708` `CueFile.xml`, `22` `ReleaseTag.xml`.
  - `option/A001`: `data.conf` -> `CHUNITHM 2.50.01`, `35` `Music.xml`, `28` `CueFile.xml`.
  - `option/A900`: **No `data.conf` present on disk**, `519` `Music.xml`, `292` `CueFile.xml`, contains extra/variant XML tags (`<rightsInfoName>`, `<musicLableID>`, `<previewStartTime>`, `<resourceVersion>`, `<type><str>ID_05</str></type>`) and backup files (`Music.xml.bak`).
  - **Merged Total**: `2,253` XMLs -> **`2,246` unique `music_id`s** (`7` songs overridden across layers; `2,245` enabled, `1` with `<disableFlag>true</disableFlag>`), `8,176` enabled charts, `2,023` unique `CueFile` entries.

### 1.2 Layer Discovery & Total Priority Ordering (Zero Hardcoding for `v2.60` / `v3.00`)
`LayeredVfs::mount(cfg: VfsMountConfig) -> ChuniResult<Self>` discovers and mounts layers across four priority bands without hardcoding any folder names (`A001`..`A999` or future `B001`, `v3_pack`, etc.):

1. **`data.conf` Tolerant Parser (`pub fn parse_data_conf(text: &str) -> Option<DataVersion>`)**:
   - Strip UTF-8 BOM (`\u{FEFF}`). Ignore empty lines and lines starting with `#` or `;`.
   - Track `[Section]` headers case-insensitively. Under `[Version]`, parse `key = value` (trimming spaces/tabs around `=`):
     - `Name` -> `String` (default `"CHUNITHM"`)
     - `VerMajor` -> `u32`
     - `VerMinor` -> `u32`
     - `VerRelease` -> `u32`
   - Return `Some(DataVersion { name, major, minor, release })` if at least `VerMajor` and `VerMinor` parsed cleanly; otherwise `None`.
   - **Version Tuple Comparison Rule**: Always compare versions numerically by `(ver.major, ver.minor, ver.release)` rather than lexicographically on `ver.name`, so a major title rename in `v2.60` or `v3.00` (e.g. `"CHUNITHM FUTURE"` `3.00.00`) strictly sorts higher than `"CHUNITHM"` `2.50.01`.

2. **Two-Pass Option Layer Ordering (Handling `data.conf`-less Option Packs like `A900`)**:
   - **Natural Directory Key**: For any child directory `dir_name` inside `cfg.option_dir`, compute `nat_key(dir_name)`:
     - If `dir_name` matches ASCII `[A-Za-z](\d+)` (e.g. `A001`, `A900`, `A999`), key is `(0u8, prefix_upper_byte, digits.parse::<u32>(), dir_name.to_ascii_uppercase())`.
     - Otherwise `(1u8, 0u8, 0u32, dir_name.to_ascii_uppercase())`.
   - **Pass 1 (Inherit Sort Version Anchor for `data.conf`-less Mods)**:
     - Pre-sort discovered `option_dir/*` directories by `nat_key`.
     - Initialize `running_ver: (u32, u32, u32) = base_layer.version.map(|v| (v.major, v.minor, v.release)).unwrap_or((0, 0, 0))`.
     - For each candidate option directory in `nat_key` order:
       - If `<dir>/data.conf` parses to `Some(v)`: `sort_ver = (v.major, v.minor, v.release)`; `running_ver = running_ver.max(sort_ver)`; `meta_version = Some(v)`.
       - If `<dir>/data.conf` is absent (e.g. `option/A900`): `sort_ver = running_ver`; `meta_version = None`.
   - **Pass 2 (Authoritative Version-First Sort)**:
     - Sort all `option_dir/*` directories by `(sort_ver, nat_key)`.
     - **Verification Trace**:
       - Real disk (`A000` `2.50.0`, `A001` `2.50.1`, `A900` `None`): `A000` < `A001 ((2,50,1), A001)` < `A900 ((2,50,1), A900)`.
       - Hot upgrade adding `option/A999` (`data.conf` `2.60.0`): `A000` < `A001` < `A900` < `A999 ((2,60,0), A999)`.
       - Out-of-order directory number `option/A002` (`2.60.0`) vs `option/A050` (`2.50.2`): `A050 ((2,50,2))` < `A002 ((2,60,0))` — primary `(VerMajor, VerMinor, VerRelease)` ordering strictly wins.

3. **Global Priority Bands**:
   | Band | `source_kind` | Config Source | `priority` Assignment |
   | :--- | :--- | :--- | :--- |
   | Band 0 | `"base"` | `cfg.base_data_dir` | `0` |
   | Band 1 | `"option"` | `cfg.option_dir/*` (sorted by Pass 2) | `1000 + idx as i32` |
   | Band 2 | `"extra"` | `cfg.extra_layers[i]` (in user slice order) | `10000 + i as i32` |
   | Band 3 | `"chupack"` | `cfg.pack_paths[i]` (dir or `.chupack` zip, in slice order) | `20000 + i as i32` |

   - **Nested Multi-Layer Root Expansion**: If an entry in `extra_layers` or `pack_paths` itself contains `data/A000` and/or `option/*` sub-trees, expand its internal sub-layers using the exact same `base < option/*` rule within its slot.
   - **`effective_version` Calculation**: Fold across all mounted layers (`0..N`): pick the `DataVersion` with maximum `(major, minor, release)` (also checking `pack_manifest.json`'s `effective_version` for `.chupack` mounts).

### 1.3 Virtual Path Normalization, Hygiene Filter & Dual Overlay Semantics
1. **Canonical Virtual Relative Path (`norm_rel_path`)**:
   - Replace `\` with `/`, trim leading `/` or `./`, collapse consecutive `//`.
   - Reject any path segment equal to `..` or containing NUL bytes with `ChuniError::InvalidArg`.
   - **Case-Insensitive Lookup Key**: `norm_key = norm_rel_path.to_ascii_lowercase()`. This guarantees identical cross-platform resolution on Windows (NTFS) and case-sensitive Android/Linux/iOS filesystems (e.g. `cueFile/...` vs `cuefile/...`).
   - **Clean-Room Binary & Backup Filter**: While indexing any layer, unconditionally skip files ending with `.exe`, `.dll`, `.asi`, `.pdb`, `.bak`, `.tmp`, or residing under `user_data/`.

2. **Level A — File-Level Overlay (`FileIndex`)**:
   - Maps `norm_key: Box<str>` -> `FileBacking { layer_idx: u16, rel_path: Box<str> }` (for directory layers, `physical_path = layers[layer_idx].root.join(&rel_path)`; for `.chupack` zip archives, `zip_entry_name`).
   - Folding layers in strictly ascending `priority` order overwrites `FileIndex[norm_key]`, so `read_bytes(rel_path)` and `resolve_physical_path(rel_path)` ALWAYS return the highest-priority physical version of any `.c2s`, `.dds`, `.acb`, `.awb`, or `.ini` file.

3. **Level B — XML Record-Level Merge (by Semantic Integer `<id>`)**:
   - **Tolerant Byte-to-UTF8 Decoding**: If input starts with `EF BB BF`, strip BOM; attempt `std::str::from_utf8(bytes)`; on failure decode with `encoding_rs::SHIFT_JIS.decode_without_bom_handling(bytes)`.
   - **Streaming Tolerant XML Parser (`quick-xml`)**:
     - Use event-based `quick_xml::Reader` (or tolerant helper functions).
     - **Unknown XML Elements MUST Never Panic**: Any unrecognized tag (`<rightsInfoName>`, `<musicLableID>`, `<previewStartTime>`, `<resourceVersion>`, or future `v2.60`/`v3.00` elements) MUST be skipped cleanly to its matching `Event::End` without error.
     - Malformed individual XML files record a non-fatal diagnostic and skip that single XML file so 1 corrupt mod file never crashes a 2,246-song mount.
   - **`Music.xml` Extraction & Record Merge (`BTreeMap<i32, InternalMusicEntry>`)**:
     - Primary key: `<MusicData><name><id>` parsed as `i32` (fallback: digits of `<dataName>musicXXXX</dataName>`).
     - `<disableFlag>`: `bool`. If a higher-priority layer overrides an existing `music_id` and sets `<disableFlag>true</disableFlag>`, the merged record marks `disabled = true` and is **excluded** from active `query_catalog` and `VfsVersionInfo.music_count` (matching corpus audit: `2,245` active enabled songs out of `2,246` unique IDs). If a higher layer sets `<disableFlag>false</disableFlag>`, it re-enables.
     - `<firstLock>`: maps to `MusicEntry.is_locked_by_default`.
     - `<genreNames><list><StringID>`: take first `<StringID>`'s `<id>` -> `genre_id` and `<str>` -> `genre_name`.
     - `<worldsEndTagName>`: if `<id> >= 0` and `<str>` is non-empty and `!= "Invalid"`, set `worlds_end_tag = Some(str)` else `None`.
     - `<starDifType>`: `u32` -> `worlds_end_star` (note: SEGA stores `1..=9` step value, e.g. `7` = 4 stars; preserve raw `u32` value consistently).
     - `<fumens><MusicFumenData>` -> `ChartSlot`:
       - **`diff_idx` MUST come from `<type><id>` (`0..=5`)**, NEVER from the `.c2s` filename (corpus `music8144` uses `8144_04.c2s` for `type.id = 5`!).
       - Decimal constant:
         ```rust
         let constant = if enabled && level > 0 {
             (level as f64) + (level_decimal as f64) / 100.0
         } else {
             0.0
         };
         ```
       - **Slot-Level + File-Level Decoupled Override**:
         - When a higher-priority `Music.xml` overrides an existing `music_id`, update top-level metadata and replace/insert each `ChartSlot` by `diff_idx` present in `<fumens>`.
         - Resolve `jaket_rel_path` and each `chart_rel_path` against `FileIndex`: check `<winning_xml_vfs_dir>/<file_name>` first; if absent in `FileIndex` (e.g. partial patch in a renamed mod folder that omitted base jacket or lower-difficulty `.c2s`), fallback to `<previous_record_vfs_dir>/<file_name>`.
   - **`CueFile.xml` Merge (`BTreeMap<i32, CueFileEntry>`)**:
     - Keyed by `<CueFileData><name><id>`. Resolves `acb_rel_path` and `awb_rel_path` relative to the `CueFile.xml` VFS directory (`cueFile/cueFileXXXXXX/<path>`) via `FileIndex` with fallback to lower-layer directory.
   - **`ReleaseTag.xml` & Other Metadata (`Stage.xml`, `Chara.xml`, `Skill.xml`, `Course.xml`, `Event.xml`)**:
     - Parsed tolerantly into `BTreeMap<(String, i32), NamedAssetEntry>` keyed by `(kind, <name><id>)`. If `MusicEntry.release_tag_name` was empty in XML, enrich from `ReleaseTag` map by `release_tag_id`.
   - **Translation Dictionary (`chusan_trans.txt`)**:
     - Line format `source_jp|translated_zh` (also tolerate `\t` if `|` absent; trim trailing `\r`/`\t`/spaces, skip blank lines and `#`/`;` comments).
     - Lookup exact match on `entry.name` -> `translated_name`, `entry.artist` -> `translated_artist`, and optionally genre translation.

4. **Dual Catalog Modes (`CatalogMode`)**:
   - `CatalogMode::FreePracticeAll`: Exposes all non-disabled `MusicEntry` records (`disabled == false`) regardless of `is_locked_by_default`.
   - `CatalogMode::CareerProgress`: Filters out `is_locked_by_default == true` songs (unless unlocked via career progression filter), modeling arcade progression.
   - `query_catalog(&self, filter: &CatalogFilter) -> Vec<MusicEntry>`:
     - Applies `filter.catalog_mode.unwrap_or(self.default_catalog_mode)`.
     - Filters by case-insensitive substring `query` across `(name, translated_name, sort_name, artist, translated_artist)`, exact `genre_id`, `include_worlds_end` (default `true`; when `Some(false)`, exclude entries where only `diff_idx == 5` is enabled or `id >= 8000` World's End entries), and chart criteria (`diff_idx`, `min_constant`, `max_constant` matching at least one enabled `ChartSlot`).
     - Deterministic sort by `(entry.id)` ascending, then applies `offset` (default `0`) and `limit` (default `usize::MAX`).

### 1.4 `rayon` Parallel Scan & `<= 32 MB` Resident Memory Budget
- **Two-Stage Parallel-Parse + Deterministic-Fold**:
  1. Per layer `L_k`, walk directories (`walkdir`) collecting file entries into `FileIndex` and collecting XML file paths.
  2. Parse all XML files within `L_k` in parallel via `xml_paths.par_iter().filter_map(...)` using `rayon`, returning lightweight parsed structs.
  3. Fold parsed structs sequentially across `L_0 .. L_n` in ascending `priority` order into the `BTreeMap` catalogs. (Guarantees 100% deterministic override behavior independent of thread scheduling.)
- **Strict Memory Budget Proof (`<= 32 MB` ceiling)**:
  - **NEVER** load `.c2s` (`8,205` files ≈ 180 MB), `.dds` (`2,246+` files ≈ 250 MB), or `.acb`/`.awb` (`2,023` pairs ≈ 6.2 GB) into memory during `mount`! All payloads are read strictly on-demand via `read_bytes(rel_path)`.
  - `FileIndex` (~35,000 files × ~72 B `Box<str>` + `FileBacking`): **~2.5 MB**.
  - `MusicEntry` catalog (`2,246` entries × ~680 B): **~1.5 MB**.
  - `CueFileEntry` (`2,023` entries × ~128 B) + `NamedAssetEntry` + `chusan_trans` map: **~1.5 MB**.
  - **Total Resident Footprint**: **~5.5 MB** (`< 18%` of the `32 MB` budget, leaving ample headroom for `5,000+` songs in `v3.00`).

### 1.5 Canonical `chuni-vfs` Rust Public API
```rust
pub struct LayeredVfs { /* thread-safe immutable post-mount indices */ }

impl LayeredVfs {
    pub fn mount(cfg: VfsMountConfig) -> ChuniResult<Self>;
    pub fn version_info(&self) -> VfsVersionInfo;
    pub fn query_catalog(&self, filter: &CatalogFilter) -> Vec<MusicEntry>;
    pub fn get_music(&self, music_id: i32) -> Option<&MusicEntry>;
    pub fn get_cue(&self, cue_id: i32) -> Option<&CueFileEntry>;
    pub fn read_bytes(&self, rel_path: &str) -> ChuniResult<Vec<u8>>;
    pub fn resolve_physical_path(&self, rel_path: &str) -> Option<PathBuf>;
    pub fn config(&self) -> &VfsMountConfig;
}

pub fn parse_data_conf(text: &str) -> Option<DataVersion>;
```

---

## 2. Zero-Leak, Thread-Safe C-ABI FFI Handle Registry & Memory Lifecycle (`crates/chuni-ffi`)

### 2.1 Frozen 10-Group C-ABI Contract Mapping (`E:/ChuniPort/contracts/ffi_contract.h`)
`crates/chuni-ffi` compiles as `lib.name = "chuni_core"` (`crate-type = ["cdylib", "staticlib", "rlib"]`) and MUST export **all 17 `extern "C"` functions** across the 10 contract groups with exact C signatures:

| Group | C Symbol (`#[no_mangle] pub unsafe extern "C" fn`) | Inputs (JSON / Scalar) | Success Return | Error Sentinel | Ownership / Free Rule |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Error & Mem** | `chuni_last_error() -> *const c_char` | `(void)` | Non-null UTF-8 `*const c_char` | Empty `""` if none | **Borrowed** TLS ptr (DO NOT free!) |
| | `chuni_string_free(ptr: *mut c_char)` | `char*` (nullable) | `void` | No-op on `NULL` | Reclaims `CString::into_raw` |
| | `chuni_buffer_free(ptr: *mut u8, len: usize)` | `uint8_t*, size_t` | `void` | No-op on `NULL` | Reclaims `Box::<[u8]>::into_raw` |
| **2. VFS Mount** | `chuni_vfs_mount(config_json: *const c_char) -> i64` | `VfsMountConfig` JSON | Handle `> 0` | `<= 0` error code | Free via `chuni_vfs_unmount` |
| | `chuni_vfs_unmount(handle: i64)` | `int64_t handle` | `void` | No-op if invalid | Drops registry `Arc<LayeredVfs>` |
| **3. VFS Version** | `chuni_vfs_version_info(handle: i64) -> *mut c_char` | `int64_t handle` | `VfsVersionInfo` JSON | `NULL` | `chuni_string_free` |
| **4. Catalog** | `chuni_catalog_query(handle: i64, filter_json: *const c_char) -> *mut c_char` | `handle`, optional `CatalogFilter` JSON (`NULL`/`""` -> default) | `Vec<MusicEntry>` JSON | `NULL` | `chuni_string_free` |
| **5. Chart** | `chuni_chart_load(handle: i64, music_id: i32, diff_idx: i32, opts_json: *const c_char) -> *mut c_char` | `handle`, `music_id`, `diff_idx`, optional `ChartCompileOpts` JSON | `CompiledChart` JSON | `NULL` | `chuni_string_free` |
| **6. Session** | `chuni_session_create(chart_json: *const c_char, judge_cfg_json: *const c_char) -> i64` | `CompiledChart` JSON, optional `JudgeConfig` JSON (`NULL`/`""` -> default) | Session handle `> 0` | `<= 0` error code | Free via `chuni_session_destroy` |
| | `chuni_session_step(sess: i64, now_ms: f64, slider_mask32: u32, air_mask6: u8, air_motion: i8) -> *mut c_char` | `sess`, frame inputs | `SessionStepOutput` JSON | `NULL` | `chuni_string_free` |
| | `chuni_session_result(sess: i64) -> *mut c_char` | `sess` | `SessionResult` JSON | `NULL` | `chuni_string_free` |
| | `chuni_session_destroy(sess: i64)` | `sess` | `void` | No-op if invalid | Drops `Arc<Mutex<JudgeSession>>` |
| **7. Image** | `chuni_media_decode_image(handle: i64, vfs_rel_path: *const c_char, out_w: *mut u32, out_h: *mut u32, out_len: *mut usize) -> *mut u8` | `handle`, `vfs_rel_path`, non-null out ptrs | Non-null RGBA8888 `*mut u8`, writes `*out_w`, `*out_h`, `*out_len = w*h*4` | `NULL` (zeros out ptrs) | **`chuni_buffer_free(ptr, *out_len)`** |
| **8. Audio** | `chuni_media_transcode_audio_to_path(handle: i64, cue_id: i32, out_wav_path: *const c_char) -> i32` | `handle`, `cue_id`, `out_wav_path` | `0` (`OK`) | Non-zero `i32` (`< 0`) | Output written atomically to disk |
| **9. Network** | `chuni_net_load_segatools(ini_path: *const c_char) -> *mut c_char` | `ini_path` | `SegatoolsProfile` JSON | `NULL` | `chuni_string_free` |
| | `chuni_net_request(profile_json: *const c_char, action: *const c_char, payload_json: *const c_char) -> *mut c_char` | `SegatoolsProfile` JSON, `action`, optional `payload_json` | Response JSON | `NULL` | `chuni_string_free` |
| **10. Packer** | `chuni_pack_import_or_upgrade(src_path: *const c_char, dst_pack_dir: *const c_char, progress_json_path: *const c_char) -> *mut c_char` | `src_path`, `dst_pack_dir`, nullable `progress_json_path` | `PackUpgradeReport` JSON | `NULL` | `chuni_string_free` |

### 2.2 Standard Error Codes & Thread-Local `LAST_ERROR` + `catch_unwind` Firewall
1. **Canonical Negative Error Codes** (for `int64_t` handle functions and `int32_t` status functions):
   - `0`: Success (`int32_t` status only; handles are strictly `>= 1`).
   - `-1`: `ChuniError::InvalidArg` (null required pointer, invalid UTF-8, unknown/stale handle, invalid JSON).
   - `-2`: `ChuniError::NotFound` (missing VFS path, `music_id`, `diff_idx`, or `cue_id`).
   - `-3`: `ChuniError::Parse` (XML / `.c2s` / INI / manifest parse error).
   - `-4`: `ChuniError::Io` (filesystem or SQLite error).
   - `-5`: `ChuniError::Media` (unrecoverable image/audio error).
   - `-6`: `ChuniError::Network` (fatal invalid profile/request config; note transient offline states in `upsert_playlog` succeed via offline queue!).
   - `-7`: `ChuniError::Internal`.
   - `-99`: Caught Rust panic across FFI boundary.

2. **Panic Firewall & Thread-Local Error Storage Pattern**:
   - Unwinding across `extern "C"` is immediate Undefined Behavior. **Every** exported symbol MUST wrap its body in `std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| ...))`.
   - **Important TLS Lifecycle Rule**: Clear `LAST_ERROR` at the start of business FFI functions (`mount`, `query`, `load`, `step`, `decode`, `transcode`, `net_*`, `pack_*`), **NEVER** clear `LAST_ERROR` inside `chuni_last_error`, `chuni_string_free`, or `chuni_buffer_free` (so `try { ... } finally { free(...); }` in Dart/C++ can still read `chuni_last_error()` after freeing earlier buffers!).

   ```rust
   use std::cell::RefCell;
   use std::ffi::{c_char, CStr, CString};

   thread_local! {
       static LAST_ERROR: RefCell<CString> = RefCell::new(CString::default());
   }

   pub fn clear_last_error() {
       LAST_ERROR.with(|slot| {
           *slot.borrow_mut() = CString::default();
       });
   }

   pub fn set_last_error(msg: impl Into<String>) {
       let sanitized = msg.into().replace('\0', " ");
       let cstr = CString::new(sanitized).unwrap_or_default();
       LAST_ERROR.with(|slot| {
           *slot.borrow_mut() = cstr;
       });
   }

   #[no_mangle]
   pub unsafe extern "C" fn chuni_last_error() -> *const c_char {
       std::panic::catch_unwind(|| {
           LAST_ERROR.with(|slot| slot.borrow().as_ptr())
       })
       .unwrap_or(c"".as_ptr())
   }
   ```

### 2.3 ABA-Proof Thread-Safe `HandleRegistry<T>`
- Uses a global monotonically increasing `AtomicI64` starting at `1` (`NEXT_HANDLE_ID`), **never recycling IDs** for the lifetime of the process (preventing ABA stale-handle collisions across worker threads / Dart isolates).
- Lock granularity: `parking_lot::RwLock<HashMap<i64, Arc<T>>>` holds the map only long enough to clone or remove the `Arc<T>` (`O(1)` nanoseconds). Heavy I/O (`chart_load`, `decode_image`, `transcode_audio`) runs **outside** the registry lock on the cloned `Arc<LayeredVfs>`.
- For mutable `JudgeSession`, store `HandleRegistry<parking_lot::Mutex<JudgeSession>>` so concurrent sessions never contend with each other, and concurrent `chuni_session_destroy(sess)` while `chuni_session_step(sess)` is running safely waits for the `Arc` refcount to hit zero without Use-After-Free.

```rust
use once_cell::sync::Lazy;
use parking_lot::{Mutex, RwLock};
use std::collections::HashMap;
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Arc;

static NEXT_HANDLE_ID: AtomicI64 = AtomicI64::new(1);

pub struct HandleRegistry<T> {
    map: RwLock<HashMap<i64, Arc<T>>>,
}

impl<T> HandleRegistry<T> {
    pub fn new() -> Self {
        Self { map: RwLock::new(HashMap::new()) }
    }

    pub fn insert(&self, val: T) -> i64 {
        let id = NEXT_HANDLE_ID.fetch_add(1, Ordering::Relaxed);
        self.map.write().insert(id, Arc::new(val));
        id
    }

    pub fn get(&self, id: i64) -> Option<Arc<T>> {
        if id <= 0 { return None; }
        self.map.read().get(&id).cloned()
    }

    pub fn remove(&self, id: i64) -> bool {
        if id <= 0 { return false; }
        self.map.write().remove(&id).is_some()
    }
}

pub static VFS_REGISTRY: Lazy<HandleRegistry<LayeredVfs>> = Lazy::new(HandleRegistry::new);
pub static SESSION_REGISTRY: Lazy<HandleRegistry<Mutex<JudgeSession>>> = Lazy::new(HandleRegistry::new);
```

### 2.4 Zero-Leak `CString` & `Box<[u8]>` Allocation Pairing (STRICT Prohibition on `Vec::from_raw_parts(ptr, len, len)`)

> [!CAUTION]
> **Allocator UB Ban**: NEVER convert a `Vec<u8>` directly via `(vec.as_mut_ptr(), vec.len()); mem::forget(vec)` and free it with `Vec::from_raw_parts(ptr, len, len)`! A `Vec<u8>` routinely has `capacity > len`; passing `capacity = len` to the global allocator during deallocation passes a mismatched `Layout` size, causing immediate heap corruption / Undefined Behavior on Windows Heap, Android Scudo, and iOS libmalloc.

**Mandatory Exact `Box<[u8]>` Implementation Pattern**:
1. **String Pairing (`char*`)**:
   ```rust
   pub fn into_c_string_ptr(s: String) -> *mut c_char {
       let clean = if s.as_bytes().contains(&0) { s.replace('\0', " ") } else { s };
       match CString::new(clean) {
           Ok(cstr) => CString::into_raw(cstr),
           Err(_) => std::ptr::null_mut(),
       }
   }

   #[no_mangle]
   pub unsafe extern "C" fn chuni_string_free(ptr: *mut c_char) {
       let _ = std::panic::catch_unwind(|| {
           if !ptr.is_null() {
               drop(CString::from_raw(ptr));
           }
       });
   }
   ```
2. **Buffer Pairing (`uint8_t*` + `size_t len`)**:
   ```rust
   /// Shrinks Vec<u8> excess capacity to exact `len` via `into_boxed_slice()` before leaking.
   pub fn into_raw_boxed_buffer(buf: Vec<u8>) -> (*mut u8, usize) {
       let boxed: Box<[u8]> = buf.into_boxed_slice(); // Guarantee: allocation layout size == len
       let len = boxed.len();
       let raw_slice: *mut [u8] = Box::into_raw(boxed);
       (raw_slice as *mut u8, len)
   }

   #[no_mangle]
   pub unsafe extern "C" fn chuni_buffer_free(ptr: *mut u8, len: usize) {
       let _ = std::panic::catch_unwind(|| {
           if ptr.is_null() {
               return;
           }
           let raw_slice: *mut [u8] = std::ptr::slice_from_raw_parts_mut(ptr, len);
           drop(Box::from_raw(raw_slice));
       });
   }
   ```

### 2.5 Dart `dart:ffi`, Android NDK r27 & iOS XCFramework ABI Compatibility Checklist
1. **Windows x64 (`x86_64-pc-windows-msvc` -> `dist/win-x64/chuni_core.dll`)**:
   - All 17 `#[no_mangle] pub unsafe extern "C"` symbols appear undecorated in the PE Export Table (`.edata`).
2. **Android NDK r27 (`aarch64-linux-android` & `x86_64-linux-android` -> `libchuni_core.so`)**:
   - Build via `cargo ndk -t arm64-v8a -t x86_64 build --release -p chuni-ffi`.
   - **Android 15+ 16KB Page Alignment**: Ensure ELF `PT_LOAD` segments align to 16KB (`-C link-arg=-Wl,-z,max-page-size=16384`; default in NDK r27c, explicit flag recommended).
   - **No JNI Bridge Overhead**: Flutter/Dart calls C-ABI directly via `DynamicLibrary.open('libchuni_core.so')` packaged in `android/app/src/main/jniLibs/{arm64-v8a,x86_64}/`. All 17 symbols MUST be `STB_GLOBAL` `STT_FUNC` in ELF `.dynsym`.
3. **iOS Static XCFramework (`scripts/build_ios_xcframework.sh` -> `ChuniCore.xcframework`)**:
   - Targets: `aarch64-apple-ios` (device) and `aarch64-apple-ios-sim` (Apple Silicon Simulator; optional `lipo` with `x86_64-apple-ios` if installed).
   - **CRITICAL `strip = "symbols"` Override for Static Archives (`.a`)**:
     - Root `Cargo.toml` sets `[profile.release] strip = "symbols"`. Running symbol stripping on an iOS `staticlib` (`libchuni_core.a`) strips archive global symbol tables needed by `ld64`!
     - `build_ios_xcframework.sh` MUST export `CARGO_PROFILE_RELEASE_STRIP=none` (or `debuginfo`) when compiling `aarch64-apple-ios*` targets!
   - Package with `xcodebuild -create-xcframework -library <ios>/libchuni_core.a -headers <contracts_dir> -library <sim>/libchuni_core.a -headers <contracts_dir> -output ChuniCore.xcframework`.
   - **Xcode Dead-Strip Prevention**: Because Dart on iOS looks up symbols dynamically at runtime via `DynamicLibrary.process()`, Xcode's `Runner` target MUST link `libchuni_core.a` with `OTHER_LDFLAGS = -force_load $(PROJECT_DIR)/Frameworks/ChuniCore.xcframework/.../libchuni_core.a` (or reference a symbol dummy table in `AppDelegate.swift`) so `DEAD_CODE_STRIPPING = YES` retains all 17 `chuni_*` symbols!
4. **Dart `dart:ffi` Bindings (`bindings/dart/chuni_core_bindings.dart`)**:
   - Pure `dart:ffi` + `package:ffi/ffi.dart`:
     - Platform loader: Windows -> `chuni_core.dll`, Android -> `libchuni_core.so`, iOS/macOS -> `DynamicLibrary.process()`, Linux -> `libchuni_core.so`, plus optional override path parameter for unit tests.
     - Exact ABI types: `Int64`, `Int32`, `Uint32`, `Uint8`, `Int8`, `Double`, `Size`, `Pointer<Utf8>`, `Pointer<Uint8>`.
     - Every string-returning FFI call MUST follow:
       ```dart
       final ptr = _bindings.chuni_vfs_version_info(handle);
       if (ptr == nullptr) {
         throw ChuniFfiException(_readLastError());
       }
       try {
         return ptr.toDartString();
       } finally {
         _bindings.chuni_string_free(ptr);
       }
       ```
     - Every `chuni_media_decode_image` call MUST allocate `outW`/`outH`/`outLen` in `using((arena) { ... })`, copy `Uint8List.fromList(ptr.asTypedList(len))` inside `try`, and call `chuni_buffer_free(ptr, len)` in `finally`.
     - Integer handles (`int handle`) are `Send + Sync` safe across Dart `Isolate.run(...)` background workers.

---

## 3. Clean-Room Pluggable Audio Transcode Pipeline & Fallback State Machine (`crates/chuni-media-audio`)

### 3.1 `CueFile.xml` -> Source Resolution & Content-Addressed Disk WAV Cache
1. **Source Discovery Order (`chuni_media_transcode_audio_to_path(handle, cue_id, out_wav_path)`)**:
   - Lookup `CueFileEntry` via `vfs.get_cue(cue_id)` (returns `ChuniError::NotFound` -> `-2` ONLY if `cue_id < 0`; if `cue_id` is absent from `CueFile` map or its audio files cannot be decoded, check open-audio overrides first, and if `cue_id` exists in `CueFile` or `MusicEntry`, proceed through the fallback pipeline so gameplay never crashes). Specifically:
     - If `vfs.get_cue(cue_id)` returns `None`, return `-2` (`NotFound`) and set `LAST_ERROR`.
     - When `CueFileEntry` exists:
       1. Probe VFS for open-format overrides in the same cue directory (`<stem>.wav`, `<stem>.ogg`, `<stem>.flac`, `<stem>.mp3`).
       2. Resolve `awb_rel_path` and `acb_rel_path`: if backed by physical disk (`vfs.resolve_physical_path`), pass physical paths directly (`[awb_path, acb_path]`); if backed inside a `.chupack` zip, extract `[acb, awb]` once into `<cache_dir>/staging/cue_<id>/` via atomic `.tmp` rename so companion `.acb` + `.awb` sit side-by-side on disk for `vgmstream-cli`.
2. **Dual-Layer Disk WAV Cache & Atomic `.tmp` Rename**:
   - **WAV Header Validity Check (`is_valid_pcm_wav(path: &Path) -> bool`)**:
     - File exists, `metadata.len() > 44`, bytes `[0..4] == b"RIFF"` and `[8..12] == b"WAVE"`.
   - **Target Fast-Path**: If `is_valid_pcm_wav(out_wav_path)` is already `true`, return `0` immediately (`0 ms`).
   - **Shared `cache_dir` Content-Addressed Store** (when `vfs.config().cache_dir` is set):
     - Compute fast content fingerprint `sha256_16` over `(source_file_len, first_64KB, last_64KB)` of primary input file (`awb` or open audio).
     - Cache path: `<cache_dir>/audio/cue_{cue_id:06}_{sha256_16}.wav`.
     - If `is_valid_pcm_wav(&cache_wav)` is `true`, copy `cache_wav` to `out_tmp_path` and atomically rename `out_tmp_path -> out_wav_path`.
   - **Atomic Write Rule**:
     - Every stage writes ONLY to `<out_wav_path>.tmp.<pid>.<atomic_seq>` inside `out_wav_path.parent()`.
     - Never expose partial WAV headers to concurrent readers. On stage failure, `let _ = std::fs::remove_file(&tmp_path);` before falling through to the next stage. On stage success, atomically rename `std::fs::rename(&tmp_path, out_wav_path)` (and populate `cache_wav` via `.tmp` rename).

### 3.2 `audio_decoder.json` Configuration Contract
Aligned verbatim with `E:/ChuniPort/contracts/audio_decoder.json`:
```json
{
  "vgmstream_cli": "E:/ChuniPort/toolchain/bin/vgmstream-cli.exe",
  "vgmstream_available": true,
  "ffmpeg": "C:/Users/Administrator/AppData/Local/Programs/Python/Python313/Scripts/ffmpeg.exe",
  "ffmpeg_available": true,
  "output_format": "wav",
  "sample_rate": 48000,
  "channels": 2,
  "sample_fmt": "s16",
  "pcm_codec": "pcm_s16le",
  "ffmpeg_args": ["-y", "-ar", "48000", "-ac", "2", "-c:a", "pcm_s16le"],
  "vgmstream_args": ["-o", "{out_wav}", "{input}"],
  "fallback_synth_bpm_guide": true,
  "timeout_ms": 15000
}
```
- **Config Discovery Order**:
  1. Explicit `VfsMountConfig.audio_decoder_config` path (if `Some`).
  2. `E:/ChuniPort/contracts/audio_decoder.json` (if present on disk).
  3. Built-in auto-probe (`E:/ChuniPort/toolchain/bin/vgmstream-cli[.exe]` + `PATH` lookup for `vgmstream-cli` and `ffmpeg`) with `fallback_synth_bpm_guide: true`.

### 3.3 Four-Stage Deterministic Transcode & Fallback State Machine
All stages normalize output to **48,000 Hz, 16-bit Signed Little-Endian PCM, 2-Channel Stereo WAV**:

```mermaid
flowchart TD
    S0["Stage 0: Target / Content-SHA256 WAV Cache Check"] -->|Hit & Valid RIFF/WAVE| OK["Return 0 (OK)"]
    S0 -->|Miss| S1["Stage 1: Native Pure-Rust Decode (symphonia + hound)<br/>.wav / .ogg / .flac / .mp3 / .m4a"]
    S1 -->|Success -> 48kHz s16le 2ch| ATOMIC["Atomic Rename .tmp -> out_wav_path"]
    S1 -->|Unsupported / CRI @UTF or AFS2| S2A["Stage 2A: External vgmstream-cli Subprocess<br/>(No shell, timeout 15s, normalize to 48kHz 2ch s16le)"]
    S2A -->|Exit 0 & Valid WAV| ATOMIC
    S2A -->|Missing Tool / Non-Zero Exit / Unplayable Stream| S2B["Stage 2B: External ffmpeg Subprocess<br/>(-nostdin -y -i input -ar 48000 -ac 2 -c:a pcm_s16le)"]
    S2B -->|Exit 0 & Valid WAV| ATOMIC
    S2B -->|Missing Tool / Non-Zero Exit| S3["Stage 3: Pure-Rust BPM Guide Metronome Synth (hound)<br/>48kHz 16-bit Stereo Beat Track (880Hz Downbeat / 440Hz Beat)"]
    S3 --> ATOMIC
    ATOMIC --> OK
```

1. **Stage 1 (Pure-Rust `symphonia` + `hound`)**:
   - Matches open extensions/magic (`RIFF`, `OggS`, `fLaC`, `ID3`, MPEG sync).
   - Channel mapping: Mono -> duplicate `(L, L)`; Stereo -> `(L, R)`; `>2` ch -> take first 2 channels.
   - Resampling: If source `sr != 48_000`, perform linear interpolation resampling `ratio = src_sr as f64 / 48_000.0`, clamping samples to `[-1.0, 1.0]` -> `i16`.
2. **Stage 2A (`vgmstream-cli` Clean-Room Subprocess)**:
   - Security rule: Spawn directly via `std::process::Command::new(&vgmstream_exe)` with template substitution `"{out_wav}" -> tmp_raw_wav` and `"{input}" -> awb_or_acb_path` (try `.acb` first if paired `.awb` sits in same dir so cue metadata resolves, then `.awb` directly). **NEVER invoke `cmd.exe /c` or `/bin/sh -c`**.
   - Wait with bounded timeout (`timeout_ms`, default `15_000 ms`); kill child process on timeout.
   - Open `tmp_raw_wav` via `hound::WavReader`: if `sample_rate == 48_000 && channels == 2 && bits_per_sample == 16 && sample_format == Int`, rename directly; otherwise re-encode through Stage 1 normalizer into `48kHz / 16-bit / 2ch`.
3. **Stage 2B (`ffmpeg` Clean-Room Subprocess)**:
   - Direct `Command::new(&ffmpeg_exe)` with `["-nostdin", "-v", "error", "-y", "-i", input, "-ar", "48000", "-ac", "2", "-c:a", "pcm_s16le", "-f", "wav", tmp_wav]`.
4. **Stage 3 (BPM Metronome Guide Synthesizer Fallback — 100% Guaranteed Valid WAV)**:
   - Metadata input `AudioFallbackMeta { pub bpm: f64, pub duration_ms: f64, pub beats_per_bar: u32 }`:
     - When invoked from FFI `chuni_media_transcode_audio_to_path`, look up any `MusicEntry` referencing `cue_id` (quick header scan of its first enabled `.c2s` `BPM_DEF` if available, else `150.0` BPM, `beats_per_bar = 4`, `duration_ms = 30_000.0` or chart duration).
   - Synthesis formula at `SR = 48_000`:
     - Beat period `beat_samples = ((60.0 / bpm.clamp(40.0, 400.0)) * 48_000.0).round() as usize`.
     - For sample `n` in `0 .. total_samples`:
       - `beat_idx = n / beat_samples`, `t_in_beat = (n % beat_samples) as f64 / 48_000.0`.
       - Downbeat (`beat_idx % beats_per_bar == 0`): `freq = 880.0 Hz`, `amp = 0.25 * (-t_in_beat / 0.035).exp()`.
       - Weak beat: `freq = 440.0 Hz`, `amp = 0.14 * (-t_in_beat / 0.022).exp()`.
       - Sample `s = ((amp * (2.0 * PI * freq * t_in_beat).sin() + 0.015 * (2.0 * PI * 220.0 * (n as f64 / 48_000.0)).sin()) * 32767.0) as i16`.
       - Write `(s, s)` stereo frame via `hound::WavWriter`.
   - Guarantees **100% exit `0` and valid playable 48kHz 16-bit stereo WAV** even on machines without external codecs or with unreadable proprietary streams.

### 3.4 Canonical `chuni-media-img` & `chuni-media-audio` Public APIs
- **`chuni-media-img`** (Note from `corpus_audit.json`: MUST decode `DXT1` (2238), **`UNCOMPRESSED_RGB_16bit` (`R5G6B5` / `A1R5G5B5` / `A4R4G4B4` via `DDS_PIXELFORMAT` bitmasks, 7 real jackets!)**, `DXT3`, `DXT5` (301), `BC7`, uncompressed 24/32-bit RGB/RGBA/BGRA, plus `.png`/`.webp`/`.jpg`):
  ```rust
  pub struct DecodedRgba { pub width: u32, pub height: u32, pub rgba: Vec<u8> }
  pub fn decode_image_bytes(bytes: &[u8]) -> ChuniResult<DecodedRgba>;
  ```
- **`chuni-media-audio`**:
  ```rust
  #[derive(Debug, Clone)]
  pub struct AudioFallbackMeta { pub bpm: f64, pub duration_ms: f64, pub beats_per_bar: u32 }
  #[derive(Debug, Clone, Serialize, Deserialize)]
  pub struct AudioTranscodeReport { pub backend_used: String, pub sample_rate: u32, pub channels: u16, pub duration_ms: f64, pub cached: bool }
  pub struct AudioPipeline { /* parsed decoder config */ }
  impl AudioPipeline {
      pub fn from_config_path(path: Option<&Path>) -> Self;
      pub fn transcode_to_wav(&self, input_paths: &[PathBuf], out_wav_path: &Path, meta: &AudioFallbackMeta) -> ChuniResult<AudioTranscodeReport>;
  }
  ```

---

## 4. Configurable Network Sync Stack & Offline Retry Queue (`crates/chuni-net` & `tools/chuni-sync-server`)

### 4.1 Plaintext `segatools.ini` & `DEVICE/felica.txt` Parsing Model
`pub fn load_segatools_profile(ini_path: &Path) -> ChuniResult<SegatoolsProfile>`:
1. **INI Decoding**: Read `ini_path` (UTF-8 / BOM / Shift-JIS fallback). Strip `;` and `#` comment lines. Store all sections and keys in `raw_sections: BTreeMap<String, BTreeMap<String, String>>` (preserving raw string values while matching known section/key names case-insensitively):
   - `[dns] default` -> `default_server` (default `"127.0.0.1:18080"` if missing).
   - `[dns] AimeDB` -> split optional `:port` into `aime_host` and `aime_port` (default `22345`).
   - `[keychip] id` -> `keychip_id` (e.g. `"A624-49778303437"`).
   - `[keychip] subnet` -> `subnet` (e.g. `"192.168.1.0"`).
2. **Card ID Auto-Discovery & Dual Format Validation (Critical Real-Corpus Rule)**:
   - Probe `<ini_dir>/DEVICE/felica.txt`, then `<ini_dir>/DEVICE/aime.txt` (read-only!).
   - Trim whitespace/newlines and take the first non-empty, non-comment line.
   - **Dual Format Acceptance**:
     - **16-hex-character FeliCa IDm** (`len == 16 && chars.all(|c| c.is_ascii_hexdigit())`, verified on real `E:/Game/mate/bin/DEVICE/felica.txt`!), normalized to uppercase ASCII; **OR**
     - **20-decimal-digit Aime Access Code** (`len == 20 && chars.all(|c| c.is_ascii_digit())`).
   - Populate `felica_access_code: Option<String>`.
3. **Clean-Room Read-Only Protection for `offline_db_path`**:
   - Parse optional `[chuniport] offline_db_path` and `[chuniport] network_codec_path`.
   - **Redline Guard**: When `ini_path` resides inside a read-only game directory (e.g. `E:/Game/mate/bin/segatools.ini`) and `offline_db_path` is `None`, **NEVER** automatically create a SQLite database inside `ini_path.parent()`! Leave `offline_db_path: None` during `load_segatools_profile`, and when `NetSyncClient` needs a fallback local DB path while `offline_db_path` is `None`, default to `std::env::temp_dir().join("chuniport_offline.db")` (respecting `TEMP=E:/ChuniPort/toolchain/tmp`).

### 4.2 `network_codec.json` Pluggable Transport & Codec Abstraction
Clean-room HTTP client (`ureq`) supporting uncompressed JSON and `flate2` zlib/gzip compression:
```json
{
  "base_url": "http://127.0.0.1:18080",
  "compression": "zlib",
  "timeout_ms": 3000,
  "headers": {
    "X-Client-Agent": "ChuniPort-Core/0.1"
  },
  "endpoints": {
    "ping": "/api/ping",
    "auth_login": "/api/auth/login",
    "get_user_data": "/api/user/data",
    "get_user_music": "/api/user/music",
    "upsert_playlog": "/api/user/playlog",
    "flush_offline_queue": "/api/user/sync_batch"
  }
}
```
- **Codec Wire Rules**:
  - `"none"`: `Content-Type: application/json`, UTF-8 JSON body.
  - `"zlib"`: Compress JSON bytes with `flate2::write::ZlibEncoder`, send `Content-Type: application/json` + `Content-Encoding: deflate`.
  - `"gzip"`: Compress JSON bytes with `flate2::write::GzEncoder`, send `Content-Type: application/json` + `Content-Encoding: gzip`.
  - Response decoding inspects `Content-Encoding` (`deflate` / `gzip` / identity) automatically on both client (`chuni-net`) and test server (`tools/chuni-sync-server`).

### 4.3 SQLite Local Save Schema (100% Lossless Across Major Upgrades)
Initialized in WAL mode (`PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;`):

```sql
CREATE TABLE IF NOT EXISTS user_profile (
    card_id          TEXT PRIMARY KEY,
    user_name        TEXT NOT NULL DEFAULT 'PLAYER',
    level            INTEGER NOT NULL DEFAULT 1,
    rating_current   REAL NOT NULL DEFAULT 0.0,
    rating_max       REAL NOT NULL DEFAULT 0.0,
    play_count       INTEGER NOT NULL DEFAULT 0,
    last_version     TEXT NOT NULL DEFAULT '2.50.00',
    updated_at_ms    INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS user_music_best (
    card_id            TEXT NOT NULL,
    music_id           INTEGER NOT NULL,
    diff_idx           INTEGER NOT NULL,
    best_score         INTEGER NOT NULL DEFAULT 0,
    max_combo          INTEGER NOT NULL DEFAULT 0,
    play_count         INTEGER NOT NULL DEFAULT 0,
    is_cleared         INTEGER NOT NULL DEFAULT 0,
    is_full_combo      INTEGER NOT NULL DEFAULT 0,
    is_all_justice     INTEGER NOT NULL DEFAULT 0,
    best_rank          TEXT NOT NULL DEFAULT 'D',
    best_single_rating REAL NOT NULL DEFAULT 0.0,
    chart_constant     REAL NOT NULL DEFAULT 0.0,
    updated_at_ms      INTEGER NOT NULL,
    PRIMARY KEY (card_id, music_id, diff_idx)
);

CREATE TABLE IF NOT EXISTS play_logs (
    id                 INTEGER PRIMARY KEY AUTOINCREMENT,
    client_tx_id       TEXT NOT NULL UNIQUE,
    card_id            TEXT NOT NULL,
    music_id           INTEGER NOT NULL,
    diff_idx           INTEGER NOT NULL,
    score              INTEGER NOT NULL,
    max_combo          INTEGER NOT NULL,
    justice_critical   INTEGER NOT NULL DEFAULT 0,
    justice            INTEGER NOT NULL DEFAULT 0,
    attack             INTEGER NOT NULL DEFAULT 0,
    miss               INTEGER NOT NULL DEFAULT 0,
    is_cleared         INTEGER NOT NULL DEFAULT 0,
    is_full_combo      INTEGER NOT NULL DEFAULT 0,
    is_all_justice     INTEGER NOT NULL DEFAULT 0,
    single_rating      REAL NOT NULL DEFAULT 0.0,
    played_at_ms       INTEGER NOT NULL,
    payload_json       TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_queue (
    id                 INTEGER PRIMARY KEY AUTOINCREMENT,
    client_tx_id       TEXT NOT NULL UNIQUE,
    action             TEXT NOT NULL,
    payload_json       TEXT NOT NULL,
    status             TEXT NOT NULL DEFAULT 'pending', -- 'pending' | 'synced' | 'failed'
    retry_count        INTEGER NOT NULL DEFAULT 0,
    next_retry_at_ms   INTEGER NOT NULL DEFAULT 0,
    last_error         TEXT,
    created_at_ms      INTEGER NOT NULL,
    synced_at_ms       INTEGER
);
```

- **High-Watermark Score Invariant**:
  - `user_music_best` is keyed strictly by `(card_id, music_id, diff_idx)` (`diff_idx` in `0..=5`).
  - On every local play or server merge, `ON CONFLICT(card_id, music_id, diff_idx) DO UPDATE` uses `MAX(best_score, excluded.best_score)`, `MAX(max_combo, excluded.max_combo)`, `MAX(is_cleared, ...)`, `MAX(is_full_combo, ...)`, `MAX(is_all_justice, ...)`, `MAX(best_single_rating, ...)`.
  - Lower-scoring replays NEVER overwrite higher personal bests, FC, or AJ lamps, and upgrading VFS data packs (`v2.50 -> v2.60 -> v3.00`) retains 100% of records by canonical `(music_id, diff_idx)`.

### 4.4 Offline Auto-Enqueue & Idempotent Reconnect Replay State Machine
1. **Idempotency Token (`client_tx_id`)**:
   - Every `upsert_playlog` payload carries a string `client_tx_id` (if omitted by caller, client deterministically assigns `tx_<sha256_hex(card_id|music_id|diff_idx|score|played_at_ms|nonce)[..32]>` and injects it into `payload_json` before saving).
2. **Local-First Atomic Commit**:
   - Begin SQLite transaction -> `INSERT OR IGNORE INTO play_logs` -> High-watermark upsert `user_music_best` -> `INSERT OR IGNORE INTO sync_queue (client_tx_id, action='upsert_playlog', status='pending', ...)` -> Commit.
3. **Online Attempt & Graceful Offline Fallback**:
   - Attempt HTTP POST to `/api/user/playlog`:
     - **HTTP 200 OK**: Update `sync_queue SET status='synced', synced_at_ms=now WHERE client_tx_id=?`, then opportunistically drain any older `status='pending'` rows in FIFO `id ASC` order. Return `{"ok": true, "synced": true, "offline_queued": false, "client_tx_id": "..."}`.
     - **Connection Refused / Timeout / DNS Failure / HTTP 5xx**: Update `sync_queue SET retry_count = retry_count + 1, next_retry_at_ms = now + min(300000, 1000 * (1 << min(retry_count, 8))), last_error = ?`. **Return valid JSON `{"ok": true, "synced": false, "offline_queued": true, "pending_count": N, "client_tx_id": "..."}`** (FFI returns non-null JSON, zero data loss!).
4. **Reconnect Idempotent Flush (`action = "flush_offline_queue"`)**:
   - Selects all `status = 'pending'` rows ordered by `id ASC` (ignoring backoff timer on explicit flush).
   - Uploads via `/api/user/sync_batch` (or sequential `/api/user/playlog`), marking each acknowledged `client_tx_id` as `'synced'`.
   - **Server Idempotency (`tools/chuni-sync-server`)**: Server enforces `UNIQUE(client_tx_id)` on `play_logs`; duplicate `client_tx_id` submissions execute `INSERT OR IGNORE` and return `200 OK {"ok": true, "duplicate": true}` without incrementing `play_count` twice.

---

## 5. `.chupack` Incremental Archive Format & Lossless Major-Version Upgrade Protocol (`crates/chuni-pack` & `tools/chuni-packer`)

### 5.1 `.chupack` Directory & Portable ZIP Archive Layout
A `.chupack` exists either as an **installed pack directory** (`dst_pack_dir`, directly mountable by `LayeredVfs`) or a **portable `.chupack` ZIP archive** (for mobile transfer / delta distribution):

```text
<dst_pack_dir_or_chupack_zip>/
├── pack_manifest.json          # Authoritative SHA-256 inventory & DataVersion snapshot
├── data.conf                   # Synthesized/copied highest effective [Version] data.conf
├── chusan_trans.txt            # Optional translation overlay
├── JudgeTiming.ini             # Optional timing configuration
├── music/                      # Merged or delta music/<musicXXXX>/{Music.xml, *.c2s, *.dds}
├── cueFile/                    # Merged or delta cueFile/<cueFileXXXXXX>/{CueFile.xml, *.acb, *.awb}
├── releaseTag/                 # ReleaseTagData XMLs
├── stage/                      # StageData XMLs (and other XML asset folders)
└── user_data/                  # PROTECTED USER SAVE ZONE (Directory packs only; NEVER in delta zips)
    ├── chuni_offline.db        # SQLite user_profile + user_music_best + play_logs + sync_queue
    └── scores.json             # Optional portable JSON score snapshot
```

### 5.2 `pack_manifest.json` Schema
```json
{
  "format_version": 1,
  "pack_kind": "full",
  "previous_version": { "name": "CHUNITHM", "major": 2, "minor": 50, "release": 1 },
  "effective_version": { "name": "CHUNITHM", "major": 2, "minor": 60, "release": 0 },
  "generated_at_ms": 1765843200000,
  "music_count": 2250,
  "files": {
    "data.conf": {
      "sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      "size": 182,
      "source_layer": "A999"
    },
    "music/music0242/Music.xml": {
      "sha256": "8f434346648f6b96df89dda901c5176b10a6d83961dd3c1ac88b59b2dc327aa4",
      "size": 3704,
      "source_layer": "A001"
    }
  }
}
```

### 5.3 Multi-Layer Diff & Incremental Import/Upgrade Algorithm (`import_or_upgrade`)
`pub fn import_or_upgrade(src_path: &Path, dst_pack_dir: &Path, progress_json_path: Option<&Path>) -> ChuniResult<PackUpgradeReport>`:

1. **Pre-Upgrade Inspection & User Data Snapshot**:
   - Read existing `<dst_pack_dir>/pack_manifest.json` (or `<dst_pack_dir>/data.conf`) to capture `previous_version: Option<DataVersion>` and `existing_files: BTreeMap<String, ManifestFileEntry>`.
   - **Count Protected User Records (`count_user_records(dst_pack_dir)`)**:
     - Scan `<dst_pack_dir>/user_data/` (and any root `*.db` / `scores.json`):
       - For SQLite `.db` files: open read-only via `rusqlite` (or include `chuni-net` / raw SQL check) and sum rows in `user_music_best` (fallback `play_logs`).
       - For `*.json` files inside `user_data/`: count JSON array elements or `"records"`/`"scores"` map entries.
     - Record `pre_user_records` and SHA-256 checksums of all files in `user_data/`.

2. **Source Layer Flattening (`src_path`)**:
   - `src_path` may be:
     - A full or partial game root containing `data/A000`, `bin/option/A001..A999`, or `option/A001..A999`;
     - A single layer directory (e.g., `A000` or a simulated `v2.60` patch root with `data.conf` + `option/A999` or direct `music/`);
     - A `.chupack` / `.zip` archive file.
   - Discover internal layers in `src_path` using Section 1.2's exact priority rules (`base < option/*` sorted by `(VerMajor, VerMinor, VerRelease)` then directory ordinal), **strictly excluding** `.exe`, `.dll`, `.asi`, `.pdb`, `.bak`, `.tmp`, and `user_data/**`.
   - Resolve `src_effective_map: BTreeMap<String, ResolvedSourceFile>` where higher-priority source layers override lower-priority source layers for the same canonical relative path (e.g. `option/A999/music/music9999/Music.xml` maps to canonical pack relative path `music/music9999/Music.xml`!).
   - Compute `new_version = max_by_numeric_tuple(previous_version, src_effective_version)`.

3. **Three-Way Incremental Apply (`Added` / `Updated` / `Unchanged`)**:
   - For each `(rel_path, src_file)` in `src_effective_map` (skipping `data.conf`, which is written canonically at step 4):
     - Compute streaming `src_sha256` (`64 KB` buffer, zero full-file RAM spike).
     - Compare against `existing_files.get(&rel_path)` (or existing file on disk if manifest was absent):
       - **Absent on destination**: stream copy to `<dst>/<rel_path>.tmp` -> atomic `fs::rename` to `<dst>/<rel_path>`; `added_files += 1`.
       - **Present with identical `sha256` & `size` & file exists**: skip disk write completely; `unchanged_files += 1`.
       - **Present with different `sha256`**: stream copy to `<dst>/<rel_path>.tmp` -> atomic `fs::rename` to `<dst>/<rel_path>`; `updated_files += 1`.
   - **Incremental Retention Rule**: Any file present in `existing_files` (from `v2.50` base) that is **not** in `src_effective_map` (because `src_path` was an incremental `v2.60` / `option/A999` patch!) MUST be **retained untouched** in `dst_pack_dir` and `manifest.files`, incrementing `unchanged_files += 1`!

4. **Canonical `data.conf`, Catalog Verification & Atomic Manifest Commit**:
   - Atomically write `<dst_pack_dir>/data.conf` reflecting `new_version` (`Name`, `VerMajor`, `VerMinor`, `VerRelease`).
   - Mount `LayeredVfs::mount` over `dst_pack_dir` to verify 0-error catalog load and obtain exact post-upgrade `music_count`.
   - Atomically write `<dst_pack_dir>/pack_manifest.json.tmp` -> `<dst_pack_dir>/pack_manifest.json`.

5. **Post-Upgrade User Save Integrity Verification**:
   - Re-verify every file under `<dst_pack_dir>/user_data/` has identical SHA-256 and `post_user_records == pre_user_records`. If any user record was lost or altered, return `ChuniError::Internal`.
   - Populate `PackUpgradeReport { previous_version, new_version, added_files, updated_files, unchanged_files, music_count, preserved_user_records: post_user_records, pack_manifest_path }`.

### 5.4 `diff-pack` Delta `.chupack` Builder (`tools/chuni-packer`)
- `chuni-packer diff-pack --base <old_manifest_or_dir> --src <new_dir> --out <delta.chupack>`:
  - Load `base_hashes` from `old/pack_manifest.json` (or hash `old_dir`).
  - Resolve `new_dir` overlay -> include ONLY files where `base_hashes.get(rel_path) != Some(&new_sha256)`.
  - Write `<delta.chupack>.tmp` ZIP archive (`Deflated` for XML/`.c2s`/`.txt`/`.json`, `Stored` for `.awb`/`.acb`/`.dds` if large or `Deflated` level 1) containing `data.conf`, `pack_manifest.json` (`pack_kind: "delta"`), and changed files, then atomically rename `<delta.chupack>.tmp -> <delta.chupack>`.

### 5.5 Atomic Progress Reporting (`progress_json_path`)
Whenever `progress_json_path` is `Some(p)`:
```json
{
  "stage": "copying",
  "current_file": "music/music0567/0567_04.c2s",
  "processed_files": 128,
  "total_files": 512,
  "percent": 25.0,
  "added_files": 4,
  "updated_files": 2,
  "unchanged_files": 122,
  "error": null
}
```
- Emit at `0%` (`"scanning"`), throttled every `32` files or `50 ms` during `"copying"`, during `"verifying"`, and at `100.0%` (`"completed"`, or `"failed"` with `"error"` string).
- Every update MUST write to `<p>.tmp` and `std::fs::rename` to `<p>` so concurrent UI polling threads on Flutter/Windows never observe half-written JSON.
