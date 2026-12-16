use crate::version::{decode_text_bytes, join_rel_path, parent_rel_dir};
use chuni_types::{
    AvatarAccessoryAssetEntry, CharacterAssetEntry, ChartSlot, CueFileEntry, DdsImageAssetEntry,
    FrameAssetEntry, MusicEntry, NamePlateAssetEntry, NamedAssetEntry, StageAssetEntry,
    TrophyAssetEntry,
};
use quick_xml::events::Event;
use quick_xml::Reader;
use std::collections::BTreeMap;

/// Intermediate parsed representation of `Music.xml`.
#[derive(Debug, Clone)]
pub struct ParsedMusic {
    pub entry: MusicEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_jaket_name: String,
    pub raw_chart_names: BTreeMap<i32, String>,
}

/// Intermediate parsed representation of `CueFile.xml`.
#[derive(Debug, Clone)]
pub struct ParsedCueFile {
    pub entry: CueFileEntry,
    pub xml_dir: String,
    pub raw_acb_name: String,
    pub raw_awb_name: String,
}

fn parse_bool(s: &str) -> bool {
    let t = s.trim();
    t.eq_ignore_ascii_case("true") || t == "1"
}

fn unescape_text(e: &quick_xml::events::BytesText<'_>) -> String {
    match e.unescape() {
        Ok(cow) => cow.into_owned(),
        Err(_) => String::from_utf8_lossy(e.as_ref()).into_owned(),
    }
}

