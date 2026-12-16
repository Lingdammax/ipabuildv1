use chuni_types::{ChuniError, ChuniResult};
use hound::{SampleFormat, WavReader, WavSpec, WavWriter};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufReader, BufWriter, Read};
use std::path::{Path, PathBuf};
use std::time::Instant;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Canonical open-audio extension priority order enforced across VFS, FFI, packer, and media pipelines:
/// `.ogg > .flac > .mp3 > .wav` (followed by CRI `.awb` / `.acb`).
pub const OPEN_AUDIO_PRIORITY_EXTS: &[&str] = &["ogg", "flac", "mp3", "wav"];

/// Return priority rank for audio inputs (lower = higher priority):
/// `.ogg (0) > .flac (1) > .mp3 (2) > .wav (3) > other open (4) > .awb (5) > other stream (6) > .acb (7) > unknown (8)`.
pub fn audio_input_priority_rank(path: &Path) -> u8 {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "ogg" | "oga" => 0,
        "flac" => 1,
        "mp3" => 2,
        "wav" | "wave" => 3,
        "m4a" | "mp4" | "aac" | "aif" | "aiff" => 4,
        "awb" => 5,
        "hca" | "adx" | "fsb" | "brstm" | "bfstm" | "bcstm" => 6,
        "acb" => 7,
        _ => 8,
    }
}

/// Filter to existing files, deduplicate, and stably sort candidate audio inputs according to
/// canonical open-audio priority: `.ogg > .flac > .mp3 > .wav > .awb > .acb`.
pub fn resolve_prioritized_audio_inputs(input_paths: &[PathBuf]) -> Vec<PathBuf> {
    let mut seen: HashSet<PathBuf> = HashSet::new();
    let mut existing: Vec<PathBuf> = Vec::new();
    for p in input_paths {
        if p.is_file() && seen.insert(p.clone()) {
            existing.push(p.clone());
        }
    }
    existing.sort_by_key(|p| audio_input_priority_rank(p));
    existing
}

