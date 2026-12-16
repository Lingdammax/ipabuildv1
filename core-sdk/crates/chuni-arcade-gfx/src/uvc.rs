use crate::dds_util::{decode_cstr_bytes, read_f32_le, read_i16_le, read_u16_le, read_u32_le};
use chuni_types::{ChuniError, ChuniResult};
use serde::{Deserialize, Serialize};

const UVC_MAGIC: &[u8; 4] = b"CVU\0";
const UVC_HEADER_SIZE: usize = 0x80;
const UVC_STREAM_DESC_SIZE: usize = 0x100;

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

#[derive(Debug, Clone, Copy)]
struct HermiteKey {
    value: f32,
    slope: f32,
    frame: u16,
}

#[derive(Debug, Clone, Copy)]
struct TrackRef {
    track_kind: u32,
    start_idx: u32,
    key_count: u32,
}

impl TrackRef {
    fn parse(buf: &[u8], off: usize) -> ChuniResult<Self> {
        Ok(Self {
            track_kind: read_u32_le(buf, off)?,
            start_idx: read_u32_le(buf, off + 4)?,
            key_count: read_u32_le(buf, off + 8)?,
        })
    }
}

impl UvcTable {
    pub fn parse(data: &[u8]) -> ChuniResult<Self> {
        if data.len() < UVC_HEADER_SIZE {
            return Err(ChuniError::Parse(format!(
                "UVC buffer too small ({} bytes < 128)",
                data.len()
            )));
        }
        if &data[0..4] != UVC_MAGIC {
            return Err(ChuniError::Parse(format!(
                "invalid UVC magic: {:02X?} (expected CVU\\0)",
                &data[0..4]
            )));
        }

        let stream_count = read_u32_le(data, 4)? as usize;
        let desc_end = UVC_HEADER_SIZE
            .checked_add(
                stream_count
                    .checked_mul(UVC_STREAM_DESC_SIZE)
                    .ok_or_else(|| ChuniError::Parse("UVC stream_count overflow".to_string()))?,
            )
            .ok_or_else(|| ChuniError::Parse("UVC descriptor table overflow".to_string()))?;
        if desc_end > data.len() {
            return Err(ChuniError::Parse(format!(
                "UVC stream table truncated: need {desc_end}, got {}",
                data.len()
            )));
        }

        let mut stream0: Option<&[u8]> = None;
        let mut stream1: Option<&[u8]> = None;
        let mut stream2: Option<&[u8]> = None;
        let mut stream3: Option<&[u8]> = None;
        let mut stream4: Option<&[u8]> = None;
        let mut stream5: Option<&[u8]> = None;
        let mut stream6: Option<&[u8]> = None;
        let mut stream8: Option<&[u8]> = None;
        let mut stream9: Option<&[u8]> = None;
        let mut stream10: Option<&[u8]> = None;

        for i in 0..stream_count {
            let base = UVC_HEADER_SIZE + i * UVC_STREAM_DESC_SIZE;
            let stream_type = read_u32_le(data, base)?;
            let data_size = read_u32_le(data, base + 8)? as usize;
            let data_offset = read_u32_le(data, base + 12)? as usize;
            let end = data_offset
                .checked_add(data_size)
                .ok_or_else(|| ChuniError::Parse(format!("UVC stream {i} offset overflow")))?;
            if end > data.len() {
                return Err(ChuniError::Parse(format!(
                    "UVC stream {i} (type {stream_type}) out of bounds: {data_offset}..{end} > {}",
                    data.len()
                )));
            }
            let slice = &data[data_offset..end];
            match stream_type {
                0 => stream0 = Some(slice),
                1 => stream1 = Some(slice),
                2 => stream2 = Some(slice),
                3 => stream3 = Some(slice),
                4 => stream4 = Some(slice),
                5 => stream5 = Some(slice),
                6 => stream6 = Some(slice),
                8 => stream8 = Some(slice),
                9 => stream9 = Some(slice),
                10 => stream10 = Some(slice),
                other => {
                    return Err(ChuniError::Parse(format!(
                        "unexpected UVC stream_type {other} at descriptor {i}"
                    )));
                }
            }
        }

        // Validate optional SceneNode streams (types 1 & 8) for structural integrity.
        if let Some(s1) = stream1 {
            let count = read_u32_le(s1, 0)? as usize;
            let need = 4usize
                .checked_add(count.checked_mul(172).ok_or_else(|| {
                    ChuniError::Parse("UVC stream[1] count overflow".to_string())
                })?)
                .ok_or_else(|| ChuniError::Parse("UVC stream[1] size overflow".to_string()))?;
            if need > s1.len() {
                return Err(ChuniError::Parse(format!(
                    "UVC stream[1] truncated: need {need}, got {}",
                    s1.len()
                )));
            }
        }
        if let Some(s8) = stream8 {
            let count = read_u32_le(s8, 0)? as usize;
            let need = 4usize
                .checked_add(count.checked_mul(280).ok_or_else(|| {
                    ChuniError::Parse("UVC stream[8] count overflow".to_string())
                })?)
                .ok_or_else(|| ChuniError::Parse("UVC stream[8] size overflow".to_string()))?;
            if need > s8.len() {
                return Err(ChuniError::Parse(format!(
                    "UVC stream[8] truncated: need {need}, got {}",
                    s8.len()
                )));
            }
        }

        // Stream 10: version CRC
        let version_crc = match stream10 {
            Some(s10) if s10.len() >= 4 => read_u32_le(s10, 0)?,
            _ => 0,
        };

        // Stream 0: HMA0 packed SceneProperty block
        let s0 = stream0
            .ok_or_else(|| ChuniError::Parse("UVC missing required stream[0] (HMA0)".to_string()))?;
        let hma = s0
            .windows(4)
            .position(|w| w == b"HMA0")
            .ok_or_else(|| ChuniError::Parse("UVC stream[0] missing HMA0 marker".to_string()))?;
        if hma + 0x2A > s0.len() {
            return Err(ChuniError::Parse(
                "UVC HMA0 header truncated in stream[0]".to_string(),
            ));
        }
        let frame_count = read_u32_le(s0, hma + 0x04)?;
        let uv_offset_anim_count = read_u32_le(s0, hma + 0x1E)? as usize;
        let name_len = read_u16_le(s0, hma + 0x28)? as usize;
        let name_end = (hma + 0x2A).saturating_add(name_len).min(s0.len());
        let animation_name = decode_cstr_bytes(&s0[hma + 0x2A..name_end]);

        // Stream 6: NUL-terminated string pool
        let strings = match stream6 {
            Some(s6) => parse_string_pool(s6),
            None => Vec::new(),
        };

        // Curve keyframe streams 2, 3, 4, 5
        let keys_f32 = match stream2 {
            Some(s2) => parse_stream2_hermite_f32(s2)?,
            None => Vec::new(),
        };
        let keys_snorm16 = match stream3 {
            Some(s3) => parse_stream3_hermite_snorm16(s3)?,
            None => Vec::new(),
        };
        let dense_f32 = match stream4 {
            Some(s4) => parse_stream4_dense_f32(s4)?,
            None => Vec::new(),
        };
        let dense_snorm16 = match stream5 {
            Some(s5) => parse_stream5_dense_snorm16(s5)?,
            None => Vec::new(),
        };

        // Stream 9: UvOffsetAnimation records (68 B each)
        let mut channels = Vec::new();
        if let Some(s9) = stream9 {
            let count = read_u32_le(s9, 0)? as usize;
            if uv_offset_anim_count != 0 && count != uv_offset_anim_count {
                return Err(ChuniError::Parse(format!(
                    "UVC stream[9] count {count} != HMA0 uv_offset_anim_count {uv_offset_anim_count}"
                )));
            }
            let need = 4usize
                .checked_add(count.checked_mul(68).ok_or_else(|| {
                    ChuniError::Parse("UVC stream[9] count overflow".to_string())
                })?)
                .ok_or_else(|| ChuniError::Parse("UVC stream[9] size overflow".to_string()))?;
            if need > s9.len() {
                return Err(ChuniError::Parse(format!(
                    "UVC stream[9] truncated: need {need}, got {}",
                    s9.len()
                )));
            }

            let str_base = strings.len().saturating_sub(3 * count);
            for i in 0..count {
                let rec = 4 + i * 68;
                let tr_u = TrackRef::parse(s9, rec)?;
                let tr_v = TrackRef::parse(s9, rec + 0x0C)?;
                let sc_u = TrackRef::parse(s9, rec + 0x18)?;
                let sc_v = TrackRef::parse(s9, rec + 0x24)?;
                let channel_flags = read_u32_le(s9, rec + 0x30)?;
                let defaults = [
                    read_f32_le(s9, rec + 0x34)?,
                    read_f32_le(s9, rec + 0x38)?,
                    read_f32_le(s9, rec + 0x3C)?,
                    read_f32_le(s9, rec + 0x40)?,
                ];

                let target_name = strings
                    .get(str_base + 3 * i)
                    .cloned()
                    .unwrap_or_default();
                let uv_set = strings
                    .get(str_base + 3 * i + 1)
                    .cloned()
                    .unwrap_or_default();
                let material_name = strings
                    .get(str_base + 3 * i + 2)
                    .cloned()
                    .unwrap_or_default();

                let eval_frames = frame_count.max(1);
                let u_offsets_per_frame = eval_track(
                    tr_u,
                    defaults[0],
                    eval_frames,
                    &keys_f32,
                    &keys_snorm16,
                    &dense_f32,
                    &dense_snorm16,
                )?;
                let v_offsets_per_frame = eval_track(
                    tr_v,
                    defaults[1],
                    eval_frames,
                    &keys_f32,
                    &keys_snorm16,
                    &dense_f32,
                    &dense_snorm16,
                )?;
                let u_scales_per_frame = eval_track(
                    sc_u,
                    if defaults[2] == 0.0 { 1.0 } else { defaults[2] },
                    eval_frames,
                    &keys_f32,
                    &keys_snorm16,
                    &dense_f32,
                    &dense_snorm16,
                )?;
                let v_scales_per_frame = eval_track(
                    sc_v,
                    if defaults[3] == 0.0 { 1.0 } else { defaults[3] },
                    eval_frames,
                    &keys_f32,
                    &keys_snorm16,
                    &dense_f32,
                    &dense_snorm16,
                )?;

                channels.push(UvcAnimChannel {
                    index: i,
                    target_name,
                    uv_set,
                    material_name,
                    channel_flags,
                    default_uv_offset_scale: defaults,
                    u_offsets_per_frame,
                    v_offsets_per_frame,
                    u_scales_per_frame,
                    v_scales_per_frame,
                });
            }
        }

        Ok(Self {
            animation_name,
            frame_count,
            version_crc,
            strings,
            channels,
        })
    }

