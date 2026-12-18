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

fn default_scroll_speed() -> f64 {
    1.0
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
    /// Visual speed-layer group (`0` = main highway `SFL`/`STP`/`SLP ... 0`, `>= 1` = `SLP ... <group>`).
    #[serde(default)]
    pub hi_speed_group: i32,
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
    #[serde(default)]
    pub hi_speed_group: i32,
    #[serde(default = "default_scroll_speed")]
    pub scroll_speed: f64,
}

/// Authentic `chusanApp.exe` `ProgJudge` tick record (`0x011f1a70`).
///
/// `kind` encoding matches `chusanApp.exe`:
/// - `0`: Hold/HeavenHold interior tick
/// - `1`: Hold/HeavenHold end tick
/// - `2`: Slide interior tick
/// - `3`: Slide joint (`SLD`/`SXD`) tick
/// - `4`: Slide end tick
/// - `5`: AirHold/AirSlide interior body tick
/// - `6`: AirHold/AirSlide segment end control point (`is_judge = false`, resets `KeepChecker`)
/// - `7`: AirHold/AirSlide final end control point (`is_judge = false`, resets `KeepChecker`)
/// - `8`: AirLadder (`ALD`) tick
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize, Default)]
pub struct ProgJudgeTick {
    pub abs_tick: i64,
    pub time_ms: f64,
    pub kind: u8,
    pub is_judge: bool,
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
    /// Visual hi-speed group assigned by `SLA` (`0` = default main highway).
    #[serde(default)]
    pub hi_speed_group: i32,
    /// Per-note Donkama (`DCM`/`DCS`) visual scroll speed multiplier (`1.0` = normal).
    #[serde(default = "default_scroll_speed")]
    pub scroll_speed: f64,
    /// `true` for `HHD`/`HHX` HeavenHold notes (reuses `NoteKind::Hold`).
    #[serde(default)]
    pub is_heaven_hold: bool,
    /// `true` for `ASD`/`ASC` AirSlide notes (reuses `NoteKind::AirHold`).
    #[serde(default)]
    pub is_air_slide: bool,
    /// `true` for `ASO` AirSolid decorative notes (reuses `NoteKind::AirCrush`, 0 judge units).
    #[serde(default)]
    pub is_air_solid: bool,
    /// Authentic `ProgJudge` ticks including `is_judge = false` reset control ticks.
    #[serde(default)]
    pub prog_judge_ticks: Vec<ProgJudgeTick>,
    /// `true` for `AHD` or `ASD` ending segment with an `AirAction`; `false` for `AHX`/`ASC`.
    #[serde(default)]
    pub has_end_action: bool,
    /// Ground parent `NoteKind` for attached `Air*`/`AirHold`/`AirSlide` notes (`AIR.TAP*`/`KEEP*`/`FLICK*`).
    #[serde(default)]
    pub air_parent_kind: Option<NoteKind>,
    /// `.c2s` group ID for `SLD`/`SLC`/`SXD`/`SXC` and `HHD`/`HHX` chains.
    #[serde(default)]
    pub slide_group: i32,
}

impl Default for NoteEvent {
    fn default() -> Self {
        Self {
            id: 0,
            kind: NoteKind::Tap,
            measure: 0,
            tick: 0,
            abs_tick: 0,
            time_ms: 0.0,
            end_abs_tick: 0,
            end_time_ms: 0.0,
            lane: 0,
            width: 1,
            height: 0.0,
            raw_opcode: String::new(),
            judge_ticks_ms: Vec::new(),
            path: Vec::new(),
            parent_id: None,
            hi_speed_group: 0,
            scroll_speed: 1.0,
            is_heaven_hold: false,
            is_air_slide: false,
            is_air_solid: false,
            prog_judge_ticks: Vec::new(),
            has_end_action: false,
            air_parent_kind: None,
            slide_group: 0,
        }
    }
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
    /// Mirrors `meta.tutorial` for direct tutorial-chart checks (`SFL == 0` tick suppression).
    #[serde(default)]
    pub is_tutorial: bool,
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

fn default_true() -> bool {
    true
}

/// 14-field ground tap / ex-tap / flick / mine-cut timing table in 60Hz float frames
/// (`chusanApp.exe` `JudgeTimingManager +0x580..+0x707`, stride `0x38`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct TapWindowParam {
    pub cut: bool,
    pub minimalize: bool,
    pub fast_mis: f64,
    pub fast_atk: f64,
    pub fast_jus: f64,
    pub fast_jcr: f64,
    pub fast_jhv: f64,
    pub fast_fix: f64,
    pub late_fix: f64,
    pub late_jhv: f64,
    pub late_jcr: f64,
    pub late_jus: f64,
    pub late_atk: f64,
    pub late_mis: f64,
}