/// Probe `dir` for `<stem>.<ext>` in strict `OPEN_AUDIO_PRIORITY_EXTS` order (`.ogg > .flac > .mp3 > .wav`).
pub fn probe_open_audio_candidates_for_stem(dir: &Path, stem: &str) -> Vec<PathBuf> {
    let mut found = Vec::new();
    if !dir.is_dir() || stem.is_empty() {
        return found;
    }
    for ext in OPEN_AUDIO_PRIORITY_EXTS {
        let candidate = dir.join(format!("{stem}.{ext}"));
        if candidate.is_file() {
            found.push(candidate);
        }
    }
    found
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct OggSummary {
    pub sample_rate: u32,
    pub channels: u16,
    pub total_frames: Option<u64>,
    pub duration_ms: Option<f64>,
    pub file_bytes: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct OggDecodeVerification {
    pub sample_rate: u32,
    pub channels: u16,
    pub total_frames: u64,
    pub duration_ms: f64,
    pub file_bytes: u64,
    pub decode_errors: usize,
    pub peak_abs_i16: u16,
    pub elapsed_ms: f64,
}

/// Validate that `path` is a non-empty Ogg audio file (magic `OggS`, len > 32)
/// probeable and decodable by pure-Rust `symphonia` (at least one valid audio packet).
pub fn validate_ogg_file(path: &Path) -> Option<OggSummary> {
    let meta = std::fs::metadata(path).ok()?;
    let file_bytes = meta.len();
    if !meta.is_file() || file_bytes <= 32 {
        return None;
    }

    {
        let mut f = File::open(path).ok()?;
        let mut magic = [0u8; 4];
        f.read_exact(&mut magic).ok()?;
        if &magic != b"OggS" {
            return None;
        }
    }

    let file = File::open(path).ok()?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    hint.with_extension("ogg");

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .ok()?;
    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)?;
    let track_id = track.id;
    let codec_params = track.codec_params.clone();
    let mut sample_rate = codec_params.sample_rate.unwrap_or(0);
    let mut channels = codec_params.channels.map(|c| c.count() as u16).unwrap_or(0);
    let total_frames = codec_params.n_frames;

    let mut decoder = symphonia::default::get_codecs()
        .make(&codec_params, &DecoderOptions::default())
        .ok()?;

    // Decode until we confirm at least one valid non-empty audio frame.
    let mut verified_frame = false;
    for _ in 0..32 {
        match format.next_packet() {
            Ok(pkt) => {
                if pkt.track_id() != track_id {
                    continue;
                }
                if let Ok(decoded) = decoder.decode(&pkt) {
                    let spec = *decoded.spec();
                    if spec.rate > 0 {
                        sample_rate = spec.rate;
                    }
                    if spec.channels.count() > 0 {
                        channels = spec.channels.count() as u16;
                    }
                    if decoded.frames() > 0 {
                        verified_frame = true;
                        break;
                    }
                }
            }
            Err(_) => break,
        }
    }

    if !verified_frame || sample_rate == 0 || channels == 0 {
        return None;
    }

    let duration_ms = total_frames.map(|f| (f as f64 / sample_rate as f64) * 1000.0);
    Some(OggSummary {
        sample_rate,
        channels,
        total_frames,
        duration_ms,
        file_bytes,
    })
}

/// Decode an entire `.ogg` file in memory using pure-Rust `symphonia` to verify
/// zero decode errors, exact sample rate/channels, frame count, peak amplitude, and throughput.
pub fn verify_ogg_full_decode(path: &Path) -> ChuniResult<OggDecodeVerification> {
    let start = Instant::now();
    let meta = std::fs::metadata(path)
        .map_err(|e| ChuniError::Io(format!("stat ogg {}: {e}", path.display())))?;
    let file_bytes = meta.len();
    if !meta.is_file() || file_bytes <= 32 {
        return Err(ChuniError::Media(format!(
            "invalid ogg file size ({file_bytes} bytes): {}",
            path.display()
        )));
    }

    let file = File::open(path)
        .map_err(|e| ChuniError::Io(format!("open ogg {}: {e}", path.display())))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    hint.with_extension("ogg");

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| ChuniError::Media(format!("symphonia ogg probe failed: {e}")))?;

    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or_else(|| ChuniError::Media("no audio track in ogg".to_string()))?;
    let track_id = track.id;
    let codec_params = track.codec_params.clone();

    let mut decoder = symphonia::default::get_codecs()
        .make(&codec_params, &DecoderOptions::default())
        .map_err(|e| ChuniError::Media(format!("symphonia ogg decoder init failed: {e}")))?;

    let mut sample_rate = codec_params.sample_rate.unwrap_or(0);
    let mut channels = codec_params.channels.map(|c| c.count() as u16).unwrap_or(0);
    let mut total_frames: u64 = 0;
    let mut decode_errors: usize = 0;
    let mut peak_abs_i16: u16 = 0;
    let mut sample_buf: Option<SampleBuffer<f32>> = None;

    loop {
        let packet = match format.next_packet() {
            Ok(pkt) => pkt,
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(e) => {
                if total_frames > 0 {
                    break;
                }
                return Err(ChuniError::Media(format!("symphonia ogg packet error: {e}")));
            }
        };

        if packet.track_id() != track_id {
            continue;
        }

        let decoded = match decoder.decode(&packet) {
            Ok(buf) => buf,
            Err(SymphoniaError::DecodeError(_)) => {
                decode_errors += 1;
                continue;
            }
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(e) => {
                return Err(ChuniError::Media(format!("symphonia ogg decode error: {e}")));
            }
        };

        let spec = *decoded.spec();
        if spec.rate > 0 {
            sample_rate = spec.rate;
        }
        let ch_count = spec.channels.count();
        if ch_count > 0 {
            channels = ch_count as u16;
        }
        let frames = decoded.frames() as u64;
        total_frames += frames;

        let cap = decoded.capacity() as u64;
        let need_new = match &sample_buf {
            None => true,
            Some(sb) => sb.capacity() < (cap as usize) * ch_count.max(1),
        };
        if need_new {
            sample_buf = Some(SampleBuffer::<f32>::new(cap, spec));
        }
        let sb = sample_buf.as_mut().unwrap();
        sb.copy_interleaved_ref(decoded);
        for &s in sb.samples() {
            let v = f32_to_i16(s).unsigned_abs();
            if v > peak_abs_i16 {
                peak_abs_i16 = v;
            }
        }
    }

    if total_frames == 0 || sample_rate == 0 || channels == 0 {
        return Err(ChuniError::Media("symphonia decoded zero ogg frames".to_string()));
    }

    let duration_ms = (total_frames as f64 / sample_rate as f64) * 1000.0;
    let elapsed_ms = start.elapsed().as_secs_f64() * 1000.0;

    Ok(OggDecodeVerification {
        sample_rate,
        channels,
        total_frames,
        duration_ms,
        file_bytes,
        decode_errors,
        peak_abs_i16,
        elapsed_ms,
    })
}