    /// Evaluate normalized `[u0, v0, u1, v1]` slice rect for `(channel_idx, frame_idx)`.
    pub fn slice_rect(&self, channel_idx: usize, frame_idx: u32) -> ChuniResult<UvcSliceRect> {
        let ch = self.channels.get(channel_idx).ok_or_else(|| {
            ChuniError::NotFound(format!(
                "UVC channel index {channel_idx} out of range (count {})",
                self.channels.len()
            ))
        })?;
        let f = frame_idx as usize;
        if f >= ch.u_offsets_per_frame.len() {
            return Err(ChuniError::InvalidArg(format!(
                "UVC frame {frame_idx} out of range (frame_count {})",
                ch.u_offsets_per_frame.len()
            )));
        }

        let u_off = ch.u_offsets_per_frame[f];
        let v_off = ch.v_offsets_per_frame[f];
        let u_scale = ch.u_scales_per_frame[f];
        let v_scale = ch.v_scales_per_frame[f];

        let cell_u_width = infer_discrete_cell_span(&ch.u_offsets_per_frame, u_scale);
        let cell_v_height = infer_discrete_cell_span(&ch.v_offsets_per_frame, v_scale);

        let u0 = normalize_uv_start(u_off);
        let v0 = normalize_uv_start(v_off);
        let u1 = (u0 + cell_u_width).min(1.0);
        let v1 = (v0 + cell_v_height).min(1.0);

        Ok(UvcSliceRect {
            index: frame_idx,
            u0,
            v0,
            u1,
            v1,
        })
    }

