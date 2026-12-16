//! Authentic 941-entry `chu.h` + `A000/systemVoice/` semantic audio catalog and
//! preview timestamp metadata probing.

use crate::sfx::{
    cached_archive_subsong_index, ArchiveSubsongEntry, SfxCategory, SfxCueEntry, SfxCueMap,
    SfxFallbackKind,
};
use crate::AudioPipeline;
use chuni_types::{ChuniError, ChuniResult};
use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Canonical semantic audio slots required for authentic arcade BGM, UI/Gate SFX,
/// System/Result/Countdown Voices, and Gameplay Hit SFX.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SemanticAudioSlot {
    // --- System BGM ---
    BgmTitle,
    BgmAdvertise,
    BgmSelectLoop,
    BgmSelectLoopNoMelody,
    BgmResult,
    BgmTotalResult,

    // --- UI / Gate / Navigation SFX ---
    SeGateOpen,
    SeGateClose,
    SeTransition,
    SeScroll,
    SeCursor,
    SeDiffChange,
    SeDiffDown,
    SeConfirm,
    SeStart,
    SeCancel,
    SeCountTick,
    SeResultFanfare,
    SeResultFullCombo,
    SeResultRankUp,

    // --- Countdown / Title / Result Voices ---
    VoiceTitleCall,
    VoiceCountdown3,
    VoiceCountdown2,
    VoiceCountdown1,
    VoiceCountdownGo,
    VoiceClear,
    VoiceFullCombo,
    VoiceAllJustice,
    VoiceNewRecord,
    VoiceSeeYou,

    // --- Core Gameplay Hit SFX ---
    SeTap,
    SeExTap,
    SeFlick,
    SeAir,
    SeSlide,
    SeHold,
    SeDamage,
    SeClick,
}