/// Check whether a path looks like an open format supported natively by `symphonia`.
pub fn is_native_audio_candidate(path: &Path) -> bool {
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        match ext.to_ascii_lowercase().as_str() {
            "wav" | "wave" | "ogg" | "oga" | "flac" | "mp3" | "m4a" | "mp4" | "aac" | "aif"
            | "aiff" => return true,
            "acb" | "awb" | "hca" | "adx" => return false,
            _ => {}
        }
    }

    // Fallback to sniffing magic bytes if extension is missing or unusual.
    let mut file = match File::open(path) {
        Ok(f) => f,
        Err(_) => return false,
    };
    let mut magic = [0u8; 12];
    let n = file.read(&mut magic).unwrap_or(0);
    if n < 4 {
        return false;
    }
    if &magic[0..4] == b"RIFF" && n >= 12 && &magic[8..12] == b"WAVE" {
        return true;
    }
    if &magic[0..4] == b"OggS" || &magic[0..4] == b"fLaC" || &magic[0..3] == b"ID3" {
        return true;
    }
    // Raw MP3 sync word
    if magic[0] == 0xFF && (magic[1] & 0xE0) == 0xE0 {
        return true;
    }
    false
}

/// Streaming linear stereo resampler from `src_rate` to `dst_rate`.
/// Preserves continuity across packet boundaries.
struct StereoLinearResampler {
    src_rate: u32,
    dst_rate: u32,
    ratio: f64,
    pos: f64,
    prev_frame: Option<[f32; 2]>,
    total_src_frames: usize,
}

impl StereoLinearResampler {
    fn new(src_rate: u32, dst_rate: u32) -> Self {
        let sr = src_rate.max(1);
        let dr = dst_rate.max(1);
        Self {
            src_rate: sr,
            dst_rate: dr,
            ratio: sr as f64 / dr as f64,
            pos: 0.0,
            prev_frame: None,
            total_src_frames: 0,
        }
    }

    fn push_and_write<W: std::io::Write + std::io::Seek>(
        &mut self,
        stereo_frames: &[[f32; 2]],
        writer: &mut WavWriter<W>,
        dst_channels: u16,
    ) -> ChuniResult<u64> {
        if stereo_frames.is_empty() {
            return Ok(0);
        }

        let mut written_frames = 0u64;

        if self.src_rate == self.dst_rate {
            for frame in stereo_frames {
                write_frame(writer, *frame, dst_channels)?;
                written_frames += 1;
            }
            self.prev_frame = stereo_frames.last().copied();
            self.total_src_frames += stereo_frames.len();
            return Ok(written_frames);
        }

        // Build local indexable view: if we have a previous tail frame, index 0 is prev_frame
        // and new frames start at offset 1.
        let has_prev = self.prev_frame.is_some();
        let avail_len = stereo_frames.len() + usize::from(has_prev);
        let get_frame = |idx: usize| -> [f32; 2] {
            if has_prev {
                if idx == 0 {
                    self.prev_frame.unwrap()
                } else {
                    stereo_frames[idx - 1]
                }
            } else {
                stereo_frames[idx]
            }
        };

        while self.pos + 1.0 < avail_len as f64 {
            let idx = self.pos.floor() as usize;
            let frac = (self.pos - idx as f64) as f32;
            let a = get_frame(idx);
            let b = get_frame(idx + 1);
            let interp = [
                a[0] + (b[0] - a[0]) * frac,
                a[1] + (b[1] - a[1]) * frac,
            ];
            write_frame(writer, interp, dst_channels)?;
            written_frames += 1;
            self.pos += self.ratio;
        }

        // Shift position into next chunk coordinates, keeping only the last frame as prev_frame.
        let consumed_base = avail_len.saturating_sub(1);
        self.pos -= consumed_base as f64;
        if self.pos < 0.0 {
            self.pos = 0.0;
        }
        self.prev_frame = stereo_frames.last().copied();
        self.total_src_frames += stereo_frames.len();

        Ok(written_frames)
    }