    /// Resolve slice rect by `"<frame_idx>"`, `"<channel_idx>:<frame_idx>"`, or `"<channel_name>[:<frame_idx>]"`.
    pub fn slice_rect_by_name_or_idx(&self, entry_name_or_idx: &str) -> ChuniResult<UvcSliceRect> {
        let q = entry_name_or_idx.trim();
        if let Ok(frame_idx) = q.parse::<u32>() {
            return self.slice_rect(0, frame_idx);
        }

        if let Some((left, right)) = q.split_once(':') {
            let frame_idx = right.trim().parse::<u32>().map_err(|_| {
                ChuniError::InvalidArg(format!("invalid UVC frame index in '{q}'"))
            })?;
            if let Ok(ch_idx) = left.trim().parse::<usize>() {
                return self.slice_rect(ch_idx, frame_idx);
            }
            let ch_idx = self.find_channel_by_name(left.trim())?;
            return self.slice_rect(ch_idx, frame_idx);
        }

        let ch_idx = self.find_channel_by_name(q)?;
        self.slice_rect(ch_idx, 0)
    }

    fn find_channel_by_name(&self, name: &str) -> ChuniResult<usize> {
        for ch in &self.channels {
            if ch.target_name.eq_ignore_ascii_case(name)
                || ch.material_name.eq_ignore_ascii_case(name)
            {
                return Ok(ch.index);
            }
        }
        Err(ChuniError::NotFound(format!(
            "UVC channel '{name}' not found"
        )))
    }
}