impl SemanticAudioSlot {
    /// Complete ordered list of all authentic semantic audio slots.
    pub const ALL: &'static [SemanticAudioSlot] = &[
        Self::BgmTitle,
        Self::BgmAdvertise,
        Self::BgmSelectLoop,
        Self::BgmSelectLoopNoMelody,
        Self::BgmResult,
        Self::BgmTotalResult,
        Self::SeGateOpen,
        Self::SeGateClose,
        Self::SeTransition,
        Self::SeScroll,
        Self::SeCursor,
        Self::SeDiffChange,
        Self::SeDiffDown,
        Self::SeConfirm,
        Self::SeStart,
        Self::SeCancel,
        Self::SeCountTick,
        Self::SeResultFanfare,
        Self::SeResultFullCombo,
        Self::SeResultRankUp,
        Self::VoiceTitleCall,
        Self::VoiceCountdown3,
        Self::VoiceCountdown2,
        Self::VoiceCountdown1,
        Self::VoiceCountdownGo,
        Self::VoiceClear,
        Self::VoiceFullCombo,
        Self::VoiceAllJustice,
        Self::VoiceNewRecord,
        Self::VoiceSeeYou,
        Self::SeTap,
        Self::SeExTap,
        Self::SeFlick,
        Self::SeAir,
        Self::SeSlide,
        Self::SeHold,
        Self::SeDamage,
        Self::SeClick,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            Self::BgmTitle => "bgm_title",
            Self::BgmAdvertise => "bgm_advertise",
            Self::BgmSelectLoop => "bgm_select_loop",
            Self::BgmSelectLoopNoMelody => "bgm_select_loop_nomelody",
            Self::BgmResult => "bgm_result",
            Self::BgmTotalResult => "bgm_total_result",
            Self::SeGateOpen => "se_gate_open",
            Self::SeGateClose => "se_gate_close",
            Self::SeTransition => "se_transition",
            Self::SeScroll => "se_scroll",
            Self::SeCursor => "se_cursor",
            Self::SeDiffChange => "se_diff_change",
            Self::SeDiffDown => "se_diff_down",
            Self::SeConfirm => "se_confirm",
            Self::SeStart => "se_start",
            Self::SeCancel => "se_cancel",
            Self::SeCountTick => "se_count_tick",
            Self::SeResultFanfare => "se_result_fanfare",
            Self::SeResultFullCombo => "se_result_full_combo",
            Self::SeResultRankUp => "se_result_rank_up",
            Self::VoiceTitleCall => "voice_title_call",
            Self::VoiceCountdown3 => "voice_countdown_3",
            Self::VoiceCountdown2 => "voice_countdown_2",
            Self::VoiceCountdown1 => "voice_countdown_1",
            Self::VoiceCountdownGo => "voice_countdown_go",
            Self::VoiceClear => "voice_clear",
            Self::VoiceFullCombo => "voice_full_combo",
            Self::VoiceAllJustice => "voice_all_justice",
            Self::VoiceNewRecord => "voice_new_record",
            Self::VoiceSeeYou => "voice_see_you",
            Self::SeTap => "se_tap",
            Self::SeExTap => "se_extap",
            Self::SeFlick => "se_flick",
            Self::SeAir => "se_air",
            Self::SeSlide => "se_slide",
            Self::SeHold => "se_hold",
            Self::SeDamage => "se_damage",
            Self::SeClick => "se_click",
        }
    }

    pub fn from_key(key: &str) -> Option<Self> {
        let k = key.trim().to_ascii_lowercase();
        Self::ALL.iter().copied().find(|s| s.as_str() == k)
    }

    pub fn category(self) -> SfxCategory {
        match self {
            Self::BgmTitle
            | Self::BgmAdvertise
            | Self::BgmSelectLoop
            | Self::BgmSelectLoopNoMelody
            | Self::BgmResult
            | Self::BgmTotalResult => SfxCategory::Bgm,

            Self::SeGateOpen
            | Self::SeGateClose
            | Self::SeTransition
            | Self::SeScroll
            | Self::SeCursor
            | Self::SeDiffChange
            | Self::SeDiffDown
            | Self::SeConfirm
            | Self::SeStart
            | Self::SeCancel
            | Self::SeCountTick
            | Self::SeResultFanfare
            | Self::SeResultFullCombo
            | Self::SeResultRankUp => SfxCategory::SystemUi,

            Self::VoiceTitleCall
            | Self::VoiceCountdown3
            | Self::VoiceCountdown2
            | Self::VoiceCountdown1
            | Self::VoiceCountdownGo
            | Self::VoiceClear
            | Self::VoiceFullCombo
            | Self::VoiceAllJustice
            | Self::VoiceNewRecord
            | Self::VoiceSeeYou => SfxCategory::Voice,

            Self::SeTap | Self::SeDamage | Self::SeClick => SfxCategory::Tap,
            Self::SeExTap => SfxCategory::ExTap,
            Self::SeFlick => SfxCategory::Flick,
            Self::SeAir => SfxCategory::Air,
            Self::SeSlide => SfxCategory::Slide,
            Self::SeHold => SfxCategory::Hold,
        }
    }

    pub fn fallback_kind(self) -> SfxFallbackKind {
        match self {
            Self::SeTap => SfxFallbackKind::Tap,
            Self::SeExTap => SfxFallbackKind::ExTap,
            Self::SeFlick => SfxFallbackKind::Flick,
            Self::SeAir => SfxFallbackKind::Air,
            Self::SeSlide => SfxFallbackKind::Slide,
            Self::SeHold => SfxFallbackKind::Hold,
            Self::SeDamage => SfxFallbackKind::Miss,
            Self::SeClick => SfxFallbackKind::Answer,
            _ => SfxFallbackKind::Ui,
        }
    }

    /// Ordered preference list of `chu.h` `#define` macro names for this semantic slot.
    pub fn candidate_macros(self) -> &'static [&'static str] {
        match self {
            Self::BgmTitle => &["CRI_CHU_BGM_ENTRY_11_MATE", "CRI_CHU_BGM_ENTRY"],
            Self::BgmAdvertise => &["CRI_CHU_BGM_ADV", "CRI_CHU_BGM_ENTRY"],
            Self::BgmSelectLoop => &[
                "CRI_CHU_BGM_MATE_GENERAL",
                "CRI_CHU_BGM_LVRS_SELECT",
                "CRI_CHU_BGM_ENTRY",
            ],
            Self::BgmSelectLoopNoMelody => &[
                "CRI_CHU_BGM_MATE_GENERAL_NOMELODY",
                "CRI_CHU_BGM_MATE_GENERAL",
            ],
            Self::BgmResult => &["CRI_CHU_BGM_RESULT", "CRI_CHU_BGM_RESULT_10_VERSE"],
            Self::BgmTotalResult => &["CRI_CHU_BGM_TOTALRESULT"],

            Self::SeGateOpen => &["CRI_CHU_SE_LVRS_GATE_OPEN", "CRI_CHU_SE_SYSTEM_TRANSITION"],
            Self::SeGateClose => &["CRI_CHU_SE_LVRS_GATE", "CRI_CHU_SE_SYSTEM_TRANSITION"],
            Self::SeTransition => &["CRI_CHU_SE_SYSTEM_TRANSITION", "CRI_CHU_SE_MAP_TRANSITION"],
            Self::SeScroll => &["CRI_CHU_SE_SELECT_PANEL_CURSOR", "CRI_CHU_SE_SYSTEM_CURSOR"],
            Self::SeCursor => &["CRI_CHU_SE_SYSTEM_CURSOR", "CRI_CHU_SE_SELECT_PANEL_CURSOR"],
            Self::SeDiffChange => &["CRI_CHU_SE_SELECT_LEVEL_UP", "CRI_CHU_SE_SELECT_LEVEL_UP2"],
            Self::SeDiffDown => &["CRI_CHU_SE_SELECT_LEVEL_DOWN"],
            Self::SeConfirm => &["CRI_CHU_SE_SELECT_PANEL_OK", "CRI_CHU_SE_SYSTEM_ENTER"],
            Self::SeStart => &["CRI_CHU_SE_SELECT_PANEL_START", "CRI_CHU_SE_ADV_START"],
            Self::SeCancel => &["CRI_CHU_SE_SYSTEM_CANCEL", "CRI_CHU_SE_SELECT_PANEL_OUT"],
            Self::SeCountTick => &["CRI_CHU_SE_COUNT", "CRI_CHU_SE_ENTRY_COUNT"],
            Self::SeResultFanfare => &["CRI_CHU_SE_RESULT_SUCCESS", "CRI_CHU_SE_RESULT"],
            Self::SeResultFullCombo => &["CRI_CHU_SE_RESULT_FULLCOMBO", "CRI_CHU_SE_RESULT_PERFECT"],
            Self::SeResultRankUp => &["CRI_CHU_SE_RESULT_RANK_UP", "CRI_CHU_SE_RESULT_RANK_SSS"],

            Self::VoiceTitleCall => &["CRI_CHU_VO_SYSTEM_001", "CRI_CHU_VO_SYSTEM_000"],
            Self::VoiceCountdown3 => &["CRI_CHU_VO_SYSTEM_082", "CRI_CHU_VO_SYSTEM_018"],
            Self::VoiceCountdown2 => &["CRI_CHU_VO_SYSTEM_083", "CRI_CHU_VO_SYSTEM_019"],
            Self::VoiceCountdown1 => &["CRI_CHU_VO_SYSTEM_084", "CRI_CHU_VO_SYSTEM_020"],
            Self::VoiceCountdownGo => &["CRI_CHU_VO_SYSTEM_085", "CRI_CHU_VO_SYSTEM_021"],
            Self::VoiceClear => &["CRI_CHU_VO_SYSTEM_003", "CRI_CHU_VO_SYSTEM_086"],
            Self::VoiceFullCombo => &["CRI_CHU_VO_SYSTEM_002"],
            Self::VoiceAllJustice => &["CRI_CHU_VO_SYSTEM_004"],
            Self::VoiceNewRecord => &["CRI_CHU_VO_SYSTEM_138", "CRI_CHU_VO_SYSTEM_015"],
            Self::VoiceSeeYou => &["CRI_CHU_VO_SYSTEM_016", "CRI_CHU_VO_SYSTEM_2005"],

            Self::SeTap => &[
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL1",
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL2",
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL",
            ],
            Self::SeExTap => &[
                "CRI_CHU_SE_TOUCH_TAP_JCRITICAL_ACTION",
                "CRI_CHU_SE_TOUCH_TAP_CRITICAL_ACTION",
            ],
            Self::SeFlick => &[
                "CRI_CHU_SE_TOUCH_FLICK_JCRITICAL",
                "CRI_CHU_SE_TOUCH_FLICK_JUSTICE",
            ],
            Self::SeAir => &["CRI_CHU_SE_AIR_CUT_UP", "CRI_CHU_SE_AIR_CUT_DOWN"],
            Self::SeSlide => &[
                "CRI_CHU_SE_TOUCH_SLIDE_JCRITICAL",
                "CRI_CHU_SE_TOUCH_SLIDE_CRITICAL",
            ],
            Self::SeHold => &[
                "CRI_CHU_SE_TOUCH_HOLD_JCRITICAL",
                "CRI_CHU_SE_TOUCH_HOLD_CRITICAL",
            ],
            Self::SeDamage => &[
                "CRI_CHU_SE_TOUCH_TAP_MISS",
                "CRI_CHU_SE_DUEL_DAMAGE",
                "CRI_CHU_SE_TOUCH_NONTAP_MISS",
            ],
            Self::SeClick => &["CRI_CHU_SE_TOUCH_ANSWER"],
        }
    }

    pub fn description(self) -> &'static str {
        match self {
            Self::BgmTitle => "Title / Entry BGM (CHUNITHM X-VERSE / MATE)",
            Self::BgmAdvertise => "Advertise / Attract Loop BGM",
            Self::BgmSelectLoop => "Song Select Lobby Loop BGM",
            Self::BgmSelectLoopNoMelody => "Song Select Lobby Loop BGM (No Melody / Ducking Bed)",
            Self::BgmResult => "Track Result Screen BGM",
            Self::BgmTotalResult => "Total Session Result Screen BGM",
            Self::SeGateOpen => "Transition Gate Mechanical Open SFX",
            Self::SeGateClose => "Transition Gate Mechanical Close SFX",
            Self::SeTransition => "Screen Transition Whoosh SFX",
            Self::SeScroll => "Music Wheel Scroll / Song Switch SFX",
            Self::SeCursor => "System Menu Cursor Move SFX",
            Self::SeDiffChange => "Difficulty Level Up / Switch SFX",
            Self::SeDiffDown => "Difficulty Level Down SFX",
            Self::SeConfirm => "Panel Confirm / Decide SFX",
            Self::SeStart => "Track Start Confirm SFX",
            Self::SeCancel => "Cancel / Back SFX",
            Self::SeCountTick => "Timer Countdown Tick SFX",
            Self::SeResultFanfare => "Track Clear Result Fanfare SFX",
            Self::SeResultFullCombo => "Full Combo / All Justice Result Jingle SFX",
            Self::SeResultRankUp => "Result Rank Up Fanfare SFX",
            Self::VoiceTitleCall => "Title Call System Voice",
            Self::VoiceCountdown3 => "Countdown / System Voice 3",
            Self::VoiceCountdown2 => "Countdown / System Voice 2",
            Self::VoiceCountdown1 => "Countdown / System Voice 1",
            Self::VoiceCountdownGo => "Countdown / Start Go System Voice",
            Self::VoiceClear => "Track Clear Celebration Voice",
            Self::VoiceFullCombo => "Full Combo Celebration Voice",
            Self::VoiceAllJustice => "All Justice Celebration Voice",
            Self::VoiceNewRecord => "New Record / Achievement Voice",
            Self::VoiceSeeYou => "Session End / See You Voice",
            Self::SeTap => "Gameplay Tap Note Hit SFX (Justice Critical)",
            Self::SeExTap => "Gameplay ExTap Note Hit SFX (Critical Action)",
            Self::SeFlick => "Gameplay Flick Note Hit SFX",
            Self::SeAir => "Gameplay Air Cut Up SFX",
            Self::SeSlide => "Gameplay Slide Note Hit SFX",
            Self::SeHold => "Gameplay Hold Note Hit SFX",
            Self::SeDamage => "Gameplay Damage / Miss SFX",
            Self::SeClick => "Gameplay Answer / Metronome Click SFX",
        }
    }
}

