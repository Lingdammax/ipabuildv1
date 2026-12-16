//! Layered Virtual File System (`chuni-vfs`) for ChuniPort Core SDK.
//!
//! Provides version-ordered layered mounting (`A000` + `option/A001..A999` + `extra_layers` +
//! `.chupack` directories/zips), tolerant parallel XML indexing via `rayon`, translation overlay
//! (`chusan_trans.txt`), `FreePracticeAll` / `CareerProgress` catalog modes, and lazy binary
//! file reading.

pub mod layer;
pub mod trans;
pub mod version;
pub mod xml_parsers;

pub use chuni_types::*;
pub use trans::TranslationTable;
pub use version::parse_data_conf;

use layer::{
    build_file_index, compute_effective_version, discover_layers, FileLocation, FileSource,
};
use parking_lot::RwLock;
use rayon::prelude::*;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::{Path, PathBuf};
use version::{join_rel_path, sanitize_rel_path};
use xml_parsers::{
    inspect_srd_counts, parse_avatar_accessory_xml, parse_chara_xml, parse_cue_file_xml,
    parse_dds_image_xml, parse_frame_xml, parse_music_xml, parse_named_asset_xml,
    parse_nameplate_xml, parse_stage_xml, parse_trophy_xml, ParsedAvatarAccessory, ParsedChara,
    ParsedCueFile, ParsedDdsImage, ParsedFrame, ParsedMusic, ParsedNamePlate, ParsedStage,
    ParsedTrophy,
};

/// Resolved relative and physical paths for a CueFile's `.acb` and `.awb` audio containers.
#[derive(Debug, Clone, Default)]
pub struct CueAudioPaths {
    pub cue_id: i32,
    pub cue_name: String,
    pub acb_rel_path: Option<String>,
    pub awb_rel_path: Option<String>,
    pub acb_physical_path: Option<PathBuf>,
    pub awb_physical_path: Option<PathBuf>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum XmlKind {
    Music,
    CueFile,
    Stage,
    Chara,
    DdsImage,
    NamePlate,
    Frame,
    Trophy,
    AvatarAccessory,
    Skill,
    Course,
    Event,
    ReleaseTag,
}

impl XmlKind {
    fn from_rel_path(rel_path: &str) -> Option<Self> {
        let file_name = rel_path.rsplit('/').next()?;
        if file_name.eq_ignore_ascii_case("Music.xml") {
            Some(Self::Music)
        } else if file_name.eq_ignore_ascii_case("CueFile.xml") {
            Some(Self::CueFile)
        } else if file_name.eq_ignore_ascii_case("Stage.xml") {
            Some(Self::Stage)
        } else if file_name.eq_ignore_ascii_case("Chara.xml") {
            Some(Self::Chara)
        } else if file_name.eq_ignore_ascii_case("DDSImage.xml") {
            Some(Self::DdsImage)
        } else if file_name.eq_ignore_ascii_case("NamePlate.xml") {
            Some(Self::NamePlate)
        } else if file_name.eq_ignore_ascii_case("Frame.xml") {
            Some(Self::Frame)
        } else if file_name.eq_ignore_ascii_case("Trophy.xml") {
            Some(Self::Trophy)
        } else if file_name.eq_ignore_ascii_case("AvatarAccessory.xml") {
            Some(Self::AvatarAccessory)
        } else if file_name.eq_ignore_ascii_case("Skill.xml") {
            Some(Self::Skill)
        } else if file_name.eq_ignore_ascii_case("Course.xml") {
            Some(Self::Course)
        } else if file_name.eq_ignore_ascii_case("Event.xml") {
            Some(Self::Event)
        } else if file_name.eq_ignore_ascii_case("ReleaseTag.xml") {
            Some(Self::ReleaseTag)
        } else {
            None
        }
    }

    fn asset_kind_name(self) -> &'static str {
        match self {
            Self::Music => "music",
            Self::CueFile => "cue_file",
            Self::Stage => "stage",
            Self::Chara => "chara",
            Self::DdsImage => "dds_image",
            Self::NamePlate => "nameplate",
            Self::Frame => "frame",
            Self::Trophy => "trophy",
            Self::AvatarAccessory => "avatar_accessory",
            Self::Skill => "skill",
            Self::Course => "course",
            Self::Event => "event",
            Self::ReleaseTag => "release_tag",
        }
    }
}

enum ParsedXmlItem {
    Music(ParsedMusic),
    CueFile(ParsedCueFile),
    DdsImage(ParsedDdsImage),
    Chara(ParsedChara),
    NamePlate(ParsedNamePlate),
    Frame(ParsedFrame),
    Trophy(ParsedTrophy),
    AvatarAccessory(ParsedAvatarAccessory),
    Stage(ParsedStage),
    Asset(XmlKind, NamedAssetEntry),
}

struct XmlParseTask {
    layer_priority: i32,
    layer_id: String,
    kind: XmlKind,
    rel_path: String,
    source: FileSource,
}

/// Multi-layer Virtual File System with file-level and XML record-ID-level override semantics.
pub struct LayeredVfs {
    config: VfsMountConfig,
    effective_version: DataVersion,
    layers: Vec<LayerInfo>,
    file_index: HashMap<String, FileLocation>,
    file_index_lower: HashMap<String, String>,

    music: BTreeMap<i32, MusicEntry>,
    disabled_music: BTreeMap<i32, MusicEntry>,
    cues: BTreeMap<i32, CueFileEntry>,
    release_tags: BTreeMap<i32, NamedAssetEntry>,
    stages: BTreeMap<i32, NamedAssetEntry>,
    charas: BTreeMap<i32, NamedAssetEntry>,
    skills: BTreeMap<i32, NamedAssetEntry>,
    courses: BTreeMap<i32, NamedAssetEntry>,
    events: BTreeMap<i32, NamedAssetEntry>,

    character_assets: BTreeMap<i32, CharacterAssetEntry>,
    dds_images: BTreeMap<i32, DdsImageAssetEntry>,
    nameplates: BTreeMap<i32, NamePlateAssetEntry>,
    frames: BTreeMap<i32, FrameAssetEntry>,
    trophies: BTreeMap<i32, TrophyAssetEntry>,
    avatar_accessories: BTreeMap<i32, AvatarAccessoryAssetEntry>,
    stage_assets: BTreeMap<i32, StageAssetEntry>,
    ui_scenes: BTreeMap<String, UiSceneAssetEntry>,

    translations: TranslationTable,
    catalog_mode: RwLock<CatalogMode>,
    unlocked_music_ids: RwLock<BTreeSet<i32>>,
}