/// `[KEEP]` ground sustain timing parameters in 60Hz float frames (`JTM +0x708..+0x71c`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct KeepTimingParam {
    pub offset: f64,
    pub se_offset: f64,
    pub keep_jhv: f64,
    pub keep_jcr: f64,
    pub keep_jus: f64,
    pub keep_atk: f64,
}

/// `[MINE]` (1st INI block) damage note integrator parameters in 60Hz float frames (`JTM +0x720..+0x72c`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct MineTimingParam {
    pub offset: f64,
    #[serde(alias = "in")]
    pub in_frame: f64,
    #[serde(alias = "out")]
    pub out_frame: f64,
    #[serde(alias = "ng")]
    pub ng_frame: f64,
}

/// `[SLIDE.01..16]` per-width slide pre-calc parameters in 60Hz float frames (`JTM +0x730..+0x86f`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct SlideWidthParam {
    pub width: f64,
    pub trig_fast: f64,
    pub area_fast: f64,
    pub area_late: f64,
    pub trig_late: f64,
}

/// `[FLICK.01..16]` per-width flick scan width and minimum centroid travel (`JTM +0xa78..+0xaf7`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct FlickWidthParam {
    pub width: i32,
    pub width_move: f64,
}

/// `[AIR]` global IR sensor parameters (`JTM +0x870..+0x878`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct AirSensorParam {
    pub offset: f64,
    /// Stuck-beam detection window in 60Hz frames (`15`; doubled to `30` at 120Hz).
    pub dis_log: u32,
    /// Stuck-beam threshold in 60Hz frames (`14`; scaled to `raw * 2 + 1 = 29` at 120Hz).
    pub dis_limit: u32,
}

/// `[AIRHOLD]` air sustain timing & height range parameters (`JTM +0x87c..+0x894`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct AirHoldTimingParam {
    pub offset: f64,
    pub height_up: i32,
    pub height_down: i32,
    pub keep_jhv: f64,
    pub keep_jcr: f64,
    pub keep_jus: f64,
    pub keep_atk: f64,
}

/// `[AIR.*]` (`KEEPUP/DOWN`, `TAPUP/DOWN`, `FLICKUP/DOWN`, `ACTION`, `LADDER`) parameters (`JTM +0x898..+0xa77`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct AirCategoryParam {
    pub offset: f64,
    /// Input motion history frame count in 60Hz frames (`6`; doubled to `12` at 120Hz). NOT a timing window!
    pub log: u32,
    pub height_abs: i32,
    pub height_up: i32,
    pub height_down: i32,
    pub fast_mis: f64,
    pub fast_atk: f64,
    pub fast_jus: f64,
    pub fast_jcr: f64,
    pub fast_jhv: f64,
    pub late_jhv: f64,
    pub late_jcr: f64,
    pub late_jus: f64,
    pub late_atk: f64,
    pub late_mis: f64,
}

/// `[OFFSET]` active offset fields in 60Hz float frames (`JTM +0xaf8..+0xb04`).
///
/// NOTE: `[OFFSET].JUDGE (+0xb08)` is a 100% dead field in `chusanApp.exe` and is intentionally excluded.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct OffsetTimingParam {
    pub music: f64,
    pub draw: f64,
    pub answer: f64,
    pub autoplay: f64,
}