/// Resolved semantic audio slot bound to a verified `chu.h` define, `cue_id`,
/// `neg_cue_id` (`-(cue_id + 1)`), and source `.acb` / `.awb` subsong.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResolvedSemanticSlot {
    pub slot: SemanticAudioSlot,
    pub slot_key: String,
    pub category: SfxCategory,
    pub description: String,
    pub macro_name: String,
    pub cue_id: i32,
    pub neg_cue_id: i32,
    pub stream_name: String,
    pub source_archive: Option<PathBuf>,
    pub subsong_index: Option<usize>,
    pub is_prefetch: bool,
    pub playable: bool,
    pub fallback_kind: SfxFallbackKind,
}

/// Parsed `A000/systemVoice/*/SystemVoice.xml` voice pack profile.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SystemVoiceProfile {
    pub data_name: String,
    pub voice_id: i32,
    pub name: String,
    pub cue_id: i32,
    pub cue_name: String,
    pub image_path: Option<String>,
    pub default_have: bool,
    pub disable_flag: bool,
    pub xml_path: PathBuf,
    pub acb_path: Option<PathBuf>,
    pub awb_path: Option<PathBuf>,
    pub subsong_count: Option<usize>,
}

/// Complete authentic audio catalog combining all 941 `chu.h` entries,
/// `chu_acf.h` metadata, verified semantic slots, and discovered `systemVoice` profiles.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuthenticAudioCatalog {
    pub sound_dir: PathBuf,
    pub cue_map: SfxCueMap,
    pub semantic_slots: BTreeMap<SemanticAudioSlot, ResolvedSemanticSlot>,
    pub system_voices: Vec<SystemVoiceProfile>,
}