impl LayeredVfs {
    /// Mount all configured layers, parse XML metadata in parallel, and overlay translations.
    pub fn mount(cfg: VfsMountConfig) -> ChuniResult<Self> {
        let discovered = discover_layers(&cfg)?;
        let layer_infos: Vec<LayerInfo> = discovered.iter().map(|d| d.info.clone()).collect();
        let effective_version = compute_effective_version(&layer_infos);
        let (file_index, file_index_lower) = build_file_index(&discovered);

        // Collect all XML parse tasks across all layers so record-ID overrides apply cleanly
        // even when a higher layer uses a different subdirectory name for the same record ID.
        let mut xml_tasks: Vec<XmlParseTask> = Vec::new();
        for layer in &discovered {
            for (rel_path, source) in &layer.files {
                if let Some(kind) = XmlKind::from_rel_path(rel_path) {
                    xml_tasks.push(XmlParseTask {
                        layer_priority: layer.info.priority,
                        layer_id: layer.info.id.clone(),
                        kind,
                        rel_path: rel_path.clone(),
                        source: source.clone(),
                    });
                }
            }
        }

        let parse_xml_bytes = |task_prio: i32,
                               task_layer_id: &str,
                               task_kind: XmlKind,
                               task_rel_path: String,
                               bytes: &[u8]|
         -> Option<(i32, String, ParsedXmlItem)> {
            let item = match task_kind {
                XmlKind::Music => parse_music_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::Music)?,
                XmlKind::CueFile => parse_cue_file_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::CueFile)?,
                XmlKind::DdsImage => parse_dds_image_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::DdsImage)?,
                XmlKind::Chara => parse_chara_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::Chara)?,
                XmlKind::NamePlate => parse_nameplate_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::NamePlate)?,
                XmlKind::Frame => parse_frame_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::Frame)?,
                XmlKind::Trophy => parse_trophy_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::Trophy)?,
                XmlKind::AvatarAccessory => {
                    parse_avatar_accessory_xml(bytes, &task_rel_path, task_layer_id)
                        .map(ParsedXmlItem::AvatarAccessory)?
                }
                XmlKind::Stage => parse_stage_xml(bytes, &task_rel_path, task_layer_id)
                    .map(ParsedXmlItem::Stage)?,
                other => parse_named_asset_xml(
                    bytes,
                    other.asset_kind_name(),
                    &task_rel_path,
                    task_layer_id,
                )
                .map(|a| ParsedXmlItem::Asset(other, a))?,
            };
            Some((task_prio, task_rel_path, item))
        };

        // Partition physical vs zip-backed XML tasks:
        // - Physical files are read & parsed in parallel across OS threads.
        // - ZIP entries are read sequentially in archive order (zero mutex thrashing,
        //   strictly forward I/O on flash storage), then parsed in parallel via rayon.
        let mut physical_tasks: Vec<XmlParseTask> = Vec::new();
        let mut zip_tasks: Vec<XmlParseTask> = Vec::new();
        for task in xml_tasks {
            match task.source {
                FileSource::Physical(_) => physical_tasks.push(task),
                FileSource::Zip { .. } => zip_tasks.push(task),
            }
        }

        let mut parsed_results: Vec<(i32, String, ParsedXmlItem)> = physical_tasks
            .into_par_iter()
            .filter_map(|task| {
                let loc = FileLocation {
                    layer_id: task.layer_id.clone(),
                    priority: task.layer_priority,
                    rel_path: task.rel_path.clone(),
                    source: task.source,
                };
                let bytes = loc.read_bytes().ok()?;
                parse_xml_bytes(
                    task.layer_priority,
                    &task.layer_id,
                    task.kind,
                    task.rel_path,
                    &bytes,
                )
            })
            .collect();

        if !zip_tasks.is_empty() {
            let zip_buffers: Vec<(i32, String, XmlKind, String, Vec<u8>)> = zip_tasks
                .into_iter()
                .filter_map(|task| {
                    let loc = FileLocation {
                        layer_id: task.layer_id.clone(),
                        priority: task.layer_priority,
                        rel_path: task.rel_path.clone(),
                        source: task.source,
                    };
                    let bytes = loc.read_bytes().ok()?;
                    Some((
                        task.layer_priority,
                        task.layer_id,
                        task.kind,
                        task.rel_path,
                        bytes,
                    ))
                })
                .collect();

            let zip_parsed: Vec<(i32, String, ParsedXmlItem)> = zip_buffers
                .into_par_iter()
                .filter_map(|(prio, layer_id, kind, rel_path, bytes)| {
                    parse_xml_bytes(prio, &layer_id, kind, rel_path, &bytes)
                })
                .collect();
            parsed_results.extend(zip_parsed);
        }

        // Sort deterministically by (layer_priority asc, rel_path asc) before merging.
        parsed_results.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));

        let mut music: BTreeMap<i32, MusicEntry> = BTreeMap::new();
        let mut music_dirs: HashMap<i32, String> = HashMap::new();
        let mut disabled_music: BTreeMap<i32, MusicEntry> = BTreeMap::new();
        let mut cues: BTreeMap<i32, CueFileEntry> = BTreeMap::new();
        let mut cue_dirs: HashMap<i32, String> = HashMap::new();
        let mut release_tags: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();
        let mut stages: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();
        let mut charas: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();
        let mut skills: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();
        let mut courses: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();
        let mut events: BTreeMap<i32, NamedAssetEntry> = BTreeMap::new();

        let mut dds_images: BTreeMap<i32, DdsImageAssetEntry> = BTreeMap::new();
        let mut dds_image_dirs: HashMap<i32, String> = HashMap::new();
        let mut parsed_charas: BTreeMap<i32, ParsedChara> = BTreeMap::new();
        let mut nameplates: BTreeMap<i32, NamePlateAssetEntry> = BTreeMap::new();
        let mut nameplate_dirs: HashMap<i32, String> = HashMap::new();
        let mut frames: BTreeMap<i32, FrameAssetEntry> = BTreeMap::new();
        let mut frame_dirs: HashMap<i32, String> = HashMap::new();
        let mut trophies: BTreeMap<i32, TrophyAssetEntry> = BTreeMap::new();
        let mut trophy_dirs: HashMap<i32, String> = HashMap::new();
        let mut avatar_accessories: BTreeMap<i32, AvatarAccessoryAssetEntry> = BTreeMap::new();
        let mut avatar_dirs: HashMap<i32, String> = HashMap::new();
        let mut stage_assets: BTreeMap<i32, StageAssetEntry> = BTreeMap::new();
        let mut stage_dirs: HashMap<i32, String> = HashMap::new();

        let vfs_has_path = |p: &str| -> bool {
            !p.is_empty() && file_index_lower.contains_key(&p.to_ascii_lowercase())
        };

        for (_, _, item) in parsed_results {
            match item {
                ParsedXmlItem::Music(mut parsed) => {
                    let id = parsed.entry.id;
                    let prev_dir = music_dirs.get(&id).cloned();

                    // Resolve jaket_rel_path & chart_rel_path against FileIndex with fallback
                    // to the previous layer's record directory when a partial patch sits in a
                    // renamed directory (vfs_ffi_arch.md §1.3.3).
                    if let Some(ref prev) = prev_dir {
                        if prev != &parsed.xml_dir {
                            if !parsed.raw_jaket_name.is_empty()
                                && !vfs_has_path(&parsed.entry.jaket_rel_path)
                            {
                                let fb = join_rel_path(prev, &parsed.raw_jaket_name);
                                if vfs_has_path(&fb) {
                                    parsed.entry.jaket_rel_path = fb;
                                }
                            }
                            for slot in &mut parsed.entry.charts {
                                if slot.enabled && !vfs_has_path(&slot.chart_rel_path) {
                                    if let Some(raw_name) = parsed.raw_chart_names.get(&slot.diff_idx)
                                    {
                                        let fb = join_rel_path(prev, raw_name);
                                        if vfs_has_path(&fb) {
                                            slot.chart_rel_path = fb;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    music_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        music.remove(&id);
                        disabled_music.insert(id, parsed.entry);
                    } else {
                        disabled_music.remove(&id);
                        music.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::CueFile(mut parsed_cue) => {
                    let id = parsed_cue.entry.id;
                    if let Some(prev) = cue_dirs.get(&id) {
                        if prev != &parsed_cue.xml_dir {
                            if !parsed_cue.raw_acb_name.is_empty()
                                && !vfs_has_path(&parsed_cue.entry.acb_rel_path)
                            {
                                let fb = join_rel_path(prev, &parsed_cue.raw_acb_name);
                                if vfs_has_path(&fb) {
                                    parsed_cue.entry.acb_rel_path = fb;
                                }
                            }
                            if !parsed_cue.raw_awb_name.is_empty()
                                && !vfs_has_path(&parsed_cue.entry.awb_rel_path)
                            {
                                let fb = join_rel_path(prev, &parsed_cue.raw_awb_name);
                                if vfs_has_path(&fb) {
                                    parsed_cue.entry.awb_rel_path = fb;
                                }
                            }
                        }
                    }
                    cue_dirs.insert(id, parsed_cue.xml_dir);
                    cues.insert(id, parsed_cue.entry);
                }
                ParsedXmlItem::DdsImage(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = dds_image_dirs.get(&id) {
                        if prev != &parsed.xml_dir {
                            for (cur, raw) in [
                                (&mut parsed.entry.dds_file0_rel_path, &parsed.raw_dds0),
                                (&mut parsed.entry.dds_file1_rel_path, &parsed.raw_dds1),
                                (&mut parsed.entry.dds_file2_rel_path, &parsed.raw_dds2),
                            ] {
                                if !raw.is_empty() && !vfs_has_path(cur) {
                                    let fb = join_rel_path(prev, raw);
                                    if vfs_has_path(&fb) {
                                        *cur = fb;
                                    }
                                }
                            }
                        }
                    }
                    dds_image_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        dds_images.remove(&id);
                    } else {
                        dds_images.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::Chara(parsed) => {
                    let id = parsed.entry.id;
                    charas.insert(id, parsed.named.clone());
                    if parsed.disabled {
                        parsed_charas.remove(&id);
                    } else {
                        parsed_charas.insert(id, parsed);
                    }
                }
                ParsedXmlItem::NamePlate(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = nameplate_dirs.get(&id) {
                        if prev != &parsed.xml_dir
                            && !parsed.raw_image.is_empty()
                            && !vfs_has_path(&parsed.entry.image_rel_path)
                        {
                            let fb = join_rel_path(prev, &parsed.raw_image);
                            if vfs_has_path(&fb) {
                                parsed.entry.image_rel_path = fb;
                            }
                        }
                    }
                    nameplate_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        nameplates.remove(&id);
                    } else {
                        nameplates.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::Frame(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = frame_dirs.get(&id) {
                        if prev != &parsed.xml_dir
                            && !parsed.raw_image.is_empty()
                            && !vfs_has_path(&parsed.entry.image_rel_path)
                        {
                            let fb = join_rel_path(prev, &parsed.raw_image);
                            if vfs_has_path(&fb) {
                                parsed.entry.image_rel_path = fb;
                            }
                        }
                    }
                    frame_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        frames.remove(&id);
                    } else {
                        frames.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::Trophy(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = trophy_dirs.get(&id) {
                        if prev != &parsed.xml_dir
                            && !parsed.raw_image.is_empty()
                            && !vfs_has_path(&parsed.entry.image_rel_path)
                        {
                            let fb = join_rel_path(prev, &parsed.raw_image);
                            if vfs_has_path(&fb) {
                                parsed.entry.image_rel_path = fb;
                            }
                        }
                    }
                    trophy_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        trophies.remove(&id);
                    } else {
                        trophies.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::AvatarAccessory(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = avatar_dirs.get(&id) {
                        if prev != &parsed.xml_dir {
                            if !parsed.raw_icon.is_empty()
                                && !vfs_has_path(&parsed.entry.icon_rel_path)
                            {
                                let fb = join_rel_path(prev, &parsed.raw_icon);
                                if vfs_has_path(&fb) {
                                    parsed.entry.icon_rel_path = fb.clone();
                                    parsed.entry.image_rel_path = fb;
                                }
                            }
                            if !parsed.raw_texture.is_empty()
                                && !vfs_has_path(&parsed.entry.texture_rel_path)
                            {
                                let fb = join_rel_path(prev, &parsed.raw_texture);
                                if vfs_has_path(&fb) {
                                    parsed.entry.texture_rel_path = fb;
                                }
                            }
                        }
                    }
                    avatar_dirs.insert(id, parsed.xml_dir);
                    if parsed.disabled {
                        avatar_accessories.remove(&id);
                    } else {
                        avatar_accessories.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::Stage(mut parsed) => {
                    let id = parsed.entry.id;
                    if let Some(prev) = stage_dirs.get(&id) {
                        if prev != &parsed.xml_dir {
                            for (cur, raw) in [
                                (&mut parsed.entry.base_file_rel_path, &parsed.raw_base_file),
                                (
                                    &mut parsed.entry.notes_field_rel_path,
                                    &parsed.raw_notes_field,
                                ),
                                (&mut parsed.entry.image_rel_path, &parsed.raw_image),
                            ] {
                                if !raw.is_empty() && !vfs_has_path(cur) {
                                    let fb = join_rel_path(prev, raw);
                                    if vfs_has_path(&fb) {
                                        *cur = fb;
                                    }
                                }
                            }
                        }
                    }
                    stage_dirs.insert(id, parsed.xml_dir);
                    stages.insert(id, parsed.named);
                    if parsed.disabled {
                        stage_assets.remove(&id);
                    } else {
                        stage_assets.insert(id, parsed.entry);
                    }
                }
                ParsedXmlItem::Asset(kind, asset) => match kind {
                    XmlKind::ReleaseTag => {
                        release_tags.insert(asset.id, asset);
                    }
                    XmlKind::Skill => {
                        skills.insert(asset.id, asset);
                    }
                    XmlKind::Course => {
                        courses.insert(asset.id, asset);
                    }
                    XmlKind::Event => {
                        events.insert(asset.id, asset);
                    }
                    _ => {}
                },
            }
        }

        // Load translation table from explicit trans_file, or fallback to virtual `chusan_trans.txt`.
        let mut translations = TranslationTable::new();
        if let Some(ref trans_path_str) = cfg.trans_file {
            let trimmed = trans_path_str.trim();
            if !trimmed.is_empty() {
                let p = Path::new(trimmed);
                if p.is_file() {
                    if let Ok(t) = TranslationTable::from_file(p) {
                        translations = t;
                    }
                }
            }
        } else if let Some(canonical) = file_index_lower.get("chusan_trans.txt") {
            if let Some(loc) = file_index.get(canonical) {
                if let Ok(bytes) = loc.read_bytes() {
                    translations = TranslationTable::parse_bytes(&bytes);
                }
            }
        }

        // Overlay translations onto music entries (and fill release_tag_name from ReleaseTag table if empty).
        for entry in music.values_mut().chain(disabled_music.values_mut()) {
            if let Some(tr) = translations.get(&entry.name) {
                entry.translated_name = Some(tr.to_string());
            }
            if let Some(tr) = translations.get(&entry.artist) {
                entry.translated_artist = Some(tr.to_string());
            }
            if entry.release_tag_name.is_empty() {
                if let Some(rt) = release_tags.get(&entry.release_tag_id) {
                    entry.release_tag_name = rt.name.clone();
                }
            }
        }

        // Cross-reference Chara.xml <-> DDSImage.xml so both CharacterAssetEntry and
        // DdsImageAssetEntry carry resolved character metadata and VFS `.dds` paths.
        let mut character_assets: BTreeMap<i32, CharacterAssetEntry> = BTreeMap::new();
        for (chara_id, parsed) in parsed_charas {
            let mut chara_entry = parsed.entry;
            let mut seen_dds_ids: HashSet<i32> = HashSet::new();

            if parsed.default_dds_image_id >= 0 {
                let dds_id = parsed.default_dds_image_id;
                seen_dds_ids.insert(dds_id);
                if let Some(dds) = dds_images.get_mut(&dds_id) {
                    dds.chara_id = Some(chara_id);
                    dds.chara_name = Some(chara_entry.name.clone());
                    if !chara_entry.works_name.is_empty() {
                        dds.works_name = Some(chara_entry.works_name.clone());
                    }
                    if !chara_entry.illustrator_name.is_empty() {
                        dds.illustrator_name = Some(chara_entry.illustrator_name.clone());
                    }
                    if !chara_entry.sort_name.is_empty() {
                        dds.sort_name = Some(chara_entry.sort_name.clone());
                    }
                    let primary = if !dds.dds_file0_rel_path.is_empty() {
                        dds.dds_file0_rel_path.clone()
                    } else if !dds.dds_file1_rel_path.is_empty() {
                        dds.dds_file1_rel_path.clone()
                    } else {
                        dds.dds_file2_rel_path.clone()
                    };
                    chara_entry.default_image_rel_path = primary;
                    chara_entry.images.push(CharacterImageRef {
                        dds_image_id: dds_id,
                        name: if !dds.name.is_empty() {
                            dds.name.clone()
                        } else {
                            parsed.default_dds_image_name.clone()
                        },
                        chara_alt_name: None,
                        rank: 0,
                        dds_file0_rel_path: dds.dds_file0_rel_path.clone(),
                        dds_file1_rel_path: dds.dds_file1_rel_path.clone(),
                        dds_file2_rel_path: dds.dds_file2_rel_path.clone(),
                    });
                } else {
                    chara_entry.images.push(CharacterImageRef {
                        dds_image_id: dds_id,
                        name: parsed.default_dds_image_name.clone(),
                        chara_alt_name: None,
                        rank: 0,
                        dds_file0_rel_path: String::new(),
                        dds_file1_rel_path: String::new(),
                        dds_file2_rel_path: String::new(),
                    });
                }
            }

            for add in parsed.add_images {
                let dds_id = add.dds_image_id;
                if dds_id < 0 {
                    continue;
                }
                let alt_name_opt = if !add.alt_chara_name.is_empty() {
                    Some(add.alt_chara_name.clone())
                } else {
                    None
                };
                if let Some(dds) = dds_images.get_mut(&dds_id) {
                    if dds.chara_id.is_none() {
                        dds.chara_id = Some(chara_id);
                        dds.chara_name = Some(
                            alt_name_opt
                                .clone()
                                .unwrap_or_else(|| chara_entry.name.clone()),
                        );
                        if !chara_entry.works_name.is_empty() {
                            dds.works_name = Some(chara_entry.works_name.clone());
                        }
                        if !chara_entry.illustrator_name.is_empty() {
                            dds.illustrator_name = Some(chara_entry.illustrator_name.clone());
                        }
                        if !chara_entry.sort_name.is_empty() {
                            dds.sort_name = Some(chara_entry.sort_name.clone());
                        }
                    }
                    if seen_dds_ids.insert(dds_id) {
                        if chara_entry.default_image_rel_path.is_empty()
                            && !dds.dds_file0_rel_path.is_empty()
                        {
                            chara_entry.default_image_rel_path = dds.dds_file0_rel_path.clone();
                        }
                        chara_entry.images.push(CharacterImageRef {
                            dds_image_id: dds_id,
                            name: if !dds.name.is_empty() {
                                dds.name.clone()
                            } else {
                                add.dds_image_name
                            },
                            chara_alt_name: alt_name_opt,
                            rank: add.rank,
                            dds_file0_rel_path: dds.dds_file0_rel_path.clone(),
                            dds_file1_rel_path: dds.dds_file1_rel_path.clone(),
                            dds_file2_rel_path: dds.dds_file2_rel_path.clone(),
                        });
                    }
                } else if seen_dds_ids.insert(dds_id) {
                    chara_entry.images.push(CharacterImageRef {
                        dds_image_id: dds_id,
                        name: add.dds_image_name,
                        chara_alt_name: alt_name_opt,
                        rank: add.rank,
                        dds_file0_rel_path: String::new(),
                        dds_file1_rel_path: String::new(),
                        dds_file2_rel_path: String::new(),
                    });
                }
            }

            character_assets.insert(chara_id, chara_entry);
        }

        // Index SurfRide UI scenes from `.srd` files in VFS (parallel lightweight chunk count)
        // plus any scenes declared in `ui_atlas_manifest.json` (for mobile `.chupack` bundles).
        let ui_scenes = index_ui_scenes(&file_index, &file_index_lower);

        let catalog_mode = cfg.catalog_mode;

        Ok(Self {
            config: cfg,
            effective_version,
            layers: layer_infos,
            file_index,
            file_index_lower,
            music,
            disabled_music,
            cues,
            release_tags,
            stages,
            charas,
            skills,
            courses,
            events,
            character_assets,
            dds_images,
            nameplates,
            frames,
            trophies,
            avatar_accessories,
            stage_assets,
            ui_scenes,
            translations,
            catalog_mode: RwLock::new(catalog_mode),
            unlocked_music_ids: RwLock::new(BTreeSet::new()),
        })
    }

    /// Return mounted version, layer metadata, counts, and active catalog mode.
    pub fn version_info(&self) -> VfsVersionInfo {
        VfsVersionInfo {
            effective_version: self.effective_version.clone(),
            layers: self.layers.clone(),
            music_count: self.music.len(),
            cue_count: self.cues.len(),
            release_tag_count: self.release_tags.len(),
            translation_count: self.translations.len(),
            catalog_mode: *self.catalog_mode.read(),
            character_count: self.character_assets.len(),
            dds_image_count: self.dds_images.len(),
            nameplate_count: self.nameplates.len(),
            frame_count: self.frames.len(),
            trophy_count: self.trophies.len(),
            avatar_accessory_count: self.avatar_accessories.len(),
            stage_count: self.stage_assets.len(),
            ui_scene_count: self.ui_scenes.len(),
        }
    }

    /// Return the current catalog visibility mode.
    pub fn catalog_mode(&self) -> CatalogMode {
        *self.catalog_mode.read()
    }

    /// Switch the default catalog mode (`FreePracticeAll` vs `CareerProgress`).
    pub fn set_catalog_mode(&self, mode: CatalogMode) {
        *self.catalog_mode.write() = mode;
    }

    /// Replace the set of unlocked music IDs used in `CareerProgress` mode.
    pub fn set_unlocked_music_ids<I: IntoIterator<Item = i32>>(&self, ids: I) {
        let mut guard = self.unlocked_music_ids.write();
        guard.clear();
        guard.extend(ids);
    }

    /// Mark a single music ID as unlocked for `CareerProgress` mode.
    pub fn unlock_music(&self, music_id: i32) {
        self.unlocked_music_ids.write().insert(music_id);
    }

    /// Snapshot the currently unlocked music IDs.
    pub fn unlocked_music_ids(&self) -> BTreeSet<i32> {
        self.unlocked_music_ids.read().clone()
    }

    /// Query the catalog with keyword, genre, decimal constant range, difficulty, mode, and pagination.
    pub fn query_catalog(&self, filter: &CatalogFilter) -> Vec<MusicEntry> {
        self.query_catalog_with_unlocks(filter, None)
    }

    /// Query the catalog using an optional caller-supplied unlock set (for `CareerProgress` mode).
    pub fn query_catalog_with_unlocks(
        &self,
        filter: &CatalogFilter,
        unlocked_override: Option<&HashSet<i32>>,
    ) -> Vec<MusicEntry> {
        let mode = filter.catalog_mode.unwrap_or_else(|| self.catalog_mode());
        let include_we = filter.include_worlds_end.unwrap_or(true);
        let query_lower = filter
            .query
            .as_deref()
            .map(str::trim)
            .filter(|q| !q.is_empty())
            .map(|q| q.to_lowercase());

        let unlocked_guard = if matches!(mode, CatalogMode::CareerProgress)
            && unlocked_override.is_none()
        {
            Some(self.unlocked_music_ids.read())
        } else {
            None
        };

        const EPS: f64 = 1e-6;

        let iter = self.music.values().filter(|entry| {
            // 1. CareerProgress lock check
            if matches!(mode, CatalogMode::CareerProgress) && entry.is_locked_by_default {
                let is_unlocked = if let Some(ov) = unlocked_override {
                    ov.contains(&entry.id)
                } else if let Some(ref guard) = unlocked_guard {
                    guard.contains(&entry.id)
                } else {
                    false
                };
                if !is_unlocked {
                    return false;
                }
            }

            // 2. World's End filter
            if !include_we && is_worlds_end_entry(entry) {
                return false;
            }

            // 3. Genre filter
            if let Some(gid) = filter.genre_id {
                if entry.genre_id != gid {
                    return false;
                }
            }

            // 4. Difficulty & constant range filter
            if let Some(diff_idx) = filter.diff_idx {
                let matching_slot = entry
                    .charts
                    .iter()
                    .find(|c| c.diff_idx == diff_idx && c.enabled);
                let Some(slot) = matching_slot else {
                    return false;
                };
                if let Some(min_c) = filter.min_constant {
                    if slot.constant + EPS < min_c {
                        return false;
                    }
                }
                if let Some(max_c) = filter.max_constant {
                    if slot.constant - EPS > max_c {
                        return false;
                    }
                }
            } else if filter.min_constant.is_some() || filter.max_constant.is_some() {
                let min_c = filter.min_constant.unwrap_or(f64::NEG_INFINITY);
                let max_c = filter.max_constant.unwrap_or(f64::INFINITY);
                let any_match = entry.charts.iter().any(|c| {
                    c.enabled && c.constant + EPS >= min_c && c.constant - EPS <= max_c
                });
                if !any_match {
                    return false;
                }
            }

            // 5. Keyword search across title, translated title, sort_name, artist, translated artist, genre, ID
            if let Some(ref q) = query_lower {
                let matched = entry.name.to_lowercase().contains(q)
                    || entry
                        .translated_name
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || entry.sort_name.to_lowercase().contains(q)
                    || entry.artist.to_lowercase().contains(q)
                    || entry
                        .translated_artist
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || entry.genre_name.to_lowercase().contains(q)
                    || self
                        .translations
                        .get(&entry.genre_name)
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || entry.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }

            true
        });

        let offset = filter.offset.unwrap_or(0);
        let skipped = iter.skip(offset);
        match filter.limit {
            Some(limit) => skipped.take(limit).cloned().collect(),
            None => skipped.cloned().collect(),
        }
    }

    /// Query any catalog (`songs`, `characters` / `dds_images`, `chara_roster`, `nameplates`,
    /// `frames`, `trophies`, `avatars`, `stages`, `ui_scenes`) and return serialized JSON.
    ///
    /// When `filter.asset_kind` is `None`, empty, or `"songs"`, returns the exact same
    /// `Vec<MusicEntry>` JSON array as [`LayeredVfs::query_catalog`].
    pub fn query_catalog_json(&self, filter: &CatalogFilter) -> ChuniResult<serde_json::Value> {
        let kind_norm = filter
            .asset_kind
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_ascii_lowercase());

        match kind_norm.as_deref() {
            None | Some("songs") | Some("music") => {
                let items = self.query_catalog(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("characters") | Some("dds_images") | Some("ddsimage") | Some("portraits") => {
                let items = self.query_dds_images(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("chara_roster") | Some("charas") | Some("character_roster") => {
                let items = self.query_character_roster(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("nameplates") | Some("nameplate") => {
                let items = self.query_nameplates(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("frames") | Some("frame") => {
                let items = self.query_frames(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("trophies") | Some("trophy") => {
                let items = self.query_trophies(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("avatars") | Some("avatar") | Some("avatar_accessories")
            | Some("avataraccessory") => {
                let items = self.query_avatar_accessories(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("stages") | Some("stage") => {
                let items = self.query_stages(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some("ui_scenes") | Some("uiscenes") | Some("scenes") | Some("surfboard") => {
                let items = self.query_ui_scenes(filter);
                serde_json::to_value(items).map_err(|e| ChuniError::Internal(e.to_string()))
            }
            Some(other) => Err(ChuniError::InvalidArg(format!(
                "unknown asset_kind '{}'; expected one of: songs, characters, dds_images, chara_roster, nameplates, frames, trophies, avatars, stages, ui_scenes",
                other
            ))),
        }
    }

    /// Query enriched `DDSImage` character portrait sets (sorted deterministically by `id`).
    pub fn query_dds_images(&self, filter: &CatalogFilter) -> Vec<DdsImageAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let cat_lower = normalize_opt_filter(filter.category.as_deref());

        let iter = self.dds_images.values().filter(|e| {
            if let Some(ref cat) = cat_lower {
                let cat_match = e
                    .works_name
                    .as_deref()
                    .map(|w| w.to_lowercase().contains(cat))
                    .unwrap_or(false);
                if !cat_match {
                    return false;
                }
            }
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.chara_name
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || e.works_name
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || e.illustrator_name
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || e.sort_name
                        .as_deref()
                        .map(|s| s.to_lowercase().contains(q))
                        .unwrap_or(false)
                    || e.id.to_string().contains(q)
                    || e.chara_id
                        .map(|cid| cid.to_string().contains(q))
                        .unwrap_or(false);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query unique `Chara.xml` character roster entries (sorted deterministically by `id`).
    pub fn query_character_roster(&self, filter: &CatalogFilter) -> Vec<CharacterAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let cat_lower = normalize_opt_filter(filter.category.as_deref());

        let iter = self.character_assets.values().filter(|e| {
            if let Some(ref cat) = cat_lower {
                if !e.works_name.to_lowercase().contains(cat) {
                    return false;
                }
            }
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.sort_name.to_lowercase().contains(q)
                    || e.works_name.to_lowercase().contains(q)
                    || e.illustrator_name.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query nameplate cosmetics (sorted deterministically by `id`).
    pub fn query_nameplates(&self, filter: &CatalogFilter) -> Vec<NamePlateAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let iter = self.nameplates.values().filter(|e| {
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.sort_name.to_lowercase().contains(q)
                    || e.explain_text.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query frame cosmetics (sorted deterministically by `id`).
    pub fn query_frames(&self, filter: &CatalogFilter) -> Vec<FrameAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let iter = self.frames.values().filter(|e| {
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.sort_name.to_lowercase().contains(q)
                    || e.explain_text.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query trophy titles (sorted deterministically by `id`, filterable by `rarity` and `query`).
    pub fn query_trophies(&self, filter: &CatalogFilter) -> Vec<TrophyAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let rarity_lower = normalize_opt_filter(filter.rarity.as_deref());

        let iter = self.trophies.values().filter(|e| {
            if let Some(ref rar) = rarity_lower {
                let rar_match = if let Ok(num) = rar.parse::<i32>() {
                    e.rare_type == num
                } else {
                    e.rare_type_name.to_lowercase().contains(rar)
                };
                if !rar_match {
                    return false;
                }
            }
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.explain_text.to_lowercase().contains(q)
                    || e.rare_type_name.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query avatar accessories (sorted deterministically by `id`, filterable by `category` and `query`).
    pub fn query_avatar_accessories(&self, filter: &CatalogFilter) -> Vec<AvatarAccessoryAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let cat_lower = normalize_opt_filter(filter.category.as_deref());

        let iter = self.avatar_accessories.values().filter(|e| {
            if let Some(ref cat) = cat_lower {
                let cat_match = if let Ok(num) = cat.parse::<i32>() {
                    e.category_id == num
                } else {
                    e.category_name.to_lowercase() == *cat
                        || e.category_name.to_lowercase().contains(cat)
                };
                if !cat_match {
                    return false;
                }
            }
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.sort_name.to_lowercase().contains(q)
                    || e.category_name.to_lowercase().contains(q)
                    || e.explain_text.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query gameplay stage backgrounds (sorted deterministically by `id`).
    pub fn query_stages(&self, filter: &CatalogFilter) -> Vec<StageAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let iter = self.stage_assets.values().filter(|e| {
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.base_file_rel_path.to_lowercase().contains(q)
                    || e.notes_field_rel_path.to_lowercase().contains(q)
                    || e.id.to_string().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Query SurfRide UI scenes (sorted deterministically by `name`).
    pub fn query_ui_scenes(&self, filter: &CatalogFilter) -> Vec<UiSceneAssetEntry> {
        let q_lower = normalize_opt_filter(filter.query.as_deref());
        let iter = self.ui_scenes.values().filter(|e| {
            if let Some(ref q) = q_lower {
                let matched = e.name.to_lowercase().contains(q)
                    || e.srd_rel_path.to_lowercase().contains(q)
                    || e.header_rel_path.to_lowercase().contains(q);
                if !matched {
                    return false;
                }
            }
            true
        });
        paginate_cloned(iter, filter.offset, filter.limit)
    }

    /// Look up an active `MusicEntry` by music ID.
    pub fn get_music(&self, music_id: i32) -> Option<&MusicEntry> {
        self.music.get(&music_id)
    }

    /// Look up a `MusicEntry` even if disabled via `<disableFlag>true</disableFlag>`.
    pub fn get_music_including_disabled(&self, music_id: i32) -> Option<&MusicEntry> {
        self.music
            .get(&music_id)
            .or_else(|| self.disabled_music.get(&music_id))
    }

    /// Check whether a music ID was explicitly disabled in its winning layer.
    pub fn is_music_disabled(&self, music_id: i32) -> bool {
        self.disabled_music.contains_key(&music_id)
    }

    /// Look up a `CueFileEntry` by cue ID.
    pub fn get_cue(&self, cue_id: i32) -> Option<&CueFileEntry> {
        self.cues.get(&cue_id)
    }

    /// Resolve relative and physical `.acb` / `.awb` paths for a given `cue_id`.
    pub fn resolve_cue_audio_paths(&self, cue_id: i32) -> Option<CueAudioPaths> {
        let cue = self.cues.get(&cue_id)?;
        let acb_rel = if cue.acb_rel_path.is_empty() {
            None
        } else {
            Some(cue.acb_rel_path.clone())
        };
        let awb_rel = if cue.awb_rel_path.is_empty() {
            None
        } else {
            Some(cue.awb_rel_path.clone())
        };
        let acb_phys = acb_rel
            .as_deref()
            .and_then(|p| self.resolve_physical_path(p));
        let awb_phys = awb_rel
            .as_deref()
            .and_then(|p| self.resolve_physical_path(p));

        Some(CueAudioPaths {
            cue_id: cue.id,
            cue_name: cue.name.clone(),
            acb_rel_path: acb_rel,
            awb_rel_path: awb_rel,
            acb_physical_path: acb_phys,
            awb_physical_path: awb_phys,
        })
    }

    fn lookup_location_checked(&self, rel_path: &str) -> ChuniResult<Option<&FileLocation>> {
        let norm = sanitize_rel_path(rel_path)?;
        if norm.is_empty() {
            return Ok(None);
        }
        if let Some(loc) = self.file_index.get(&norm) {
            return Ok(Some(loc));
        }
        let lower = norm.to_ascii_lowercase();
        if let Some(canonical) = self.file_index_lower.get(&lower) {
            return Ok(self.file_index.get(canonical));
        }
        Ok(None)
    }

    fn lookup_location(&self, rel_path: &str) -> Option<&FileLocation> {
        self.lookup_location_checked(rel_path).ok().flatten()
    }

    /// Lazily read raw bytes of a virtual file from the highest-priority layer containing it.
    pub fn read_bytes(&self, rel_path: &str) -> ChuniResult<Vec<u8>> {
        let loc = self
            .lookup_location_checked(rel_path)?
            .ok_or_else(|| ChuniError::NotFound(format!("vfs path not found: {}", rel_path)))?;
        loc.read_bytes()
    }

    /// Alias for [`LayeredVfs::read_bytes`].
    pub fn read_file_bytes(&self, rel_path: &str) -> ChuniResult<Vec<u8>> {
        self.read_bytes(rel_path)
    }

    /// Resolve a virtual relative path to its physical on-disk `PathBuf` (returns `None` for
    /// missing files or entries stored inside compressed `.chupack` zip archives).
    pub fn resolve_physical_path(&self, rel_path: &str) -> Option<PathBuf> {
        self.lookup_location(rel_path)
            .and_then(|loc| loc.physical_path())
    }

    /// Check whether a virtual relative path exists in any mounted layer.
    pub fn exists(&self, rel_path: &str) -> bool {
        self.lookup_location(rel_path).is_some()
    }

    /// Return the layer ID that currently provides `rel_path`.
    pub fn file_source_layer(&self, rel_path: &str) -> Option<&str> {
        self.lookup_location(rel_path)
            .map(|loc| loc.layer_id.as_str())
    }

    /// List all normalized virtual file paths across all merged layers (sorted).
    pub fn list_virtual_files(&self) -> Vec<String> {
        let mut paths: Vec<String> = self.file_index.keys().cloned().collect();
        paths.sort();
        paths
    }

    /// List virtual file paths filtered by optional folder/path prefix and optional extension
    /// (e.g. `prefix = Some("surfboard")`, `ext = Some(".srd")`).
    pub fn list_files_with_prefix(&self, prefix: Option<&str>, ext: Option<&str>) -> Vec<String> {
        let norm_prefix = prefix.and_then(|p| {
            let trimmed = p.trim();
            if trimmed.is_empty() {
                return None;
            }
            let replaced = trimmed.replace('\\', "/");
            let stripped = replaced.trim_start_matches("./").trim_start_matches('/');
            if stripped.is_empty() {
                None
            } else {
                Some(stripped.to_ascii_lowercase())
            }
        });
        let norm_ext = ext.and_then(|e| {
            let trimmed = e.trim().to_ascii_lowercase();
            if trimmed.is_empty() {
                None
            } else if trimmed.starts_with('.') {
                Some(trimmed)
            } else {
                Some(format!(".{}", trimmed))
            }
        });

        let mut results: Vec<String> = self
            .file_index
            .keys()
            .filter(|rel| {
                let lower = rel.to_ascii_lowercase();
                if let Some(ref e) = norm_ext {
                    if !lower.ends_with(e) {
                        return false;
                    }
                }
                match &norm_prefix {
                    None => true,
                    Some(pfx) => {
                        if pfx.ends_with('/') || pfx.contains('/') {
                            lower.starts_with(pfx)
                        } else {
                            lower == *pfx || lower.starts_with(&format!("{}/", pfx))
                        }
                    }
                }
            })
            .cloned()
            .collect();
        results.sort();
        results
    }

    /// List all virtual `.dds` asset paths across mounted layers, optionally filtered by a
    /// virtual prefix (e.g. `Some("dds")`, `Some("ddsImage")`, `Some("stage")`, `Some("music")`,
    /// or `Some("dds/ntt_ahline")`).
    ///
    /// Folder-level prefixes without `/` (such as `"dds"`) match on directory boundaries so
    /// `"dds"` returns `dds/...` textures without matching `ddsImage/...`.
    pub fn list_dds_assets(&self, prefix: Option<&str>) -> Vec<String> {
        self.list_files_with_prefix(prefix, Some(".dds"))
    }

    /// Look up a translation entry from `chusan_trans.txt`.
    pub fn translate(&self, text: &str) -> Option<&str> {
        self.translations.get(text)
    }

    pub fn config(&self) -> &VfsMountConfig {
        &self.config
    }

    pub fn music_entries(&self) -> &BTreeMap<i32, MusicEntry> {
        &self.music
    }

    pub fn disabled_music_entries(&self) -> &BTreeMap<i32, MusicEntry> {
        &self.disabled_music
    }

    pub fn cue_entries(&self) -> &BTreeMap<i32, CueFileEntry> {
        &self.cues
    }

    pub fn release_tags(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.release_tags
    }

    pub fn stages(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.stages
    }

    pub fn charas(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.charas
    }

    pub fn skills(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.skills
    }

    pub fn courses(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.courses
    }

    pub fn events(&self) -> &BTreeMap<i32, NamedAssetEntry> {
        &self.events
    }

    pub fn character_assets(&self) -> &BTreeMap<i32, CharacterAssetEntry> {
        &self.character_assets
    }

    pub fn dds_images(&self) -> &BTreeMap<i32, DdsImageAssetEntry> {
        &self.dds_images
    }

    pub fn nameplates(&self) -> &BTreeMap<i32, NamePlateAssetEntry> {
        &self.nameplates
    }

    pub fn frames(&self) -> &BTreeMap<i32, FrameAssetEntry> {
        &self.frames
    }

    pub fn trophies(&self) -> &BTreeMap<i32, TrophyAssetEntry> {
        &self.trophies
    }

    pub fn avatar_accessories(&self) -> &BTreeMap<i32, AvatarAccessoryAssetEntry> {
        &self.avatar_accessories
    }

    pub fn stage_assets(&self) -> &BTreeMap<i32, StageAssetEntry> {
        &self.stage_assets
    }

    pub fn ui_scenes(&self) -> &BTreeMap<String, UiSceneAssetEntry> {
        &self.ui_scenes
    }

    /// Look up a named auxiliary asset by kind (`stage`, `chara`, `skill`, `course`, `event`, `release_tag`) and ID.
    pub fn get_asset(&self, kind: &str, id: i32) -> Option<&NamedAssetEntry> {
        match kind.to_ascii_lowercase().as_str() {
            "stage" => self.stages.get(&id),
            "chara" => self.charas.get(&id),
            "skill" => self.skills.get(&id),
            "course" => self.courses.get(&id),
            "event" => self.events.get(&id),
            "release_tag" | "releasetag" => self.release_tags.get(&id),
            _ => None,
        }
    }
}

fn normalize_opt_filter(opt: Option<&str>) -> Option<String> {
    opt.map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_lowercase())
}

fn paginate_cloned<'a, T: Clone + 'a>(
    iter: impl Iterator<Item = &'a T>,
    offset: Option<usize>,
    limit: Option<usize>,
) -> Vec<T> {
    let skipped = iter.skip(offset.unwrap_or(0));
    match limit {
        Some(n) => skipped.take(n).cloned().collect(),
        None => skipped.cloned().collect(),
    }
}

fn index_ui_scenes(
    file_index: &HashMap<String, FileLocation>,
    file_index_lower: &HashMap<String, String>,
) -> BTreeMap<String, UiSceneAssetEntry> {
    let srd_locs: Vec<&FileLocation> = file_index
        .values()
        .filter(|loc| loc.rel_path.to_ascii_lowercase().ends_with(".srd"))
        .collect();

    let mut parsed: Vec<(String, UiSceneAssetEntry)> = srd_locs
        .into_par_iter()
        .map(|loc| {
            let rel = &loc.rel_path;
            let file_name = rel.rsplit('/').next().unwrap_or(rel);
            let stem = file_name
                .strip_suffix(".srd")
                .or_else(|| file_name.strip_suffix(".SRD"))
                .unwrap_or(file_name)
                .to_string();
            let header_candidate = format!("{}.h", &rel[..rel.len() - 4]);
            let header_rel_path = file_index_lower
                .get(&header_candidate.to_ascii_lowercase())
                .cloned()
                .unwrap_or_default();
            let (texture_count, crop_count, layer_count) = loc
                .read_bytes()
                .map(|b| inspect_srd_counts(&b))
                .unwrap_or((0, 0, 0));

            let entry = UiSceneAssetEntry {
                name: stem.clone(),
                srd_rel_path: rel.clone(),
                header_rel_path,
                texture_count,
                crop_count,
                layer_count,
                source_layer: loc.layer_id.clone(),
            };
            (rel.clone(), entry)
        })
        .collect();

    parsed.sort_by(|a, b| a.0.cmp(&b.0));

    let mut scenes: BTreeMap<String, UiSceneAssetEntry> = BTreeMap::new();
    for (_, mut entry) in parsed {
        let key = if scenes.contains_key(&entry.name) {
            entry.name = entry.srd_rel_path.clone();
            entry.srd_rel_path.clone()
        } else {
            entry.name.clone()
        };
        scenes.insert(key, entry);
    }

    // Augment / populate from `ui_atlas_manifest.json` if present (supports mobile `.chupack`
    // bundles that ship pre-parsed atlas manifests with or without raw `.srd` binaries).
    for manifest_key in [
        "ui_atlas_manifest.json",
        "surfboard/ui_atlas_manifest.json",
        "extracted_ui_kit/ui_atlas_manifest.json",
    ] {
        let Some(canonical) = file_index_lower.get(manifest_key) else {
            continue;
        };
        let Some(loc) = file_index.get(canonical) else {
            continue;
        };
        let Ok(bytes) = loc.read_bytes() else {
            continue;
        };
        let text = version::decode_text_bytes(&bytes);
        let Ok(val) = serde_json::from_str::<serde_json::Value>(&text) else {
            continue;
        };

        let parse_scene_obj = |fallback_name: Option<&str>, obj: &serde_json::Map<String, serde_json::Value>| -> Option<UiSceneAssetEntry> {
            let name = obj
                .get("name")
                .and_then(|v| v.as_str())
                .or(fallback_name)?
                .trim()
                .to_string();
            if name.is_empty() {
                return None;
            }
            let srd_rel_path = obj
                .get("srd_rel_path")
                .or_else(|| obj.get("srd_path"))
                .or_else(|| obj.get("path"))
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let header_rel_path = obj
                .get("header_rel_path")
                .or_else(|| obj.get("header_path"))
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let texture_count = obj
                .get("texture_count")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .or_else(|| obj.get("textures").and_then(|v| v.as_array()).map(|a| a.len()))
                .unwrap_or(0);
            let crop_count = obj
                .get("crop_count")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .or_else(|| obj.get("crops").and_then(|v| v.as_array()).map(|a| a.len()))
                .unwrap_or(0);
            let layer_count = obj
                .get("layer_count")
                .and_then(|v| v.as_u64())
                .map(|n| n as usize)
                .or_else(|| obj.get("layers").and_then(|v| v.as_array()).map(|a| a.len()))
                .unwrap_or(0);
            Some(UiSceneAssetEntry {
                name,
                srd_rel_path,
                header_rel_path,
                texture_count,
                crop_count,
                layer_count,
                source_layer: loc.layer_id.clone(),
            })
        };

        if let Some(arr) = val.get("scenes").and_then(|v| v.as_array()) {
            for item in arr {
                if let Some(obj) = item.as_object() {
                    if let Some(scene) = parse_scene_obj(None, obj) {
                        scenes
                            .entry(scene.name.clone())
                            .and_modify(|existing| {
                                if existing.texture_count == 0 {
                                    existing.texture_count = scene.texture_count;
                                }
                                if existing.crop_count == 0 {
                                    existing.crop_count = scene.crop_count;
                                }
                                if existing.layer_count == 0 {
                                    existing.layer_count = scene.layer_count;
                                }
                                if existing.header_rel_path.is_empty() {
                                    existing.header_rel_path = scene.header_rel_path.clone();
                                }
                            })
                            .or_insert(scene);
                    }
                }
            }
        } else if let Some(map) = val.get("scenes").and_then(|v| v.as_object()) {
            for (k, v) in map {
                if let Some(obj) = v.as_object() {
                    if let Some(scene) = parse_scene_obj(Some(k), obj) {
                        scenes
                            .entry(scene.name.clone())
                            .and_modify(|existing| {
                                if existing.texture_count == 0 {
                                    existing.texture_count = scene.texture_count;
                                }
                                if existing.crop_count == 0 {
                                    existing.crop_count = scene.crop_count;
                                }
                                if existing.layer_count == 0 {
                                    existing.layer_count = scene.layer_count;
                                }
                                if existing.header_rel_path.is_empty() {
                                    existing.header_rel_path = scene.header_rel_path.clone();
                                }
                            })
                            .or_insert(scene);
                    }
                }
            }
        }
    }

    scenes
}

fn is_worlds_end_entry(entry: &MusicEntry) -> bool {
    if entry.worlds_end_tag.is_some() {
        return true;
    }
    let has_we = entry.charts.iter().any(|c| c.diff_idx == 5 && c.enabled);
    let has_std = entry.charts.iter().any(|c| c.diff_idx < 5 && c.enabled);
    has_we && !has_std
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::Write;
    use tempfile::TempDir;

    fn sample_music_xml(
        id: i32,
        title: &str,
        artist: &str,
        genre_id: i32,
        genre_str: &str,
        master_level: u32,
        master_dec: u32,
        first_lock: bool,
        we_tag: Option<(&str, u32)>,
    ) -> String {
        let (we_id, we_str, star, std_en, we_en) = match we_tag {
            Some((tag, star)) => (3, tag, star, "false", "true"),
            None => (-1, "Invalid", 0, "true", "false"),
        };
        format!(
            r#"<?xml version="1.0" encoding="utf-8"?>
<MusicData>
  <dataName>music{id:04}</dataName>
  <releaseTagName><id>21</id><str>v2 2.50.00</str><data /></releaseTagName>
  <disableFlag>false</disableFlag>
  <name><id>{id}</id><str>{title}</str><data /></name>
  <sortName>{title}</sortName>
  <artistName><id>{id}</id><str>{artist}</str><data /></artistName>
  <genreNames><list><StringID><id>{genre_id}</id><str>{genre_str}</str><data /></StringID></list></genreNames>
  <jaketFile><path>CHU_UI_Jacket_{id:04}.dds</path></jaketFile>
  <firstLock>{first_lock}</firstLock>
  <cueFileName><id>{id}</id><str>music{id:04}</str><data /></cueFileName>
  <worldsEndTagName><id>{we_id}</id><str>{we_str}</str><data /></worldsEndTagName>
  <starDifType>{star}</starDifType>
  <stageName><id>1</id><str>CHUNITHM</str><data /></stageName>
  <fumens>
    <MusicFumenData>
      <type><id>0</id><str>Basic</str><data>BASIC</data></type>
      <enable>{std_en}</enable>
      <file><path>{id:04}_00.c2s</path></file>
      <level>4</level><levelDecimal>0</levelDecimal>
      <notesDesigner>DesignerA</notesDesigner>
    </MusicFumenData>
    <MusicFumenData>
      <type><id>3</id><str>Master</str><data>MASTER</data></type>
      <enable>{std_en}</enable>
      <file><path>{id:04}_03.c2s</path></file>
      <level>{master_level}</level><levelDecimal>{master_dec}</levelDecimal>
      <notesDesigner>MasterMaker</notesDesigner>
    </MusicFumenData>
    <MusicFumenData>
      <type><id>5</id><str>WorldsEnd</str><data>WORLD'S END</data></type>
      <enable>{we_en}</enable>
      <file><path>{id:04}_05.c2s</path></file>
      <level>0</level><levelDecimal>0</levelDecimal>
      <notesDesigner />
    </MusicFumenData>
  </fumens>
</MusicData>"#
        )
    }

    fn write_file_at(root: &Path, rel: &str, bytes: &[u8]) {
        let p = root.join(rel);
        if let Some(parent) = p.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(p, bytes).unwrap();
    }

    #[test]
    fn test_parse_data_conf_variants() {
        let conf = "\u{feff}# comment\n[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 60\nVerRelease = 3\n";
        let v = parse_data_conf(conf).expect("should parse data.conf");
        assert_eq!(v.name, "CHUNITHM");
        assert_eq!(v.major, 2);
        assert_eq!(v.minor, 60);
        assert_eq!(v.release, 3);
        assert_eq!(v.as_semver_string(), "2.60.03");

        assert!(parse_data_conf("# only comments\n").is_none());
    }

    #[test]
    fn test_v260_and_option_a999_hot_override_and_chupack_zip() {
        let tmp = TempDir::new().unwrap();
        let base_a000 = tmp.path().join("data/A000");
        let opt_root = tmp.path().join("option");
        let opt_a001 = opt_root.join("A001");
        let opt_a900 = opt_root.join("A900");
        let opt_a999 = opt_root.join("A999");

        // A000 (v2.50.0): music 100 (constant 13.50, locked) + music 200 (WE)
        write_file_at(
            &base_a000,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        );
        write_file_at(
            &base_a000,
            "music/music0100/Music.xml",
            sample_music_xml(100, "Song A", "Artist A", 5, "ORIGINAL", 13, 50, true, None)
                .as_bytes(),
        );
        write_file_at(&base_a000, "music/music0100/0100_03.c2s", b"A000_CHART_100");
        write_file_at(
            &base_a000,
            "music/music0100/CHU_UI_Jacket_0100.dds",
            b"A000_DDS_100",
        );
        write_file_at(
            &base_a000,
            "music/music0200/Music.xml",
            sample_music_xml(
                200,
                "WE Song",
                "Artist W",
                0,
                "POPS &amp; ANIME",
                0,
                0,
                false,
                Some(("止", 4)),
            )
            .as_bytes(),
        );
        write_file_at(
            &base_a000,
            "cueFile/cueFile000100/CueFile.xml",
            br#"<?xml version="1.0" encoding="utf-8"?><CueFileData><name><id>100</id><str>music0100</str></name><acbFile><path>music0100.acb</path></acbFile><awbFile><path>music0100.awb</path></awbFile></CueFileData>"#,
        );
        write_file_at(&base_a000, "cueFile/cueFile000100/music0100.acb", b"ACB_BASE");
        write_file_at(&base_a000, "cueFile/cueFile000100/music0100.awb", b"AWB_BASE");

        // A001 (v2.50.1): overrides music 100 constant -> 13.70
        write_file_at(
            &opt_a001,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file_at(
            &opt_a001,
            "music/music0100/Music.xml",
            sample_music_xml(100, "Song A", "Artist A", 5, "ORIGINAL", 13, 70, true, None)
                .as_bytes(),
        );

        // A900 (no data.conf, custom option): adds music 300
        write_file_at(
            &opt_a900,
            "music/music0300/Music.xml",
            sample_music_xml(300, "Custom Song", "Custom Artist", 6, "VARIETY", 14, 20, false, None)
                .as_bytes(),
        );

        // A999 (v2.60.0 future upgrade!): overrides music 100 constant -> 14.90 & chart file, adds music 400
        write_file_at(
            &opt_a999,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 60\nVerRelease = 0\n",
        );
        write_file_at(
            &opt_a999,
            "music/music0100/Music.xml",
            sample_music_xml(100, "Song A", "Artist A", 5, "ORIGINAL", 14, 90, true, None)
                .as_bytes(),
        );
        write_file_at(&opt_a999, "music/music0100/0100_03.c2s", b"A999_V260_CHART_100");
        write_file_at(
            &opt_a999,
            "music/music0400/Music.xml",
            sample_music_xml(400, "Future v2.60 Song", "Future Artist", 5, "ORIGINAL", 15, 40, false, None)
                .as_bytes(),
        );

        // Create a .chupack zip archive with v3.00.0 incremental update overriding music 400
        let pack_zip_path = tmp.path().join("patch_v300.chupack");
        {
            let f = fs::File::create(&pack_zip_path).unwrap();
            let mut zw = zip::ZipWriter::new(f);
            let opts = zip::write::SimpleFileOptions::default();
            zw.start_file("data.conf", opts).unwrap();
            zw.write_all(b"[Version]\nName = CHUNITHM\nVerMajor = 3\nVerMinor = 0\nVerRelease = 0\n")
                .unwrap();
            zw.start_file("music/music0400/Music.xml", opts).unwrap();
            zw.write_all(
                sample_music_xml(400, "Future v3.00 Song", "Future Artist", 5, "ORIGINAL", 15, 80, false, None)
                    .as_bytes(),
            )
            .unwrap();
            zw.start_file("music/music0400/0400_03.c2s", opts).unwrap();
            zw.write_all(b"ZIP_V300_CHART_400").unwrap();
            zw.finish().unwrap();
        }

        // Translation file
        let trans_path = tmp.path().join("chusan_trans.txt");
        fs::write(&trans_path, "Song A|歌曲A\nArtist A|作曲家A\nPOPS & ANIME|流行 & 动漫\n")
            .unwrap();

        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            option_dir: Some(opt_root.to_string_lossy().into_owned()),
            pack_paths: vec![pack_zip_path.to_string_lossy().into_owned()],
            trans_file: Some(trans_path.to_string_lossy().into_owned()),
            catalog_mode: CatalogMode::FreePracticeAll,
            ..Default::default()
        })
        .expect("mount should succeed");

        let vi = vfs.version_info();
        assert_eq!(vi.effective_version.major, 3);
        assert_eq!(vi.effective_version.minor, 0);
        assert_eq!(vi.effective_version.release, 0);
        assert_eq!(vi.music_count, 4);
        assert_eq!(vi.translation_count, 3);

        // Layer priority order: A000 < A001 < A900 < A999 < patch_v300.chupack
        let layer_ids: Vec<&str> = vi.layers.iter().map(|l| l.id.as_str()).collect();
        assert_eq!(
            layer_ids,
            vec!["A000", "A001", "A900", "A999", "patch_v300.chupack"]
        );

        // Record-ID override: music 100 comes from A999 with constant 14.90 & translated name/artist
        let m100 = vfs.get_music(100).unwrap();
        assert_eq!(m100.source_layer, "A999");
        assert_eq!(m100.translated_name.as_deref(), Some("歌曲A"));
        assert_eq!(m100.translated_artist.as_deref(), Some("作曲家A"));
        let master100 = m100.charts.iter().find(|c| c.diff_idx == 3).unwrap();
        assert!((master100.constant - 14.90).abs() < 1e-9);
        assert_eq!(master100.designer, "MasterMaker");

        // File-level override + fallthrough: chart from A999, jacket falls through to A000
        assert_eq!(
            vfs.read_bytes("music/music0100/0100_03.c2s").unwrap(),
            b"A999_V260_CHART_100"
        );
        assert_eq!(
            vfs.read_bytes("music/music0100/CHU_UI_Jacket_0100.dds").unwrap(),
            b"A000_DDS_100"
        );
        assert!(vfs
            .resolve_physical_path("music/music0100/CHU_UI_Jacket_0100.dds")
            .is_some());

        // .chupack zip override + lazy read
        let m400 = vfs.get_music(400).unwrap();
        assert_eq!(m400.name, "Future v3.00 Song");
        assert!((m400.charts[3].constant - 15.80).abs() < 1e-9);
        assert_eq!(
            vfs.read_bytes("music/music0400/0400_03.c2s").unwrap(),
            b"ZIP_V300_CHART_400"
        );
        assert!(vfs
            .resolve_physical_path("music/music0400/0400_03.c2s")
            .is_none());

        // CueFile audio paths
        let cue = vfs.resolve_cue_audio_paths(100).unwrap();
        assert_eq!(
            cue.acb_rel_path.as_deref(),
            Some("cueFile/cueFile000100/music0100.acb")
        );
        assert!(cue.awb_physical_path.is_some());

        // CatalogMode: FreePracticeAll vs CareerProgress
        let all = vfs.query_catalog(&CatalogFilter::default());
        assert_eq!(all.len(), 4);

        let career_locked = vfs.query_catalog(&CatalogFilter {
            catalog_mode: Some(CatalogMode::CareerProgress),
            ..Default::default()
        });
        assert_eq!(career_locked.len(), 3);
        assert!(career_locked.iter().all(|m| m.id != 100));

        vfs.unlock_music(100);
        let career_unlocked = vfs.query_catalog(&CatalogFilter {
            catalog_mode: Some(CatalogMode::CareerProgress),
            ..Default::default()
        });
        assert_eq!(career_unlocked.len(), 4);

        // World's End filter & entity unescape (&amp;)
        let m200 = vfs.get_music(200).unwrap();
        assert_eq!(m200.genre_name, "POPS & ANIME");
        assert_eq!(m200.worlds_end_tag.as_deref(), Some("止"));
        assert_eq!(m200.worlds_end_star, 4);

        let no_we = vfs.query_catalog(&CatalogFilter {
            include_worlds_end: Some(false),
            ..Default::default()
        });
        assert_eq!(no_we.len(), 3);
        assert!(no_we.iter().all(|m| m.id != 200));

        // Constant range + keyword + pagination
        let high_const = vfs.query_catalog(&CatalogFilter {
            min_constant: Some(14.5),
            max_constant: Some(16.0),
            diff_idx: Some(3),
            ..Default::default()
        });
        assert_eq!(high_const.len(), 2); // 100 (14.9) and 400 (15.8)

        let by_trans = vfs.query_catalog(&CatalogFilter {
            query: Some("歌曲A".to_string()),
            ..Default::default()
        });
        assert_eq!(by_trans.len(), 1);
        assert_eq!(by_trans[0].id, 100);
    }

    #[test]
    fn test_shift_jis_and_malformed_xml_tolerance() {
        let sjis_xml = "<?xml version=\"1.0\" encoding=\"Shift_JIS\"?><MusicData><name><id>777</id><str>千本桜</str></name><unknownFutureTag><foo>bar</foo></unknownFutureTag><fumens><MusicFumenData><type><id>3</id></type><enable>true</enable><level>12</level><levelDecimal>80</levelDecimal></MusicFumenData></fumens></MusicData>";
        let (encoded, _, _) = encoding_rs::SHIFT_JIS.encode(sjis_xml);
        let parsed = parse_music_xml(&encoded, "music/music0777/Music.xml", "A000")
            .expect("Shift-JIS XML must parse cleanly");
        assert_eq!(parsed.entry.id, 777);
        assert_eq!(parsed.entry.name, "千本桜");
        assert!((parsed.entry.charts[3].constant - 12.80).abs() < 1e-9);

        // Broken/truncated XML must never panic
        assert!(parse_music_xml(b"<MusicData><broken", "music/x/Music.xml", "A000").is_none());
    }

    #[test]
    fn test_two_pass_ordering_hygiene_traversal_and_cross_dir_fallback() {
        let tmp = TempDir::new().unwrap();
        let base_a000 = tmp.path().join("data/A000");
        let opt_root = tmp.path().join("option");
        let opt_a002 = opt_root.join("A002"); // v2.60.0 (out-of-order dir name vs A050!)
        let opt_a050 = opt_root.join("A050"); // v2.50.2
        let extra_mod = tmp.path().join("extra_patch");

        write_file_at(
            &base_a000,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        );
        write_file_at(
            &base_a000,
            "music/music0500/Music.xml",
            sample_music_xml(500, "Base Song", "Base Artist", 5, "ORIGINAL", 12, 0, false, None)
                .as_bytes(),
        );
        write_file_at(&base_a000, "music/music0500/0500_00.c2s", b"BASE_00");
        write_file_at(&base_a000, "music/music0500/0500_03.c2s", b"BASE_03");
        write_file_at(&base_a000, "music/music0500/CHU_UI_Jacket_0500.dds", b"BASE_DDS");
        // Hygiene-excluded files must NEVER enter VFS index
        write_file_at(&base_a000, "evil.exe", b"MZ");
        write_file_at(&base_a000, "hook.dll", b"MZ");
        write_file_at(&base_a000, "mod.asi", b"MZ");
        write_file_at(&base_a000, "music/music0500/Music.xml.bak", b"BAK");
        write_file_at(&base_a000, "user_data/save.db", b"DB");

        // A050 has v2.50.2 (lower version than A002's v2.60.0 despite larger dir number)
        write_file_at(
            &opt_a050,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 2\n",
        );
        write_file_at(
            &opt_a050,
            "music/music0500/Music.xml",
            sample_music_xml(500, "A050 Song", "Base Artist", 5, "ORIGINAL", 13, 10, false, None)
                .as_bytes(),
        );

        // A002 has v2.60.0 -> MUST sort AFTER A050 and disable music 500
        write_file_at(
            &opt_a002,
            "data.conf",
            b"[Version]\nName = CHUNITHM FUTURE\nVerMajor = 2\nVerMinor = 60\nVerRelease = 0\n",
        );
        let disabled_xml = sample_music_xml(
            500,
            "A002 Disabled",
            "Base Artist",
            5,
            "ORIGINAL",
            14,
            0,
            false,
            None,
        )
        .replace("<disableFlag>false</disableFlag>", "<disableFlag>true</disableFlag>");
        write_file_at(&opt_a002, "music/music0500/Music.xml", disabled_xml.as_bytes());

        // Extra layer re-enables music 500 in a renamed directory WITHOUT copying the jacket or 0500_00.c2s
        write_file_at(
            &extra_mod,
            "music/music0500_custom/Music.xml",
            sample_music_xml(500, "Re-enabled Patch", "Base Artist", 5, "ORIGINAL", 14, 50, false, None)
                .as_bytes(),
        );
        write_file_at(&extra_mod, "music/music0500_custom/0500_03.c2s", b"EXTRA_03");

        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            option_dir: Some(opt_root.to_string_lossy().into_owned()),
            extra_layers: vec![extra_mod.to_string_lossy().into_owned()],
            ..Default::default()
        })
        .expect("mount should succeed");

        let vi = vfs.version_info();
        let ids: Vec<&str> = vi.layers.iter().map(|l| l.id.as_str()).collect();
        assert_eq!(ids, vec!["A000", "A050", "A002", "extra_patch"]);
        assert_eq!(vi.layers[0].priority, 0);
        assert_eq!(vi.layers[1].priority, 1000);
        assert_eq!(vi.layers[2].priority, 1001);
        assert_eq!(vi.layers[3].priority, 10000);
        assert_eq!(vi.effective_version.name, "CHUNITHM FUTURE");
        assert_eq!(vi.effective_version.major, 2);
        assert_eq!(vi.effective_version.minor, 60);

        // Hygiene filter
        assert!(!vfs.exists("evil.exe"));
        assert!(!vfs.exists("hook.dll"));
        assert!(!vfs.exists("mod.asi"));
        assert!(!vfs.exists("music/music0500/Music.xml.bak"));
        assert!(!vfs.exists("user_data/save.db"));

        // Path traversal & NUL rejection
        assert!(matches!(
            vfs.read_bytes("../secret.txt"),
            Err(ChuniError::InvalidArg(_))
        ));
        assert!(matches!(
            vfs.read_bytes("music/\0evil"),
            Err(ChuniError::InvalidArg(_))
        ));
        assert!(vfs.resolve_physical_path("../secret.txt").is_none());

        // Re-enabled by extra_patch + cross-directory fallback to base jacket & 0500_00.c2s
        let m500 = vfs.get_music(500).expect("extra_patch should re-enable music 500");
        assert_eq!(m500.name, "Re-enabled Patch");
        assert_eq!(m500.jaket_rel_path, "music/music0500/CHU_UI_Jacket_0500.dds");
        assert_eq!(vfs.read_bytes(&m500.jaket_rel_path).unwrap(), b"BASE_DDS");
        assert_eq!(m500.charts[0].chart_rel_path, "music/music0500/0500_00.c2s");
        assert_eq!(vfs.read_bytes(&m500.charts[0].chart_rel_path).unwrap(), b"BASE_00");
        assert_eq!(
            m500.charts[3].chart_rel_path,
            "music/music0500_custom/0500_03.c2s"
        );
        assert_eq!(vfs.read_bytes(&m500.charts[3].chart_rel_path).unwrap(), b"EXTRA_03");
    }

    #[test]
    fn test_real_sample_pack_mount() {
        let sample_dir = Path::new("E:/ChuniPort/contracts/sample_pack");
        if !sample_dir.is_dir() {
            return;
        }
        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(sample_dir.to_string_lossy().into_owned()),
            ..Default::default()
        })
        .expect("sample_pack should mount");

        let vi = vfs.version_info();
        assert_eq!(vi.music_count, 5);
        assert_eq!(vi.cue_count, 5);
        assert!(vi.translation_count > 0);
        let m3 = vfs.get_music(3).expect("music 3 should exist");
        assert_eq!(m3.name, "B.B.K.K.B.K.K.");
        assert!((m3.charts[3].constant - 12.50).abs() < 1e-9);
        assert!((m3.charts[4].constant - 13.70).abs() < 1e-9);
        assert!(!vfs.read_bytes(&m3.jaket_rel_path).unwrap().is_empty());
        assert!(!vfs.read_bytes(&m3.charts[3].chart_rel_path).unwrap().is_empty());
    }

    #[test]
    fn test_real_mate_readonly_full_corpus_zero_panic() {
        let base_a000 = Path::new("E:/Game/mate/data/A000");
        if !base_a000.is_dir() {
            return;
        }

        // 1. Base A000 alone: verify all 1,699 Music.xml parse with 0 panic
        let vfs_base = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            ..Default::default()
        })
        .expect("A000 mount should succeed");

        let vi_base = vfs_base.version_info();
        assert_eq!(vi_base.effective_version.major, 2);
        assert_eq!(vi_base.effective_version.minor, 50);
        assert_eq!(vi_base.effective_version.release, 0);
        assert_eq!(vi_base.music_count, 1699);
        assert_eq!(vi_base.release_tag_count, 22);
        assert!(!vfs_base.stages().is_empty());
        assert!(!vfs_base.charas().is_empty());
        assert!(!vfs_base.skills().is_empty());
        assert!(!vfs_base.courses().is_empty());

        // 2. Full layered mount: A000 + bin/option (A001 + A900) + bin/chusan_trans.txt
        let opt_dir = Path::new("E:/Game/mate/bin/option");
        let trans_file = Path::new("E:/Game/mate/bin/chusan_trans.txt");
        if opt_dir.is_dir() {
            let vfs_full = LayeredVfs::mount(VfsMountConfig {
                base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
                option_dir: Some(opt_dir.to_string_lossy().into_owned()),
                trans_file: trans_file
                    .is_file()
                    .then(|| trans_file.to_string_lossy().into_owned()),
                ..Default::default()
            })
            .expect("full A000+option mount should succeed");

            let vi_full = vfs_full.version_info();
            assert_eq!(vi_full.effective_version.major, 2);
            assert_eq!(vi_full.effective_version.minor, 50);
            assert_eq!(vi_full.effective_version.release, 1);
            // 2,246 unique Music IDs: 2,245 enabled + 1 disabled (music8149)
            assert_eq!(vi_full.music_count, 2245);
            assert_eq!(vfs_full.disabled_music_entries().len(), 1);
            assert!(vfs_full.is_music_disabled(8149));
            assert_eq!(vi_full.cue_count, 2023);
            assert!(!vfs_full.events().is_empty());

            // Verify overridden song (e.g. music 567) comes from A001
            let m567 = vfs_full.get_music(567).expect("music 567 should exist");
            assert_eq!(m567.source_layer, "A001");

            // Verify all enabled chart paths & jacket paths exist in VFS index
            let mut enabled_charts = 0usize;
            for entry in vfs_full.music_entries().values() {
                if !entry.jaket_rel_path.is_empty() {
                    assert!(
                        vfs_full.exists(&entry.jaket_rel_path),
                        "missing jacket for music {}: {}",
                        entry.id,
                        entry.jaket_rel_path
                    );
                }
                for slot in &entry.charts {
                    if slot.enabled {
                        enabled_charts += 1;
                        assert!(
                            vfs_full.exists(&slot.chart_rel_path),
                            "missing chart for music {} diff {}: {}",
                            entry.id,
                            slot.diff_idx,
                            slot.chart_rel_path
                        );
                    }
                }
            }
            assert_eq!(enabled_charts, 8176);

            // Verify sibling data/dds/, A000/ddsImage/, and A000/stage/ DDS assets are all readable
            let note_skins = vfs_full.list_dds_assets(Some("dds"));
            assert!(
                note_skins.len() >= 16,
                "expected >= 16 note/rail DDS skins, got {}",
                note_skins.len()
            );
            assert!(note_skins.iter().all(|p| p.starts_with("dds/")));
            for required in [
                "dds/chu_notes_holdjoint_v10.dds",
                "dds/chu_notes_slide_line_v10.dds",
                "dds/chu_notes_airhold_slidejoint_v10.dds",
                "dds/ntt_ahline.dds",
                "dds/ntt_airlad_line.dds",
            ] {
                let bytes = vfs_full
                    .read_bytes(required)
                    .unwrap_or_else(|e| panic!("failed to read {}: {}", required, e));
                assert!(bytes.starts_with(b"DDS "), "{} missing DDS magic", required);
            }

            let portraits = vfs_full.list_dds_assets(Some("ddsImage"));
            assert!(!portraits.is_empty(), "expected non-empty ddsImage assets");
            let first_portrait = vfs_full.read_bytes(&portraits[0]).unwrap();
            assert!(first_portrait.starts_with(b"DDS "));

            let stages_dds = vfs_full.list_dds_assets(Some("stage"));
            assert!(!stages_dds.is_empty(), "expected non-empty stage DDS assets");
            let first_stage = vfs_full.read_bytes(&stages_dds[0]).unwrap();
            assert!(first_stage.starts_with(b"DDS "));
        }
    }

    #[test]
    fn test_sibling_dds_and_option_override_for_skins_portraits_stages() {
        let tmp = TempDir::new().unwrap();
        let base_a000 = tmp.path().join("data/A000");
        let sibling_dds = tmp.path().join("data/dds");
        let opt_root = tmp.path().join("option");
        let opt_a001 = opt_root.join("A001");

        write_file_at(
            &base_a000,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        );
        write_file_at(
            &sibling_dds,
            "chu_notes_holdjoint_v10.dds",
            b"DDS BASE_HOLDJOINT",
        );
        write_file_at(&sibling_dds, "ntt_ahline.dds", b"DDS BASE_AHLINE");
        write_file_at(
            &base_a000,
            "ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds",
            b"DDS BASE_PORTRAIT",
        );
        write_file_at(
            &base_a000,
            "stage/stage000000/CHU_UI_Stage_00000.dds",
            b"DDS BASE_STAGE",
        );

        // Option A001 overrides one note skin and one stage texture
        write_file_at(
            &opt_a001,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file_at(
            &opt_a001,
            "dds/chu_notes_holdjoint_v10.dds",
            b"DDS OVERRIDE_HOLDJOINT",
        );
        write_file_at(
            &opt_a001,
            "stage/stage000000/CHU_UI_Stage_00000.dds",
            b"DDS OVERRIDE_STAGE",
        );

        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            option_dir: Some(opt_root.to_string_lossy().into_owned()),
            ..Default::default()
        })
        .expect("mount should succeed");

        // Folder-boundary filtering: "dds" must NOT match "ddsImage/..."
        let dds_list = vfs.list_dds_assets(Some("dds"));
        assert_eq!(
            dds_list,
            vec![
                "dds/chu_notes_holdjoint_v10.dds".to_string(),
                "dds/ntt_ahline.dds".to_string()
            ]
        );
        assert_eq!(
            vfs.list_dds_assets(Some("dds/ntt_ahline")),
            vec!["dds/ntt_ahline.dds".to_string()]
        );
        assert_eq!(
            vfs.list_dds_assets(Some("ddsImage")),
            vec!["ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds".to_string()]
        );
        assert_eq!(
            vfs.list_dds_assets(Some("stage")),
            vec!["stage/stage000000/CHU_UI_Stage_00000.dds".to_string()]
        );
        assert_eq!(vfs.list_dds_assets(None).len(), 4);

        // Read bytes & verify option override
        assert_eq!(
            vfs.read_bytes("dds/chu_notes_holdjoint_v10.dds").unwrap(),
            b"DDS OVERRIDE_HOLDJOINT"
        );
        assert_eq!(
            vfs.read_bytes("dds/ntt_ahline.dds").unwrap(),
            b"DDS BASE_AHLINE"
        );
        assert_eq!(
            vfs.read_bytes("ddsImage/ddsImage000000/CHU_UI_Character_0000_00_00.dds")
                .unwrap(),
            b"DDS BASE_PORTRAIT"
        );
        assert_eq!(
            vfs.read_bytes("stage/stage000000/CHU_UI_Stage_00000.dds")
                .unwrap(),
            b"DDS OVERRIDE_STAGE"
        );
    }

    fn build_synthetic_srd(tex_n: usize, crop_entries: u16, layr_n: usize) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend_from_slice(b"VTBF");
        out.extend_from_slice(&16u32.to_le_bytes());
        out.extend_from_slice(b"SRFF");
        out.extend_from_slice(&[1, 0, 0, 0x4c]);
        for _ in 0..tex_n {
            out.extend_from_slice(b"vtc0");
            out.extend_from_slice(&8u32.to_le_bytes());
            out.extend_from_slice(b"TEX ");
            out.extend_from_slice(&[0, 0, 0, 0]);
        }
        if crop_entries > 0 {
            let payload_len = 8 + (crop_entries as u32) * 11;
            out.extend_from_slice(b"vtc0");
            out.extend_from_slice(&payload_len.to_le_bytes());
            out.extend_from_slice(b"CROP");
            out.extend_from_slice(&0u16.to_le_bytes());
            out.extend_from_slice(&crop_entries.to_le_bytes());
            out.resize(out.len() + (crop_entries as usize) * 11, 0x45);
        }
        for _ in 0..layr_n {
            out.extend_from_slice(b"vtc0");
            out.extend_from_slice(&8u32.to_le_bytes());
            out.extend_from_slice(b"LAYR");
            out.extend_from_slice(&[0, 0, 0, 0]);
        }
        out
    }

    #[test]
    fn test_all_8_asset_kinds_layer_override_and_chupack() {
        let tmp = TempDir::new().unwrap();
        let data_dir = tmp.path().join("data");
        let base_a000 = data_dir.join("A000");
        let opt_root = tmp.path().join("option");
        let opt_a001 = opt_root.join("A001");

        write_file_at(
            &base_a000,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 0\n",
        );
        write_file_at(
            &base_a000,
            "music/music0001/Music.xml",
            sample_music_xml(1, "Alpha", "Composer", 5, "ORIGINAL", 13, 0, false, None).as_bytes(),
        );

        // ddsImage 10 & 11 + Chara 10 (defaultImages=10, addImages1=11)
        write_file_at(
            &base_a000,
            "ddsImage/ddsImage000010/DDSImage.xml",
            br#"<?xml version="1.0" encoding="utf-8"?><DDSImageData><dataName>ddsImage000010</dataName><name><id>10</id><str>chara0001_00</str></name><ddsFile0><path>C10_00.dds</path></ddsFile0><ddsFile1><path>C10_01.dds</path></ddsFile1><ddsFile2><path>C10_02.dds</path></ddsFile2></DDSImageData>"#,
        );
        write_file_at(&base_a000, "ddsImage/ddsImage000010/C10_00.dds", b"DDS C10_0");
        write_file_at(&base_a000, "ddsImage/ddsImage000010/C10_01.dds", b"DDS C10_1");
        write_file_at(&base_a000, "ddsImage/ddsImage000010/C10_02.dds", b"DDS C10_2");

        write_file_at(
            &base_a000,
            "ddsImage/ddsImage000011/DDSImage.xml",
            br#"<?xml version="1.0" encoding="utf-8"?><DDSImageData><dataName>ddsImage000011</dataName><name><id>11</id><str>chara0001_01</str></name><ddsFile0><path>C11_00.dds</path></ddsFile0><ddsFile1><path>C11_01.dds</path></ddsFile1><ddsFile2><path>C11_02.dds</path></ddsFile2></DDSImageData>"#,
        );
        write_file_at(&base_a000, "ddsImage/ddsImage000011/C11_00.dds", b"DDS C11_0");

        write_file_at(
            &base_a000,
            "chara/chara000010/Chara.xml",
            "<?xml version=\"1.0\" encoding=\"utf-8\"?><CharaData><dataName>chara000010</dataName><disableFlag>false</disableFlag><name><id>10</id><str>シズマ</str></name><sortName>シスマ</sortName><works><id>9000</id><str>CHUNITHM</str></works><illustratorName><id>2</id><str>FiFS</str></illustratorName><defaultImages><id>10</id><str>chara0001_00</str></defaultImages><addImages1><changeImg>true</changeImg><charaName><id>11</id><str>シズマ／覚醒</str></charaName><image><id>11</id><str>chara0001_01</str></image><rank>15</rank></addImages1></CharaData>".as_bytes(),
        );

        // namePlate, frame, trophy (2 rarities + 1 disabled in option), avatarAccessory (2 categories), stage
        write_file_at(
            &base_a000,
            "namePlate/namePlate0001/NamePlate.xml",
            br#"<NamePlateData><name><id>1</id><str>PlateBase</str></name><sortName>P</sortName><image><path>NP1.dds</path></image><explainText>Base plate</explainText><disableFlag>false</disableFlag></NamePlateData>"#,
        );
        write_file_at(&base_a000, "namePlate/namePlate0001/NP1.dds", b"DDS NP1");

        write_file_at(
            &base_a000,
            "frame/frame0001/Frame.xml",
            br#"<FrameData><name><id>1</id><str>NEW</str></name><sortName>N</sortName><image><path>FR1.dds</path></image><explainText>Frame 1</explainText><disableFlag>false</disableFlag></FrameData>"#,
        );
        write_file_at(&base_a000, "frame/frame0001/FR1.dds", b"DDS FR1");

        write_file_at(
            &base_a000,
            "trophy/trophy0001/Trophy.xml",
            br#"<TrophyData><name><id>1</id><str>NEW COMER</str></name><rareType>0</rareType><explainText>Default</explainText><disableFlag>false</disableFlag></TrophyData>"#,
        );
        write_file_at(
            &base_a000,
            "trophy/trophy0002/Trophy.xml",
            br#"<TrophyData><name><id>2</id><str>Rainbow Legend</str></name><rareType>7</rareType><explainText>AJ All</explainText><disableFlag>false</disableFlag></TrophyData>"#,
        );
        write_file_at(
            &base_a000,
            "trophy/trophy0003/Trophy.xml",
            br#"<TrophyData><name><id>3</id><str>ToDisable</str></name><rareType>3</rareType><explainText>Removed</explainText><disableFlag>false</disableFlag></TrophyData>"#,
        );

        write_file_at(
            &base_a000,
            "avatarAccessory/avatarAccessory01/AvatarAccessory.xml",
            br#"<AvatarAccessoryData><name><id>101</id><str>T-Shirt</str></name><sortName>T</sortName><category>1</category><image><path>IC1.dds</path></image><texture><path>TX1.dds</path></texture><explainText>Wear</explainText><disableFlag>false</disableFlag></AvatarAccessoryData>"#,
        );
        write_file_at(&base_a000, "avatarAccessory/avatarAccessory01/IC1.dds", b"DDS IC1");
        write_file_at(&base_a000, "avatarAccessory/avatarAccessory01/TX1.dds", b"DDS TX1");
        write_file_at(
            &base_a000,
            "avatarAccessory/avatarAccessory02/AvatarAccessory.xml",
            br#"<AvatarAccessoryData><name><id>202</id><str>Katana</str></name><sortName>K</sortName><category>7</category><image><path>IC2.dds</path></image><texture><path>TX2.dds</path></texture><explainText>Back sword</explainText><disableFlag>false</disableFlag></AvatarAccessoryData>"#,
        );

        write_file_at(
            &base_a000,
            "stage/stage0010/Stage.xml",
            br#"<StageData><name><id>10</id><str>CHUNITHM LUMINOUS</str></name><baseFile><path>st_00010.afb</path></baseFile><notesFieldFile><path>nf_00010.afb</path></notesFieldFile><image><path>ST10.dds</path></image><disableFlag>false</disableFlag></StageData>"#,
        );
        write_file_at(&base_a000, "stage/stage0010/st_00010.afb", b"FILS_BASE");
        write_file_at(&base_a000, "stage/stage0010/nf_00010.afb", b"FILS_NF");
        write_file_at(&base_a000, "stage/stage0010/ST10.dds", b"DDS ST10");

        // Sibling directories alongside data/A000
        write_file_at(
            &data_dir,
            "surfboard/advertise/CHU_UI_Advertise_00_v10.srd",
            &build_synthetic_srd(3, 12, 4),
        );
        write_file_at(
            &data_dir,
            "surfboard/advertise/CHU_UI_Advertise_00_v10.h",
            b"#define SCENE_ADVERTISE 0\n",
        );
        write_file_at(&data_dir, "surfboard/texture/UI_TEX.dds", b"DDS UI_TEX");
        write_file_at(&data_dir, "svo/ntt_tap.svo", b"SVO_TAP");
        write_file_at(&data_dir, "acroarts/CHU_EF_Tap.afb", b"FILS_TAP");
        write_file_at(&data_dir, "uvc/chu_mark_number_v10.uvc", b"UVC_NUM");
        write_file_at(&data_dir, "sound/chu.h", b"#define CRI_CHU_BGM_TITLE 1\n");

        // Option A001: overrides NamePlate 1 in renamed dir & disables Trophy 3
        write_file_at(
            &opt_a001,
            "data.conf",
            b"[Version]\nName = CHUNITHM\nVerMajor = 2\nVerMinor = 50\nVerRelease = 1\n",
        );
        write_file_at(
            &opt_a001,
            "namePlate/namePlate0001_patch/NamePlate.xml",
            br#"<NamePlateData><name><id>1</id><str>PlateOverridden</str></name><sortName>P</sortName><image><path>NP1.dds</path></image><explainText>Patched</explainText><disableFlag>false</disableFlag></NamePlateData>"#,
        );
        write_file_at(
            &opt_a001,
            "trophy/trophy0003/Trophy.xml",
            br#"<TrophyData><name><id>3</id><str>ToDisable</str></name><rareType>3</rareType><disableFlag>true</disableFlag></TrophyData>"#,
        );

        // Mobile .chupack zip overriding sound/chu.h and adding mobile-only kits + ui_atlas_manifest.json
        let pack_zip_path = tmp.path().join("mobile_assets.chupack");
        {
            let f = fs::File::create(&pack_zip_path).unwrap();
            let mut zw = zip::ZipWriter::new(f);
            let opts = zip::write::SimpleFileOptions::default();
            zw.start_file("sound/chu.h", opts).unwrap();
            zw.write_all(b"#define CRI_CHU_BGM_TITLE 999\n").unwrap();
            zw.start_file("extracted_ui_kit/note_tap.png", opts).unwrap();
            zw.write_all(b"\x89PNG_TAP").unwrap();
            zw.start_file("extracted_audio_kit/bgm_title.ogg", opts)
                .unwrap();
            zw.write_all(b"OggS_BGM").unwrap();
            zw.start_file("ui_atlas_manifest.json", opts).unwrap();
            zw.write_all(
                br#"{"scenes":[{"name":"CHU_UI_Mobile_Extra","srd_rel_path":"surfboard/mobile/extra.srd","header_rel_path":"","texture_count":2,"crop_count":9,"layer_count":1}]}"#,
            )
            .unwrap();
            zw.finish().unwrap();
        }

        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            option_dir: Some(opt_root.to_string_lossy().into_owned()),
            pack_paths: vec![pack_zip_path.to_string_lossy().into_owned()],
            ..Default::default()
        })
        .expect("mount should succeed");

        // Verify VfsVersionInfo counts & backwards-compatible serde defaults
        let vi = vfs.version_info();
        assert_eq!(vi.music_count, 1);
        assert_eq!(vi.character_count, 1);
        assert_eq!(vi.dds_image_count, 2);
        assert_eq!(vi.nameplate_count, 1);
        assert_eq!(vi.frame_count, 1);
        assert_eq!(vi.trophy_count, 2); // trophy 3 disabled by A001
        assert_eq!(vi.avatar_accessory_count, 2);
        assert_eq!(vi.stage_count, 1);
        assert_eq!(vi.ui_scene_count, 2); // 1 .srd + 1 from ui_atlas_manifest.json

        let old_v1_json = r#"{"effective_version":{"name":"CHUNITHM","major":2,"minor":50,"release":0},"layers":[],"music_count":5,"cue_count":5,"release_tag_count":1,"translation_count":0,"catalog_mode":"free_practice_all"}"#;
        let parsed_old: VfsVersionInfo = serde_json::from_str(old_v1_json).unwrap();
        assert_eq!(parsed_old.music_count, 5);
        assert_eq!(parsed_old.dds_image_count, 0);
        let parsed_old_filter: CatalogFilter = serde_json::from_str(r#"{"query":"abc"}"#).unwrap();
        assert!(parsed_old_filter.asset_kind.is_none());

        // Verify sibling & .chupack virtual path reads + priority override
        assert_eq!(
            vfs.read_bytes("surfboard/texture/UI_TEX.dds").unwrap(),
            b"DDS UI_TEX"
        );
        assert_eq!(vfs.read_bytes("svo/ntt_tap.svo").unwrap(), b"SVO_TAP");
        assert_eq!(
            vfs.read_bytes("acroarts/CHU_EF_Tap.afb").unwrap(),
            b"FILS_TAP"
        );
        assert_eq!(
            vfs.read_bytes("uvc/chu_mark_number_v10.uvc").unwrap(),
            b"UVC_NUM"
        );
        assert_eq!(
            vfs.read_bytes("sound/chu.h").unwrap(),
            b"#define CRI_CHU_BGM_TITLE 999\n" // overridden by .chupack
        );
        assert_eq!(
            vfs.read_bytes("extracted_ui_kit/note_tap.png").unwrap(),
            b"\x89PNG_TAP"
        );
        assert_eq!(
            vfs.read_bytes("extracted_audio_kit/bgm_title.ogg").unwrap(),
            b"OggS_BGM"
        );

        // Verify query_catalog_json for all asset kinds
        let songs_v = vfs.query_catalog_json(&CatalogFilter::default()).unwrap();
        assert_eq!(songs_v.as_array().unwrap().len(), 1);

        let chars_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("characters".to_string()),
                query: Some("覚醒".to_string()),
                ..Default::default()
            })
            .unwrap();
        let chars: Vec<DdsImageAssetEntry> = serde_json::from_value(chars_v).unwrap();
        assert_eq!(chars.len(), 1);
        assert_eq!(chars[0].id, 11);
        assert_eq!(chars[0].chara_id, Some(10));
        assert_eq!(chars[0].chara_name.as_deref(), Some("シズマ／覚醒"));
        assert_eq!(chars[0].works_name.as_deref(), Some("CHUNITHM"));

        let roster_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("chara_roster".to_string()),
                ..Default::default()
            })
            .unwrap();
        let roster: Vec<CharacterAssetEntry> = serde_json::from_value(roster_v).unwrap();
        assert_eq!(roster.len(), 1);
        assert_eq!(roster[0].images.len(), 2);
        assert_eq!(
            roster[0].default_image_rel_path,
            "ddsImage/ddsImage000010/C10_00.dds"
        );

        let np_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("nameplates".to_string()),
                ..Default::default()
            })
            .unwrap();
        let nps: Vec<NamePlateAssetEntry> = serde_json::from_value(np_v).unwrap();
        assert_eq!(nps.len(), 1);
        assert_eq!(nps[0].name, "PlateOverridden");
        assert_eq!(nps[0].source_layer, "A001");
        assert_eq!(nps[0].image_rel_path, "namePlate/namePlate0001/NP1.dds"); // cross-dir fallback

        let fr_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("frames".to_string()),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(fr_v.as_array().unwrap().len(), 1);

        let tr_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("trophies".to_string()),
                rarity: Some("rainbow".to_string()),
                ..Default::default()
            })
            .unwrap();
        let trs: Vec<TrophyAssetEntry> = serde_json::from_value(tr_v).unwrap();
        assert_eq!(trs.len(), 1);
        assert_eq!(trs[0].id, 2);

        let av_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("avatars".to_string()),
                category: Some("back".to_string()),
                ..Default::default()
            })
            .unwrap();
        let avs: Vec<AvatarAccessoryAssetEntry> = serde_json::from_value(av_v).unwrap();
        assert_eq!(avs.len(), 1);
        assert_eq!(avs[0].id, 202);
        assert_eq!(avs[0].category_id, 7);

        let st_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("stages".to_string()),
                ..Default::default()
            })
            .unwrap();
        let sts: Vec<StageAssetEntry> = serde_json::from_value(st_v).unwrap();
        assert_eq!(sts.len(), 1);
        assert_eq!(sts[0].base_file_rel_path, "stage/stage0010/st_00010.afb");

        let ui_v = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("ui_scenes".to_string()),
                ..Default::default()
            })
            .unwrap();
        let uis: Vec<UiSceneAssetEntry> = serde_json::from_value(ui_v).unwrap();
        assert_eq!(uis.len(), 2);
        assert_eq!(uis[0].name, "CHU_UI_Advertise_00_v10");
        assert_eq!(uis[0].texture_count, 3);
        assert_eq!(uis[0].crop_count, 12);
        assert_eq!(uis[0].layer_count, 4);
        assert_eq!(
            uis[0].header_rel_path,
            "surfboard/advertise/CHU_UI_Advertise_00_v10.h"
        );
        assert_eq!(uis[1].name, "CHU_UI_Mobile_Extra");

        assert!(matches!(
            vfs.query_catalog_json(&CatalogFilter {
                asset_kind: Some("nonexistent_kind".to_string()),
                ..Default::default()
            }),
            Err(ChuniError::InvalidArg(_))
        ));
    }

    #[test]
    fn test_real_mate_phase2_all_8_asset_libraries() {
        let base_a000 = Path::new("E:/Game/mate/data/A000");
        if !base_a000.is_dir() {
            return;
        }

        let vfs = LayeredVfs::mount(VfsMountConfig {
            base_data_dir: Some(base_a000.to_string_lossy().into_owned()),
            ..Default::default()
        })
        .expect("A000 mount should succeed");

        let vi = vfs.version_info();
        assert_eq!(vi.music_count, 1699);
        assert_eq!(vi.character_count, 2348);
        assert_eq!(vi.dds_image_count, 3170);
        assert_eq!(vi.nameplate_count, 838);
        assert_eq!(vi.frame_count, 7);
        assert_eq!(vi.trophy_count, 7971);
        assert_eq!(vi.avatar_accessory_count, 805);
        assert_eq!(vi.stage_count, 115);
        assert_eq!(vi.ui_scene_count, 91);

        // 1. Characters / DDSImages: 100% linkage to Chara.xml & all 9,510 DDS files exist
        let mut total_dds_files = 0usize;
        for dds in vfs.dds_images().values() {
            assert!(
                dds.chara_id.is_some() && dds.chara_name.is_some(),
                "unlinked ddsImage {}",
                dds.id
            );
            for rel in [
                &dds.dds_file0_rel_path,
                &dds.dds_file1_rel_path,
                &dds.dds_file2_rel_path,
            ] {
                assert!(!rel.is_empty() && vfs.exists(rel), "missing ddsImage file {}", rel);
                total_dds_files += 1;
            }
        }
        assert_eq!(total_dds_files, 9510);

        // 2. NamePlates: all 838 DDS exist
        for np in vfs.nameplates().values() {
            assert!(
                vfs.exists(&np.image_rel_path),
                "missing nameplate {}",
                np.image_rel_path
            );
        }

        // 3. Frames: all 7 DDS exist
        for fr in vfs.frames().values() {
            assert!(
                vfs.exists(&fr.image_rel_path),
                "missing frame {}",
                fr.image_rel_path
            );
        }

        // 4. AvatarAccessories: all 805 * 2 = 1,610 DDS exist
        let mut avatar_dds = 0usize;
        for av in vfs.avatar_accessories().values() {
            assert!(vfs.exists(&av.icon_rel_path), "missing avatar icon {}", av.icon_rel_path);
            assert!(
                vfs.exists(&av.texture_rel_path),
                "missing avatar tex {}",
                av.texture_rel_path
            );
            avatar_dds += 2;
        }
        assert_eq!(avatar_dds, 1610);

        // 5. Stages: all 115 baseFile, notesFieldFile, image exist
        for st in vfs.stage_assets().values() {
            assert!(vfs.exists(&st.base_file_rel_path), "missing stage base {}", st.base_file_rel_path);
            assert!(
                vfs.exists(&st.notes_field_rel_path),
                "missing stage nf {}",
                st.notes_field_rel_path
            );
            assert!(vfs.exists(&st.image_rel_path), "missing stage img {}", st.image_rel_path);
        }

        // 6. UI Scenes: all 91 .srd + .h paired, exact verified chunk counts
        let mut tot_tex = 0usize;
        let mut tot_crop = 0usize;
        let mut tot_layr = 0usize;
        for sc in vfs.ui_scenes().values() {
            assert!(vfs.exists(&sc.srd_rel_path), "missing srd {}", sc.srd_rel_path);
            assert!(
                !sc.header_rel_path.is_empty() && vfs.exists(&sc.header_rel_path),
                "missing header for {}",
                sc.name
            );
            tot_tex += sc.texture_count;
            tot_crop += sc.crop_count;
            tot_layr += sc.layer_count;
        }
        assert_eq!(tot_tex, 1525);
        assert_eq!(tot_crop, 30050);
        assert_eq!(tot_layr, 692);

        // 7. Sibling data/{surfboard,svo,acroarts,uvc,dds,sound} all mounted & readable
        assert_eq!(vfs.list_files_with_prefix(Some("surfboard"), Some(".srd")).len(), 91);
        assert_eq!(vfs.list_files_with_prefix(Some("surfboard"), Some(".dds")).len(), 360);
        assert_eq!(vfs.list_files_with_prefix(Some("svo"), Some(".svo")).len(), 457);
        assert_eq!(vfs.list_files_with_prefix(Some("acroarts"), Some(".afb")).len(), 63);
        assert_eq!(vfs.list_files_with_prefix(Some("stage"), Some(".afb")).len(), 230);
        assert_eq!(vfs.list_files_with_prefix(None, Some(".afb")).len(), 293);
        assert_eq!(vfs.list_files_with_prefix(Some("uvc"), Some(".uvc")).len(), 8);
        assert!(vfs.exists("sound/chu.h"));
        assert!(vfs.read_bytes("sound/chu.h").unwrap().len() > 1000);
        assert!(
            vfs.read_bytes("surfboard/advertise/CHU_UI_Advertise_00_v10.srd")
                .unwrap()
                .starts_with(b"VTBF")
        );

        // 8. query_catalog_json pagination & filtering across all asset kinds
        let page_chars = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("characters".to_string()),
                offset: Some(10),
                limit: Some(25),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(page_chars.as_array().unwrap().len(), 25);

        let penguin = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("characters".to_string()),
                query: Some("チュウニペンギン".to_string()),
                ..Default::default()
            })
            .unwrap();
        assert!(!penguin.as_array().unwrap().is_empty());

        let wear_avatars = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("avatars".to_string()),
                category: Some("wear".to_string()),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(wear_avatars.as_array().unwrap().len(), 251);

        let rainbow_trophies = vfs
            .query_catalog_json(&CatalogFilter {
                asset_kind: Some("trophies".to_string()),
                rarity: Some("7".to_string()),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(rainbow_trophies.as_array().unwrap().len(), 43);
    }
}