/// Tolerant streaming parser for CHUNITHM `Music.xml`. Never panics.
pub fn parse_music_xml(bytes: &[u8], xml_rel_path: &str, source_layer: &str) -> Option<ParsedMusic> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(8);
    let mut text_buf = String::new();

    let mut music_id: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut sort_name = String::new();
    let mut artist = String::new();
    let mut genre_id: i32 = -1;
    let mut genre_name = String::new();
    let mut have_genre = false;
    let mut cur_genre_id: Option<i32> = None;
    let mut cur_genre_str = String::new();
    let mut cue_id: i32 = -1;
    let mut stage_id: i32 = -1;
    let mut jaket_path = String::new();
    let mut raw_jaket_name = String::new();
    let mut release_tag_id: i32 = -1;
    let mut release_tag_name = String::new();
    let mut we_tag_id: i32 = -1;
    let mut we_tag_str = String::new();
    let mut star_dif_type: u32 = 0;
    let mut first_lock = false;
    let mut disabled = false;

    let mut charts: Vec<ChartSlot> = Vec::with_capacity(6);
    let mut raw_chart_names: BTreeMap<i32, String> = BTreeMap::new();
    let mut cur_slot: Option<ChartSlot> = None;
    let mut cur_slot_raw_file = String::new();
    let mut cur_slot_type_str = String::new();
    let mut cur_slot_type_data = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if tag == "MusicFumenData" && path.len() == 2 && path[1] == "fumens" {
                    cur_slot = Some(ChartSlot {
                        diff_idx: charts.len() as i32,
                        ..Default::default()
                    });
                    cur_slot_raw_file.clear();
                    cur_slot_type_str.clear();
                    cur_slot_type_data.clear();
                } else if tag == "StringID"
                    && path.len() == 3
                    && path[1] == "genreNames"
                    && path[2] == "list"
                {
                    cur_genre_id = None;
                    cur_genre_str.clear();
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Empty(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if tag == "MusicFumenData" && path.len() == 2 && path[1] == "fumens" {
                    charts.push(ChartSlot {
                        diff_idx: charts.len() as i32,
                        ..Default::default()
                    });
                }
            }
            Ok(Event::Text(e)) => {
                text_buf.push_str(&unescape_text(&e));
            }
            Ok(Event::CData(e)) => {
                text_buf.push_str(&String::from_utf8_lossy(e.as_ref()));
            }
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "sortName" => sort_name = val.to_string(),
                        "firstLock" => first_lock = parse_bool(val),
                        "disableFlag" => disabled = parse_bool(val),
                        "starDifType" => {
                            if let Ok(v) = val.parse::<u32>() {
                                star_dif_type = v;
                            }
                        }
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                music_id = Some(id);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("artistName", "str") => artist = val.to_string(),
                        ("cueFileName", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                cue_id = id;
                            }
                        }
                        ("stageName", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                stage_id = id;
                            }
                        }
                        ("jaketFile", "path") => {
                            raw_jaket_name = val.to_string();
                            jaket_path = join_rel_path(parent_dir, val);
                        }
                        ("releaseTagName", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                release_tag_id = id;
                            }
                        }
                        ("releaseTagName", "str") => release_tag_name = val.to_string(),
                        ("worldsEndTagName", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                we_tag_id = id;
                            }
                        }
                        ("worldsEndTagName", "str") => we_tag_str = val.to_string(),
                        ("fumens", "MusicFumenData") => {
                            if let Some(mut slot) = cur_slot.take() {
                                // Legacy CHUNITHM v1 XMLs (before Ultima existed) may tag WORLD'S END
                                // with `<type><id>4</id><data>WORLD'S END</data></type>`. Normalize it to slot 5.
                                if cur_slot_type_data.eq_ignore_ascii_case("WORLD'S END")
                                    || cur_slot_type_str.eq_ignore_ascii_case("WorldsEnd")
                                {
                                    slot.diff_idx = 5;
                                }
                                slot.constant = if slot.enabled && slot.level > 0 {
                                    (slot.level as f64) + (slot.level_decimal as f64) / 100.0
                                } else {
                                    0.0
                                };
                                if !cur_slot_raw_file.is_empty()
                                    && (slot.enabled || !raw_chart_names.contains_key(&slot.diff_idx))
                                {
                                    raw_chart_names
                                        .insert(slot.diff_idx, cur_slot_raw_file.clone());
                                }
                                charts.push(slot);
                            }
                        }
                        _ => {}
                    },
                    4 => {
                        if path[1] == "fumens" && path[2] == "MusicFumenData" {
                            if let Some(slot) = cur_slot.as_mut() {
                                match path[3].as_str() {
                                    "enable" => slot.enabled = parse_bool(val),
                                    "level" => {
                                        if let Ok(v) = val.parse::<u32>() {
                                            slot.level = v;
                                        }
                                    }
                                    "levelDecimal" => {
                                        if let Ok(v) = val.parse::<u32>() {
                                            slot.level_decimal = v;
                                        }
                                    }
                                    "notesDesigner" => {
                                        if !val.is_empty() {
                                            slot.designer = val.to_string();
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        } else if path[1] == "genreNames"
                            && path[2] == "list"
                            && path[3] == "StringID"
                        {
                            if !have_genre {
                                if let Some(gid) = cur_genre_id {
                                    genre_id = gid;
                                    genre_name = cur_genre_str.clone();
                                    if gid >= 0 {
                                        have_genre = true;
                                    }
                                }
                            }
                        }
                    }
                    5 => {
                        if path[1] == "fumens" && path[2] == "MusicFumenData" {
                            if let Some(slot) = cur_slot.as_mut() {
                                match (path[3].as_str(), path[4].as_str()) {
                                    ("type", "id") => {
                                        if let Ok(v) = val.parse::<i32>() {
                                            slot.diff_idx = v;
                                        }
                                    }
                                    ("type", "str") => {
                                        cur_slot_type_str = val.to_string();
                                    }
                                    ("type", "data") => {
                                        cur_slot_type_data = val.to_string();
                                    }
                                    ("file", "path") => {
                                        cur_slot_raw_file = val.to_string();
                                        slot.chart_rel_path = join_rel_path(parent_dir, val);
                                    }
                                    ("notesDesigner", "str") => {
                                        if !val.is_empty() {
                                            slot.designer = val.to_string();
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        } else if path[1] == "genreNames"
                            && path[2] == "list"
                            && path[3] == "StringID"
                        {
                            match path[4].as_str() {
                                "id" => {
                                    if let Ok(v) = val.parse::<i32>() {
                                        cur_genre_id = Some(v);
                                    }
                                }
                                "str" => cur_genre_str = val.to_string(),
                                _ => {}
                            }
                        }
                    }
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }

    // Primary key: <name><id>; fallback: digits in <dataName>musicXXXX</dataName>.
    let id = music_id.or_else(|| {
        let digits: String = data_name.chars().filter(|c| c.is_ascii_digit()).collect();
        digits.parse::<i32>().ok()
    })?;

    // Sort chart slots by diff_idx and ensure canonical 0..=5 slots exist.
    // If duplicate diff_idx entries exist in malformed/legacy XML, prefer an enabled slot.
    charts.sort_by_key(|c| c.diff_idx);
    let mut normalized_charts: Vec<ChartSlot> = Vec::with_capacity(charts.len().max(6));
    for diff in 0..=5 {
        let best = charts
            .iter()
            .filter(|c| c.diff_idx == diff)
            .max_by_key(|c| c.enabled);
        if let Some(found) = best {
            normalized_charts.push(found.clone());
        } else {
            normalized_charts.push(ChartSlot {
                diff_idx: diff,
                ..Default::default()
            });
        }
    }
    // Preserve any future extra diff_idx > 5 (zero hardcoding for v2.60/v3.00+)
    for extra in charts.into_iter().filter(|c| c.diff_idx > 5) {
        normalized_charts.push(extra);
    }

    let has_we_tag = we_tag_id >= 0
        && !we_tag_str.is_empty()
        && !we_tag_str.eq_ignore_ascii_case("Invalid");
    let has_we_chart = normalized_charts
        .iter()
        .any(|c| c.diff_idx == 5 && c.enabled);

    let worlds_end_tag = if has_we_tag {
        Some(we_tag_str)
    } else {
        None
    };
    let worlds_end_star = if has_we_tag || has_we_chart {
        star_dif_type
    } else {
        0
    };

    Some(ParsedMusic {
        entry: MusicEntry {
            id,
            name,
            translated_name: None,
            sort_name,
            artist,
            translated_artist: None,
            genre_id,
            genre_name,
            cue_id,
            stage_id,
            jaket_rel_path: jaket_path,
            release_tag_id,
            release_tag_name,
            worlds_end_tag,
            worlds_end_star,
            is_locked_by_default: first_lock,
            source_layer: source_layer.to_string(),
            charts: normalized_charts,
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_jaket_name,
        raw_chart_names,
    })
}

/// Tolerant streaming parser for CHUNITHM `CueFile.xml`. Never panics.
pub fn parse_cue_file_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedCueFile> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut cue_id: Option<i32> = None;
    let mut name = String::new();
    let mut acb_rel_path = String::new();
    let mut awb_rel_path = String::new();
    let mut raw_acb_name = String::new();
    let mut raw_awb_name = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => {
                text_buf.push_str(&unescape_text(&e));
            }
            Ok(Event::CData(e)) => {
                text_buf.push_str(&String::from_utf8_lossy(e.as_ref()));
            }
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                if path.len() == 3 {
                    match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(id) = val.parse::<i32>() {
                                cue_id = Some(id);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("acbFile", "path") => {
                            raw_acb_name = val.to_string();
                            acb_rel_path = join_rel_path(parent_dir, val);
                        }
                        ("awbFile", "path") => {
                            raw_awb_name = val.to_string();
                            awb_rel_path = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    }
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }

    let id = cue_id?;
    Some(ParsedCueFile {
        entry: CueFileEntry {
            id,
            name,
            acb_rel_path,
            awb_rel_path,
            source_layer: source_layer.to_string(),
        },
        xml_dir: parent_dir.to_string(),
        raw_acb_name,
        raw_awb_name,
    })
}

/// Tolerant streaming parser for `Stage.xml`, `Chara.xml`, `Skill.xml`,
/// `Course.xml`, `Event.xml`, and `ReleaseTag.xml`. Never panics.
pub fn parse_named_asset_xml(
    bytes: &[u8],
    kind: &str,
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<NamedAssetEntry> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut asset_id: Option<i32> = None;
    let mut name = String::new();
    let mut extra: BTreeMap<String, String> = BTreeMap::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                // Skip sort-order XMLs
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => {
                text_buf.push_str(&unescape_text(&e));
            }
            Ok(Event::CData(e)) => {
                text_buf.push_str(&String::from_utf8_lossy(e.as_ref()));
            }
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                if !val.is_empty() {
                    match path.len() {
                        2 => match path[1].as_str() {
                            "dataName"
                            | "titleName"
                            | "disableFlag"
                            | "defaultHave"
                            | "alwaysOpen"
                            | "teamOnly"
                            | "rareType"
                            | "priority"
                            | "seedName"
                            | "maxLv"
                            | "sortName"
                            | "explainText"
                            | "releaseDate" => {
                                extra.insert(path[1].clone(), val.to_string());
                            }
                            _ => {}
                        },
                        3 => match (path[1].as_str(), path[2].as_str()) {
                            ("name", "id") => {
                                if let Ok(id) = val.parse::<i32>() {
                                    asset_id = Some(id);
                                }
                            }
                            ("name", "str") => name = val.to_string(),
                            (parent, "path") => {
                                let joined = join_rel_path(parent_dir, val);
                                if !joined.is_empty() {
                                    extra.insert(format!("{}.path", parent), joined);
                                }
                            }
                            (
                                parent @ ("releaseTagName"
                                | "works"
                                | "illustratorName"
                                | "category"
                                | "difficulty"
                                | "rule"
                                | "notesFieldLine"),
                                sub @ ("id" | "str"),
                            ) => {
                                extra.insert(format!("{}.{}", parent, sub), val.to_string());
                            }
                            _ => {}
                        },
                        _ => {}
                    }
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }

    let id = asset_id?;
    Some(NamedAssetEntry {
        id,
        name,
        kind: kind.to_string(),
        source_layer: source_layer.to_string(),
        extra,
    })
}

fn fallback_id_from_data_name(data_name: &str) -> Option<i32> {
    let digits: String = data_name.chars().filter(|c| c.is_ascii_digit()).collect();
    digits.parse::<i32>().ok()
}

/// Map CHUNITHM `AvatarAccessory.xml` `<category>` numeric IDs to canonical category names.
pub fn avatar_category_name(category_id: i32) -> String {
    match category_id {
        1 => "wear".to_string(),
        2 => "head".to_string(),
        3 => "face".to_string(),
        4 => "skin".to_string(),
        5 => "item".to_string(),
        6 => "front".to_string(),
        7 => "back".to_string(),
        other => format!("category_{}", other),
    }
}

/// Map CHUNITHM `Trophy.xml` `<rareType>` numeric IDs to human-readable rarity labels.
pub fn trophy_rare_type_name(rare_type: i32) -> &'static str {
    match rare_type {
        0 => "Normal",
        1 => "Bronze",
        2 => "Silver",
        3 => "Gold",
        4 => "Gold (Song)",
        5 => "Platina",
        6 => "Platina (Song)",
        7 => "Rainbow",
        8 => "Rainbow (Song)",
        9 => "Staff",
        10 => "Ongeki",
        11 => "KOP (maimai)",
        13 => "Character Silver",
        14 => "Character Gold",
        15 => "Character Bronze+",
        16 => "Character Silver+",
        17 => "Character Gold+",
        18 => "Origin Silver",
        19 => "Origin Gold",
        20 => "Origin Rainbow",
        21 => "KOP Finalist",
        22 => "KOP Champion",
        _ => "Special",
    }
}

/// Intermediate parsed representation of `DDSImage.xml`.
#[derive(Debug, Clone)]
pub struct ParsedDdsImage {
    pub entry: DdsImageAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_dds0: String,
    pub raw_dds1: String,
    pub raw_dds2: String,
}

/// Tolerant streaming parser for CHUNITHM `DDSImage.xml`. Never panics.
pub fn parse_dds_image_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedDdsImage> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut disabled = false;
    let mut dds0 = String::new();
    let mut dds1 = String::new();
    let mut dds2 = String::new();
    let mut raw_dds0 = String::new();
    let mut raw_dds1 = String::new();
    let mut raw_dds2 = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "disableFlag" => disabled = parse_bool(val),
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(v) = val.parse::<i32>() {
                                id_opt = Some(v);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("ddsFile0", "path") => {
                            raw_dds0 = val.to_string();
                            dds0 = join_rel_path(parent_dir, val);
                        }
                        ("ddsFile1", "path") => {
                            raw_dds1 = val.to_string();
                            dds1 = join_rel_path(parent_dir, val);
                        }
                        ("ddsFile2", "path") => {
                            raw_dds2 = val.to_string();
                            dds2 = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    },
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    Some(ParsedDdsImage {
        entry: DdsImageAssetEntry {
            id,
            name,
            dds_file0_rel_path: dds0,
            dds_file1_rel_path: dds1,
            dds_file2_rel_path: dds2,
            chara_id: None,
            chara_name: None,
            works_name: None,
            illustrator_name: None,
            sort_name: None,
            source_layer: source_layer.to_string(),
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_dds0,
        raw_dds1,
        raw_dds2,
    })
}

/// One `<addImagesN>` entry parsed from `Chara.xml`.
#[derive(Debug, Clone, Default)]
pub struct ParsedCharaAddImage {
    pub change_img: bool,
    pub alt_chara_name: String,
    pub dds_image_id: i32,
    pub dds_image_name: String,
    pub rank: u32,
}

/// Intermediate parsed representation of `Chara.xml`.
#[derive(Debug, Clone)]
pub struct ParsedChara {
    pub entry: CharacterAssetEntry,
    pub named: NamedAssetEntry,
    pub disabled: bool,
    pub default_dds_image_id: i32,
    pub default_dds_image_name: String,
    pub add_images: Vec<ParsedCharaAddImage>,
}

/// Tolerant streaming parser for CHUNITHM `Chara.xml`. Never panics.
pub fn parse_chara_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedChara> {
    let text = decode_text_bytes(bytes);
    let _ = xml_rel_path;

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(8);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut sort_name = String::new();
    let mut works_name = String::new();
    let mut illustrator_name = String::new();
    let mut disabled = false;
    let mut default_dds_image_id: i32 = -1;
    let mut default_dds_image_name = String::new();

    let mut add_images: Vec<ParsedCharaAddImage> = Vec::new();
    let mut cur_add: Option<ParsedCharaAddImage> = None;
    let mut extra: BTreeMap<String, String> = BTreeMap::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                if path.len() == 1 && tag.starts_with("addImages") {
                    cur_add = Some(ParsedCharaAddImage {
                        dds_image_id: -1,
                        ..Default::default()
                    });
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => {
                        let tag = path[1].as_str();
                        if tag.starts_with("addImages") {
                            if let Some(add) = cur_add.take() {
                                if add.change_img && add.dds_image_id >= 0 {
                                    add_images.push(add);
                                }
                            }
                        } else if !val.is_empty() {
                            match tag {
                                "dataName" => {
                                    data_name = val.to_string();
                                    extra.insert("dataName".to_string(), val.to_string());
                                }
                                "sortName" => {
                                    sort_name = val.to_string();
                                    extra.insert("sortName".to_string(), val.to_string());
                                }
                                "disableFlag" => {
                                    disabled = parse_bool(val);
                                    extra.insert("disableFlag".to_string(), val.to_string());
                                }
                                "defaultHave" | "rareType" | "explainText" => {
                                    extra.insert(tag.to_string(), val.to_string());
                                }
                                _ => {}
                            }
                        }
                    }
                    3 => {
                        let p1 = path[1].as_str();
                        let p2 = path[2].as_str();
                        if p1.starts_with("addImages") {
                            if let Some(add) = cur_add.as_mut() {
                                match p2 {
                                    "changeImg" => add.change_img = parse_bool(val),
                                    "rank" => {
                                        if let Ok(r) = val.parse::<u32>() {
                                            add.rank = r;
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        } else if !val.is_empty() {
                            match (p1, p2) {
                                ("name", "id") => {
                                    if let Ok(v) = val.parse::<i32>() {
                                        id_opt = Some(v);
                                    }
                                }
                                ("name", "str") => name = val.to_string(),
                                ("works", "id") => {
                                    extra.insert("works.id".to_string(), val.to_string());
                                }
                                ("works", "str") => {
                                    works_name = val.to_string();
                                    extra.insert("works.str".to_string(), val.to_string());
                                }
                                ("illustratorName", "id") => {
                                    extra.insert("illustratorName.id".to_string(), val.to_string());
                                }
                                ("illustratorName", "str") => {
                                    illustrator_name = val.to_string();
                                    extra.insert(
                                        "illustratorName.str".to_string(),
                                        val.to_string(),
                                    );
                                }
                                ("releaseTagName", sub @ ("id" | "str")) => {
                                    extra.insert(format!("releaseTagName.{}", sub), val.to_string());
                                }
                                ("defaultImages", "id") => {
                                    if let Ok(v) = val.parse::<i32>() {
                                        default_dds_image_id = v;
                                    }
                                }
                                ("defaultImages", "str") => {
                                    default_dds_image_name = val.to_string();
                                }
                                _ => {}
                            }
                        }
                    }
                    4 => {
                        if path[1].starts_with("addImages") {
                            if let Some(add) = cur_add.as_mut() {
                                match (path[2].as_str(), path[3].as_str()) {
                                    ("charaName", "str") => {
                                        if !val.is_empty() && !val.eq_ignore_ascii_case("Invalid") {
                                            add.alt_chara_name = val.to_string();
                                        }
                                    }
                                    ("image", "id") => {
                                        if let Ok(v) = val.parse::<i32>() {
                                            add.dds_image_id = v;
                                        }
                                    }
                                    ("image", "str") => {
                                        if !val.is_empty() && !val.eq_ignore_ascii_case("Invalid") {
                                            add.dds_image_name = val.to_string();
                                        }
                                    }
                                    _ => {}
                                }
                            }
                        }
                    }
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    let named = NamedAssetEntry {
        id,
        name: name.clone(),
        kind: "chara".to_string(),
        source_layer: source_layer.to_string(),
        extra,
    };
    Some(ParsedChara {
        entry: CharacterAssetEntry {
            id,
            name,
            sort_name,
            works_name,
            illustrator_name,
            default_image_rel_path: String::new(),
            images: Vec::new(),
            source_layer: source_layer.to_string(),
        },
        named,
        disabled,
        default_dds_image_id,
        default_dds_image_name,
        add_images,
    })
}

/// Intermediate parsed representation of `NamePlate.xml`.
#[derive(Debug, Clone)]
pub struct ParsedNamePlate {
    pub entry: NamePlateAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_image: String,
}

/// Tolerant streaming parser for CHUNITHM `NamePlate.xml`. Never panics.
pub fn parse_nameplate_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedNamePlate> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut sort_name = String::new();
    let mut explain_text = String::new();
    let mut image_rel_path = String::new();
    let mut raw_image = String::new();
    let mut disabled = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "sortName" => sort_name = val.to_string(),
                        "explainText" => explain_text = val.to_string(),
                        "disableFlag" => disabled = parse_bool(val),
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(v) = val.parse::<i32>() {
                                id_opt = Some(v);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("image", "path") => {
                            raw_image = val.to_string();
                            image_rel_path = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    },
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    Some(ParsedNamePlate {
        entry: NamePlateAssetEntry {
            id,
            name,
            sort_name,
            image_rel_path,
            explain_text,
            source_layer: source_layer.to_string(),
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_image,
    })
}

/// Intermediate parsed representation of `Frame.xml`.
#[derive(Debug, Clone)]
pub struct ParsedFrame {
    pub entry: FrameAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_image: String,
}

/// Tolerant streaming parser for CHUNITHM `Frame.xml`. Never panics.
pub fn parse_frame_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedFrame> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut sort_name = String::new();
    let mut explain_text = String::new();
    let mut image_rel_path = String::new();
    let mut raw_image = String::new();
    let mut disabled = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "sortName" => sort_name = val.to_string(),
                        "explainText" => explain_text = val.to_string(),
                        "disableFlag" => disabled = parse_bool(val),
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(v) = val.parse::<i32>() {
                                id_opt = Some(v);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("image", "path") => {
                            raw_image = val.to_string();
                            image_rel_path = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    },
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    Some(ParsedFrame {
        entry: FrameAssetEntry {
            id,
            name,
            sort_name,
            image_rel_path,
            explain_text,
            source_layer: source_layer.to_string(),
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_image,
    })
}

/// Intermediate parsed representation of `Trophy.xml`.
#[derive(Debug, Clone)]
pub struct ParsedTrophy {
    pub entry: TrophyAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_image: String,
}

/// Tolerant streaming parser for CHUNITHM `Trophy.xml`. Never panics.
pub fn parse_trophy_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedTrophy> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut rare_type: i32 = 0;
    let mut explain_text = String::new();
    let mut image_rel_path = String::new();
    let mut raw_image = String::new();
    let mut disabled = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "rareType" => {
                            if let Ok(v) = val.parse::<i32>() {
                                rare_type = v;
                            }
                        }
                        "explainText" => explain_text = val.to_string(),
                        "disableFlag" => disabled = parse_bool(val),
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(v) = val.parse::<i32>() {
                                id_opt = Some(v);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("image", "path") => {
                            raw_image = val.to_string();
                            image_rel_path = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    },
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    Some(ParsedTrophy {
        entry: TrophyAssetEntry {
            id,
            name,
            rare_type,
            rare_type_name: trophy_rare_type_name(rare_type).to_string(),
            explain_text,
            image_rel_path,
            source_layer: source_layer.to_string(),
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_image,
    })
}

/// Intermediate parsed representation of `AvatarAccessory.xml`.
#[derive(Debug, Clone)]
pub struct ParsedAvatarAccessory {
    pub entry: AvatarAccessoryAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_icon: String,
    pub raw_texture: String,
}

/// Tolerant streaming parser for CHUNITHM `AvatarAccessory.xml`. Never panics.
pub fn parse_avatar_accessory_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedAvatarAccessory> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut sort_name = String::new();
    let mut category_id: i32 = 0;
    let mut explain_text = String::new();
    let mut icon_rel_path = String::new();
    let mut texture_rel_path = String::new();
    let mut raw_icon = String::new();
    let mut raw_texture = String::new();
    let mut disabled = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                match path.len() {
                    2 => match path[1].as_str() {
                        "dataName" => data_name = val.to_string(),
                        "sortName" => sort_name = val.to_string(),
                        "category" => {
                            if let Ok(v) = val.parse::<i32>() {
                                category_id = v;
                            }
                        }
                        "explainText" => explain_text = val.to_string(),
                        "disableFlag" => disabled = parse_bool(val),
                        _ => {}
                    },
                    3 => match (path[1].as_str(), path[2].as_str()) {
                        ("name", "id") => {
                            if let Ok(v) = val.parse::<i32>() {
                                id_opt = Some(v);
                            }
                        }
                        ("name", "str") => name = val.to_string(),
                        ("image", "path") => {
                            raw_icon = val.to_string();
                            icon_rel_path = join_rel_path(parent_dir, val);
                        }
                        ("texture", "path") => {
                            raw_texture = val.to_string();
                            texture_rel_path = join_rel_path(parent_dir, val);
                        }
                        _ => {}
                    },
                    _ => {}
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    Some(ParsedAvatarAccessory {
        entry: AvatarAccessoryAssetEntry {
            id,
            name,
            sort_name,
            category_id,
            category_name: avatar_category_name(category_id),
            image_rel_path: icon_rel_path.clone(),
            icon_rel_path,
            texture_rel_path,
            explain_text,
            source_layer: source_layer.to_string(),
        },
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_icon,
        raw_texture,
    })
}

/// Intermediate parsed representation of `Stage.xml`.
#[derive(Debug, Clone)]
pub struct ParsedStage {
    pub entry: StageAssetEntry,
    pub named: NamedAssetEntry,
    pub disabled: bool,
    pub xml_dir: String,
    pub raw_base_file: String,
    pub raw_notes_field: String,
    pub raw_image: String,
}

/// Tolerant streaming parser for CHUNITHM `Stage.xml`. Never panics.
pub fn parse_stage_xml(
    bytes: &[u8],
    xml_rel_path: &str,
    source_layer: &str,
) -> Option<ParsedStage> {
    let text = decode_text_bytes(bytes);
    let parent_dir = parent_rel_dir(xml_rel_path);

    let mut reader = Reader::from_str(&text);
    reader.config_mut().trim_text(false);
    reader.config_mut().check_end_names = false;

    let mut path: Vec<String> = Vec::with_capacity(6);
    let mut text_buf = String::new();

    let mut id_opt: Option<i32> = None;
    let mut data_name = String::new();
    let mut name = String::new();
    let mut base_file_rel_path = String::new();
    let mut notes_field_rel_path = String::new();
    let mut image_rel_path = String::new();
    let mut raw_base_file = String::new();
    let mut raw_notes_field = String::new();
    let mut raw_image = String::new();
    let mut disabled = false;
    let mut extra: BTreeMap<String, String> = BTreeMap::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.local_name().as_ref()).into_owned();
                if path.is_empty() && tag == "SerializeSortData" {
                    return None;
                }
                path.push(tag);
                text_buf.clear();
            }
            Ok(Event::Text(e)) => text_buf.push_str(&unescape_text(&e)),
            Ok(Event::CData(e)) => text_buf.push_str(&String::from_utf8_lossy(e.as_ref())),
            Ok(Event::End(_)) => {
                let val = text_buf.trim();
                if !val.is_empty() {
                    match path.len() {
                        2 => match path[1].as_str() {
                            "dataName" => {
                                data_name = val.to_string();
                                extra.insert("dataName".to_string(), val.to_string());
                            }
                            "disableFlag" => {
                                disabled = parse_bool(val);
                                extra.insert("disableFlag".to_string(), val.to_string());
                            }
                            "defaultHave" | "priority" | "sortName" => {
                                extra.insert(path[1].clone(), val.to_string());
                            }
                            _ => {}
                        },
                        3 => match (path[1].as_str(), path[2].as_str()) {
                            ("name", "id") => {
                                if let Ok(v) = val.parse::<i32>() {
                                    id_opt = Some(v);
                                }
                            }
                            ("name", "str") => name = val.to_string(),
                            ("baseFile", "path") => {
                                raw_base_file = val.to_string();
                                base_file_rel_path = join_rel_path(parent_dir, val);
                                extra.insert(
                                    "baseFile.path".to_string(),
                                    base_file_rel_path.clone(),
                                );
                            }
                            ("notesFieldFile", "path") => {
                                raw_notes_field = val.to_string();
                                notes_field_rel_path = join_rel_path(parent_dir, val);
                                extra.insert(
                                    "notesFieldFile.path".to_string(),
                                    notes_field_rel_path.clone(),
                                );
                            }
                            ("image", "path") => {
                                raw_image = val.to_string();
                                image_rel_path = join_rel_path(parent_dir, val);
                                extra.insert("image.path".to_string(), image_rel_path.clone());
                            }
                            (parent, "path") => {
                                let joined = join_rel_path(parent_dir, val);
                                if !joined.is_empty() {
                                    extra.insert(format!("{}.path", parent), joined);
                                }
                            }
                            (parent @ ("releaseTagName" | "notesFieldLine"), sub @ ("id" | "str")) => {
                                extra.insert(format!("{}.{}", parent, sub), val.to_string());
                            }
                            _ => {}
                        },
                        _ => {}
                    }
                }
                path.pop();
                text_buf.clear();
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    let id = id_opt.or_else(|| fallback_id_from_data_name(&data_name))?;
    let named = NamedAssetEntry {
        id,
        name: name.clone(),
        kind: "stage".to_string(),
        source_layer: source_layer.to_string(),
        extra,
    };
    Some(ParsedStage {
        entry: StageAssetEntry {
            id,
            name,
            base_file_rel_path,
            notes_field_rel_path,
            image_rel_path,
            source_layer: source_layer.to_string(),
        },
        named,
        disabled,
        xml_dir: parent_dir.to_string(),
        raw_base_file,
        raw_notes_field,
        raw_image,
    })
}

/// Lightweight SurfRide `.srd` (`VTBF`/`vtc0`) chunk counter.
///
/// Walks the TLV stream without full deserialization and returns
/// `(texture_count, crop_count, layer_count)`. Never panics on malformed input.
pub fn inspect_srd_counts(bytes: &[u8]) -> (usize, usize, usize) {
    if bytes.len() < 16 || &bytes[0..4] != b"VTBF" {
        return (0, 0, 0);
    }
    let header_len = u32::from_le_bytes([bytes[4], bytes[5], bytes[6], bytes[7]]) as usize;
    if header_len < 8 || header_len > bytes.len() {
        return (0, 0, 0);
    }

    let mut off = header_len;
    let mut texture_count = 0usize;
    let mut crop_count = 0usize;
    let mut layer_count = 0usize;

    while off + 12 <= bytes.len() && &bytes[off..off + 4] == b"vtc0" {
        let payload_len = u32::from_le_bytes([
            bytes[off + 4],
            bytes[off + 5],
            bytes[off + 6],
            bytes[off + 7],
        ]) as usize;
        if payload_len < 4 || off + 8 + payload_len > bytes.len() {
            break;
        }
        let tag = &bytes[off + 8..off + 12];
        if tag == b"TEX " {
            texture_count += 1;
        } else if tag == b"CROP" {
            if payload_len >= 8 {
                let n = u16::from_le_bytes([bytes[off + 14], bytes[off + 15]]) as usize;
                crop_count += if n > 0 { n } else { 1 };
            } else {
                crop_count += 1;
            }
        } else if tag == b"LAYR" {
            layer_count += 1;
        }
        off += 8 + payload_len;
    }

    (texture_count, crop_count, layer_count)
}