impl AuthenticAudioCatalog {
    /// Build a verified `AuthenticAudioCatalog` from `sound_dir` (`chu.h`, `chu_acf.h`, `chu.acb`, `chu.awb`),
    /// optional `system_voice_dir` (`A000/systemVoice`), optional `cue_file_dir` (`A000/cueFile`),
    /// and optional `AudioPipeline` (used to verify archive subsongs with `vgmstream-cli`).
    pub fn build(
        sound_dir: &Path,
        system_voice_dir: Option<&Path>,
        cue_file_dir: Option<&Path>,
        pipeline: Option<&AudioPipeline>,
    ) -> ChuniResult<Self> {
        let cue_map = SfxCueMap::from_sound_dir(sound_dir)?;

        let acb_path = sound_dir.join("chu.acb");
        let awb_path = sound_dir.join("chu.awb");

        let (vgm_exe, timeout) = if let Some(p) = pipeline {
            (p.config().resolved_vgmstream_path(), Duration::from_secs(45))
        } else {
            let default_p = AudioPipeline::default();
            (
                default_p.config().resolved_vgmstream_path(),
                Duration::from_secs(45),
            )
        };

        let acb_index = vgm_exe
            .as_deref()
            .and_then(|vgm| cached_archive_subsong_index(vgm, &acb_path, timeout));
        let awb_index = vgm_exe
            .as_deref()
            .and_then(|vgm| cached_archive_subsong_index(vgm, &awb_path, timeout));

        let mut semantic_slots = BTreeMap::new();
        for &slot in SemanticAudioSlot::ALL {
            if let Some(resolved) = resolve_slot_entry(
                slot,
                &cue_map,
                &acb_path,
                &awb_path,
                acb_index.as_deref(),
                awb_index.as_deref(),
            ) {
                semantic_slots.insert(slot, resolved);
            }
        }

        let system_voices = if let Some(sv_dir) = system_voice_dir {
            discover_system_voices(sv_dir, cue_file_dir, vgm_exe.as_deref())?
        } else {
            Vec::new()
        };

        Ok(Self {
            sound_dir: sound_dir.to_path_buf(),
            cue_map,
            semantic_slots,
            system_voices,
        })
    }