    fn flush<W: std::io::Write + std::io::Seek>(
        &mut self,
        writer: &mut WavWriter<W>,
        dst_channels: u16,
    ) -> ChuniResult<u64> {
        if self.src_rate == self.dst_rate {
            return Ok(0);
        }
        if let Some(last) = self.prev_frame.take() {
            if self.pos <= 0.5 && self.total_src_frames > 0 {
                write_frame(writer, last, dst_channels)?;
                return Ok(1);
            }
        }
        Ok(0)
    }
}

#[inline]
fn f32_to_i16(sample: f32) -> i16 {
    let clamped = if sample.is_finite() {
        sample.clamp(-1.0, 1.0)
    } else {
        0.0
    };
    (clamped * 32767.0).round() as i16
}

#[inline]
fn write_frame<W: std::io::Write + std::io::Seek>(
    writer: &mut WavWriter<W>,
    stereo: [f32; 2],
    dst_channels: u16,
) -> ChuniResult<()> {
    match dst_channels {
        1 => {
            let mono = 0.5 * (stereo[0] + stereo[1]);
            writer
                .write_sample(f32_to_i16(mono))
                .map_err(|e| ChuniError::Media(format!("wav write failed: {e}")))?;
        }
        2 => {
            writer
                .write_sample(f32_to_i16(stereo[0]))
                .map_err(|e| ChuniError::Media(format!("wav write failed: {e}")))?;
            writer
                .write_sample(f32_to_i16(stereo[1]))
                .map_err(|e| ChuniError::Media(format!("wav write failed: {e}")))?;
        }
        n => {
            for ch in 0..n {
                let s = if ch % 2 == 0 { stereo[0] } else { stereo[1] };
                writer
                    .write_sample(f32_to_i16(s))
                    .map_err(|e| ChuniError::Media(format!("wav write failed: {e}")))?;
            }
        }
    }
    Ok(())
}

fn interleaved_to_stereo(interleaved: &[f32], src_channels: usize, out: &mut Vec<[f32; 2]>) {
    out.clear();
    if src_channels == 0 || interleaved.is_empty() {
        return;
    }
    let frames = interleaved.len() / src_channels;
    out.reserve(frames);
    match src_channels {
        1 => {
            for &s in interleaved {
                out.push([s, s]);
            }
        }
        2 => {
            for chunk in interleaved.chunks_exact(2) {
                out.push([chunk[0], chunk[1]]);
            }
        }
        n => {
            // Downmix multi-channel (L, R, [C, ...]) into stereo safely.
            for chunk in interleaved.chunks_exact(n) {
                let mut l = chunk[0];
                let mut r = chunk[1];
                if n >= 3 {
                    let center = chunk[2] * 0.7071;
                    l += center;
                    r += center;
                }
                out.push([l.clamp(-1.0, 1.0), r.clamp(-1.0, 1.0)]);
            }
        }
    }
}

