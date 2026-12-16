use crate::dds_util::{calc_dds_byte_len, decode_cstr_bytes, read_u32_le, stem_lower};
use crate::svo::{SvoArchive, SvoEntryKind};
use crate::uvc::UvcTable;
use chuni_media_img::{decode_dds_bytes, DecodedRgba};
use chuni_types::{ChuniError, ChuniResult};
use serde::{Deserialize, Serialize};

const FILS_MAGIC: &[u8; 4] = b"FILS";
const FILE_MAGIC: &[u8; 4] = b"FILE";
const AFNC_TAG: &[u8; 4] = b"AFNC";
const AFRC_TAG: &[u8; 4] = b"AFRC";
const AFRC_MAGIC: u32 = 0x77ED_9BB9;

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
    pub qualified_name: String,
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
    pub fn parse(data: &'a [u8]) -> ChuniResult<Self> {
        if data.len() < 0x40 {
            return Err(ChuniError::Parse(format!(
                "AFB buffer too small ({} bytes < 64)",
                data.len()
            )));
        }
        if &data[0..4] != FILS_MAGIC {
            return Err(ChuniError::Parse(format!(
                "invalid AFB magic: {:02X?} (expected FILS)",
                &data[0..4]
            )));
        }

        let first_file_off = read_u32_le(data, 0x14)? as usize;
        let file_count = read_u32_le(data, 0x20)? as usize;

        let mut afnc_range: Option<(usize, usize)> = None;
        let mut resources = Vec::new();
        let mut textures = Vec::new();

        let mut cur = first_file_off;
        for chunk_idx in 0..file_count {
            if cur + 0x20 > data.len() {
                return Err(ChuniError::Parse(format!(
                    "AFB FILE chunk {chunk_idx} truncated at 0x{cur:x}"
                )));
            }
            if &data[cur..cur + 4] != FILE_MAGIC {
                return Err(ChuniError::Parse(format!(
                    "AFB chunk {chunk_idx} at 0x{cur:x} has invalid magic {:02X?} (expected FILE)",
                    &data[cur..cur + 4]
                )));
            }
            let file_hdr_size = read_u32_le(data, cur + 0x08)? as usize;
            let step_size = read_u32_le(data, cur + 0x18)? as usize;
            if step_size == 0 {
                return Err(ChuniError::Parse(format!(
                    "AFB FILE chunk {chunk_idx} at 0x{cur:x} has zero step_size"
                )));
            }

            let in_off = cur
                .checked_add(file_hdr_size)
                .ok_or_else(|| ChuniError::Parse("AFB inner chunk offset overflow".to_string()))?;
            if in_off + 0x20 > data.len() {
                return Err(ChuniError::Parse(format!(
                    "AFB inner chunk header truncated at 0x{in_off:x}"
                )));
            }

            let inner_tag = &data[in_off..in_off + 4];
            let inner_body_size = read_u32_le(data, in_off + 4)? as usize;
            let inner_hdr_size = read_u32_le(data, in_off + 8)? as usize;
            let inner_total = inner_hdr_size.checked_add(inner_body_size).ok_or_else(|| {
                ChuniError::Parse("AFB inner chunk total size overflow".to_string())
            })?;
            if in_off + inner_total > data.len() {
                return Err(ChuniError::Parse(format!(
                    "AFB inner chunk {:?} out of bounds at 0x{in_off:x}",
                    inner_tag
                )));
            }

            if inner_tag == AFNC_TAG {
                afnc_range = Some((in_off, inner_total));
            } else if inner_tag == AFRC_TAG {
                let p_off = in_off + inner_hdr_size;
                if p_off + 12 > data.len() {
                    return Err(ChuniError::Parse(format!(
                        "AFB AFRC payload truncated at 0x{p_off:x}"
                    )));
                }
                let afrc_magic = read_u32_le(data, p_off)?;
                if afrc_magic != AFRC_MAGIC {
                    return Err(ChuniError::Parse(format!(
                        "invalid AFRC magic 0x{afrc_magic:08X} (expected 0x{AFRC_MAGIC:08X})"
                    )));
                }
                let resource_count = read_u32_le(data, p_off + 8)? as usize;
                let table_end = p_off
                    .checked_add(12)
                    .and_then(|v| v.checked_add(resource_count.checked_mul(16)?))
                    .ok_or_else(|| ChuniError::Parse("AFRC table overflow".to_string()))?;
                if table_end > data.len() {
                    return Err(ChuniError::Parse(format!(
                        "AFRC descriptor table truncated (need {table_end}, len {})",
                        data.len()
                    )));
                }

                for k in 0..resource_count {
                    let e_off = p_off + 12 + k * 16;
                    let rel_data_off = read_u32_le(data, e_off)? as usize;
                    let data_size = read_u32_le(data, e_off + 4)? as usize;
                    let rel_src_path_off = read_u32_le(data, e_off + 8)? as usize;
                    let rel_name_off = read_u32_le(data, e_off + 12)? as usize;

                    let abs_data_off = in_off.checked_add(rel_data_off).ok_or_else(|| {
                        ChuniError::Parse(format!("AFRC entry {k} data offset overflow"))
                    })?;
                    let abs_data_end = abs_data_off.checked_add(data_size).ok_or_else(|| {
                        ChuniError::Parse(format!("AFRC entry {k} data end overflow"))
                    })?;
                    if abs_data_end > data.len() {
                        return Err(ChuniError::Parse(format!(
                            "AFRC entry {k} out of bounds: 0x{abs_data_off:x}..0x{abs_data_end:x} > 0x{:x}",
                            data.len()
                        )));
                    }

                    let src_path_off = in_off.checked_add(rel_src_path_off).ok_or_else(|| {
                        ChuniError::Parse(format!("AFRC entry {k} src_path offset overflow"))
                    })?;
                    let name_off = in_off.checked_add(rel_name_off).ok_or_else(|| {
                        ChuniError::Parse(format!("AFRC entry {k} name offset overflow"))
                    })?;
                    if src_path_off >= data.len() || name_off >= data.len() {
                        return Err(ChuniError::Parse(format!(
                            "AFRC entry {k} string offset out of bounds"
                        )));
                    }

                    let author_source_path = decode_cstr_bytes(&data[src_path_off..]);
                    let name = decode_cstr_bytes(&data[name_off..]);
                    let stem = stem_lower(&name);

                    let payload = &data[abs_data_off..abs_data_end];
                    let magic4: [u8; 4] = if payload.len() >= 4 {
                        [payload[0], payload[1], payload[2], payload[3]]
                    } else {
                        [0; 4]
                    };

                    let res_index = resources.len();
                    let kind = match &magic4 {
                        b"DDS " => {
                            let calc_len = calc_dds_byte_len(data, abs_data_off)?;
                            if calc_len > data_size {
                                return Err(ChuniError::Parse(format!(
                                    "AFB direct DDS '{name}' truncated: header expects {calc_len} B, AFRC size is {data_size} B"
                                )));
                            }
                            let flat_tex_index = textures.len();
                            textures.push(AfbTextureRef {
                                flat_tex_index,
                                resource_index: res_index,
                                inner_svo_tex_index: None,
                                name: name.clone(),
                                qualified_name: name.clone(),
                                stem_lower: stem.clone(),
                                dds_offset: abs_data_off,
                                dds_size: data_size,
                            });
                            AfbResourceKind::Dds
                        }
                        b"AVTS" => {
                            let svo = SvoArchive::parse(payload)?;
                            let mut svo_tex_idx = 0usize;
                            for entry in svo.entries() {
                                if entry.kind == SvoEntryKind::DdsTexture {
                                    let flat_tex_index = textures.len();
                                    let qualified_name = format!("{name}/{}", entry.clean_name);
                                    textures.push(AfbTextureRef {
                                        flat_tex_index,
                                        resource_index: res_index,
                                        inner_svo_tex_index: Some(svo_tex_idx),
                                        name: entry.clean_name.clone(),
                                        qualified_name,
                                        stem_lower: entry.stem_lower.clone(),
                                        dds_offset: abs_data_off + entry.data_offset,
                                        dds_size: entry.data_size,
                                    });
                                    svo_tex_idx += 1;
                                }
                            }
                            AfbResourceKind::EmbeddedSvo
                        }
                        b"CVU\0" => {
                            // Validate embedded UVC structure eagerly.
                            let _ = UvcTable::parse(payload)?;
                            AfbResourceKind::EmbeddedUvc
                        }
                        other => AfbResourceKind::Unknown(*other),
                    };

                    resources.push(AfbResourceMeta {
                        index: res_index,
                        name,
                        stem_lower: stem,
                        author_source_path,
                        kind,
                        data_offset: abs_data_off,
                        data_size,
                    });
                }
            }

            cur = cur
                .checked_add(step_size)
                .ok_or_else(|| ChuniError::Parse("AFB chunk step overflow".to_string()))?;
        }

        Ok(Self {
            data,
            afnc_range,
            resources,
            textures,
        })
    }

    pub fn resources(&self) -> &[AfbResourceMeta] {
        &self.resources
    }

    pub fn textures(&self) -> &[AfbTextureRef] {
        &self.textures
    }

    pub fn afnc_bytes(&self) -> Option<&'a [u8]> {
        self.afnc_range
            .map(|(off, len)| &self.data[off..off + len])
    }

    pub fn resource_bytes(&self, res_idx: usize) -> ChuniResult<&'a [u8]> {
        let meta = self
            .resources
            .get(res_idx)
            .ok_or_else(|| ChuniError::NotFound(format!("AFB resource index {res_idx}")))?;
        Ok(&self.data[meta.data_offset..meta.data_offset + meta.data_size])
    }

    /// Parse all embedded `.uvc` resources inside this `.afb`.
    pub fn parse_embedded_uvcs(&self) -> ChuniResult<Vec<(String, UvcTable)>> {
        let mut out = Vec::new();
        for res in &self.resources {
            if res.kind == AfbResourceKind::EmbeddedUvc {
                let bytes = &self.data[res.data_offset..res.data_offset + res.data_size];
                out.push((res.name.clone(), UvcTable::parse(bytes)?));
            }
        }
        Ok(out)
    }

    /// Zero-copy `DDS ` lookup by flat texture index (`"0"`), texture name/stem, or `"<svo_stem>/<tex_stem>"`.
    pub fn find_dds_bytes(&self, name_or_idx: &str) -> ChuniResult<(&AfbTextureRef, &'a [u8])> {
        let query = name_or_idx.trim();
        if let Ok(idx) = query.parse::<usize>() {
            let tex = self.textures.get(idx).ok_or_else(|| {
                ChuniError::NotFound(format!(
                    "AFB texture index {idx} out of range (count {})",
                    self.textures.len()
                ))
            })?;
            return Ok((tex, &self.data[tex.dds_offset..tex.dds_offset + tex.dds_size]));
        }

        let q_lower = query.to_ascii_lowercase();
        if let Some((q_svo, q_tex)) = q_lower.split_once('/') {
            let q_svo_stem = stem_lower(q_svo);
            let q_tex_stem = stem_lower(q_tex);
            for tex in &self.textures {
                if tex.qualified_name.eq_ignore_ascii_case(query) {
                    return Ok((tex, &self.data[tex.dds_offset..tex.dds_offset + tex.dds_size]));
                }
                if let Some((res_part, tex_part)) = tex.qualified_name.split_once('/') {
                    let res_stem = stem_lower(res_part);
                    let tex_stem = stem_lower(tex_part);
                    if (res_part.eq_ignore_ascii_case(q_svo) || res_stem == q_svo_stem)
                        && (tex_part.eq_ignore_ascii_case(q_tex) || tex_stem == q_tex_stem)
                    {
                        return Ok((tex, &self.data[tex.dds_offset..tex.dds_offset + tex.dds_size]));
                    }
                }
            }
        }

        let q_stem = stem_lower(query);
        for tex in &self.textures {
            if tex.name.eq_ignore_ascii_case(query)
                || tex.qualified_name.eq_ignore_ascii_case(query)
                || tex.stem_lower == q_lower
                || tex.stem_lower == q_stem
            {
                return Ok((tex, &self.data[tex.dds_offset..tex.dds_offset + tex.dds_size]));
            }
        }

        Err(ChuniError::NotFound(format!(
            "AFB texture '{query}' not found (available: {:?})",
            self.textures
                .iter()
                .map(|t| t.qualified_name.as_str())
                .collect::<Vec<_>>()
        )))
    }

    pub fn decode_texture(&self, name_or_idx: &str) -> ChuniResult<DecodedRgba> {
        let (_meta, dds_slice) = self.find_dds_bytes(name_or_idx)?;
        decode_dds_bytes(dds_slice)
    }
}