    pub fn resolve_slot(&self, slot: SemanticAudioSlot) -> Option<&ResolvedSemanticSlot> {
        self.semantic_slots.get(&slot)
    }

    pub fn resolve_slot_by_key(&self, key: &str) -> Option<&ResolvedSemanticSlot> {
        let slot = SemanticAudioSlot::from_key(key)?;
        self.semantic_slots.get(&slot)
    }

    pub fn total_chu_cues(&self) -> usize {
        self.cue_map.total_cues()
    }

    pub fn all_chu_cues(&self) -> Vec<&SfxCueEntry> {
        self.cue_map.id_to_entry.values().collect()
    }

    pub fn playable_slot_count(&self) -> usize {
        self.semantic_slots.values().filter(|s| s.playable).count()
    }
}

fn resolve_slot_entry(
    slot: SemanticAudioSlot,
    cue_map: &SfxCueMap,
    acb_path: &Path,
    awb_path: &Path,
    acb_index: Option<&crate::sfx::ArchiveSubsongIndex>,
    awb_index: Option<&crate::sfx::ArchiveSubsongIndex>,
) -> Option<ResolvedSemanticSlot> {
    let mut chosen_cue: Option<&SfxCueEntry> = None;
    let mut chosen_archive: Option<PathBuf> = None;
    let mut chosen_subsong: Option<ArchiveSubsongEntry> = None;

    let prefer_awb_first = matches!(slot.category(), SfxCategory::Bgm | SfxCategory::Voice);

    for &macro_name in slot.candidate_macros() {
        let Some(cue_id) = cue_map.id_by_name(macro_name) else {
            continue;
        };
        let Some(entry) = cue_map.entry_by_id(cue_id) else {
            continue;
        };

        if chosen_cue.is_none() {
            chosen_cue = Some(entry);
        }

        let order: [(&Path, Option<&crate::sfx::ArchiveSubsongIndex>); 2] = if prefer_awb_first {
            [(awb_path, awb_index), (acb_path, acb_index)]
        } else {
            [(acb_path, acb_index), (awb_path, awb_index)]
        };

        // Pass 1: look for a non-prefetch stream across archives in preferred order
        let mut best_for_macro: Option<(PathBuf, ArchiveSubsongEntry)> = None;
        for (arch, idx_opt) in order {
            if let Some(idx) = idx_opt {
                if let Some(sub) = idx.resolve_subsong_entry(&entry.stream_name) {
                    if !sub.is_prefetch {
                        best_for_macro = Some((arch.to_path_buf(), sub));
                        break;
                    } else if best_for_macro.is_none() {
                        best_for_macro = Some((arch.to_path_buf(), sub));
                    }
                }
            }
        }

        if let Some((arch, sub)) = best_for_macro {
            chosen_cue = Some(entry);
            chosen_archive = Some(arch);
            chosen_subsong = Some(sub);
            if !sub.is_prefetch {
                break;
            }
        }
    }

    let entry = chosen_cue?;
    let neg_cue_id = -(entry.cue_id + 1);
    let playable = chosen_archive
        .as_ref()
        .map(|p| p.is_file())
        .unwrap_or(false)
        && chosen_subsong.is_some();

    Some(ResolvedSemanticSlot {
        slot,
        slot_key: slot.as_str().to_string(),
        category: slot.category(),
        description: slot.description().to_string(),
        macro_name: entry.macro_name.clone(),
        cue_id: entry.cue_id,
        neg_cue_id,
        stream_name: entry.stream_name.clone(),
        source_archive: chosen_archive,
        subsong_index: chosen_subsong.map(|s| s.subsong),
        is_prefetch: chosen_subsong.map(|s| s.is_prefetch).unwrap_or(false),
        playable,
        fallback_kind: slot.fallback_kind(),
    })
}

