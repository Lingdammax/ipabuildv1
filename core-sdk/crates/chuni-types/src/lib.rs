use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum ChuniError {
    #[error("invalid argument: {0}")]
    InvalidArg(String),
    #[error("not found: {0}")]
    NotFound(String),
    #[error("parse error: {0}")]
    Parse(String),
    #[error("io error: {0}")]
    Io(String),
    #[error("media error: {0}")]
    Media(String),
    #[error("network error: {0}")]
    Network(String),
    #[error("internal error: {0}")]
    Internal(String),
}

impl From<std::io::Error> for ChuniError {
    fn from(e: std::io::Error) -> Self {
        Self::Io(e.to_string())
    }
}

pub type ChuniResult<T> = Result<T, ChuniError>;

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize, Default)]
pub struct DataVersion {
    pub name: String,
    pub major: u32,
    pub minor: u32,
    pub release: u32,
}

impl DataVersion {
    pub fn as_semver_string(&self) -> String {
        format!("{}.{}.{:02}", self.major, self.minor, self.release)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LayerInfo {
    pub id: String,
    pub priority: i32,
    pub root_path: String,
    pub source_kind: String,
    pub version: Option<DataVersion>,
    pub file_count: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct VfsVersionInfo {
    pub effective_version: DataVersion,
    pub layers: Vec<LayerInfo>,
    pub music_count: usize,
    pub cue_count: usize,
    pub release_tag_count: usize,
    pub translation_count: usize,
    pub catalog_mode: CatalogMode,
    #[serde(default)]
    pub character_count: usize,
    #[serde(default)]
    pub dds_image_count: usize,
    #[serde(default)]
    pub nameplate_count: usize,
    #[serde(default)]
    pub frame_count: usize,
    #[serde(default)]
    pub trophy_count: usize,
    #[serde(default)]
    pub avatar_accessory_count: usize,
    #[serde(default)]
    pub stage_count: usize,
    #[serde(default)]
    pub ui_scene_count: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum CatalogMode {
    #[default]
    FreePracticeAll,
    CareerProgress,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct VfsMountConfig {
    pub base_data_dir: Option<String>,
    pub option_dir: Option<String>,
    pub extra_layers: Vec<String>,
    pub pack_paths: Vec<String>,
    pub trans_file: Option<String>,
    pub judge_timing_ini: Option<String>,
    pub cache_dir: Option<String>,
    pub audio_decoder_config: Option<String>,
    #[serde(default)]
    pub catalog_mode: CatalogMode,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[repr(i32)]
pub enum Difficulty {
    Basic = 0,
    Advanced = 1,
    Expert = 2,
    Master = 3,
    Ultima = 4,
    WorldsEnd = 5,
}

impl Difficulty {
    pub fn from_index(idx: i32) -> Option<Self> {
        match idx {
            0 => Some(Self::Basic),
            1 => Some(Self::Advanced),
            2 => Some(Self::Expert),
            3 => Some(Self::Master),
            4 => Some(Self::Ultima),
            5 => Some(Self::WorldsEnd),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ChartSlot {
    pub diff_idx: i32,
    pub enabled: bool,
    pub level: u32,
    pub level_decimal: u32,
    pub constant: f64,
    pub chart_rel_path: String,
    pub designer: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct MusicEntry {
    pub id: i32,
    pub name: String,
    pub translated_name: Option<String>,
    pub sort_name: String,
    pub artist: String,
    pub translated_artist: Option<String>,
    pub genre_id: i32,
    pub genre_name: String,
    pub cue_id: i32,
    pub stage_id: i32,
    pub jaket_rel_path: String,
    pub release_tag_id: i32,
    pub release_tag_name: String,
    pub worlds_end_tag: Option<String>,
    pub worlds_end_star: u32,
    pub is_locked_by_default: bool,
    pub source_layer: String,
    pub charts: Vec<ChartSlot>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CatalogFilter {
    pub query: Option<String>,
    pub genre_id: Option<i32>,
    pub min_constant: Option<f64>,
    pub max_constant: Option<f64>,
    pub diff_idx: Option<i32>,
    pub include_worlds_end: Option<bool>,
    pub catalog_mode: Option<CatalogMode>,
    pub offset: Option<usize>,
    pub limit: Option<usize>,
    #[serde(default)]
    pub asset_kind: Option<String>,
    #[serde(default)]
    pub category: Option<String>,
    #[serde(default)]
    pub rarity: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CueFileEntry {
    pub id: i32,
    pub name: String,
    pub acb_rel_path: String,
    pub awb_rel_path: String,
    pub source_layer: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct NamedAssetEntry {
    pub id: i32,
    pub name: String,
    pub kind: String,
    pub source_layer: String,
    #[serde(default)]
    pub extra: BTreeMap<String, String>,
}

/// Reference to one `ddsImage` portrait set belonging to a `CharacterAssetEntry`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CharacterImageRef {
    pub dds_image_id: i32,
    pub name: String,
    #[serde(default)]
    pub chara_alt_name: Option<String>,
    #[serde(default)]
    pub rank: u32,
    pub dds_file0_rel_path: String,
    pub dds_file1_rel_path: String,
    pub dds_file2_rel_path: String,
}

/// Strongly-typed character record parsed from `chara/*/Chara.xml` and linked to `ddsImage`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CharacterAssetEntry {
    pub id: i32,
    pub name: String,
    pub sort_name: String,
    pub works_name: String,
    pub illustrator_name: String,
    pub default_image_rel_path: String,
    #[serde(default)]
    pub images: Vec<CharacterImageRef>,
    pub source_layer: String,
}

/// Strongly-typed character portrait set parsed from `ddsImage/*/DDSImage.xml` and enriched
/// with `Chara.xml` metadata.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct DdsImageAssetEntry {
    pub id: i32,
    pub name: String,
    pub dds_file0_rel_path: String,
    pub dds_file1_rel_path: String,
    pub dds_file2_rel_path: String,
    pub chara_id: Option<i32>,
    pub chara_name: Option<String>,
    #[serde(default)]
    pub works_name: Option<String>,
    #[serde(default)]
    pub illustrator_name: Option<String>,
    #[serde(default)]
    pub sort_name: Option<String>,
    pub source_layer: String,
}

/// Strongly-typed nameplate record parsed from `namePlate/*/NamePlate.xml`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct NamePlateAssetEntry {
    pub id: i32,
    pub name: String,
    pub sort_name: String,
    pub image_rel_path: String,
    pub explain_text: String,
    pub source_layer: String,
}

/// Strongly-typed frame record parsed from `frame/*/Frame.xml`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct FrameAssetEntry {
    pub id: i32,
    pub name: String,
    pub sort_name: String,
    pub image_rel_path: String,
    #[serde(default)]
    pub explain_text: String,
    pub source_layer: String,
}

/// Strongly-typed trophy/title record parsed from `trophy/*/Trophy.xml`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct TrophyAssetEntry {
    pub id: i32,
    pub name: String,
    pub rare_type: i32,
    #[serde(default)]
    pub rare_type_name: String,
    pub explain_text: String,
    #[serde(default)]
    pub image_rel_path: String,
    pub source_layer: String,
}

/// Strongly-typed avatar accessory record parsed from `avatarAccessory/*/AvatarAccessory.xml`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct AvatarAccessoryAssetEntry {
    pub id: i32,
    pub name: String,
    pub sort_name: String,
    pub category_id: i32,
    pub category_name: String,
    pub image_rel_path: String,
    pub icon_rel_path: String,
    pub texture_rel_path: String,
    #[serde(default)]
    pub explain_text: String,
    pub source_layer: String,
}

/// Strongly-typed gameplay stage record parsed from `stage/*/Stage.xml`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct StageAssetEntry {
    pub id: i32,
    pub name: String,
    pub base_file_rel_path: String,
    pub notes_field_rel_path: String,
    pub image_rel_path: String,
    pub source_layer: String,
}

/// SurfRide UI scene entry discovered from `surfboard/**/*.srd` or `ui_atlas_manifest.json`.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct UiSceneAssetEntry {
    pub name: String,
    pub srd_rel_path: String,
    pub header_rel_path: String,
    pub texture_count: usize,
    pub crop_count: usize,
    pub layer_count: usize,
    pub source_layer: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct BpmSegment {
    pub measure: i32,
    pub tick: i32,
    pub abs_tick: i64,
    pub time_ms: f64,
    pub bpm: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct MeterSegment {
    pub measure: i32,
    pub tick: i32,
    pub abs_tick: i64,
    pub time_ms: f64,
    pub numerator: u32,
    pub denominator: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SpeedEvent {
    pub measure: i32,
    pub tick: i32,
    pub abs_tick: i64,
    pub time_ms: f64,
    pub duration_ticks: i64,
    pub duration_ms: f64,
    pub speed: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NoteKind {
    Tap,
    ExTap,
    Flick,
    Mine,
    Hold,
    Slide,
    AirUp,
    AirDown,
    AirUpLeft,
    AirUpRight,
    AirDownLeft,
    AirDownRight,
    AirHold,
    AirAction,
    AirCrush,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PathControlPoint {
    pub abs_tick: i64,
    pub time_ms: f64,
    pub lane: f64,
    pub width: f64,
    pub is_curve: bool,
    pub height: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NoteEvent {
    pub id: u32,
    pub kind: NoteKind,
    pub measure: i32,
    pub tick: i32,
    pub abs_tick: i64,
    pub time_ms: f64,
    pub end_abs_tick: i64,
    pub end_time_ms: f64,
    pub lane: i32,
    pub width: i32,
    pub height: f64,
    pub raw_opcode: String,
    #[serde(default)]
    pub judge_ticks_ms: Vec<f64>,
    #[serde(default)]
    pub path: Vec<PathControlPoint>,
    #[serde(default)]
    pub parent_id: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ChartMeta {
    pub music_id: i32,
    pub diff_idx: i32,
    pub version: String,
    pub creator: String,
    pub bpm_def: [f64; 4],
    pub met_def: [u32; 2],
    pub resolution: i32,
    pub click_def: i32,
    pub progjudge_bpm: f64,
    pub progjudge_aer: f64,
    pub tutorial: bool,
    pub total_judge_count: u32,
    pub duration_ms: f64,
    pub constant: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct CompiledChart {
    pub meta: ChartMeta,
    pub bpm_segments: Vec<BpmSegment>,
    pub meter_segments: Vec<MeterSegment>,
    pub speed_events: Vec<SpeedEvent>,
    pub notes: Vec<NoteEvent>,
    pub warnings: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JudgeGrade {
    JusticeCritical,
    Justice,
    Attack,
    Miss,
}

/// Authentic CHUNITHM arcade `JudgeTiming.ini` frame unit (`1.0 F @ 60Hz = 2.0 F @ 120Hz = 16.666667 ms`).
const FRAME_MS_60: f64 = 1000.0 / 60.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JudgeWindowMs {
    pub justice_critical: f64,
    pub justice: f64,
    pub attack: f64,
    pub miss: f64,
}

impl Default for JudgeWindowMs {
    fn default() -> Self {
        // [TAP.EASY] standard CHUNITHM arcade window: ±2F / ±4F / ±6F @ 60Hz (±4F / ±8F / ±12F @ 120Hz).
        Self {
            justice_critical: 2.0 * FRAME_MS_60, // 33.333333 ms
            justice: 4.0 * FRAME_MS_60,          // 66.666667 ms
            attack: 6.0 * FRAME_MS_60,           // 100.0 ms
            miss: 6.0 * FRAME_MS_60,             // 100.0 ms (no +33.33ms zombie gap)
        }
    }
}

fn default_air_hold_window() -> JudgeWindowMs {
    // [AIRHOLD]: KEEP_JCR = 12F (200ms), KEEP_JUS = 24F (400ms), KEEP_ATK = 36F (600ms) @ 60Hz.
    JudgeWindowMs {
        justice_critical: 12.0 * FRAME_MS_60, // 200.0 ms
        justice: 24.0 * FRAME_MS_60,          // 400.0 ms
        attack: 36.0 * FRAME_MS_60,           // 600.0 ms
        miss: 36.0 * FRAME_MS_60,             // 600.0 ms
    }
}

fn default_air_crush_window() -> JudgeWindowMs {
    // [AIR.LADDER]: ±16F @ 60Hz (±32F @ 120Hz = ±266.666667 ms), JCR or MISS only.
    JudgeWindowMs {
        justice_critical: 16.0 * FRAME_MS_60, // 266.666667 ms
        justice: 16.0 * FRAME_MS_60,
        attack: 16.0 * FRAME_MS_60,
        miss: 16.0 * FRAME_MS_60,
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JudgeConfig {
    pub tap: JudgeWindowMs,
    pub ex_tap: JudgeWindowMs,
    pub flick: JudgeWindowMs,
    pub hold: JudgeWindowMs,
    pub slide: JudgeWindowMs,
    pub air: JudgeWindowMs,
    pub air_action: JudgeWindowMs,
    #[serde(default = "default_air_hold_window")]
    pub air_hold: JudgeWindowMs,
    #[serde(default = "default_air_crush_window")]
    pub air_crush: JudgeWindowMs,
    pub mine: JudgeWindowMs,
    pub audio_offset_ms: f64,
    pub judge_offset_ms: f64,
    pub lane_tolerance_half_units: i32,
    pub skill_gauge_mode: String,
}

impl Default for JudgeConfig {
    fn default() -> Self {
        // Authentic CHUNITHM X-VERSE (v2.50) `JudgeTiming.ini` 60Hz-derived millisecond defaults.
        let keep = JudgeWindowMs {
            justice_critical: 3.0 * FRAME_MS_60, // 50.0 ms
            justice: 6.0 * FRAME_MS_60,          // 100.0 ms
            attack: 9.0 * FRAME_MS_60,           // 150.0 ms
            miss: 9.0 * FRAME_MS_60,             // 150.0 ms
        };
        let air_sym = JudgeWindowMs {
            justice_critical: 6.0 * FRAME_MS_60,  // 100.0 ms
            justice: 11.0 * FRAME_MS_60,          // 183.333333 ms
            attack: 16.0 * FRAME_MS_60,           // 266.666667 ms
            miss: 16.0 * FRAME_MS_60,             // 266.666667 ms
        };
        Self {
            tap: JudgeWindowMs::default(),
            ex_tap: JudgeWindowMs {
                // [EXT.EASY]: ±6.0F @ 60Hz = ±100.0 ms, JCR or MISS only.
                justice_critical: 6.0 * FRAME_MS_60, // 100.0 ms
                justice: 6.0 * FRAME_MS_60,
                attack: 6.0 * FRAME_MS_60,
                miss: 6.0 * FRAME_MS_60,
            },
            flick: JudgeWindowMs {
                // [FLICK.SLASH]: JCR ±5F (83.333ms), JUS/MIS ±10F (166.667ms).
                justice_critical: 5.0 * FRAME_MS_60, // 83.333333 ms
                justice: 10.0 * FRAME_MS_60,         // 166.666667 ms
                attack: 10.0 * FRAME_MS_60,          // 166.666667 ms
                miss: 10.0 * FRAME_MS_60,            // 166.666667 ms
            },
            hold: keep.clone(),
            slide: keep,
            air: air_sym.clone(),
            air_action: air_sym,
            air_hold: default_air_hold_window(),
            air_crush: default_air_crush_window(),
            mine: JudgeWindowMs {
                // [MINE]: IN = -2.1F (-35.0ms) stored in early fields, OUT = +1.0F (+16.667ms) in `miss`.
                justice_critical: 2.1 * FRAME_MS_60, // 35.0 ms (early IN bound)
                justice: 2.1 * FRAME_MS_60,          // 35.0 ms
                attack: 2.1 * FRAME_MS_60,           // 35.0 ms
                miss: 1.0 * FRAME_MS_60,             // 16.666667 ms (late OUT bound)
            },
            audio_offset_ms: 0.0,
            judge_offset_ms: 0.0,
            lane_tolerance_half_units: 0,
            skill_gauge_mode: "normal".to_string(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JudgeEvent {
    pub note_id: u32,
    pub kind: NoteKind,
    pub grade: JudgeGrade,
    pub delta_ms: f64,
    pub is_fast: bool,
    pub is_late: bool,
    pub lane: i32,
    pub width: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SessionStepOutput {
    pub now_ms: f64,
    pub score: u32,
    pub combo: u32,
    pub max_combo: u32,
    pub gauge_value: f64,
    pub is_cleared: bool,
    pub is_finished: bool,
    pub events: Vec<JudgeEvent>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SessionResult {
    pub music_id: i32,
    pub diff_idx: i32,
    pub constant: f64,
    pub score: u32,
    pub max_combo: u32,
    pub total_notes: u32,
    pub justice_critical: u32,
    pub justice: u32,
    pub attack: u32,
    pub miss: u32,
    pub fast_count: u32,
    pub late_count: u32,
    pub gauge_value: f64,
    pub is_cleared: bool,
    pub is_full_combo: bool,
    pub is_all_justice: bool,
    pub rank: String,
    pub single_rating: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SegatoolsProfile {
    pub ini_path: String,
    pub default_server: String,
    pub aime_host: String,
    pub aime_port: u16,
    pub keychip_id: String,
    pub subnet: String,
    pub felica_access_code: Option<String>,
    pub offline_db_path: Option<String>,
    pub network_codec_path: Option<String>,
    #[serde(default)]
    pub raw_sections: BTreeMap<String, BTreeMap<String, String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PackUpgradeReport {
    pub src_path: String,
    pub dst_pack_dir: String,
    pub previous_version: Option<DataVersion>,
    pub new_version: DataVersion,
    pub added_files: usize,
    pub updated_files: usize,
    pub unchanged_files: usize,
    pub music_count: usize,
    pub preserved_user_records: usize,
    pub pack_manifest_path: String,
}
