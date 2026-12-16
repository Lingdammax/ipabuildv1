use chuni_types::{ChuniError, ChuniResult};
use hound::{SampleFormat, WavSpec, WavWriter};
use serde::{Deserialize, Serialize};
use std::f64::consts::TAU;
use std::fs::File;
use std::io::BufWriter;
use std::path::Path;

pub const DEFAULT_FALLBACK_DURATION_MS: f64 = 15_000.0;
pub const MIN_FALLBACK_DURATION_MS: f64 = 10_000.0;
pub const MAX_FALLBACK_DURATION_MS: f64 = 900_000.0;
pub const DEFAULT_FALLBACK_BPM: f64 = 120.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AudioFallbackMeta {
    pub cue_id: i32,
    pub title: String,
    pub bpm: f64,
    pub duration_ms: f64,
    pub beats_per_bar: u32,
}

impl Default for AudioFallbackMeta {
    fn default() -> Self {
        Self {
            cue_id: 0,
            title: String::new(),
            bpm: DEFAULT_FALLBACK_BPM,
            duration_ms: DEFAULT_FALLBACK_DURATION_MS,
            beats_per_bar: 4,
        }
    }
}

impl AudioFallbackMeta {
    pub fn effective_bpm(&self) -> f64 {
        if self.bpm.is_finite() && self.bpm > 0.0 {
            self.bpm.clamp(30.0, 400.0)
        } else {
            DEFAULT_FALLBACK_BPM
        }
    }

    pub fn effective_duration_ms(&self) -> f64 {
        if self.duration_ms.is_finite() && self.duration_ms > 0.0 {
            self.duration_ms
                .clamp(MIN_FALLBACK_DURATION_MS, MAX_FALLBACK_DURATION_MS)
        } else {
            DEFAULT_FALLBACK_DURATION_MS
        }
    }

    pub fn effective_beats_per_bar(&self) -> u32 {
        if self.beats_per_bar == 0 {
            4
        } else {
            self.beats_per_bar.clamp(1, 16)
        }
    }
}

/// Synthesize a clean, soft, BPM-accurate beat guide track (strong/weak woodblock clicks
/// + subtle warm stereo sine harmonic pad) as a 48kHz 16-bit stereo PCM WAV.
/// Returns total frames written.
pub fn synthesize_bpm_guide_wav(
    out_tmp_path: &Path,
    meta: &AudioFallbackMeta,
    sample_rate: u32,
    channels: u16,
) -> ChuniResult<u64> {
    let sr = sample_rate.max(8_000);
    let ch = channels.max(1);
    let bpm = meta.effective_bpm();
    let duration_ms = meta.effective_duration_ms();
    let beats_per_bar = meta.effective_beats_per_bar() as u64;

    let total_frames = ((duration_ms / 1000.0) * sr as f64).round().max(1.0) as u64;
    let beat_period_sec = 60.0 / bpm;
    let sr_f = sr as f64;
    let fade_frames = (sr_f * 0.08).round() as u64; // 80ms smooth fade in/out

    // Derive a subtle musical root offset from cue_id so different songs have distinct gentle pads
    // while keeping beat clicks crisp and consistent.
    let semitone_shift = (meta.cue_id.unsigned_abs() % 7) as f64;
    let pad_root_hz = 261.63 * 2.0_f64.powf(semitone_shift / 12.0); // C4..F#4
    let pad_fifth_hz = pad_root_hz * 1.498_307; // equal-tempered fifth

    let out_file = File::create(out_tmp_path)
        .map_err(|e| ChuniError::Io(format!("create synth wav {}: {e}", out_tmp_path.display())))?;
    let spec = WavSpec {
        channels: ch,
        sample_rate: sr,
        bits_per_sample: 16,
        sample_format: SampleFormat::Int,
    };
    let mut writer = WavWriter::new(BufWriter::with_capacity(64 * 1024, out_file), spec)
        .map_err(|e| ChuniError::Media(format!("synth wav writer init failed: {e}")))?;

    for frame_idx in 0..total_frames {
        let t = frame_idx as f64 / sr_f;

        // Global fade-in / fade-out envelope to eliminate boundary clicks.
        let global_env = if frame_idx < fade_frames {
            frame_idx as f64 / fade_frames.max(1) as f64
        } else if total_frames.saturating_sub(frame_idx) < fade_frames {
            total_frames.saturating_sub(frame_idx) as f64 / fade_frames.max(1) as f64
        } else {
            1.0
        };

        // Beat timing
        let beat_pos = t / beat_period_sec;
        let beat_index = beat_pos.floor() as u64;
        let local_t = (beat_pos - beat_index as f64) * beat_period_sec;
        let is_downbeat = (beat_index % beats_per_bar) == 0;

        // Crisp woodblock / sine percussion click on each beat
        let click = if local_t < 0.095 {
            if is_downbeat {
                // Strong beat (bar start): 880 Hz fundamental + 1760 Hz woodblock overtone
                let env_main = (-local_t * 42.0).exp();
                let env_over = (-local_t * 95.0).exp();
                let attack = (local_t / 0.0015).min(1.0);
                let tone =
                    (TAU * 880.0 * local_t).sin() * env_main + 0.35 * (TAU * 1760.0 * local_t).sin() * env_over;
                0.42 * attack * tone
            } else {
                // Weak beat: 587.33 Hz (D5) woodblock click
                let env_main = (-local_t * 58.0).exp();
                let env_over = (-local_t * 115.0).exp();
                let attack = (local_t / 0.0015).min(1.0);
                let tone =
                    (TAU * 587.33 * local_t).sin() * env_main + 0.25 * (TAU * 1174.66 * local_t).sin() * env_over;
                0.26 * attack * tone
            }
        } else {
            0.0
        };

        // Soft warm stereo harmonic bed so audio is gently audible between beats
        let lfo = 0.85 + 0.15 * (TAU * (bpm / 240.0) * t).sin();
        let pad_l = 0.045 * lfo * ((TAU * pad_root_hz * t).sin() + 0.55 * (TAU * pad_fifth_hz * t).sin());
        let pad_r = 0.045
            * lfo
            * ((TAU * (pad_root_hz * 1.0012) * t).sin() + 0.55 * (TAU * (pad_fifth_hz * 0.9988) * t).sin());

        let left = ((click + pad_l) * global_env).clamp(-0.95, 0.95);
        let right = ((click + pad_r) * global_env).clamp(-0.95, 0.95);

        let left_i16 = (left * 32767.0).round() as i16;
        let right_i16 = (right * 32767.0).round() as i16;

        match ch {
            1 => {
                let mono = ((0.5 * (left + right)) * 32767.0).round() as i16;
                writer
                    .write_sample(mono)
                    .map_err(|e| ChuniError::Media(format!("synth wav write failed: {e}")))?;
            }
            2 => {
                writer
                    .write_sample(left_i16)
                    .map_err(|e| ChuniError::Media(format!("synth wav write failed: {e}")))?;
                writer
                    .write_sample(right_i16)
                    .map_err(|e| ChuniError::Media(format!("synth wav write failed: {e}")))?;
            }
            n => {
                for c in 0..n {
                    let s = if c % 2 == 0 { left_i16 } else { right_i16 };
                    writer
                        .write_sample(s)
                        .map_err(|e| ChuniError::Media(format!("synth wav write failed: {e}")))?;
                }
            }
        }
    }

    writer
        .finalize()
        .map_err(|e| ChuniError::Media(format!("synth wav finalize failed: {e}")))?;

    Ok(total_frames)
}