/// Discover all `SystemVoice.xml` profiles under `system_voice_dir` (e.g. `E:/Game/mate/data/A000/systemVoice`)
/// and resolve their backing `.acb`/`.awb` files (either directly in the voice folder or via
/// `cue_file_dir/cueFile{cue_id:06}/`).
pub fn discover_system_voices(
    system_voice_dir: &Path,
    cue_file_dir: Option<&Path>,
    vgmstream_exe: Option<&Path>,
) -> ChuniResult<Vec<SystemVoiceProfile>> {
    if !system_voice_dir.is_dir() {
        return Ok(Vec::new());
    }

    // Infer sibling `cueFile` dir if caller didn't pass one explicitly.
    let inferred_cue_dir = cue_file_dir.map(|p| p.to_path_buf()).or_else(|| {
        system_voice_dir
            .parent()
            .map(|p| p.join("cueFile"))
            .filter(|p| p.is_dir())
    });

    let mut dirs: Vec<PathBuf> = std::fs::read_dir(system_voice_dir)
        .map_err(|e| {
            ChuniError::Io(format!(
                "read systemVoice dir {}: {e}",
                system_voice_dir.display()
            ))
        })?
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.is_dir())
        .collect();
    dirs.sort();

    let mut profiles = Vec::new();
    for dir in dirs {
        let xml_path = dir.join("SystemVoice.xml");
        if !xml_path.is_file() {
            continue;
        }
        let xml_bytes = match std::fs::read(&xml_path) {
            Ok(b) => b,
            Err(_) => continue,
        };
        let xml_text = String::from_utf8_lossy(&xml_bytes);
        if let Some(mut profile) = parse_system_voice_xml(&xml_text, &xml_path) {
            resolve_system_voice_archives(
                &dir,
                inferred_cue_dir.as_deref(),
                &mut profile,
                vgmstream_exe,
            );
            profiles.push(profile);
        }
    }

    profiles.sort_by_key(|p| p.voice_id);
    Ok(profiles)
}