/// Complete 351-field authentic `JudgeTiming.ini` table stored natively in 60Hz float frames,
/// matching `chusanApp.exe` `JudgeTimingManager` (`+0x580..+0xb04`, excluding dead `[OFFSET].JUDGE`).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NativeJudgeTiming {
    pub tap_easy: TapWindowParam,
    pub tap_hard: TapWindowParam,
    pub ext_easy: TapWindowParam,
    pub ext_hard: TapWindowParam,
    pub flick_tap: TapWindowParam,
    pub flick_slash: TapWindowParam,
    /// 2nd `[MINE]` INI section (`CUT=0, MINIMALIZE=0`, all bounds `0.0`).
    pub mine_tap: TapWindowParam,
    pub keep: KeepTimingParam,
    /// 1st `[MINE]` INI section (`OFFSET/IN/OUT/NG`).
    pub mine: MineTimingParam,
    /// Indexed by `width - 1` (`0` = `SLIDE.01`, `15` = `SLIDE.16`).
    pub slide_widths: [SlideWidthParam; 16],
    pub air: AirSensorParam,
    pub air_hold: AirHoldTimingParam,
    /// Indexed by `air_cat`:
    /// `0=KEEPUP, 1=KEEPDOWN, 2=TAPUP, 3=TAPDOWN, 4=FLICKUP, 5=FLICKDOWN, 6=ACTION, 7=LADDER`.
    pub air_categories: [AirCategoryParam; 8],
    /// Indexed by `width - 1` (`0` = `FLICK.01`, `15` = `FLICK.16`).
    pub flick_widths: [FlickWidthParam; 16],
    pub offset: OffsetTimingParam,
}

impl NativeJudgeTiming {
    /// Authentic `chusanApp.exe` (`0x00b703f0`, `0x00b43596`, `0x00c3ca6a`) difficulty split:
    /// `diff_idx < 2 || is_custom` -> `EASY (±6F)`; `EXPERT(2)/MASTER(3)/ULTIMA(4)/WE(5)` -> `HARD (±5F)`.
    #[inline]
    pub fn is_hard_difficulty(diff_idx: u8, is_custom: bool) -> bool {
        diff_idx >= 2 && !is_custom
    }

    #[inline]
    pub fn tap_window(&self, diff_idx: u8, is_custom: bool) -> &TapWindowParam {
        if Self::is_hard_difficulty(diff_idx, is_custom) {
            &self.tap_hard
        } else {
            &self.tap_easy
        }
    }

    #[inline]
    pub fn ext_window(&self, diff_idx: u8, is_custom: bool) -> &TapWindowParam {
        if Self::is_hard_difficulty(diff_idx, is_custom) {
            &self.ext_hard
        } else {
            &self.ext_easy
        }
    }

    #[inline]
    pub fn slide_for_width(&self, width: i32) -> &SlideWidthParam {
        &self.slide_widths[(width.clamp(1, 16) - 1) as usize]
    }

    #[inline]
    pub fn flick_for_width(&self, width: i32) -> &FlickWidthParam {
        &self.flick_widths[(width.clamp(1, 16) - 1) as usize]
    }

    #[inline]
    pub fn air_category(&self, cat: usize) -> &AirCategoryParam {
        &self.air_categories[cat.min(7)]
    }
}

