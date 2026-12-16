use crate::dds_util::{
    calc_dds_byte_len, decode_cstr_bytes, read_f32_le, read_u16_le, read_u32_le, stem_lower,
};
use chuni_media_img::{decode_dds_bytes, DecodedRgba};
use chuni_types::{ChuniError, ChuniResult};
use serde::{Deserialize, Serialize};

const SVO_MAGIC: &[u8; 4] = b"AVTS";
const SVO_HEADER_SIZE: usize = 0x80;
const SVO_DIR_ENTRY_SIZE: usize = 0x400;
const SVO_PREFIX: &str = "__HndToSvo__";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SvoEntryKind {
    YabxDatabase, // 0
    DdsTexture,   // 1
    VertexBuffer, // 2
    IndexBuffer,  // 3
    Unknown(u32),
}

impl From<u32> for SvoEntryKind {
    fn from(v: u32) -> Self {
        match v {
            0 => Self::YabxDatabase,
            1 => Self::DdsTexture,
            2 => Self::VertexBuffer,
            3 => Self::IndexBuffer,
            other => Self::Unknown(other),
        }
    }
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

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum VboFormat {
    /// `PNCT` — 28 bytes: pos[3], normal[4], color[4], uv0[2]
    Pnct,
    /// `PNT` — 24 bytes: pos[3], normal[4], uv0[2]
    Pnt,
    /// `PNCTT` — 36 bytes: pos[3], normal[4], color[4], uv0[2], uv1[2]
    Pnctt,
    /// `PNC` — 20 bytes: pos[3], normal[4], color[4]
    Pnc,
}

impl VboFormat {
    pub fn stride(self) -> usize {
        match self {
            Self::Pnct => 28,
            Self::Pnt => 24,
            Self::Pnctt => 36,
            Self::Pnc => 20,
        }
    }

