#ifndef CHUNI_CORE_FFI_CONTRACT_H
#define CHUNI_CORE_FFI_CONTRACT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * ChuniPort Core SDK — Frozen Cross-Account C-ABI Contract (v1)
 *
 * Clean-Room Cross-Platform 16-Track Touch & Air Rhythm Engine Core.
 * All UTF-8 JSON strings returned as `char*` MUST be freed with
 * `chuni_string_free`. Raw RGBA buffers returned as `uint8_t*` MUST be freed
 * with `chuni_buffer_free(ptr, len)`.
 * On error:
 *   - int64_t handle functions return <= 0 (0 or negative error code)
 *   - int32_t status functions return non-zero error code (0 == OK)
 *   - pointer functions return NULL
 * Call `chuni_last_error()` on the calling thread for a UTF-8 diagnostic
 * string (borrowed pointer valid until the next FFI call on the same thread).
 * ============================================================================ */

/* 1. Error & Memory Management */
const char* chuni_last_error(void);
void chuni_string_free(char* ptr);
void chuni_buffer_free(uint8_t* ptr, size_t len);

/* 2. Layered VFS Mount (A000 + option/A001..A999 + .chupack) */
int64_t chuni_vfs_mount(const char* config_json);
void chuni_vfs_unmount(int64_t handle);

/* 3. VFS Version & Layer Metadata */
char* chuni_vfs_version_info(int64_t handle);

/* 4. Catalog Query (1,699+ songs, decimal constants, translations, modes) */
char* chuni_catalog_query(int64_t handle, const char* filter_json);

/* 5. Chart Parse & Timeline Compile (.c2s -> dual render/judge timeline JSON) */
char* chuni_chart_load(
    int64_t handle,
    int32_t music_id,
    int32_t diff_idx,
    const char* opts_json
);

/* 6. Real-Time Judgement Session State Machine */
int64_t chuni_session_create(const char* chart_json, const char* judge_cfg_json);
char* chuni_session_step(
    int64_t sess,
    double now_ms,
    uint32_t slider_mask32,
    uint8_t air_mask6,
    int8_t air_motion
);
char* chuni_session_result(int64_t sess);
void chuni_session_destroy(int64_t sess);

/* 7. Image Decode (.dds RGBA8/DXT1-5/BC7, .png, .webp -> RGBA8888 buffer) */
uint8_t* chuni_media_decode_image(
    int64_t handle,
    const char* vfs_rel_path,
    uint32_t* out_w,
    uint32_t* out_h,
    size_t* out_len
);

/* 8. Audio Transcode / Cache Pipeline (CueFile -> 48kHz PCM WAV) */
int32_t chuni_media_transcode_audio_to_path(
    int64_t handle,
    int32_t cue_id,
    const char* out_wav_path
);

/* 9. Network Profile (segatools.ini / felica.txt) & Pluggable Sync Client */
char* chuni_net_load_segatools(const char* ini_path);
char* chuni_net_request(
    const char* profile_json,
    const char* action,
    const char* payload_json
);

/* 10. Cross-Version Incremental Pack Importer / Upgrader (.chupack) */
char* chuni_pack_import_or_upgrade(
    const char* src_path,
    const char* dst_pack_dir,
    const char* progress_json_path
);

#ifdef __cplusplus
}
#endif

#endif /* CHUNI_CORE_FFI_CONTRACT_H */