fn parse_system_voice_xml(xml_text: &str, xml_path: &Path) -> Option<SystemVoiceProfile> {
    let mut reader = Reader::from_str(xml_text.trim_start_matches('\u{feff}'));
    reader.config_mut().trim_text(true);

    let mut path_stack: Vec<String> = Vec::new();
    let mut data_name = String::new();
    let mut voice_id: i32 = -1;
    let mut name = String::new();
    let mut cue_id: i32 = -1;
    let mut cue_name = String::new();
    let mut image_path: Option<String> = None;
    let mut default_have = false;
    let mut disable_flag = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = String::from_utf8_lossy(e.name().as_ref()).into_owned();
                path_stack.push(tag);
            }
            Ok(Event::End(_)) => {
                path_stack.pop();
            }
            Ok(Event::Text(e)) => {
                let text = e.unescape().ok()?.into_owned();
                if text.is_empty() {
                    continue;
                }
                let joined = path_stack.join("/");
                match joined.as_str() {
                    "SystemVoiceData/dataName" => data_name = text,
                    "SystemVoiceData/name/id" => {
                        if let Ok(v) = text.parse::<i32>() {
                            voice_id = v;
                        }
                    }
                    "SystemVoiceData/name/str" => name = text,
                    "SystemVoiceData/cue/id" => {
                        if let Ok(v) = text.parse::<i32>() {
                            cue_id = v;
                        }
                    }
                    "SystemVoiceData/cue/str" => cue_name = text,
                    "SystemVoiceData/image/path" => image_path = Some(text),
                    "SystemVoiceData/defaultHave" => default_have = text.eq_ignore_ascii_case("true"),
                    "SystemVoiceData/disableFlag" => disable_flag = text.eq_ignore_ascii_case("true"),
                    _ => {}
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => return None,
            _ => {}
        }
    }

    if data_name.is_empty() && voice_id < 0 {
        return None;
    }

    Some(SystemVoiceProfile {
        data_name,
        voice_id,
        name,
        cue_id,
        cue_name,
        image_path,
        default_have,
        disable_flag,
        xml_path: xml_path.to_path_buf(),
        acb_path: None,
        awb_path: None,
        subsong_count: None,
    })
}

fn resolve_system_voice_archives(
    voice_dir: &Path,
    cue_file_dir: Option<&Path>,
    profile: &mut SystemVoiceProfile,
    _vgmstream_exe: Option<&Path>,
) {
    let mut search_dirs = vec![voice_dir.to_path_buf()];
    if let Some(cf_root) = cue_file_dir {
        if profile.cue_id >= 0 {
            let folder = cf_root.join(format!("cueFile{:06}", profile.cue_id));
            if folder.is_dir() {
                search_dirs.push(folder);
            }
        }
    }

    for dir in search_dirs {
        if !profile.cue_name.is_empty() {
            let acb = dir.join(format!("{}.acb", profile.cue_name));
            let awb = dir.join(format!("{}.awb", profile.cue_name));
            if profile.acb_path.is_none() && acb.is_file() {
                profile.acb_path = Some(acb);
            }
            if profile.awb_path.is_none() && awb.is_file() {
                profile.awb_path = Some(awb);
            }
        }
        if profile.acb_path.is_none() || profile.awb_path.is_none() {
            if let Ok(rd) = std::fs::read_dir(&dir) {
                for entry in rd.filter_map(|e| e.ok()) {
                    let p = entry.path();
                    if let Some(ext) = p.extension().and_then(|e| e.to_str()) {
                        if profile.acb_path.is_none() && ext.eq_ignore_ascii_case("acb") {
                            profile.acb_path = Some(p.clone());
                        } else if profile.awb_path.is_none() && ext.eq_ignore_ascii_case("awb") {
                            profile.awb_path = Some(p);
                        }
                    }
                }
            }
        }
    }
}