impl Default for NativeJudgeTiming {
    fn default() -> Self {
        let slide_widths = [
            SlideWidthParam { width: 1.9, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 2.9, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 3.9, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 4.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 5.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 6.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 7.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 8.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 9.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 10.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 11.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 12.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 13.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 14.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 15.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
            SlideWidthParam { width: 16.0, trig_fast: -9.0, area_fast: -3.0, area_late: 3.0, trig_late: 9.0 },
        ];
        let flick_widths = [
            FlickWidthParam { width: 3, width_move: 0.5 },
            FlickWidthParam { width: 4, width_move: 0.625 },
            FlickWidthParam { width: 5, width_move: 0.7 },
            FlickWidthParam { width: 6, width_move: 1.0 },
            FlickWidthParam { width: 7, width_move: 1.0 },
            FlickWidthParam { width: 8, width_move: 1.0 },
            FlickWidthParam { width: 9, width_move: 1.0 },
            FlickWidthParam { width: 10, width_move: 1.5 },
            FlickWidthParam { width: 11, width_move: 1.5 },
            FlickWidthParam { width: 12, width_move: 1.5 },
            FlickWidthParam { width: 13, width_move: 1.5 },
            FlickWidthParam { width: 14, width_move: 1.5 },
            FlickWidthParam { width: 15, width_move: 1.5 },
            FlickWidthParam { width: 16, width_move: 1.5 },
            FlickWidthParam { width: 17, width_move: 1.5 },
            FlickWidthParam { width: 16, width_move: 1.5 },
        ];
        let air_categories = [
            // 0: [AIR.KEEPUP]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -10.0, fast_atk: -10.0, fast_jus: -5.0, fast_jcr: 0.0, fast_jhv: 0.0,
                late_jhv: 9.0, late_jcr: 9.0, late_jus: 14.0, late_atk: 19.0, late_mis: 19.0,
            },
            // 1: [AIR.KEEPDOWN]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -16.0, fast_atk: -16.0, fast_jus: -11.0, fast_jcr: -6.0, fast_jhv: -6.0,
                late_jhv: 6.0, late_jcr: 6.0, late_jus: 11.0, late_atk: 16.0, late_mis: 16.0,
            },
            // 2: [AIR.TAPUP]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -10.0, fast_atk: -10.0, fast_jus: -5.0, fast_jcr: 0.0, fast_jhv: 0.0,
                late_jhv: 9.0, late_jcr: 9.0, late_jus: 14.0, late_atk: 19.0, late_mis: 19.0,
            },
            // 3: [AIR.TAPDOWN]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -16.0, fast_atk: -16.0, fast_jus: -11.0, fast_jcr: -6.0, fast_jhv: -6.0,
                late_jhv: 6.0, late_jcr: 6.0, late_jus: 11.0, late_atk: 16.0, late_mis: 16.0,
            },
            // 4: [AIR.FLICKUP]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -10.0, fast_atk: -10.0, fast_jus: -5.0, fast_jcr: 0.0, fast_jhv: 0.0,
                late_jhv: 12.0, late_jcr: 12.0, late_jus: 17.0, late_atk: 22.0, late_mis: 22.0,
            },
            // 5: [AIR.FLICKDOWN]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -16.0, fast_atk: -16.0, fast_jus: -11.0, fast_jcr: -6.0, fast_jhv: -6.0,
                late_jhv: 9.0, late_jcr: 9.0, late_jus: 14.0, late_atk: 19.0, late_mis: 19.0,
            },
            // 6: [AIR.ACTION]
            AirCategoryParam {
                offset: 0.0, log: 6, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -16.0, fast_atk: -16.0, fast_jus: -11.0, fast_jcr: -6.0, fast_jhv: -6.0,
                late_jhv: 6.0, late_jcr: 6.0, late_jus: 11.0, late_atk: 16.0, late_mis: 16.0,
            },
            // 7: [AIR.LADDER] (runtime maps to mode 6 motion detection)
            AirCategoryParam {
                offset: 0.0, log: 1, height_abs: 25, height_up: 999, height_down: 999,
                fast_mis: -16.0, fast_atk: -16.0, fast_jus: -16.0, fast_jcr: -16.0, fast_jhv: -16.0,
                late_jhv: 16.0, late_jcr: 16.0, late_jus: 16.0, late_atk: 16.0, late_mis: 16.0,
            },
        ];

        Self {
            tap_easy: TapWindowParam {
                cut: true, minimalize: true,
                fast_mis: -6.0, fast_atk: -6.0, fast_jus: -4.0, fast_jcr: -2.0, fast_jhv: -1.0, fast_fix: -2.0,
                late_fix: 2.0, late_jhv: 1.0, late_jcr: 2.0, late_jus: 4.0, late_atk: 6.0, late_mis: 6.0,
            },
            tap_hard: TapWindowParam {
                cut: true, minimalize: true,
                fast_mis: -5.0, fast_atk: -5.0, fast_jus: -4.0, fast_jcr: -2.0, fast_jhv: -1.0, fast_fix: -2.0,
                late_fix: 2.0, late_jhv: 1.0, late_jcr: 2.0, late_jus: 4.0, late_atk: 5.0, late_mis: 5.0,
            },
            ext_easy: TapWindowParam {
                cut: true, minimalize: false,
                fast_mis: -6.0, fast_atk: -6.0, fast_jus: -6.0, fast_jcr: -6.0, fast_jhv: -6.0, fast_fix: -2.0,
                late_fix: 2.0, late_jhv: 6.0, late_jcr: 6.0, late_jus: 6.0, late_atk: 6.0, late_mis: 6.0,
            },
            ext_hard: TapWindowParam {
                cut: true, minimalize: false,
                fast_mis: -5.0, fast_atk: -5.0, fast_jus: -5.0, fast_jcr: -5.0, fast_jhv: -5.0, fast_fix: -2.0,
                late_fix: 2.0, late_jhv: 5.0, late_jcr: 5.0, late_jus: 5.0, late_atk: 5.0, late_mis: 5.0,
            },
            flick_tap: TapWindowParam {
                cut: true, minimalize: true,
                fast_mis: -5.0, fast_atk: -5.0, fast_jus: -5.0, fast_jcr: -2.0, fast_jhv: -2.0, fast_fix: -2.0,
                late_fix: 2.0, late_jhv: 2.0, late_jcr: 2.0, late_jus: 5.0, late_atk: 5.0, late_mis: 5.0,
            },
            flick_slash: TapWindowParam {
                cut: false, minimalize: false,
                fast_mis: -10.0, fast_atk: -10.0, fast_jus: -10.0, fast_jcr: -5.0, fast_jhv: -5.0, fast_fix: -999.0,
                late_fix: 999.0, late_jhv: 5.0, late_jcr: 5.0, late_jus: 10.0, late_atk: 10.0, late_mis: 10.0,
            },
            mine_tap: TapWindowParam {
                cut: false, minimalize: false,
                fast_mis: 0.0, fast_atk: 0.0, fast_jus: 0.0, fast_jcr: 0.0, fast_jhv: 0.0, fast_fix: 0.0,
                late_fix: 0.0, late_jhv: 0.0, late_jcr: 0.0, late_jus: 0.0, late_atk: 0.0, late_mis: 0.0,
            },
            keep: KeepTimingParam {
                offset: -0.5,
                se_offset: -2.0,
                keep_jhv: 3.0,
                keep_jcr: 3.0,
                keep_jus: 6.0,
                keep_atk: 9.0,
            },
            mine: MineTimingParam {
                offset: 0.00001,
                in_frame: -2.1,
                out_frame: 1.0,
                ng_frame: 2.1,
            },
            slide_widths,
            air: AirSensorParam {
                offset: 0.0,
                dis_log: 15,
                dis_limit: 14,
            },
            air_hold: AirHoldTimingParam {
                offset: -0.5,
                height_up: 205,
                height_down: 75,
                keep_jhv: 12.0,
                keep_jcr: 12.0,
                keep_jus: 24.0,
                keep_atk: 36.0,
            },
            air_categories,
            flick_widths,
            offset: OffsetTimingParam {
                music: 0.0,
                draw: 0.0,
                answer: -1.0,
                autoplay: -0.5,
            },
        }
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
    /// Legacy audio offset (ms); mapped as fallback for `play_timing_offset_ms` (Timing A) when `play_timing_offset_ms == 0.0`.
    pub audio_offset_ms: f64,
    /// Legacy judge offset (ms); mapped as fallback for `judge_timing_offset_ms` (Timing B) when `judge_timing_offset_ms == 0.0`.
    pub judge_offset_ms: f64,
    pub lane_tolerance_half_units: i32,
    pub skill_gauge_mode: String,
    /// Difficulty index (`0=BAS, 1=ADV, 2=EXP, 3=MAS, 4=ULT, 5=WE`). `diff_idx >= 2 && !is_custom` selects `HARD (±5F)`.
    #[serde(default)]
    pub diff_idx: u8,
    /// `MusicCustom != 0` forces `EASY (±6F)` timing profile regardless of `diff_idx`.
    #[serde(default)]
    pub is_custom: bool,
    /// Optional plaintext `JudgeTiming*.ini` override (e.g., course `JudgeTimingLv1..3.ini` / `JudgeTimingAir.ini`).
    #[serde(default)]
    pub ini_override_text: Option<String>,
    /// Authentic **Timing A** (`PlayTimingOffset`, ms): shifts visual + all judgement + Answer Sound (`curFrame = raw + OFFSET.MUSIC - TimingA`).
    #[serde(default)]
    pub play_timing_offset_ms: f64,
    /// Authentic **Timing B** (`JudgeTimingOffset`, ms): shifts judgement windows & AutoPlay only (`delta_eff = delta - TimingB`), leaving visuals/Answer untouched.
    #[serde(default)]
    pub judge_timing_offset_ms: f64,
    /// Built-in authentic AutoPlay (`delta >= [OFFSET].AUTOPLAY (-0.5F) + TimingB`).
    #[serde(default)]
    pub auto_play: bool,
    /// 120Hz cadence flag (`true` = `0.5F` step & 2x Air `DIS_LOG/DIS_LIMIT/LOG` scaling; `false` = 60Hz `1.0F` step).
    #[serde(default = "default_true")]
    pub is_120hz: bool,
    /// Complete 351-field native 60Hz-frame `JudgeTiming.ini` table (defaults to stock arcade `JudgeTiming.ini`).
    #[serde(default)]
    pub native_timing: NativeJudgeTiming,
}