/// Decode an open audio format using `symphonia` and write a normalized PCM WAV
/// (e.g. 48kHz, 16-bit, stereo) to `out_tmp_path`. Returns total output frames written.
pub fn decode_with_symphonia(
    input_path: &Path,
    out_tmp_path: &Path,
    target_sample_rate: u32,
    target_channels: u16,
) -> ChuniResult<u64> {
    let file = File::open(input_path)
        .map_err(|e| ChuniError::Io(format!("open audio {}: {e}", input_path.display())))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(ext) = input_path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .map_err(|e| ChuniError::Media(format!("symphonia probe failed: {e}")))?;

    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
        .ok_or_else(|| ChuniError::Media("no decodable audio track found".to_string()))?;
    let track_id = track.id;
    let codec_params = track.codec_params.clone();

    let mut decoder = symphonia::default::get_codecs()
        .make(&codec_params, &DecoderOptions::default())
        .map_err(|e| ChuniError::Media(format!("symphonia decoder init failed: {e}")))?;

    let out_file = File::create(out_tmp_path)
        .map_err(|e| ChuniError::Io(format!("create wav {}: {e}", out_tmp_path.display())))?;
    let spec = WavSpec {
        channels: target_channels,
        sample_rate: target_sample_rate,
        bits_per_sample: 16,
        sample_format: SampleFormat::Int,
    };
    let mut writer = WavWriter::new(BufWriter::new(out_file), spec)
        .map_err(|e| ChuniError::Media(format!("wav writer init failed: {e}")))?;

    let mut resampler: Option<StereoLinearResampler> = None;
    let mut sample_buf: Option<SampleBuffer<f32>> = None;
    let mut stereo_scratch: Vec<[f32; 2]> = Vec::new();
    let mut total_out_frames: u64 = 0;
    let mut consecutive_decode_errors: usize = 0;

    loop {
        let packet = match format.next_packet() {
            Ok(pkt) => pkt,
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(e) => {
                if total_out_frames > 0 {
                    break;
                }
                return Err(ChuniError::Media(format!("symphonia packet error: {e}")));
            }
        };

        if packet.track_id() != track_id {
            continue;
        }

        let decoded = match decoder.decode(&packet) {
            Ok(buf) => {
                consecutive_decode_errors = 0;
                buf
            }
            Err(SymphoniaError::DecodeError(_)) => {
                consecutive_decode_errors += 1;
                if consecutive_decode_errors > 16 {
                    return Err(ChuniError::Media(
                        "too many consecutive symphonia decode errors".to_string(),
                    ));
                }
                continue;
            }
            Err(SymphoniaError::IoError(err))
                if err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(e) => {
                return Err(ChuniError::Media(format!("symphonia decode error: {e}")));
            }
        };

        let buf_spec = *decoded.spec();
        let src_channels = buf_spec.channels.count();
        let src_rate = buf_spec.rate;
        if src_channels == 0 || src_rate == 0 {
            continue;
        }

        let r = resampler
            .get_or_insert_with(|| StereoLinearResampler::new(src_rate, target_sample_rate));

        let capacity = decoded.capacity() as u64;
        let need_new_buf = match &sample_buf {
            None => true,
            Some(sb) => sb.capacity() < (capacity as usize) * src_channels,
        };
        if need_new_buf {
            sample_buf = Some(SampleBuffer::<f32>::new(capacity, buf_spec));
        }

        let sb = sample_buf.as_mut().unwrap();
        sb.copy_interleaved_ref(decoded);
        interleaved_to_stereo(sb.samples(), src_channels, &mut stereo_scratch);
        total_out_frames += r.push_and_write(&stereo_scratch, &mut writer, target_channels)?;
    }

    if let Some(mut r) = resampler {
        total_out_frames += r.flush(&mut writer, target_channels)?;
    }

    writer
        .finalize()
        .map_err(|e| ChuniError::Media(format!("wav finalize failed: {e}")))?;

    if total_out_frames == 0 {
        return Err(ChuniError::Media(
            "symphonia decoded zero audio frames".to_string(),
        ));
    }

    Ok(total_out_frames)
}