/// Probe sibling `CueFile.xml` / `Music.xml` (or `.acb` header) next to `input_paths`
/// for an explicit preview start timestamp in milliseconds. Returns `None` if no explicit
/// preview timestamp is encoded (caller should then apply the smart chorus heuristic).
pub fn probe_preview_start_ms(input_paths: &[PathBuf]) -> Option<f64> {
    let mut visited_dirs: Vec<PathBuf> = Vec::new();
    for path in input_paths {
        if let Some(parent) = path.parent() {
            if parent.is_dir() && !visited_dirs.iter().any(|d| d == parent) {
                visited_dirs.push(parent.to_path_buf());
            }
        }
    }

    for dir in visited_dirs {
        for xml_name in ["CueFile.xml", "Music.xml"] {
            let xml_path = dir.join(xml_name);
            if !xml_path.is_file() {
                continue;
            }
            if let Ok(bytes) = std::fs::read(&xml_path) {
                let text = String::from_utf8_lossy(&bytes);
                if let Some(ms) = parse_preview_start_from_xml(&text) {
                    return Some(ms);
                }
            }
        }
    }
    None
}

fn parse_preview_start_from_xml(xml_text: &str) -> Option<f64> {
    let mut reader = Reader::from_str(xml_text.trim_start_matches('\u{feff}'));
    reader.config_mut().trim_text(true);
    let mut current_tag = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                current_tag = String::from_utf8_lossy(e.name().as_ref())
                    .to_ascii_lowercase();
            }
            Ok(Event::End(_)) => {
                current_tag.clear();
            }
            Ok(Event::Text(e)) => {
                if matches!(
                    current_tag.as_str(),
                    "previewstarttime"
                        | "previewstartms"
                        | "previewstart"
                        | "preview_start_ms"
                        | "sample_start_ms"
                ) {
                    if let Ok(raw) = e.unescape() {
                        if let Ok(val) = raw.trim().parse::<f64>() {
                            if val.is_finite() && val >= 0.0 {
                                // Values < 600 with decimal or tiny seconds vs ms: standard XML stores ms
                                return Some(val);
                            }
                        }
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }
    None
}

/// Compute a safe preview clip start offset in milliseconds given full track duration,
/// optional explicit/metadata start offset, and requested preview duration.
pub fn compute_preview_start_ms(
    explicit_or_meta_start_ms: Option<f64>,
    total_duration_ms: f64,
    preview_duration_ms: f64,
) -> f64 {
    if !total_duration_ms.is_finite() || total_duration_ms <= 0.0 {
        return 0.0;
    }
    let clip_dur = if preview_duration_ms.is_finite() && preview_duration_ms > 0.0 {
        preview_duration_ms.min(total_duration_ms)
    } else {
        total_duration_ms.min(20_000.0)
    };
    let max_start = (total_duration_ms - clip_dur).max(0.0);

    let desired = match explicit_or_meta_start_ms {
        Some(ms) if ms.is_finite() && ms >= 0.0 => ms,
        _ => {
            // Smart chorus heuristic: 30% into track (or 30,000ms if track > 45s and 30% >= 30s)
            if total_duration_ms > 45_000.0 {
                (total_duration_ms * 0.30).min(30_000.0)
            } else if total_duration_ms > clip_dur {
                (total_duration_ms - clip_dur) * 0.30
            } else {
                0.0
            }
        }
    };

    desired.clamp(0.0, max_start)
}