    pub fn from_entry_name(name: &str) -> Option<Self> {
        let upper = name.to_ascii_uppercase();
        if upper.contains("PNCTT") {
            Some(Self::Pnctt)
        } else if upper.contains("PNCT") {
            Some(Self::Pnct)
        } else if upper.contains("PNT") {
            Some(Self::Pnt)
        } else if upper.contains("PNC") {
            Some(Self::Pnc)
        } else {
            None
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct SvoVertex {
    pub pos: [f32; 3],
    pub normal: [f32; 3],
    pub color: [f32; 4],
    pub uv0: [f32; 2],
    pub uv1: [f32; 2],
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct SvoMeshRenderOpts {
    pub out_width: u32,
    pub out_height: u32,
    pub mirror_x: bool,
    pub camera_pitch: f32,
}

impl Default for SvoMeshRenderOpts {
    fn default() -> Self {
        Self {
            out_width: 256,
            out_height: 256,
            mirror_x: false,
            camera_pitch: 0.15,
        }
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
    pub fn parse(data: &'a [u8]) -> ChuniResult<Self> {
        if data.len() < SVO_HEADER_SIZE {
            return Err(ChuniError::Parse(format!(
                "SVO buffer too small ({} bytes < 128)",
                data.len()
            )));
        }
        if &data[0..4] != SVO_MAGIC {
            return Err(ChuniError::Parse(format!(
                "invalid SVO magic: {:02X?} (expected AVTS)",
                &data[0..4]
            )));
        }

        let entry_count = read_u32_le(data, 4)? as usize;
        let dir_end = SVO_HEADER_SIZE
            .checked_add(
                entry_count
                    .checked_mul(SVO_DIR_ENTRY_SIZE)
                    .ok_or_else(|| ChuniError::Parse("SVO entry_count overflow".to_string()))?,
            )
            .ok_or_else(|| ChuniError::Parse("SVO directory size overflow".to_string()))?;
        if dir_end > data.len() {
            return Err(ChuniError::Parse(format!(
                "SVO directory truncated: need {dir_end} bytes, got {}",
                data.len()
            )));
        }

        let mut entries = Vec::with_capacity(entry_count);
        let mut texture_entry_indices = Vec::new();

        for i in 0..entry_count {
            let base = SVO_HEADER_SIZE + i * SVO_DIR_ENTRY_SIZE;
            let raw_name = decode_cstr_bytes(&data[base..base + 512]);
            let clean_name = raw_name
                .strip_prefix(SVO_PREFIX)
                .unwrap_or(&raw_name)
                .to_string();
            let stem = stem_lower(&clean_name);

            let entry_type = read_u32_le(data, base + 0x200)?;
            let kind = SvoEntryKind::from(entry_type);
            let data_size = read_u32_le(data, base + 0x208)? as usize;
            let data_offset = read_u32_le(data, base + 0x20C)? as usize;

            let end = data_offset.checked_add(data_size).ok_or_else(|| {
                ChuniError::Parse(format!("SVO entry {i} ({clean_name}) offset overflow"))
            })?;
            if end > data.len() {
                return Err(ChuniError::Parse(format!(
                    "SVO entry {i} ({clean_name}) out of bounds: {data_offset}..{end} > {}",
                    data.len()
                )));
            }

            if kind == SvoEntryKind::DdsTexture {
                let dds_calc_len = calc_dds_byte_len(data, data_offset)?;
                if dds_calc_len > data_size {
                    return Err(ChuniError::Parse(format!(
                        "SVO DDS entry {i} ({clean_name}) truncated: header expects {dds_calc_len} B, entry size is {data_size} B"
                    )));
                }
                texture_entry_indices.push(i);
            }

            entries.push(SvoEntryMeta {
                index: i,
                kind,
                raw_name,
                clean_name,
                stem_lower: stem,
                data_offset,
                data_size,
            });
        }

        Ok(Self {
            data,
            entries,
            texture_entry_indices,
        })
    }

    pub fn entries(&self) -> &[SvoEntryMeta] {
        &self.entries
    }

    pub fn texture_count(&self) -> usize {
        self.texture_entry_indices.len()
    }

    /// Zero-copy slice of any entry's raw payload.
    pub fn entry_bytes(&self, entry_idx: usize) -> ChuniResult<&'a [u8]> {
        let meta = self
            .entries
            .get(entry_idx)
            .ok_or_else(|| ChuniError::NotFound(format!("SVO entry index {entry_idx}")))?;
        Ok(&self.data[meta.data_offset..meta.data_offset + meta.data_size])
    }

    /// Lookup embedded `DDS ` slice by 0-based texture index OR case-insensitive name/stem.
    pub fn find_dds_bytes(&self, name_or_tex_idx: &str) -> ChuniResult<(&SvoEntryMeta, &'a [u8])> {
        let query = name_or_tex_idx.trim();
        if let Ok(tex_idx) = query.parse::<usize>() {
            let &entry_idx = self.texture_entry_indices.get(tex_idx).ok_or_else(|| {
                ChuniError::NotFound(format!(
                    "SVO texture index {tex_idx} out of range (count {})",
                    self.texture_entry_indices.len()
                ))
            })?;
            let meta = &self.entries[entry_idx];
            let slice = &self.data[meta.data_offset..meta.data_offset + meta.data_size];
            return Ok((meta, slice));
        }

        let q_lower = query.to_ascii_lowercase();
        let q_stem = stem_lower(query);

        for &entry_idx in &self.texture_entry_indices {
            let meta = &self.entries[entry_idx];
            if meta.clean_name.eq_ignore_ascii_case(query)
                || meta.raw_name.eq_ignore_ascii_case(query)
                || meta.stem_lower == q_lower
                || meta.stem_lower == q_stem
            {
                let slice = &self.data[meta.data_offset..meta.data_offset + meta.data_size];
                return Ok((meta, slice));
            }
        }

        Err(ChuniError::NotFound(format!(
            "SVO texture '{query}' not found (available: {:?})",
            self.texture_entry_indices
                .iter()
                .map(|&i| self.entries[i].clean_name.as_str())
                .collect::<Vec<_>>()
        )))
    }

    /// Decode embedded `DDS ` texture to `DecodedRgba` via `chuni_media_img::decode_dds_bytes`.
    pub fn decode_texture(&self, name_or_tex_idx: &str) -> ChuniResult<DecodedRgba> {
        let (_meta, dds_slice) = self.find_dds_bytes(name_or_tex_idx)?;
        decode_dds_bytes(dds_slice)
    }

    /// Parse a `VertexBuffer` entry into decoded `SvoVertex` records.
    pub fn parse_vbo(&self, entry_idx: usize) -> ChuniResult<(VboFormat, Vec<SvoVertex>)> {
        let meta = self
            .entries
            .get(entry_idx)
            .ok_or_else(|| ChuniError::NotFound(format!("SVO VBO entry {entry_idx}")))?;
        if meta.kind != SvoEntryKind::VertexBuffer {
            return Err(ChuniError::InvalidArg(format!(
                "SVO entry {entry_idx} ({}) is not a VertexBuffer",
                meta.clean_name
            )));
        }
        let fmt = VboFormat::from_entry_name(&meta.raw_name).ok_or_else(|| {
            ChuniError::Parse(format!("unrecognized SVO VBO format in '{}'", meta.raw_name))
        })?;
        let stride = fmt.stride();
        let raw = self.entry_bytes(entry_idx)?;
        if raw.len() % stride != 0 {
            return Err(ChuniError::Parse(format!(
                "SVO VBO '{}' byte len {} is not divisible by stride {stride}",
                meta.clean_name,
                raw.len()
            )));
        }
        let count = raw.len() / stride;
        let mut verts = Vec::with_capacity(count);
        for v in 0..count {
            let off = v * stride;
            let pos = [
                read_f32_le(raw, off)?,
                read_f32_le(raw, off + 4)?,
                read_f32_le(raw, off + 8)?,
            ];
            let normal = [
                (raw[off + 12] as f32 - 128.0) / 127.0,
                (raw[off + 13] as f32 - 128.0) / 127.0,
                (raw[off + 14] as f32 - 128.0) / 127.0,
            ];
            let (color, uv0, uv1) = match fmt {
                VboFormat::Pnct => (
                    [
                        raw[off + 16] as f32 / 255.0,
                        raw[off + 17] as f32 / 255.0,
                        raw[off + 18] as f32 / 255.0,
                        raw[off + 19] as f32 / 255.0,
                    ],
                    [read_f32_le(raw, off + 20)?, read_f32_le(raw, off + 24)?],
                    [0.0, 0.0],
                ),
                VboFormat::Pnt => (
                    [1.0, 1.0, 1.0, 1.0],
                    [read_f32_le(raw, off + 16)?, read_f32_le(raw, off + 20)?],
                    [0.0, 0.0],
                ),
                VboFormat::Pnctt => (
                    [
                        raw[off + 16] as f32 / 255.0,
                        raw[off + 17] as f32 / 255.0,
                        raw[off + 18] as f32 / 255.0,
                        raw[off + 19] as f32 / 255.0,
                    ],
                    [read_f32_le(raw, off + 20)?, read_f32_le(raw, off + 24)?],
                    [read_f32_le(raw, off + 28)?, read_f32_le(raw, off + 32)?],
                ),
                VboFormat::Pnc => (
                    [
                        raw[off + 16] as f32 / 255.0,
                        raw[off + 17] as f32 / 255.0,
                        raw[off + 18] as f32 / 255.0,
                        raw[off + 19] as f32 / 255.0,
                    ],
                    [0.0, 0.0],
                    [0.0, 0.0],
                ),
            };
            verts.push(SvoVertex {
                pos,
                normal,
                color,
                uv0,
                uv1,
            });
        }
        Ok((fmt, verts))
    }

    /// Parse an `IndexBuffer` entry into `u16` triangle-strip indices.
    pub fn parse_ibo(&self, entry_idx: usize) -> ChuniResult<Vec<u16>> {
        let meta = self
            .entries
            .get(entry_idx)
            .ok_or_else(|| ChuniError::NotFound(format!("SVO IBO entry {entry_idx}")))?;
        if meta.kind != SvoEntryKind::IndexBuffer {
            return Err(ChuniError::InvalidArg(format!(
                "SVO entry {entry_idx} ({}) is not an IndexBuffer",
                meta.clean_name
            )));
        }
        let raw = self.entry_bytes(entry_idx)?;
        if raw.len() % 2 != 0 {
            return Err(ChuniError::Parse(format!(
                "SVO IBO '{}' byte len {} is odd",
                meta.clean_name,
                raw.len()
            )));
        }
        let count = raw.len() / 2;
        let mut out = Vec::with_capacity(count);
        for i in 0..count {
            out.push(read_u16_le(raw, i * 2)?);
        }
        Ok(out)
    }

    /// Software-rasterize the `.svo` 3D `VBO` + `IBO` + `DDS` (+ optional additive overlay)
    /// into a 2D RGBA8888 sprite.
    pub fn rasterize_mesh_sprite(&self, opts: &SvoMeshRenderOpts) -> ChuniResult<DecodedRgba> {
        let out_w = opts.out_width.max(1);
        let out_h = opts.out_height.max(1);

        let vbo_indices: Vec<usize> = self
            .entries
            .iter()
            .filter(|e| e.kind == SvoEntryKind::VertexBuffer)
            .map(|e| e.index)
            .collect();
        let ibo_entry_idx = self
            .entries
            .iter()
            .find(|e| e.kind == SvoEntryKind::IndexBuffer)
            .map(|e| e.index)
            .ok_or_else(|| ChuniError::Parse("SVO has no IBO for mesh rasterization".to_string()))?;

        if vbo_indices.is_empty() {
            return Err(ChuniError::Parse(
                "SVO has no VBO for mesh rasterization".to_string(),
            ));
        }

        let ibo = self.parse_ibo(ibo_entry_idx)?;
        if ibo.len() < 3 {
            return Err(ChuniError::Parse(
                "SVO IBO has fewer than 3 indices".to_string(),
            ));
        }
        let max_ibo = ibo.iter().copied().max().unwrap_or(0) as usize;

        // Pick primary VBO whose vertex count covers max_ibo (fallback to first VBO).
        let mut chosen_verts: Option<(VboFormat, Vec<SvoVertex>)> = None;
        for &vbo_idx in &vbo_indices {
            let parsed = self.parse_vbo(vbo_idx)?;
            if parsed.1.len() > max_ibo {
                chosen_verts = Some(parsed);
                break;
            }
            if chosen_verts.is_none() {
                chosen_verts = Some(parsed);
            }
        }
        let (_vbo_fmt, verts) = chosen_verts.unwrap();
        if verts.is_empty() {
            return Err(ChuniError::Parse("SVO VBO is empty".to_string()));
        }

        // Decode base texture (name does not contain "add") and optional additive overlay ("add").
        let mut base_tex_entry: Option<usize> = None;
        let mut add_tex_entry: Option<usize> = None;
        for &eidx in &self.texture_entry_indices {
            let stem = &self.entries[eidx].stem_lower;
            if stem.contains("add") {
                if add_tex_entry.is_none() {
                    add_tex_entry = Some(eidx);
                }
            } else if base_tex_entry.is_none() {
                base_tex_entry = Some(eidx);
            }
        }
        if base_tex_entry.is_none() {
            base_tex_entry = self.texture_entry_indices.first().copied();
            if base_tex_entry == add_tex_entry {
                add_tex_entry = None;
            }
        }

        let base_tex = match base_tex_entry {
            Some(eidx) => Some(decode_dds_bytes(self.entry_bytes(eidx)?)?),
            None => None,
        };
        let add_tex = match add_tex_entry {
            Some(eidx) => Some(decode_dds_bytes(self.entry_bytes(eidx)?)?),
            None => None,
        };

        // Project vertices into 2D front-elevation view.
        let projected: Vec<[f32; 2]> = verts
            .iter()
            .map(|v| {
                let x = if opts.mirror_x { -v.pos[0] } else { v.pos[0] };
                let y = v.pos[1] - opts.camera_pitch * v.pos[2];
                [x, y]
            })
            .collect();

        // Detect 2-pass submesh layout (e.g. `ntt_air*` where `ibo[half..]` is a second draw call
        // whose indices are `ibo[..half] + verts.len()/2`, ending submesh 0 with a single trailing
        // pad index so naive single-strip traversal would emit a phantom connector triangle).
        let active_ibo: &[u16] = if ibo.len() >= 6 && ibo.len() % 2 == 0 && verts.len() % 2 == 0 {
            let half_i = ibo.len() / 2;
            let half_v = (verts.len() / 2) as u16;
            if ibo[..half_i]
                .iter()
                .zip(ibo[half_i..].iter())
                .all(|(&a, &b)| a.saturating_add(half_v) == b)
            {
                &ibo[..half_i]
            } else {
                &ibo
            }
        } else {
            &ibo
        };

        // Compute tight bounding box across vertices referenced by non-degenerate triangles.
        let mut min_x = f32::INFINITY;
        let mut max_x = f32::NEG_INFINITY;
        let mut min_y = f32::INFINITY;
        let mut max_y = f32::NEG_INFINITY;
        for k in 0..active_ibo.len().saturating_sub(2) {
            let i0 = active_ibo[k] as usize;
            let i1 = active_ibo[k + 1] as usize;
            let i2 = active_ibo[k + 2] as usize;
            if i0 == i1 || i1 == i2 || i0 == i2 || i0 >= verts.len() || i1 >= verts.len() || i2 >= verts.len() {
                continue;
            }
            for &idx in &[i0, i1, i2] {
                let p = projected[idx];
                min_x = min_x.min(p[0]);
                max_x = max_x.max(p[0]);
                min_y = min_y.min(p[1]);
                max_y = max_y.max(p[1]);
            }
        }
        if !min_x.is_finite() {
            for p in &projected {
                min_x = min_x.min(p[0]);
                max_x = max_x.max(p[0]);
                min_y = min_y.min(p[1]);
                max_y = max_y.max(p[1]);
            }
        }

        let pad = 8.0f32.min((out_w.min(out_h) as f32) * 0.125);
        let span_x = (max_x - min_x).max(1e-5);
        let span_y = (max_y - min_y).max(1e-5);
        let scale = ((out_w as f32 - 2.0 * pad) / span_x).min((out_h as f32 - 2.0 * pad) / span_y);
        let cx = 0.5 * (min_x + max_x);
        let cy = 0.5 * (min_y + max_y);

        let screen: Vec<[f32; 2]> = projected
            .iter()
            .map(|p| {
                let sx = out_w as f32 * 0.5 + (p[0] - cx) * scale;
                let sy = out_h as f32 * 0.5 - (p[1] - cy) * scale;
                [sx, sy]
            })
            .collect();

        let pixel_count = (out_w as usize) * (out_h as usize);
        let mut out_rgba = vec![0u8; pixel_count * 4];
        let mut dst_alpha = vec![0.0f32; pixel_count];

        #[inline]
        fn edge(a: [f32; 2], b: [f32; 2], c: [f32; 2]) -> f32 {
            (c[0] - a[0]) * (b[1] - a[1]) - (c[1] - a[1]) * (b[0] - a[0])
        }

        for k in 0..active_ibo.len().saturating_sub(2) {
            let i0 = active_ibo[k] as usize;
            let i1 = active_ibo[k + 1] as usize;
            let i2 = active_ibo[k + 2] as usize;
            if i0 == i1
                || i1 == i2
                || i0 == i2
                || i0 >= verts.len()
                || i1 >= verts.len()
                || i2 >= verts.len()
            {
                continue;
            }

            let p0 = screen[i0];
            let p1 = screen[i1];
            let p2 = screen[i2];
            let area = edge(p0, p1, p2);
            if area.abs() < 1e-5 {
                continue;
            }
            let inv_area = 1.0 / area;

            let v0 = &verts[i0];
            let v1 = &verts[i1];
            let v2 = &verts[i2];

            let x_min = p0[0].min(p1[0]).min(p2[0]).floor().max(0.0) as u32;
            let x_max = p0[0]
                .max(p1[0])
                .max(p2[0])
                .ceil()
                .min((out_w - 1) as f32) as u32;
            let y_min = p0[1].min(p1[1]).min(p2[1]).floor().max(0.0) as u32;
            let y_max = p0[1]
                .max(p1[1])
                .max(p2[1])
                .ceil()
                .min((out_h - 1) as f32) as u32;

            for py in y_min..=y_max {
                let sample_y = py as f32 + 0.5;
                for px in x_min..=x_max {
                    let pt = [px as f32 + 0.5, sample_y];
                    let w0 = edge(p1, p2, pt) * inv_area;
                    let w1 = edge(p2, p0, pt) * inv_area;
                    let w2 = edge(p0, p1, pt) * inv_area;
                    if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 {
                        continue;
                    }

                    let u = (w0 * v0.uv0[0] + w1 * v1.uv0[0] + w2 * v2.uv0[0]).clamp(0.0, 1.0);
                    let v = (w0 * v0.uv0[1] + w1 * v1.uv0[1] + w2 * v2.uv0[1]).clamp(0.0, 1.0);

                    let cr = (w0 * v0.color[0] + w1 * v1.color[0] + w2 * v2.color[0]).clamp(0.0, 1.0);
                    let cg = (w0 * v0.color[1] + w1 * v1.color[1] + w2 * v2.color[1]).clamp(0.0, 1.0);
                    let cb = (w0 * v0.color[2] + w1 * v1.color[2] + w2 * v2.color[2]).clamp(0.0, 1.0);
                    let ca = (w0 * v0.color[3] + w1 * v1.color[3] + w2 * v2.color[3]).clamp(0.0, 1.0);

                    let (mut r, mut g, mut b, a) = if let Some(ref tex) = base_tex {
                        let s = sample_bilinear(tex, u, v);
                        (s[0] * cr, s[1] * cg, s[2] * cb, s[3] * ca)
                    } else {
                        (cr, cg, cb, ca)
                    };

                    if let Some(ref atex) = add_tex {
                        let a_s = sample_bilinear(atex, u, v);
                        r = (r + a_s[0] * ca).min(1.0);
                        g = (g + a_s[1] * ca).min(1.0);
                        b = (b + a_s[2] * ca).min(1.0);
                    }

                    let idx = (py as usize) * (out_w as usize) + (px as usize);
                    if a > dst_alpha[idx] {
                        dst_alpha[idx] = a;
                        let o = idx * 4;
                        out_rgba[o] = (r.clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_rgba[o + 1] = (g.clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_rgba[o + 2] = (b.clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_rgba[o + 3] = (a.clamp(0.0, 1.0) * 255.0).round() as u8;
                    }
                }
            }
        }

        let img = DecodedRgba {
            width: out_w,
            height: out_h,
            rgba: out_rgba,
        };
        img.validate()?;
        Ok(img)
    }
}

#[inline]
fn sample_bilinear(tex: &DecodedRgba, u: f32, v: f32) -> [f32; 4] {
    let w = tex.width as usize;
    let h = tex.height as usize;
    let fx = u.clamp(0.0, 1.0) * (w.saturating_sub(1)) as f32;
    let fy = v.clamp(0.0, 1.0) * (h.saturating_sub(1)) as f32;
    let x0 = (fx.floor() as usize).min(w - 1);
    let y0 = (fy.floor() as usize).min(h - 1);
    let x1 = (x0 + 1).min(w - 1);
    let y1 = (y0 + 1).min(h - 1);
    let tx = fx - x0 as f32;
    let ty = fy - y0 as f32;

    let p00 = (y0 * w + x0) * 4;
    let p10 = (y0 * w + x1) * 4;
    let p01 = (y1 * w + x0) * 4;
    let p11 = (y1 * w + x1) * 4;

    let w00 = (1.0 - tx) * (1.0 - ty);
    let w10 = tx * (1.0 - ty);
    let w01 = (1.0 - tx) * ty;
    let w11 = tx * ty;

    let mut out = [0.0f32; 4];
    for c in 0..4 {
        let val = tex.rgba[p00 + c] as f32 * w00
            + tex.rgba[p10 + c] as f32 * w10
            + tex.rgba[p01 + c] as f32 * w01
            + tex.rgba[p11 + c] as f32 * w11;
        out[c] = val / 255.0;
    }
    out
}