/// Normalize an existing WAV file (possibly different sample rate, channel count, or bit depth)
/// into standard target 16-bit PCM WAV using pure Rust (`hound`).
pub fn normalize_wav_to_target(
    in_wav_path: &Path,
    out_tmp_path: &Path,
    target_sample_rate: u32,
    target_channels: u16,
) -> ChuniResult<u64> {
    let in_file = File::open(in_wav_path)
        .map_err(|e| ChuniError::Io(format!("open wav {}: {e}", in_wav_path.display())))?;
    let mut reader = WavReader::new(BufReader::new(in_file))
        .map_err(|e| ChuniError::Media(format!("invalid wav {}: {e}", in_wav_path.display())))?;
    let src_spec = reader.spec();
    if src_spec.channels == 0 || src_spec.sample_rate == 0 {
        return Err(ChuniError::Media("wav has zero channels or sample rate".to_string()));
    }

    let out_file = File::create(out_tmp_path)
        .map_err(|e| ChuniError::Io(format!("create wav {}: {e}", out_tmp_path.display())))?;
    let dst_spec = WavSpec {
        channels: target_channels,
        sample_rate: target_sample_rate,
        bits_per_sample: 16,
        sample_format: SampleFormat::Int,
    };
    let mut writer = WavWriter::new(BufWriter::new(out_file), dst_spec)
        .map_err(|e| ChuniError::Media(format!("wav writer init failed: {e}")))?;

    let mut resampler = StereoLinearResampler::new(src_spec.sample_rate, target_sample_rate);
    let src_channels = src_spec.channels as usize;
    let chunk_samples = src_channels * 4096;
    let mut interleaved = Vec::<f32>::with_capacity(chunk_samples);
    let mut stereo_scratch = Vec::<[f32; 2]>::with_capacity(4096);
    let mut total_out_frames: u64 = 0;

    match src_spec.sample_format {
        SampleFormat::Float => {
            for sample in reader.samples::<f32>() {
                let s = sample.map_err(|e| ChuniError::Media(format!("wav read error: {e}")))?;
                interleaved.push(s);
                if interleaved.len() >= chunk_samples {
                    interleaved_to_stereo(&interleaved, src_channels, &mut stereo_scratch);
                    total_out_frames +=
                        resampler.push_and_write(&stereo_scratch, &mut writer, target_channels)?;
                    interleaved.clear();
                }
            }
        }
        SampleFormat::Int => {
            let max_val = match src_spec.bits_per_sample {
                8 => 128.0_f32,
                16 => 32768.0_f32,
                24 => 8388608.0_f32,
                32 => 2147483648.0_f32,
                bits => ((1_u64 << bits.saturating_sub(1).min(31)) as f32).max(1.0),
            };
            for sample in reader.samples::<i32>() {
                let s = sample.map_err(|e| ChuniError::Media(format!("wav read error: {e}")))?;
                interleaved.push((s as f32) / max_val);
                if interleaved.len() >= chunk_samples {
                    interleaved_to_stereo(&interleaved, src_channels, &mut stereo_scratch);
                    total_out_frames +=
                        resampler.push_and_write(&stereo_scratch, &mut writer, target_channels)?;
                    interleaved.clear();
                }
            }
        }
    }

    if !interleaved.is_empty() {
        interleaved_to_stereo(&interleaved, src_channels, &mut stereo_scratch);
        total_out_frames +=
            resampler.push_and_write(&stereo_scratch, &mut writer, target_channels)?;
    }

    total_out_frames += resampler.flush(&mut writer, target_channels)?;
    writer
        .finalize()
        .map_err(|e| ChuniError::Media(format!("wav finalize failed: {e}")))?;

    if total_out_frames == 0 {
        return Err(ChuniError::Media("normalized wav had zero frames".to_string()));
    }

    Ok(total_out_frames)
}