fn normalize_uv_start(offset: f32) -> f32 {
    if (0.0..1.0).contains(&offset) {
        offset
    } else {
        let m = offset.rem_euclid(1.0);
        if (m - 1.0).abs() < 1e-6 { 0.0 } else { m }
    }
}

/// Infer cell span when `offsets` forms a discrete monotonic step table across `[0, 1)`
/// (e.g. `chu_mark_number_v10.uvc` 10 steps -> `0.1`, `ntt_dmg.uvc` 8 steps -> `0.125`)
/// and `scale` is `1.0`.
fn infer_discrete_cell_span(offsets: &[f32], scale: f32) -> f32 {
    if (scale - 1.0).abs() < 1e-3 && offsets.len() >= 2 {
        let mut quantized: Vec<i32> = Vec::new();
        let mut all_in_unit = true;
        for &v in offsets {
            if !(-1e-3..1.0 - 1e-4).contains(&v) {
                all_in_unit = false;
                break;
            }
            let q = (v.max(0.0) * 10000.0).round() as i32;
            if !quantized.contains(&q) {
                quantized.push(q);
            }
        }
        if all_in_unit && quantized.len() >= 2 {
            quantized.sort_unstable();
            let n = quantized.len();
            let expected_step = 1.0 / n as f32;
            // Verify each unique value aligns with `k / n` within 1/32767 tolerance (+ tiny margin)
            let is_uniform_grid = quantized.iter().enumerate().all(|(k, &q)| {
                let actual = q as f32 / 10000.0;
                let expected = k as f32 * expected_step;
                (actual - expected).abs() < 0.005
            });
            if is_uniform_grid {
                return expected_step;
            }
        }
    }
    if scale > 0.0 && scale <= 1.0 {
        scale
    } else {
        1.0
    }
}

fn parse_string_pool(bytes: &[u8]) -> Vec<String> {
    let mut out = Vec::new();
    let mut start = 0usize;
    for (idx, &b) in bytes.iter().enumerate() {
        if b == 0 {
            out.push(decode_cstr_bytes(&bytes[start..idx]));
            start = idx + 1;
        }
    }
    if start < bytes.len() {
        out.push(decode_cstr_bytes(&bytes[start..]));
    }
    out
}

fn parse_stream2_hermite_f32(s: &[u8]) -> ChuniResult<Vec<HermiteKey>> {
    let count = read_u32_le(s, 0)? as usize;
    let need = 4usize
        .checked_add(
            count
                .checked_mul(12)
                .ok_or_else(|| ChuniError::Parse("UVC stream[2] count overflow".to_string()))?,
        )
        .ok_or_else(|| ChuniError::Parse("UVC stream[2] size overflow".to_string()))?;
    if need > s.len() {
        return Err(ChuniError::Parse(format!(
            "UVC stream[2] truncated: need {need}, got {}",
            s.len()
        )));
    }
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        let off = 4 + i * 12;
        let value = read_f32_le(s, off)?;
        let slope = read_f32_le(s, off + 4)?;
        let frame = read_u16_le(s, off + 8)?;
        let _flags = read_u16_le(s, off + 10)?;
        out.push(HermiteKey {
            value,
            slope,
            frame,
        });
    }
    Ok(out)
}

fn parse_stream3_hermite_snorm16(s: &[u8]) -> ChuniResult<Vec<HermiteKey>> {
    let count = read_u32_le(s, 0)? as usize;
    let need = 4usize
        .checked_add(
            count
                .checked_mul(8)
                .ok_or_else(|| ChuniError::Parse("UVC stream[3] count overflow".to_string()))?,
        )
        .ok_or_else(|| ChuniError::Parse("UVC stream[3] size overflow".to_string()))?;
    if need > s.len() {
        return Err(ChuniError::Parse(format!(
            "UVC stream[3] truncated: need {need}, got {}",
            s.len()
        )));
    }
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        let off = 4 + i * 8;
        let slope = read_f32_le(s, off)?;
        let val_snorm16 = read_i16_le(s, off + 4)?;
        let frame_flags = read_u16_le(s, off + 6)?;
        out.push(HermiteKey {
            value: val_snorm16 as f32 / 32767.0,
            slope,
            frame: frame_flags & 0x7FFF,
        });
    }
    Ok(out)
}

