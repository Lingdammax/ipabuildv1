//! Clean-room Authentic Audio Kit Exporter.
//!
//! Exports all 38 semantic BGM / Gate / UI / Voice / Gameplay Hit SFX slots from
//! `E:/Game/mate/data/sound` (`chu.h`, `chu_acf.h`, `chu.acb`, `chu.awb`) and catalogs
//! all 941 `chu.h` defines + all 66 `A000/systemVoice/` profiles into
//! `E:/ChuniPort/dist/extracted_audio_kit/`.
//!
//! Usage:
//!   cargo run --release -p chuni-media-audio --example export_audio_kit -- \
//!     [sound_dir] [system_voice_dir] [cue_file_dir] [out_dir]

use chuni_media_audio::{
    verify_ogg_full_decode, AudioPipeline, AudioTranscodeBackend, AuthenticAudioCatalog,
    SemanticAudioSlot, DEFAULT_CONFIG_PATH, DEFAULT_OGG_BITRATE_KBPS,
};
use serde::Serialize;
use std::path::{Path, PathBuf};

#[derive(Debug, Serialize)]
struct ExportedSlotManifestEntry {
    slot: String,
    category: String,
    description: String,
    chu_h_define: String,
    cue_id: i32,
    neg_cue_id: i32,
    stream_name: String,
    source_archive: String,
    subsong_index: Option<usize>,
    ogg_path: String,
    ogg_rel_path: String,
    ogg_size_bytes: u64,
    ogg_symphonia_verified: bool,
    ogg_decode_errors: usize,
    ogg_peak_abs_i16: u16,
    wav_path: String,
    wav_rel_path: String,
    wav_size_bytes: u64,
    duration_ms: f64,
    sample_rate: u32,
    channels: u16,
    bits_per_sample: u16,
    backend_used: AudioTranscodeBackend,
    fallback_used: bool,
}

#[derive(Debug, Serialize)]
struct SystemVoiceManifestSummary {
    data_name: String,
    voice_id: i32,
    name: String,
    cue_id: i32,
    cue_name: String,
    image_path: Option<String>,
    default_have: bool,
    disable_flag: bool,
    acb_exists: bool,
    awb_exists: bool,
}

#[derive(Debug, Serialize)]
struct AudioKitManifest {
    schema_version: u32,
    source_sound_dir: String,
    source_system_voice_dir: String,
    source_cue_file_dir: String,
    output_dir: String,
    chu_h_total_cues: usize,
    chu_h_index_file: String,
    system_voice_profiles_count: usize,
    semantic_slots_total: usize,
    semantic_slots_exported_wav: usize,
    semantic_slots_exported_ogg: usize,
    semantic_slots_symphonia_verified: usize,
    fallback_synth_count: usize,
    ogg_bitrate_kbps: u32,
    slots: Vec<ExportedSlotManifestEntry>,
    system_voices: Vec<SystemVoiceManifestSummary>,
}

fn norm_slash(p: &Path) -> String {
    p.to_string_lossy().replace('\\', "/")
}