/// Extract a time-bounded preview clip `[start_ms, start_ms + duration_ms)` from a normalized
/// 16-bit PCM WAV file, applying smooth raised-cosine fade-in and fade-out envelopes in pure Rust.
/// Returns `(frames_written, actual_start_ms, actual_duration_ms)`.
pub fn extract_wav_clip_with_fades(
    in_wav_path: &Path,
    out_tmp_path: &Path,
    start_ms: f64,
    duration_ms: f64,
    fade_in_ms: f64,
    fade_out_ms: f64,
) -> ChuniResult<(u64, f64, f64)> {
    let in_file = File::open(in_wav_path)
        .map_err(|e| ChuniError::Io(format!("open wav {}: {e}", in_wav_path.display())))?;
    let mut reader = WavReader::new(BufReader::new(in_file))
        .map_err(|e| ChuniError::Media(format!("invalid wav {}: {e}", in_wav_path.display())))?;
    let spec = reader.spec();
    if spec.sample_rate == 0 || spec.channels == 0 {
        return Err(ChuniError::Media("wav has zero sample_rate or channels".to_string()));
    }
    if spec.sample_format != SampleFormat::Int || spec.bits_per_sample != 16 {
        return Err(ChuniError::Media(format!(
            "expected 16-bit int PCM wav for clip extraction, got {:?} {}bit",
            spec.sample_format, spec.bits_per_sample
        )));
    }

    let total_frames = reader.duration() as u64;
    if total_frames == 0 {
        return Err(ChuniError::Media("wav has zero frames".to_string()));
    }

    let sr_f = spec.sample_rate as f64;
    let channels = spec.channels as usize;
    let total_ms = (total_frames as f64 / sr_f) * 1000.0;

    let req_dur_ms = if duration_ms.is_finite() && duration_ms > 0.0 {
        duration_ms.min(total_ms)
    } else {
        total_ms.min(20_000.0)
    };
    let req_frames = ((req_dur_ms / 1000.0) * sr_f)
        .round()
        .max(1.0)
        .min(total_frames as f64) as u64;

    let max_start_frame = total_frames.saturating_sub(req_frames);
    let safe_start_ms = if start_ms.is_finite() && start_ms > 0.0 {
        start_ms
    } else {
        0.0
    };
    let start_frame = (((safe_start_ms / 1000.0) * sr_f).round() as u64).min(max_start_frame);
    let end_frame = (start_frame + req_frames).min(total_frames);
    let clip_frames = end_frame.saturating_sub(start_frame);
    if clip_frames == 0 {
        return Err(ChuniError::Media("preview clip resolved to zero frames".to_string()));
    }

    // Clamp fade-in (<= 25% of clip) and fade-out (<= 35% of clip) so short tracks stay audible.
    let fade_in_frames = ((fade_in_ms.max(0.0) / 1000.0) * sr_f)
        .round()
        .min((clip_frames as f64) * 0.25) as u64;
    let fade_out_frames = ((fade_out_ms.max(0.0) / 1000.0) * sr_f)
        .round()
        .min((clip_frames as f64) * 0.35) as u64;

    if start_frame > 0 {
        reader
            .seek(start_frame as u32)
            .map_err(|e| ChuniError::Media(format!("wav seek to frame {start_frame} failed: {e}")))?;
    }

    let out_file = File::create(out_tmp_path)
        .map_err(|e| ChuniError::Io(format!("create clip wav {}: {e}", out_tmp_path.display())))?;
    let mut writer = WavWriter::new(BufWriter::with_capacity(64 * 1024, out_file), spec)
        .map_err(|e| ChuniError::Media(format!("clip wav writer init failed: {e}")))?;

    let mut samples_iter = reader.samples::<i16>();
    let mut written_frames: u64 = 0;

    for local_frame in 0..clip_frames {
        // Raised-cosine envelope for click-free fade-in and fade-out
        let fade_in_gain = if fade_in_frames > 0 && local_frame < fade_in_frames {
            let x = local_frame as f64 / fade_in_frames as f64;
            0.5 - 0.5 * (std::f64::consts::PI * x).cos()
        } else {
            1.0
        };
        let remaining = clip_frames.saturating_sub(local_frame);
        let fade_out_gain = if fade_out_frames > 0 && remaining <= fade_out_frames {
            let x = remaining.saturating_sub(1) as f64 / fade_out_frames as f64;
            0.5 - 0.5 * (std::f64::consts::PI * x).cos()
        } else {
            1.0
        };
        let gain = fade_in_gain * fade_out_gain;

        let mut frame_ok = true;
        for _ in 0..channels {
            match samples_iter.next() {
                Some(Ok(sample)) => {
                    let scaled = ((sample as f64) * gain)
                        .round()
                        .clamp(i16::MIN as f64, i16::MAX as f64) as i16;
                    writer
                        .write_sample(scaled)
                        .map_err(|e| ChuniError::Media(format!("clip wav write failed: {e}")))?;
                }
                Some(Err(e)) => {
                    return Err(ChuniError::Media(format!("clip wav read failed: {e}")));
                }
                None => {
                    frame_ok = false;
                    break;
                }
            }
        }
        if !frame_ok {
            break;
        }
        written_frames += 1;
    }

    writer
        .finalize()
        .map_err(|e| ChuniError::Media(format!("clip wav finalize failed: {e}")))?;

    if written_frames == 0 {
        return Err(ChuniError::Media("preview clip wrote zero frames".to_string()));
    }

    let actual_start_ms = (start_frame as f64 / sr_f) * 1000.0;
    let actual_duration_ms = (written_frames as f64 / sr_f) * 1000.0;
    Ok((written_frames, actual_start_ms, actual_duration_ms))
}