impl JudgeConfig {
    /// Effective Timing A offset in ms (prefers explicit `play_timing_offset_ms`, falls back to legacy `audio_offset_ms`).
    #[inline]
    pub fn effective_play_timing_offset_ms(&self) -> f64 {
        if self.play_timing_offset_ms != 0.0 {
            self.play_timing_offset_ms
        } else {
            self.audio_offset_ms
        }
    }

    /// Effective Timing B offset in ms (prefers explicit `judge_timing_offset_ms`, falls back to legacy `judge_offset_ms`).
    #[inline]
    pub fn effective_judge_timing_offset_ms(&self) -> f64 {
        if self.judge_timing_offset_ms != 0.0 {
            self.judge_timing_offset_ms
        } else {
            self.judge_offset_ms
        }
    }

    /// Returns `true` when this session uses `[TAP.HARD]` / `[EXT.HARD]` (`±5.0F`).
    #[inline]
    pub fn uses_hard_profile(&self) -> bool {
        NativeJudgeTiming::is_hard_difficulty(self.diff_idx, self.is_custom)
    }
}

impl Default for JudgeConfig {
    fn default() -> Self {
        // Authentic CHUNITHM arcade `JudgeTiming.ini` 60Hz-derived millisecond defaults.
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
                // [EXT.EASY]: ±6.0F @ 60Hz = ±100.0 ms, JCR/JHV or MISS only.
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
            diff_idx: 0,
            is_custom: false,
            ini_override_text: None,
            play_timing_offset_ms: 0.0,
            judge_timing_offset_ms: 0.0,
            auto_play: false,
            is_120hz: true,
            native_timing: NativeJudgeTiming::default(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct JudgeEvent {
    pub note_id: u32,
    pub kind: NoteKind,
    pub grade: JudgeGrade,
    pub delta_ms: f64,
    /// HUD FAST indicator (`false` for `JHV` / `is_heaven == true` and `Miss`).
    #[serde(default)]
    pub is_fast: bool,
    /// HUD LATE indicator (`false` for `JHV` / `is_heaven == true` and `Miss`).
    #[serde(default)]
    pub is_late: bool,
    pub lane: i32,
    pub width: i32,
    /// `true` when authentic 5-tier judgement is `JHV (4)` (`grade` remains `JudgeGrade::JusticeCritical`, `is_fast/is_late` forced `false`).
    #[serde(default)]
    pub is_heaven: bool,
    /// `chusanApp.exe` `ScoreCategory` (`0..=4`): `0=Tap/ExTap/Mine/HoldHead/SlideHead/HeavenHoldHead`, `1=HoldBody`, `2=SlideBody`, `3=Air*`, `4=Flick`.
    #[serde(default)]
    pub score_category: u8,
    /// Audio/popup stage: `0`=normal commit, `1`=Flick Stage 1 touch-down pre-play Tap SE `0` (no popup/score commit), `2`=Flick Stage 2 slash commit (Slash SE `6`).
    #[serde(default)]
    pub sfx_stage: u8,
    /// Per-note tick/stage sequence index for SFX and popup deduplication.
    #[serde(default)]
    pub tick_seq: u32,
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
    /// Sustain note IDs (`Hold`/`HeavenHold`/`Slide`/`AirHold`/`AirSlide`) currently lit (`KeepChecker::update() == 0`).
    #[serde(default)]
    pub lit_sustain_note_ids: Vec<u32>,
    /// Note IDs whose lifecycle completed (`state == 2`) on this step.
    #[serde(default)]
    pub completed_note_ids: Vec<u32>,
    /// Current consecutive `JHV` (`JusticeHeaven`) combo streak (`ScoreCalc +0x30c`).
    #[serde(default)]
    pub heaven_combo: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SessionResult {
    pub music_id: i32,
    pub diff_idx: i32,
    pub constant: f64,
    pub score: u32,
    pub max_combo: u32,
    pub total_notes: u32,
    /// Combined `JCR + JHV` count for backward-compatible 4-tier score/UI consumers.
    pub justice_critical: u32,
    pub justice: u32,
    pub attack: u32,
    pub miss: u32,
    /// Result-screen FAST count: strictly counts **`Cat 0` only** (`Tap`/`ExTap`/`Mine`/`HoldHead`/`SlideHead`/`HeavenHoldHead`, `cat_mask = 0x01`), excluding `Flick (Cat 4)` and all `Air* (Cat 3)`.
    pub fast_count: u32,
    /// Result-screen LATE count: strictly counts **`Cat 0` only** (`Tap`/`ExTap`/`Mine`/`HoldHead`/`SlideHead`/`HeavenHoldHead`, `cat_mask = 0x01`), excluding `Flick (Cat 4)` and all `Air* (Cat 3)`.
    pub late_count: u32,
    pub gauge_value: f64,
    pub is_cleared: bool,
    pub is_full_combo: bool,
    pub is_all_justice: bool,
    pub rank: String,
    pub single_rating: f64,
    /// Authentic 5th-tier `JHV` (`JusticeHeaven`) count (subset of `justice_critical`).
    #[serde(default)]
    pub justice_heaven: u32,
    /// Authentic `JHV` combo streak (`ScoreCalc +0x30c`).
    #[serde(default)]
    pub heaven_combo: u32,
    /// `true` iff `total_notes > 0 && all_judged && miss == 0 && attack == 0 && justice == 0` (1,010,000 AJC).
    #[serde(default)]
    pub is_all_justice_critical: bool,
    /// Authentic 7-bar result distribution strictly for `Cat 0` (`ScoreCalc +0x5c`):
    /// `[fast_atk, fast_jus, fast_jcr, jhv, late_jcr, late_jus, late_atk]`.
    #[serde(default)]
    pub cat0_judge_detail: [u32; 7],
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