fn write_json_atomic<T: Serialize>(path: &Path, value: &T) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("mkdir {}: {e}", parent.display()))?;
    }
    let tmp = path.with_extension("json.tmp");
    let json = serde_json::to_string_pretty(value).map_err(|e| format!("serialize json: {e}"))?;
    std::fs::write(&tmp, json.as_bytes())
        .map_err(|e| format!("write {}: {e}", tmp.display()))?;
    if path.exists() {
        let _ = std::fs::remove_file(path);
    }
    std::fs::rename(&tmp, path)
        .map_err(|e| format!("rename {} -> {}: {e}", tmp.display(), path.display()))?;
    Ok(())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let sound_dir = PathBuf::from(
        args.get(1)
            .map(String::as_str)
            .unwrap_or("E:/Game/mate/data/sound"),
    );
    let system_voice_dir = PathBuf::from(
        args.get(2)
            .map(String::as_str)
            .unwrap_or("E:/Game/mate/data/A000/systemVoice"),
    );
    let cue_file_dir = PathBuf::from(
        args.get(3)
            .map(String::as_str)
            .unwrap_or("E:/Game/mate/data/A000/cueFile"),
    );
    let out_dir = PathBuf::from(
        args.get(4)
            .map(String::as_str)
            .unwrap_or("E:/ChuniPort/dist/extracted_audio_kit"),
    );

    std::fs::create_dir_all(&out_dir).expect("create output directory");
    let wav_dir = out_dir.join("wav");
    let ogg_dir = out_dir.join("ogg");
    std::fs::create_dir_all(&wav_dir).expect("create wav dir");
    std::fs::create_dir_all(&ogg_dir).expect("create ogg dir");

    let pipeline = AudioPipeline::from_config_path(Some(Path::new(DEFAULT_CONFIG_PATH)));
    assert!(
        pipeline.config().resolved_vgmstream_path().is_some(),
        "vgmstream-cli must be available"
    );
    assert!(
        pipeline.config().resolved_ffmpeg_path().is_some(),
        "ffmpeg must be available"
    );

    println!("Building AuthenticAudioCatalog from {} ...", sound_dir.display());
    let catalog = AuthenticAudioCatalog::build(
        &sound_dir,
        Some(&system_voice_dir),
        Some(&cue_file_dir),
        Some(&pipeline),
    )
    .expect("build AuthenticAudioCatalog");

    println!(
        "Catalog ready: {} chu.h cues, {}/{} playable semantic slots, {} systemVoice profiles",
        catalog.total_chu_cues(),
        catalog.playable_slot_count(),
        catalog.semantic_slots.len(),
        catalog.system_voices.len()
    );

    let mut exported_slots = Vec::new();
    let mut fallback_count = 0usize;
    let mut verified_ogg_count = 0usize;

    for &slot in SemanticAudioSlot::ALL {
        let resolved = catalog
            .resolve_slot(slot)
            .unwrap_or_else(|| panic!("semantic slot {} missing in catalog", slot.as_str()));

        let wav_rel = format!("wav/{}.wav", resolved.slot_key);
        let ogg_rel = format!("ogg/{}.ogg", resolved.slot_key);
        let wav_path = out_dir.join(&wav_rel);
        let ogg_path = out_dir.join(&ogg_rel);

        // Remove stale files so we always verify fresh real extraction backend
        let _ = std::fs::remove_file(&wav_path);
        let _ = std::fs::remove_file(&ogg_path);

        let wav_report = pipeline
            .transcode_sfx_cue_to_wav(
                &sound_dir,
                resolved.cue_id,
                &wav_path,
                resolved.fallback_kind,
            )
            .unwrap_or_else(|e| {
                panic!(
                    "WAV export failed for {} (cue {} / {}): {e}",
                    resolved.slot_key, resolved.cue_id, resolved.macro_name
                )
            });

        let is_fallback = matches!(
            wav_report.backend,
            AudioTranscodeBackend::BpmSynthFallback | AudioTranscodeBackend::SfxSynthFallback
        );
        if is_fallback {
            fallback_count += 1;
        }
        assert!(
            !is_fallback,
            "CRITICAL: slot {} (cue {} / {}) fell back to synth! warnings={:?}",
            resolved.slot_key, resolved.cue_id, resolved.macro_name, wav_report.warnings
        );

        let ogg_summary = pipeline
            .transcode_wav_to_ogg(&wav_path, &ogg_path, DEFAULT_OGG_BITRATE_KBPS)
            .unwrap_or_else(|e| {
                panic!("OGG encode failed for {}: {e}", resolved.slot_key)
            });

        let ogg_verify = verify_ogg_full_decode(&ogg_path).unwrap_or_else(|e| {
            panic!(
                "NativeSymphonia OGG verification failed for {}: {e}",
                resolved.slot_key
            )
        });
        assert_eq!(
            ogg_verify.decode_errors, 0,
            "OGG {} had decode errors",
            resolved.slot_key
        );
        assert_eq!(ogg_verify.sample_rate, 48_000);
        assert_eq!(ogg_verify.channels, 2);
        assert!(
            ogg_verify.peak_abs_i16 > 50,
            "OGG {} appears silent (peak={})",
            resolved.slot_key,
            ogg_verify.peak_abs_i16
        );
        verified_ogg_count += 1;

        println!(
            "  [OK] {:24} cue={:4} neg={:5} dur={:7.1}ms wav={:7}B ogg={:6}B peak={:5} src={}",
            resolved.slot_key,
            resolved.cue_id,
            resolved.neg_cue_id,
            wav_report.duration_ms,
            wav_report.bytes_written,
            ogg_summary.file_bytes,
            ogg_verify.peak_abs_i16,
            resolved
                .source_archive
                .as_ref()
                .and_then(|p| p.file_name())
                .and_then(|n| n.to_str())
                .unwrap_or("unknown")
        );

        exported_slots.push(ExportedSlotManifestEntry {
            slot: resolved.slot_key.clone(),
            category: format!("{:?}", resolved.category).to_ascii_lowercase(),
            description: resolved.description.clone(),
            chu_h_define: resolved.macro_name.clone(),
            cue_id: resolved.cue_id,
            neg_cue_id: resolved.neg_cue_id,
            stream_name: resolved.stream_name.clone(),
            source_archive: resolved
                .source_archive
                .as_ref()
                .map(|p| norm_slash(p))
                .unwrap_or_default(),
            subsong_index: resolved.subsong_index,
            ogg_path: norm_slash(&ogg_path),
            ogg_rel_path: ogg_rel,
            ogg_size_bytes: ogg_summary.file_bytes,
            ogg_symphonia_verified: true,
            ogg_decode_errors: ogg_verify.decode_errors,
            ogg_peak_abs_i16: ogg_verify.peak_abs_i16,
            wav_path: norm_slash(&wav_path),
            wav_rel_path: wav_rel,
            wav_size_bytes: wav_report.bytes_written,
            duration_ms: (wav_report.duration_ms * 100.0).round() / 100.0,
            sample_rate: wav_report.sample_rate,
            channels: wav_report.channels,
            bits_per_sample: wav_report.bits_per_sample,
            backend_used: wav_report.backend,
            fallback_used: is_fallback,
        });
    }

    // Write full 941-entry chu.h index JSON alongside the manifest
    let chu_index_path = out_dir.join("chu_h_941_index.json");
    write_json_atomic(&chu_index_path, &catalog.cue_map).expect("write chu_h_941_index.json");

    let sv_summaries: Vec<SystemVoiceManifestSummary> = catalog
        .system_voices
        .iter()
        .map(|sv| SystemVoiceManifestSummary {
            data_name: sv.data_name.clone(),
            voice_id: sv.voice_id,
            name: sv.name.clone(),
            cue_id: sv.cue_id,
            cue_name: sv.cue_name.clone(),
            image_path: sv.image_path.clone(),
            default_have: sv.default_have,
            disable_flag: sv.disable_flag,
            acb_exists: sv.acb_path.as_ref().map(|p| p.is_file()).unwrap_or(false),
            awb_exists: sv.awb_path.as_ref().map(|p| p.is_file()).unwrap_or(false),
        })
        .collect();

    let manifest = AudioKitManifest {
        schema_version: 2,
        source_sound_dir: norm_slash(&sound_dir),
        source_system_voice_dir: norm_slash(&system_voice_dir),
        source_cue_file_dir: norm_slash(&cue_file_dir),
        output_dir: norm_slash(&out_dir),
        chu_h_total_cues: catalog.total_chu_cues(),
        chu_h_index_file: "chu_h_941_index.json".to_string(),
        system_voice_profiles_count: sv_summaries.len(),
        semantic_slots_total: SemanticAudioSlot::ALL.len(),
        semantic_slots_exported_wav: exported_slots.len(),
        semantic_slots_exported_ogg: exported_slots.len(),
        semantic_slots_symphonia_verified: verified_ogg_count,
        fallback_synth_count: fallback_count,
        ogg_bitrate_kbps: DEFAULT_OGG_BITRATE_KBPS,
        slots: exported_slots,
        system_voices: sv_summaries,
    };

    let manifest_path = out_dir.join("audio_kit_manifest.json");
    write_json_atomic(&manifest_path, &manifest).expect("write audio_kit_manifest.json");

    println!(
        "\nSUCCESS: Exported {} WAV + {} Symphonia-verified OGG slots (0 fallbacks) to {}",
        manifest.semantic_slots_exported_wav,
        manifest.semantic_slots_symphonia_verified,
        manifest_path.display()
    );
}