fn parse_stream4_dense_f32(s: &[u8]) -> ChuniResult<Vec<f32>> {
    let count = read_u32_le(s, 0)? as usize;
    let need = 4usize
        .checked_add(
            count
                .checked_mul(4)
                .ok_or_else(|| ChuniError::Parse("UVC stream[4] count overflow".to_string()))?,
        )
        .ok_or_else(|| ChuniError::Parse("UVC stream[4] size overflow".to_string()))?;
    if need > s.len() {
        return Err(ChuniError::Parse(format!(
            "UVC stream[4] truncated: need {need}, got {}",
            s.len()
        )));
    }
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        out.push(read_f32_le(s, 4 + i * 4)?);
    }
    Ok(out)
}

fn parse_stream5_dense_snorm16(s: &[u8]) -> ChuniResult<Vec<f32>> {
    let count = read_u32_le(s, 0)? as usize;
    let need = 4usize
        .checked_add(
            count
                .checked_mul(2)
                .ok_or_else(|| ChuniError::Parse("UVC stream[5] count overflow".to_string()))?,
        )
        .ok_or_else(|| ChuniError::Parse("UVC stream[5] size overflow".to_string()))?;
    if need > s.len() {
        return Err(ChuniError::Parse(format!(
            "UVC stream[5] truncated: need {need}, got {}",
            s.len()
        )));
    }
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        let sample = read_i16_le(s, 4 + i * 2)?;
        out.push(sample as f32 / 32767.0);
    }
    Ok(out)
}

fn eval_track(
    tr: TrackRef,
    default_val: f32,
    frame_count: u32,
    keys_f32: &[HermiteKey],
    keys_snorm16: &[HermiteKey],
    dense_f32: &[f32],
    dense_snorm16: &[f32],
) -> ChuniResult<Vec<f32>> {
    let n_frames = frame_count as usize;
    if tr.key_count == 0 {
        return Ok(vec![default_val; n_frames]);
    }
    let start = tr.start_idx as usize;
    let count = tr.key_count as usize;
    let end = start
        .checked_add(count)
        .ok_or_else(|| ChuniError::Parse("UVC track slice overflow".to_string()))?;

    match tr.track_kind {
        0 => {
            let slice = keys_f32.get(start..end).ok_or_else(|| {
                ChuniError::Parse(format!(
                    "UVC track_kind=0 slice {start}..{end} out of bounds (len {})",
                    keys_f32.len()
                ))
            })?;
            Ok((0..frame_count).map(|f| eval_hermite(slice, f)).collect())
        }
        1 => {
            let slice = keys_snorm16.get(start..end).ok_or_else(|| {
                ChuniError::Parse(format!(
                    "UVC track_kind=1 slice {start}..{end} out of bounds (len {})",
                    keys_snorm16.len()
                ))
            })?;
            Ok((0..frame_count).map(|f| eval_hermite(slice, f)).collect())
        }
        2 => {
            let slice = dense_f32.get(start..end).ok_or_else(|| {
                ChuniError::Parse(format!(
                    "UVC track_kind=2 slice {start}..{end} out of bounds (len {})",
                    dense_f32.len()
                ))
            })?;
            Ok((0..n_frames)
                .map(|f| slice[f.min(slice.len() - 1)])
                .collect())
        }
        3 => {
            let slice = dense_snorm16.get(start..end).ok_or_else(|| {
                ChuniError::Parse(format!(
                    "UVC track_kind=3 slice {start}..{end} out of bounds (len {})",
                    dense_snorm16.len()
                ))
            })?;
            Ok((0..n_frames)
                .map(|f| slice[f.min(slice.len() - 1)])
                .collect())
        }
        other => Err(ChuniError::Parse(format!(
            "unsupported UVC track_kind {other}"
        ))),
    }
}

fn eval_hermite(keys: &[HermiteKey], frame: u32) -> f32 {
    if keys.is_empty() {
        return 0.0;
    }
    let f = frame as f32;
    if keys.len() == 1 || f <= keys[0].frame as f32 {
        return keys[0].value;
    }
    let last = keys[keys.len() - 1];
    if f >= last.frame as f32 {
        return last.value;
    }
    for w in keys.windows(2) {
        let k0 = w[0];
        let k1 = w[1];
        if f >= k0.frame as f32 && f <= k1.frame as f32 {
            let dt = (k1.frame as f32) - (k0.frame as f32);
            if dt <= 0.0 {
                return k0.value;
            }
            let t = (f - k0.frame as f32) / dt;
            let t2 = t * t;
            let t3 = t2 * t;
            let h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
            let h10 = t3 - 2.0 * t2 + t;
            let h01 = -2.0 * t3 + 3.0 * t2;
            let h11 = t3 - t2;
            return h00 * k0.value + h10 * dt * k0.slope + h01 * k1.value + h11 * dt * k1.slope;
        }
    }
    last.value
}
