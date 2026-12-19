import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../arcade_assets/arcade_assets.dart';
import '../audio/audio.dart';
import '../core_types/core_types.dart';
import '../gameplay/gameplay_perf_telemetry.dart';
import '../gameplay/renderer/renderer.dart';
import '../input/input.dart';
import '../ui/flow/flow.dart';
import 'android_display_perf_bridge.dart';
import 'chuni_app_controller.dart';
import 'ios_display_perf_bridge.dart';

/// Callback fired when a gameplay session completes and produces a [PlayResult].
typedef GameplayFinishedCallback = void Function(
  PlayResult result,
  int? previousBestScore,
  double? previousBestRating,
);

/// Full 120fps authentic CHUNITHM X-VERSE rhythm-game stage combining:
/// - [GameplayStageView] (100% textured 3D 16-track highway, SVO notes, bitmap COMBO/SCORE & FX)
/// - [ChuniInputSurface] (brushed-metal 32-cell Ground Slider + 3-mode Air + keyboard + Wi-Fi)
/// - [PracticeHudOverlay] (collapsible A-B loop, 0.5x~1.5x speed, Auto-Play, Pause/Restart/Exit)
/// - [ChuniAudioEngine] (synchronized PLL clock, BGM, authentic hit SFX & arcade announcer voices)
/// - [ChuniJudgeSession] (native FFI or pure Dart clean-room judgement)
///
/// Zero Material widgets and zero dark `#070A14` SaaS dashboard overlays.
class GameplayScreen extends StatefulWidget {
  const GameplayScreen({
    super.key,
    required this.controller,
    required this.song,
    required this.diffIdx,
    this.forceCanvasFallback = false,
    this.initialStartMs,
    this.showcaseMidSongMode = false,
    this.arcadeAtlas,
    this.stageBackgroundPath,
    this.stageNotesFieldAfbPath,
    this.stageBaseAfbPath,
    this.stageLineColor,
    this.framePath,
    this.onFinished,
    this.onExit,
  });

  final ChuniAppController controller;
  final SongEntry song;
  final int diffIdx;
  final bool forceCanvasFallback;
  final double? initialStartMs;

  /// When `true`, jumps deterministically into a lively mid-song moment
  /// (~25-35% into the chart with AutoPlay active, ~342 combo, dense multi-type
  /// notes on the 3D highway, active golden KeyBeams, starburst sparks, and a
  /// crisp `JUSTICE CRITICAL` art popup) for automated 1920x1080 QA capture.
  final bool showcaseMidSongMode;

  /// Optional shared [ArcadeTextureAtlas] override (defaults to singleton).
  final ArcadeTextureAtlas? arcadeAtlas;

  /// Optional user-selected `A000/stage` backdrop, `nf_*.afb`, `st_*.afb`,
  /// `<notesFieldLine>` color, and `A000/frame` overlay paths.
  final String? stageBackgroundPath;
  final String? stageNotesFieldAfbPath;
  final String? stageBaseAfbPath;
  final String? stageLineColor;
  final String? framePath;

  final GameplayFinishedCallback? onFinished;
  final VoidCallback? onExit;

  @override
  State<GameplayScreen> createState() => _GameplayScreenState();
}

class _GameplayScreenState extends State<GameplayScreen>
    with SingleTickerProviderStateMixin {
  Ticker? _ticker;
  NoteTextureAtlas? _stageAtlas;

  CompiledChart? _chart;
  ChuniJudgeSession? _session;
  SessionSnapshot _snapshot = SessionSnapshot.empty;
  InputFrameState _inputFrame = InputFrameState.empty;

  bool _loading = true;
  String? _loadError;
  bool _isPaused = false;
  bool _finished = false;
  bool _disposed = false;
  int _bootGeneration = 0;
  double _currentTimeMs = 0.0;
  double _wallTimeSec = 0.0;
  double _lastHoldTickMs = -9999.0;

  // AutoPlay / hit-driven Ground Slider LED feedback state
  int _autoHighlightLaneMask16 = 0;
  int _autoAirMask6 = 0;
  int _autoAirMotion = 0;

  // Practice mode runtime state (initialized from GameplaySettings)
  late GameplaySettings _liveSettings;
  double? _abPointA;
  double? _abPointB;
  bool _abLoopActive = false;
  bool _usedPracticeTools = false;

  // Authentic `[OFFSET].ANSWER = -1.0F @ 60Hz = -16.666667ms` Answer Sound lead.
  static const double _answerOffsetMs = -1000.0 / 60.0;

  // Tracks already-sounded `(noteId, sfxStage, tickSeq)` composite keys so
  // Flick Stage 1/2 and multi-tick sustains never collide or duplicate SFX.
  final Set<(int, int, int)> _soundedEventKeys = <(int, int, int)>{};
  final Map<int, NoteType> _noteTypeById = <int, NoteType>{};
  final Map<int, ChartNote> _noteById = <int, ChartNote>{};
  List<double> _answerSoundTimesMs = const <double>[];
  int _nextAnswerSoundIndex = 0;

  // Live non-JHV FAST/LATE HUD indicator state (Tap/HoldHead/SlideHead/Flick/Air).
  int _lastHudFastLateDir = 0; // -1=FAST, +1=LATE, 0=none
  double _lastHudFastLateMs = -9999.0;

  // Rolling persistent buffer of live JudgeEvents stamped with the visual clock
  // (`visualMs`) so single-frame `session.step()` outputs keep judge popups,
  // starbursts, KeyBeam impulses, and slider LEDs alive for their full window.
  final List<JudgeEvent> _recentPopupEvents = <JudgeEvent>[];
  late final UnmodifiableListView<JudgeEvent> _recentPopupEventsView =
      UnmodifiableListView<JudgeEvent>(_recentPopupEvents);
  final List<JudgeEvent> _frameStepEventsScratch = <JudgeEvent>[];
  AutoAirSynthesizer? _autoAirSynth;

  // OPT-3: 120Hz VSync repaint notifier + event-driven HUD stats notifier +
  // quantized 10Hz practice clock notifier (eliminates 120Hz top-level setState).
  late final GameplayFrameNotifier _frameNotifier;
  late final ValueNotifier<HudStatsData> _hudStatsNotifier;
  late final ValueNotifier<int> _practiceTimeTenthsNotifier;
  bool _scenePerfActive = false;

  int? _previousBestScore;
  double? _previousBestRating;

  @override
  void initState() {
    super.initState();
    _liveSettings = widget.showcaseMidSongMode
        ? widget.controller.settings.copyWith(autoPlay: true)
        : widget.controller.settings;
    _abLoopActive = !widget.showcaseMidSongMode && _liveSettings.abLoopEnabled;
    if (_abLoopActive) {
      _abPointA = _liveSettings.abStartMs;
      _abPointB = _liveSettings.abEndMs;
    }
    _usedPracticeTools = _liveSettings.autoPlay ||
        _liveSettings.abLoopEnabled ||
        (_liveSettings.playbackRate - 1.0).abs() > 0.01;

    final prevRecord = widget.controller.storage.bestRecordFor(
      widget.song.musicId,
      widget.diffIdx,
    );
    _previousBestScore = prevRecord?.bestScore;
    _previousBestRating = prevRecord?.rating;

    _frameNotifier = GameplayFrameNotifier();
    _hudStatsNotifier = ValueNotifier<HudStatsData>(HudStatsData.empty);
    _practiceTimeTenthsNotifier = ValueNotifier<int>(0);
    _stageAtlas = NoteTextureAtlas();
    _ticker = createTicker(_onTick);
    _bootSession();
  }

  bool _isStaleBoot(int gen) => !mounted || _disposed || gen != _bootGeneration;

  void _setGameplayPerfMode(bool active) {
    if (_scenePerfActive == active) return;
    _scenePerfActive = active;
    widget.controller.inputCoordinator.slider.suppressHighRateNotifications =
        active;
    unawaited(IosDisplayPerfBridge.setGameplayActive(active));
    unawaited(AndroidDisplayPerfBridge.setGameplayActive(active));
  }

  Future<void> _bootSession() async {
    final gen = ++_bootGeneration;
    _ticker?.stop();
    _setGameplayPerfMode(false);
    setState(() {
      _loading = true;
      _loadError = null;
      _finished = false;
      _isPaused = false;
    });

    try {
      // Immediately clear any prior BGM source and silence all SFX slots so
      // a song without BGM or a rapid restart can never replay a previous track.
      await widget.controller.audioEngine.clearBgm();
      if (_isStaleBoot(gen)) return;

      final chart = await widget.controller.bridge.loadChart(
        widget.song.musicId,
        widget.diffIdx,
        mirror: _liveSettings.mirrorChart,
      );
      if (_isStaleBoot(gen)) return;

      _noteTypeById.clear();
      _noteById.clear();
      for (final n in chart.notes) {
        _noteTypeById[n.id] = n.type;
        _noteById[n.id] = n;
      }
      _answerSoundTimesMs = _buildAnswerSoundTimeline(chart);

      // Warm authentic arcade stage/note/FX/bitmap-font textures BEFORE playBgm()
      // and Ticker startup (OPT-2 / iOS-R2 / AND-3):
      // 1. 0ms synchronous cache-hit bind from global ArcadeTextureAtlas.
      // 2. Await any uncached core textures so ZERO mid-song DDS decode or
      //    notifyListeners() bursts occur during active gameplay.
      final isMobile = !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      final includeHighResFlipbooks =
          !widget.forceCanvasFallback && !isMobile;
      final shouldLoadAuthenticAtlas =
          !widget.forceCanvasFallback || widget.controller.autoDetectMateFiles;
      if (shouldLoadAuthenticAtlas) {
        final allCached = _stageAtlas!.tryBindCachedAssetsSynchronously(
          widget.arcadeAtlas,
          stageBackgroundPath: widget.stageBackgroundPath,
          stageNotesFieldAfbPath: widget.stageNotesFieldAfbPath,
          stageBaseAfbPath: widget.stageBaseAfbPath,
          stageLineColor: widget.stageLineColor,
          framePath: widget.framePath,
          includeHighResReactionFlipbooks: includeHighResFlipbooks,
        );
        if (!allCached) {
          await _stageAtlas!.loadAuthenticArcadeAssets(
            arcadeAtlas: widget.arcadeAtlas,
            bridge: widget.controller.bridge,
            stageBackgroundPath: widget.stageBackgroundPath,
            stageNotesFieldAfbPath: widget.stageNotesFieldAfbPath,
            stageBaseAfbPath: widget.stageBaseAfbPath,
            stageLineColor: widget.stageLineColor,
            framePath: widget.framePath,
            includeHighResReactionFlipbooks: includeHighResFlipbooks,
          );
          if (_isStaleBoot(gen)) return;
        }
      }

      if (widget.showcaseMidSongMode) {
        await _bootDeterministicShowcaseState(chart, gen);
        return;
      }

      // Prepare optional BGM audio (gracefully continues with software PLL if absent)
      final wavPath = await widget.controller.prepareBgmWavForSong(widget.song);
      if (_isStaleBoot(gen)) return;
      if (wavPath != null && wavPath.isNotEmpty) {
        await widget.controller.audioEngine.loadBgm(wavPath);
        if (_isStaleBoot(gen)) return;
      }

      await _createFreshJudgeSession(chart);
      if (_isStaleBoot(gen)) return;

      // 1-frame offscreen Vulkan/Metal PSO warmup before starting BGM (AND-5b).
      if (!widget.forceCanvasFallback) {
        try {
          Highway3DPainter.runOffscreenPipelineWarmup(_stageAtlas);
        } catch (_) {
          // Graceful no-op on headless/software rasterizers.
        }
      }

      final startMs = widget.initialStartMs ??
          (_abLoopActive && _abPointA != null ? _abPointA! : 0.0);
      final timingAMs = _liveSettings.effectivePlayTimingOffsetMs;

      final audioEngine = widget.controller.audioEngine;
      audioEngine.applySettings(_liveSettings);
      audioEngine.audioOffsetMs = timingAMs;
      await audioEngine.playBgm(
        startMs: startMs,
        playbackRate: _liveSettings.playbackRate,
      );
      if (_isStaleBoot(gen)) return;

      final initialVisualMs = startMs - timingAMs;
      _resetAnswerSoundCursor(initialVisualMs);
      _currentTimeMs = initialVisualMs;
      _lastHoldTickMs = initialVisualMs;
      _autoHighlightLaneMask16 = 0;
      _autoAirMask6 = 0;
      _autoAirMotion = 0;

      _frameNotifier.updateFrame(
        currentTimeMs: initialVisualMs,
        wallTimeSec: _wallTimeSec,
        snapshot: _snapshot,
        inputState: _inputFrame,
        autoHighlightLaneMask16: 0,
        autoAirMask6: 0,
        autoAirMotion: 0,
      );
      _hudStatsNotifier.value = HudStatsData.fromSnapshot(_snapshot);
      _practiceTimeTenthsNotifier.value =
          math.max(0, initialVisualMs.floor()) ~/ 100;

      GameplayPerfTelemetry.instance.beginSong(
        songTitle: widget.song.translatedTitle ?? widget.song.title,
        musicId: widget.song.musicId,
        diffIdx: widget.diffIdx,
        initialHardSyncCount: audioEngine.clockPll.hardSyncCount,
        audioRouteHint: GameplayPerfTelemetry.inferAudioRouteHint(
          hardwareAudioAvailable: audioEngine.isHardwareAudioAvailable,
          isUsingIosNativeSfx: audioEngine.isUsingIosNativeSfx,
          audioOffsetMs: audioEngine.audioOffsetMs,
        ),
      );

      setState(() {
        _chart = chart;
        _loading = false;
      });
      _setGameplayPerfMode(true);
      _ticker?.start();
    } catch (e) {
      if (_isStaleBoot(gen)) return;
      _setGameplayPerfMode(false);
      setState(() {
        _loadError = '谱面加载失败：$e';
        _loading = false;
      });
    }
  }

  /// Prepares a deterministic, visually rich mid-song moment (~25-35% into
  /// the chart) for automated 1920x1080 capture (`05_gameplay_mid_song_fx.png`).
  Future<void> _bootDeterministicShowcaseState(
    CompiledChart chart,
    int gen,
  ) async {
    await _createFreshJudgeSession(chart);
    if (_isStaleBoot(gen)) return;

    final showcaseSpeed = _liveSettings.noteSpeed.clamp(6.0, 8.5);
    final targetMs = widget.initialStartMs ??
        _findDensestShowcaseTimeMs(chart, noteSpeed: showcaseSpeed);

    // Build deterministic active/completed sets and vivid recent hit events
    // so golden KeyBeams, Tap_reaction starbursts, Slide_Keep sparks, 342 COMBO,
    // and razor-sharp JUSTICE CRITICAL art are all crisp on frame 1!
    final completedIds = <int>{};
    final activeIds = <int>{};
    final recentEvents = <JudgeEvent>[];

    for (final note in chart.notes) {
      if (note.effectiveEndMs < targetMs - 140.0) {
        completedIds.add(note.id);
      } else if (note.timeMs <= targetMs &&
          note.effectiveEndMs > targetMs + 60.0 &&
          (note.type == NoteType.hold ||
              note.type == NoteType.slide ||
              note.type == NoteType.slideCurve ||
              note.type == NoteType.airHold)) {
        activeIds.add(note.id);
      } else if (note.timeMs >= targetMs - 120.0 && note.timeMs <= targetMs) {
        completedIds.add(note.id);
        recentEvents.add(
          JudgeEvent(
            noteId: note.id,
            kind: JudgeKind.justiceCritical,
            deltaMs: 3.5,
            lane: note.lane,
            width: note.width,
            isAir: note.type.name.startsWith('air'),
            timeMs: targetMs - 22.0,
          ),
        );
      }
    }

    // Guarantee exactly two crisp, well-spaced ground hits (left-mid & right-mid)
    // timed right at peak starburst punch (`-22ms` & `-16ms`) so golden KeyBeams,
    // starburst flares, and JUSTICE! CRITICAL popups frame 342 COMBO cleanly!
    final groundEvents = recentEvents.where((e) => !e.isAir).toList();
    recentEvents.clear();
    if (groundEvents.length >= 2 &&
        ((groundEvents.first.lane + groundEvents.first.width * 0.5) -
                (groundEvents.last.lane + groundEvents.last.width * 0.5))
            .abs() >=
            4.0) {
      final a = groundEvents.first;
      final b = groundEvents.last;
      recentEvents.addAll(<JudgeEvent>[
        JudgeEvent(
          noteId: a.noteId,
          kind: JudgeKind.justiceCritical,
          deltaMs: 2.5,
          lane: a.lane.clamp(1, 12),
          width: a.width.clamp(2, 4),
          isAir: false,
          timeMs: targetMs - 22.0,
        ),
        JudgeEvent(
          noteId: b.noteId,
          kind: JudgeKind.justiceCritical,
          deltaMs: -3.0,
          lane: b.lane.clamp(1, 12),
          width: b.width.clamp(2, 4),
          isAir: false,
          timeMs: targetMs - 16.0,
        ),
      ]);
    } else {
      recentEvents.addAll(<JudgeEvent>[
        JudgeEvent(
          noteId: 900001,
          kind: JudgeKind.justiceCritical,
          deltaMs: 2.5,
          lane: 2,
          width: 3,
          isAir: false,
          timeMs: targetMs - 22.0,
        ),
        JudgeEvent(
          noteId: 900002,
          kind: JudgeKind.justiceCritical,
          deltaMs: -3.0,
          lane: 11,
          width: 3,
          isAir: false,
          timeMs: targetMs - 16.0,
        ),
      ]);
    }

    // Build a selective, high-contrast active lane mask ONLY from the two active
    // hit clusters (6 lanes lit blazing gold, 10 lanes sleek brushed dark titanium)
    // and sync it directly into `_inputFrame.sliderMask32` so vertical KeyBeams
    // and Ground Slider LEDs blaze in 1:1 lockstep!
    int autoMask16 = 0;
    int sliderMask32 = 0;
    final cellIntensities = List<int>.filled(32, 0);
    for (final ev in recentEvents) {
      final start = ev.lane.clamp(0, 15);
      final end = (ev.lane + ev.width).clamp(1, 16);
      for (int k = start; k < end; k++) {
        autoMask16 |= (1 << k);
        sliderMask32 |= (3 << (k * 2));
        cellIntensities[k * 2] = 245;
        cellIntensities[k * 2 + 1] = 225;
      }
    }

    final showcaseSnap = SessionSnapshot(
      nowMs: targetMs,
      score: 1008420,
      maxPossibleScore: 1009680,
      combo: 342,
      maxCombo: 342,
      justiceCritical: 334,
      justice: 8,
      attack: 0,
      miss: 0,
      fastCount: 3,
      lateCount: 5,
      gaugeRatio: 0.88,
      isFullCombo: true,
      isAllJustice: true,
      recentEvents: recentEvents,
      activeNoteIds: activeIds,
      completedNoteIds: completedIds,
      litSustainNoteIds: activeIds,
      justiceHeaven: 326,
      heavenCombo: 48,
      isAllJusticeCritical: false,
    );

    final showcaseInputFrame = InputFrameState(
      sliderMask32: sliderMask32,
      airMask6: 0x1C,
      airMotion: 1,
      cellIntensities: cellIntensities,
      activePointerCount: 2,
    );
    _frameNotifier.updateFrame(
      currentTimeMs: targetMs,
      wallTimeSec: 18.4,
      snapshot: showcaseSnap,
      inputState: showcaseInputFrame,
      autoHighlightLaneMask16: autoMask16,
      autoAirMask6: 0x1C,
      autoAirMotion: 1,
    );
    _hudStatsNotifier.value = HudStatsData.fromSnapshot(showcaseSnap);
    _practiceTimeTenthsNotifier.value = math.max(0, targetMs.floor()) ~/ 100;

    setState(() {
      _chart = chart;
      _currentTimeMs = targetMs;
      _wallTimeSec = 18.4;
      _snapshot = showcaseSnap;
      _inputFrame = showcaseInputFrame;
      _autoHighlightLaneMask16 = autoMask16;
      _autoAirMask6 = 0x1C;
      _autoAirMotion = 1;
      _loading = false;
    });
  }

  /// Finds the visually richest mid-song timestamp where multiple iconic note
  /// families (Gold ExTap, Red Tap, Gold Hold, Curved Cyan Slide, Sky-Blue Flick,
  /// and 3D Air arrows) sit prominently in the hero mid-highway zone (`z = 0.08..0.62`),
  /// with ZERO ground note obscuring the center `342 COMBO` digits and ZERO
  /// oversized near-camera Air arrows or foreground AirHold curtains.
  double _findDensestShowcaseTimeMs(
    CompiledChart chart, {
    double noteSpeed = 7.5,
  }) {
    final dur = math.max(10000.0, chart.durationMs);
    final visMs = HighwayProjection.baseApproachMsAtSpeed1 /
        noteSpeed.clamp(1.0, 16.0);
    final lo = dur * 0.12;
    final hi = dur * 0.86;
    double bestMs = dur * 0.30;
    int bestScore = -999999;

    for (double t = lo; t <= hi; t += 100.0) {
      int tapCount = 0;
      int exTapCount = 0;
      int holdCount = 0;
      int slideCount = 0;
      int flickCount = 0;
      int airMidCount = 0;
      int airNearCount = 0;
      int airHoldNearCount = 0;
      int comboOverlapCount = 0;

      for (final n in chart.notes) {
        if (n.effectiveEndMs < t - 20.0 || n.timeMs > t + visMs * 0.70) continue;
        final dt = n.timeMs - t;
        final z = dt / visMs;
        switch (n.type) {
          case NoteType.tap:
            if (z >= 0.08 && z <= 0.62) {
              tapCount++;
              if (z >= 0.18 &&
                  z <= 0.44 &&
                  n.lane < 10 &&
                  (n.lane + n.width) > 6) {
                comboOverlapCount++;
              }
            }
          case NoteType.exTap:
            if (z >= 0.08 && z <= 0.60) {
              exTapCount++;
              if (z >= 0.18 &&
                  z <= 0.44 &&
                  n.lane < 10 &&
                  (n.lane + n.width) > 6) {
                comboOverlapCount++;
              }
            }
          case NoteType.hold:
            if (n.effectiveEndMs > t + visMs * 0.22 && z <= 0.48) {
              holdCount++;
            }
          case NoteType.slide:
          case NoteType.slideCurve:
            if (n.effectiveEndMs > t + visMs * 0.22 && z <= 0.48) {
              slideCount++;
            }
          case NoteType.flick:
            if (z >= 0.08 && z <= 0.60) {
              flickCount++;
              if (z >= 0.18 &&
                  z <= 0.44 &&
                  n.lane < 10 &&
                  (n.lane + n.width) > 6) {
                comboOverlapCount++;
              }
            }
          case NoteType.airUp:
          case NoteType.airUpLeft:
          case NoteType.airUpRight:
          case NoteType.airDown:
          case NoteType.airDownLeft:
          case NoteType.airDownRight:
            if (z >= 0.22 && z <= 0.58) {
              airMidCount++;
            } else if (z >= -0.05 && z < 0.22) {
              airNearCount++;
            }
          case NoteType.airHold:
            if (z < 0.34 && n.effectiveEndMs > t) {
              airHoldNearCount++;
            }
          case NoteType.airAction:
          case NoteType.damage:
            break;
        }
      }

      int score = 0;
      score += math.min(tapCount, 3) * 4 + (tapCount > 0 ? 10 : 0);
      score += math.min(exTapCount, 3) * 5 + (exTapCount > 0 ? 15 : 0);
      score += math.min(holdCount, 2) * 5 + (holdCount > 0 ? 13 : 0);
      score += math.min(slideCount, 2) * 5 + (slideCount > 0 ? 15 : 0);
      score += math.min(flickCount, 2) * 5 + (flickCount > 0 ? 12 : 0);
      score += math.min(airMidCount, 2) * 5 + (airMidCount > 0 ? 15 : 0);
      // Strictly avoid covering center 342 COMBO, oversized foreground Air
      // chevrons, and foreground AirHold curtains!
      score -= comboOverlapCount * 18;
      score -= airNearCount * 16;
      score -= airHoldNearCount * 14;

      if (score > bestScore) {
        bestScore = score;
        bestMs = t;
      }
    }
    return bestMs;
  }

  static List<double> _buildAnswerSoundTimeline(CompiledChart chart) {
    final rawTimes = <double>[];
    for (final n in chart.notes) {
      if (n.type == NoteType.damage || n.isDecorativeAirCrush) continue;
      rawTimes.add(n.timeMs);
    }
    if (rawTimes.isEmpty) return const <double>[];
    rawTimes.sort();
    final deduped = <double>[rawTimes.first];
    for (int i = 1; i < rawTimes.length; i++) {
      if (rawTimes[i] - deduped.last > 1.0) {
        deduped.add(rawTimes[i]);
      }
    }
    return List<double>.unmodifiable(deduped);
  }

  void _resetAnswerSoundCursor(double visualMs) {
    int idx = 0;
    while (idx < _answerSoundTimesMs.length &&
        (_answerSoundTimesMs[idx] + _answerOffsetMs) < visualMs) {
      idx++;
    }
    _nextAnswerSoundIndex = idx;
  }

  /// Triggers authentic Answer Sound (`noteFrame + (-1.0F) <= curFrame`)
  /// driven strictly by Timing A (`visualMs = rawBgmMs - playTimingOffsetMs`),
  /// completely decoupled from Timing B (`judgeTimingOffsetMs`).
  void _stepAnswerSounds(double visualMs) {
    bool firedThisTick = false;
    while (_nextAnswerSoundIndex < _answerSoundTimesMs.length) {
      final triggerMs = _answerSoundTimesMs[_nextAnswerSoundIndex] + _answerOffsetMs;
      if (visualMs < triggerMs) break;
      _nextAnswerSoundIndex++;
      // Skip stale cues after large seeks/stalls; emit at most 1 Answer Sound per tick.
      if (!firedThisTick && (visualMs - triggerMs) <= 80.0) {
        firedThisTick = true;
        widget.controller.audioEngine.triggerSfx(
          SfxKind.tap,
          volumeScale: 0.45,
        );
      }
    }
  }

  /// Normalizes a committed [JudgeEvent] for highway popup rendering so
  /// `Highway3DPainter` honors authentic 5-tier `JHV` (never shows FAST/LATE)
  /// and accurately shows FAST/LATE for all non-JHV notes (Tap/HoldHead/
  /// SlideHead/Flick/Air) using `ev.isFast` / `ev.isLate`.
  static JudgeEvent _popupEventForHud(JudgeEvent ev, double visualMs) {
    final double popupDeltaMs;
    if (ev.isHeaven ||
        ev.kind == JudgeKind.miss ||
        (!ev.isFast && !ev.isLate)) {
      popupDeltaMs = 0.0;
    } else if (ev.isFast) {
      if (ev.kind == JudgeKind.justiceCritical) {
        popupDeltaMs = ev.deltaMs < -JudgeEvent.jhvDeadbandMs
            ? ev.deltaMs
            : -(JudgeEvent.jhvDeadbandMs + 1.0);
      } else {
        popupDeltaMs = ev.deltaMs < 0.0
            ? ev.deltaMs
            : -math.max(ev.deltaMs.abs(), 1.0);
      }
    } else {
      if (ev.kind == JudgeKind.justiceCritical) {
        popupDeltaMs = ev.deltaMs > JudgeEvent.jhvDeadbandMs
            ? ev.deltaMs
            : (JudgeEvent.jhvDeadbandMs + 1.0);
      } else {
        popupDeltaMs = ev.deltaMs > 0.0
            ? ev.deltaMs
            : math.max(ev.deltaMs.abs(), 1.0);
      }
    }
    return ev.copyWith(timeMs: visualMs, deltaMs: popupDeltaMs);
  }

  Future<void> _createFreshJudgeSession(CompiledChart chart) async {
    _session?.dispose();
    _soundedEventKeys.clear();
    _recentPopupEvents.clear();
    _lastHudFastLateDir = 0;
    _lastHudFastLateMs = -9999.0;
    _autoAirSynth = AutoAirSynthesizer.fromChart(chart);
    final timingAMs = _liveSettings.effectivePlayTimingOffsetMs;
    final timingBMs = _liveSettings.effectiveJudgeTimingOffsetMs;
    _session = await widget.controller.bridge.createSession(
      chart,
      judgeConfig: <String, dynamic>{
        'diffIdx': chart.diffIdx,
        'diff_idx': chart.diffIdx,
        'isCustom': _liveSettings.isCustom,
        'is_custom': _liveSettings.isCustom,
        'is120Hz': _liveSettings.is120Hz,
        'is_120hz': _liveSettings.is120Hz,
        if (_liveSettings.iniOverrideText != null &&
            _liveSettings.iniOverrideText!.isNotEmpty) ...<String, dynamic>{
          'iniOverrideText': _liveSettings.iniOverrideText,
          'ini_override_text': _liveSettings.iniOverrideText,
        },
        // Timing A (`playTimingOffsetMs`): shifts visual + judge + Answer Sound.
        'playTimingOffsetMs': timingAMs,
        'play_timing_offset_ms': timingAMs,
        'audioOffsetMs': timingAMs,
        'audio_offset_ms': timingAMs,
        // Timing B (`judgeTimingOffsetMs`): passed ONLY to the judge session.
        'judgeTimingOffsetMs': timingBMs,
        'judge_timing_offset_ms': timingBMs,
        'judgeOffsetMs': timingBMs,
        'judge_offset_ms': timingBMs,
        'autoPlay': _liveSettings.autoPlay,
        'auto_play': _liveSettings.autoPlay,
        'skillId': widget.controller.activeProfile.skillId,
      },
    );
    _snapshot = SessionSnapshot.empty;
    _hudStatsNotifier.value = HudStatsData.empty;
  }

  static (double, double) _sampleSlideLaneWidthAt(
    ChartNote note,
    double timeMs,
  ) {
    final pts = note.slidePoints;
    if (pts.length < 2) {
      return (note.lane.toDouble(), note.width.toDouble());
    }
    if (timeMs <= pts.first.timeMs) {
      return (pts.first.lane, pts.first.width);
    }
    if (timeMs >= pts.last.timeMs) {
      return (pts.last.lane, pts.last.width);
    }
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (timeMs >= a.timeMs && timeMs <= b.timeMs) {
        final span = b.timeMs - a.timeMs;
        final u = span <= 1e-6
            ? 1.0
            : ((timeMs - a.timeMs) / span).clamp(0.0, 1.0);
        return (a.lane + (b.lane - a.lane) * u, a.width + (b.width - a.width) * u);
      }
    }
    return (pts.last.lane, pts.last.width);
  }

  void _onTick(Duration elapsed) {
    if (!mounted || _loading || _isPaused || _finished) return;
    if (widget.showcaseMidSongMode) return;
    final chart = _chart;
    final session = _session;
    if (chart == null || session == null) return;

    _wallTimeSec = elapsed.inMicroseconds / 1000000.0;

    // Timing A (`playTimingOffsetMs`) drives visual scrolling & Answer Sound;
    // Timing B (`judgeTimingOffsetMs`) is applied exclusively inside the judge session.
    final timingAMs = _liveSettings.effectivePlayTimingOffsetMs;
    final timingBMs = _liveSettings.effectiveJudgeTimingOffsetMs;
    final audioEngine = widget.controller.audioEngine;
    final rawBgmMs = audioEngine.getRawBgmClockMs();
    final visualMs = rawBgmMs - timingAMs;

    // Read-only zero-allocation frame & PLL stutter telemetry (OPT-8 / AND-7).
    final pll = audioEngine.clockPll;
    GameplayPerfTelemetry.instance.recordFrame(
      elapsedMs: elapsed.inMicroseconds * 0.001,
      songTimeMs: visualMs,
      currentHardSyncCount: pll.hardSyncCount,
      isAudioStalled: pll.isAudioStalled,
    );

    // Handle A-B loop wraparound in practice mode
    if (_abLoopActive &&
        _abPointA != null &&
        _abPointB != null &&
        _abPointB! > _abPointA! + 250.0 &&
        visualMs >= _abPointB!) {
      _jumpToMs(_abPointA!);
      return;
    }

    // Trigger authentic Answer Sound synced to Timing A (`visualMs`).
    _stepAnswerSounds(visualMs);

    // Query 120Hz input substep queue (`List<InputSubstep>`) so intra-frame
    // rapid 0->1->0 press/release transitions are NEVER lost across FFI.
    final List<InputSubstep> rawSubsteps =
        widget.controller.inputCoordinator.stepSubsteps(nowMs: rawBgmMs);
    final InputFrameState latestManualFrame =
        widget.controller.inputCoordinator.lastFrame;

    final List<InputSubstep> orderedSubsteps;
    if (rawSubsteps.isEmpty) {
      orderedSubsteps = <InputSubstep>[
        InputSubstep(
          nowMs: rawBgmMs,
          sliderMask32: latestManualFrame.sliderMask32,
          airMask6: latestManualFrame.airMask6,
          airMotion: latestManualFrame.airMotion,
        ),
      ];
    } else if (rawSubsteps.length == 1) {
      orderedSubsteps = rawSubsteps;
    } else {
      bool isSorted = true;
      for (int i = 1; i < rawSubsteps.length; i++) {
        if (rawSubsteps[i].nowMs < rawSubsteps[i - 1].nowMs) {
          isSorted = false;
          break;
        }
      }
      orderedSubsteps = isSorted
          ? rawSubsteps
          : (List<InputSubstep>.from(rawSubsteps)
            ..sort((a, b) => a.nowMs.compareTo(b.nowMs)));
    }

    // Step judge session sequentially per ascending 120Hz substep, merging
    // Auto-Air per substep while keeping ground `sliderMask32` 100% manual.
    final autoAirActive = _liveSettings.autoAir && !_liveSettings.autoPlay;
    SessionSnapshot latestSnap = _snapshot;
    final frameStepEvents = _frameStepEventsScratch..clear();
    AutoAirFrame? lastAutoAirFrame;
    int lastSliderMask32 = latestManualFrame.sliderMask32;
    int lastAirMask6 = latestManualFrame.airMask6;
    int lastAirMotion = latestManualFrame.airMotion;

    for (final sub in orderedSubsteps) {
      int stepAirMask6 = sub.airMask6;
      int stepAirMotion = sub.airMotion;
      if (autoAirActive && _autoAirSynth != null) {
        final autoAirNowMs = sub.nowMs - timingAMs - timingBMs;
        final autoFrame = _autoAirSynth!.step(
          nowMs: autoAirNowMs,
          completedNoteIds: latestSnap.completedNoteIds,
        );
        lastAutoAirFrame = autoFrame;
        stepAirMask6 = autoFrame.airMask6;
        stepAirMotion = autoFrame.airMotion;
      }
      lastSliderMask32 = sub.sliderMask32;
      lastAirMask6 = stepAirMask6;
      lastAirMotion = stepAirMotion;

      latestSnap = session.step(
        nowMs: sub.nowMs,
        sliderMask32: sub.sliderMask32,
        airMask6: stepAirMask6,
        airMotion: stepAirMotion,
      );
      if (latestSnap.recentEvents.isNotEmpty) {
        frameStepEvents.addAll(latestSnap.recentEvents);
      }
    }

    final effectiveFrame =
        (lastSliderMask32 == latestManualFrame.sliderMask32 &&
                lastAirMask6 == latestManualFrame.airMask6 &&
                lastAirMotion == latestManualFrame.airMotion)
            ? latestManualFrame
            : InputFrameState(
                sliderMask32: lastSliderMask32,
                airMask6: lastAirMask6,
                airMotion: lastAirMotion,
                cellIntensities: latestManualFrame.cellIntensities,
                activePointerCount: latestManualFrame.activePointerCount,
              );

    // 1. Trigger authentic low-latency hit SFX using composite `(noteId, sfxStage, tickSeq)`
    //    dedup and append committed events into our persistent popup buffer:
    //    - `sfxStage == 1` (Flick Stage 1 touch-down): play Tap SE (0) ONLY, NO popup!
    //    - `sfxStage == 2` (Flick Stage 2 slash commit): play Slash SE (6) + popup & HUD F/L.
    //    - `sfxStage == 0` (normal note / sustain tick): normal hit SFX + popup & HUD F/L.
    final flMode = _liveSettings.effectiveFastLateDisplayMode;
    for (final ev in frameStepEvents) {
      final isNewEvent =
          _soundedEventKeys.add((ev.noteId, ev.sfxStage, ev.tickSeq));
      if (ev.sfxStage == 1) {
        if (isNewEvent) {
          widget.controller.audioEngine.triggerSfx(SfxKind.tap);
        }
        continue;
      }

      if (isNewEvent) {
        if (ev.sfxStage == 2) {
          if (ev.kind != JudgeKind.miss) {
            widget.controller.audioEngine.triggerHitSfx(
              NoteType.flick,
              ev.kind,
            );
          }
        } else {
          final noteType = _noteTypeById[ev.noteId] ??
              (ev.isAir ? NoteType.airUp : NoteType.tap);
          widget.controller.audioEngine.triggerHitSfx(noteType, ev.kind);
        }
      }

      final hudPopupEv = _popupEventForHud(ev, visualMs);
      _recentPopupEvents.add(hudPopupEv);

      if (!ev.isHeaven &&
          ev.kind != JudgeKind.miss &&
          (ev.isFast || ev.isLate) &&
          flMode.shouldDisplayFor(
            ev.kind,
            hudPopupEv.deltaMs,
            isHeaven: ev.isHeaven,
          )) {
        _lastHudFastLateDir = ev.isFast ? -1 : 1;
        _lastHudFastLateMs = visualMs;
      }
    }
    _recentPopupEvents.removeWhere((ev) {
      final age = visualMs - ev.timeMs;
      return age < -50.0 || age > 650.0;
    });
    if (_recentPopupEvents.length > 64) {
      _recentPopupEvents.removeRange(0, _recentPopupEvents.length - 64);
    }

    // 2. Trigger subtle periodic `holdTick` SFX while actively holding Hold/Slide
    //    using authoritative `litSustainNoteIds` (with fallback to `activeNoteIds`).
    final litIds = latestSnap.litSustainNoteIds.isNotEmpty
        ? latestSnap.litSustainNoteIds
        : latestSnap.activeNoteIds;
    bool hasActiveHoldOrSlide = false;
    int autoMask16 = 0;
    int autoAir6 = lastAutoAirFrame?.visualAirMask6 ?? 0;
    int autoAirDir = lastAutoAirFrame?.visualAirMotion ?? 0;

    for (final activeId in litIds) {
      final n = _noteById[activeId];
      if (n == null) continue;
      if (n.type == NoteType.hold ||
          n.type == NoteType.slide ||
          n.type == NoteType.slideCurve) {
        hasActiveHoldOrSlide = true;
        if (_liveSettings.autoPlay) {
          final (double curLane, double curWidth) =
              (n.type == NoteType.slide || n.type == NoteType.slideCurve)
                  ? _sampleSlideLaneWidthAt(n, visualMs)
                  : (n.lane.toDouble(), n.width.toDouble());
          final startLane = curLane.floor().clamp(0, 15);
          final endLane = (curLane + curWidth).ceil().clamp(1, 16);
          for (int k = startLane; k < endLane; k++) {
            autoMask16 |= (1 << k);
          }
        }
      } else if (n.type == NoteType.airHold &&
          (_liveSettings.autoPlay || _liveSettings.autoAir)) {
        autoAir6 |= 0x3F;
      }
    }

    if (hasActiveHoldOrSlide && visualMs - _lastHoldTickMs >= 125.0) {
      _lastHoldTickMs = visualMs;
      widget.controller.audioEngine.triggerHoldTickSfx(volumeScale: 0.42);
    }

    // 3. Drive real-time golden LED feedback on GroundSliderWidget for AutoPlay,
    //    Auto-Air & note hits using persistent timed events (full 150ms flash!)
    for (int i = _recentPopupEvents.length - 1; i >= 0; i--) {
      final ev = _recentPopupEvents[i];
      final age = visualMs - ev.timeMs;
      if (age < 0 || age > 150.0 || ev.kind == JudgeKind.miss) continue;
      for (int k = ev.lane; k < ev.lane + ev.width && k < 16; k++) {
        if (k >= 0) autoMask16 |= (1 << k);
      }
      if (ev.isAir) {
        autoAir6 |= 0x3F;
        final t = _noteTypeById[ev.noteId];
        autoAirDir = (t == NoteType.airDown ||
                t == NoteType.airDownLeft ||
                t == NoteType.airDownRight)
            ? -1
            : 1;
      }
    }

    final mergedSnap = latestSnap.copyWith(
      recentEvents: _recentPopupEventsView,
      activeNoteIds: litIds,
      litSustainNoteIds: latestSnap.litSustainNoteIds,
    );

    // OPT-3: Zero 120Hz top-level setState! Update mutable frame state, notify
    // event-driven HUD stats ONLY when values change, quantize Practice HUD
    // clock to 100ms, and dispatch direct VSync repaint to CustomPainters.
    _currentTimeMs = visualMs;
    _inputFrame = effectiveFrame;
    _snapshot = mergedSnap;
    _autoHighlightLaneMask16 = autoMask16;
    _autoAirMask6 = autoAir6;
    _autoAirMotion = autoAirDir;

    _frameNotifier.updateFrame(
      currentTimeMs: visualMs,
      wallTimeSec: _wallTimeSec,
      snapshot: mergedSnap,
      inputState: effectiveFrame,
      autoHighlightLaneMask16: autoMask16,
      autoAirMask6: autoAir6,
      autoAirMotion: autoAirDir,
    );

    final showFastLate = flMode != FastLateDisplayMode.off;
    final activeFastLateDir = (showFastLate &&
            _lastHudFastLateDir != 0 &&
            (visualMs - _lastHudFastLateMs) >= 0.0 &&
            (visualMs - _lastHudFastLateMs) <= 450.0)
        ? _lastHudFastLateDir
        : 0;
    if (!_hudStatsNotifier.value.matchesSnapshot(
      mergedSnap,
      liveFastLateDir: activeFastLateDir,
    )) {
      _hudStatsNotifier.value = HudStatsData.fromSnapshot(
        mergedSnap,
        liveFastLateDir: activeFastLateDir,
      );
    }

    final nextPracticeTenths = math.max(0, visualMs.floor()) ~/ 100;
    if (_practiceTimeTenthsNotifier.value != nextPracticeTenths) {
      _practiceTimeTenthsNotifier.value = nextPracticeTenths;
    }

    _frameNotifier.notifyFrame();

    // Auto-finish when chart ends (disabled while actively looping an A-B segment)
    final endTimeMs = math.max(chart.durationMs, 3000.0) + 1200.0;
    if (!_abLoopActive && visualMs >= endTimeMs) {
      _completeChart();
    }
  }

  Future<void> _completeChart() async {
    if (_finished) return;
    final chart = _chart;
    final session = _session;
    if (chart == null || session == null) return;

    _finished = true;
    _bootGeneration++;
    _ticker?.stop();
    _setGameplayPerfMode(false);
    GameplayPerfTelemetry.instance.endSong();
    await widget.controller.audioEngine.clearBgm();

    final isPracticeRun = _usedPracticeTools ||
        _liveSettings.autoPlay ||
        _abLoopActive ||
        (_liveSettings.playbackRate - 1.0).abs() > 0.01;

    final rawResult = session.finish(
      song: widget.song,
      chart: chart,
      practiceMode: isPracticeRun,
    );
    final savedResult = await widget.controller.submitPlayResult(
      rawResult,
      song: widget.song,
    );

    if (!mounted) return;
    widget.onFinished?.call(
      savedResult,
      _previousBestScore,
      _previousBestRating,
    );
  }

  Future<void> _jumpToMs(double targetMs) async {
    final chart = _chart;
    if (chart == null) return;
    final clamped =
        targetMs.clamp(0.0, math.max(1000.0, chart.durationMs)).toDouble();
    final timingAMs = _liveSettings.effectivePlayTimingOffsetMs;
    GameplayPerfTelemetry.instance.resetFrameDeltaAnchor();
    await _createFreshJudgeSession(chart);
    await widget.controller.audioEngine.seekBgm(
      math.max(0.0, clamped + timingAMs),
    );
    _resetAnswerSoundCursor(clamped);
    if (!mounted) return;
    _currentTimeMs = clamped;
    _lastHoldTickMs = clamped;
    _frameNotifier.updateFrame(
      currentTimeMs: clamped,
      wallTimeSec: _wallTimeSec,
      snapshot: _snapshot,
      inputState: _inputFrame,
      autoHighlightLaneMask16: 0,
      autoAirMask6: 0,
      autoAirMotion: 0,
    );
    _hudStatsNotifier.value = HudStatsData.fromSnapshot(_snapshot);
    _practiceTimeTenthsNotifier.value = math.max(0, clamped.floor()) ~/ 100;
    _frameNotifier.notifyFrame();
  }

  Future<void> _togglePause() async {
    if (_finished || _loading) return;
    if (_isPaused) {
      await widget.controller.audioEngine.resumeBgm();
      if (!mounted) return;
      GameplayPerfTelemetry.instance.resetFrameDeltaAnchor();
      setState(() => _isPaused = false);
      if (!widget.showcaseMidSongMode) {
        _setGameplayPerfMode(true);
        _ticker?.start();
      }
    } else {
      _ticker?.stop();
      _setGameplayPerfMode(false);
      GameplayPerfTelemetry.instance.resetFrameDeltaAnchor(
        publishSnapshot: true,
      );
      await widget.controller.audioEngine.pauseBgm();
      if (!mounted) return;
      setState(() => _isPaused = true);
    }
  }

  Future<void> _restartChart() async {
    _bootGeneration++;
    _ticker?.stop();
    _setGameplayPerfMode(false);
    GameplayPerfTelemetry.instance.endSong();
    await widget.controller.audioEngine.clearBgm();
    widget.controller.inputCoordinator.reset();
    if (!mounted || _disposed) return;
    await _bootSession();
  }

  Future<void> _exitGameplay() async {
    _bootGeneration++;
    _ticker?.stop();
    _setGameplayPerfMode(false);
    GameplayPerfTelemetry.instance.endSong();
    await widget.controller.audioEngine.clearBgm();
    if (!mounted || _disposed) return;
    widget.onExit?.call();
  }

  void _setPointA() {
    setState(() {
      _abPointA = _currentTimeMs;
      _usedPracticeTools = true;
      if (_abPointB != null && _abPointB! <= _abPointA!) {
        _abPointB = null;
      }
      _abLoopActive = _abPointA != null && _abPointB != null;
      _liveSettings = _liveSettings.copyWith(
        abLoopEnabled: _abLoopActive,
        abStartMs: _abPointA ?? 0.0,
      );
    });
  }

  void _setPointB() {
    setState(() {
      _abPointB = _currentTimeMs;
      _usedPracticeTools = true;
      if (_abPointA == null || _abPointA! >= _abPointB!) {
        _abPointA = math.max(0.0, _currentTimeMs - 5000.0);
      }
      _abLoopActive = true;
      _liveSettings = _liveSettings.copyWith(
        abLoopEnabled: true,
        abStartMs: _abPointA ?? 0.0,
        abEndMs: _abPointB ?? 30000.0,
      );
    });
  }

  void _clearAbLoop() {
    setState(() {
      _abPointA = null;
      _abPointB = null;
      _abLoopActive = false;
      _liveSettings = _liveSettings.copyWith(abLoopEnabled: false);
    });
  }

  Future<void> _changePlaybackRate(double rate) async {
    final clamped = rate.clamp(0.5, 1.5);
    setState(() {
      if ((clamped - 1.0).abs() > 0.01) {
        _usedPracticeTools = true;
      }
      _liveSettings = _liveSettings.copyWith(playbackRate: clamped);
    });
    await widget.controller.audioEngine.setPlaybackRate(clamped);
  }

  Future<void> _toggleAutoPlay(bool enabled) async {
    final chart = _chart;
    setState(() {
      if (enabled) _usedPracticeTools = true;
      _liveSettings = _liveSettings.copyWith(autoPlay: enabled);
    });
    if (chart != null) {
      await _createFreshJudgeSession(chart);
      if (!mounted) return;
      _frameNotifier.updateFrame(
        currentTimeMs: _currentTimeMs,
        wallTimeSec: _wallTimeSec,
        snapshot: _snapshot,
        inputState: _inputFrame,
        autoHighlightLaneMask16: 0,
        autoAirMask6: 0,
        autoAirMotion: 0,
      );
      _frameNotifier.notifyFrame();
    }
  }

  void _updateLiveLayoutSettings(GameplaySettings next) {
    if (next.hiddenTouchpadMode != _liveSettings.hiddenTouchpadMode) {
      widget.controller.inputCoordinator.slider.resetPointers();
    }
    setState(() {
      _liveSettings = next;
    });
    // Immediately apply live BGM & SFX volumes without waiting for async disk flush.
    widget.controller.audioEngine.setVolumes(
      bgm: next.bgmVolume,
      sfx: next.sfxVolume,
    );
    // Persist layout, hidden touchpad, judge display & volume settings immediately
    // without overriding practice flags.
    final persisted = widget.controller.settings.copyWith(
      sliderHeightRatio: next.sliderHeightRatio,
      sliderWidthRatio: next.sliderWidthRatio,
      highwayWidthRatio: next.highwayWidthRatio,
      highwayHeightRatio: next.highwayHeightRatio,
      highwayTiltAngle: next.highwayTiltAngle,
      hiddenTouchpadMode: next.hiddenTouchpadMode,
      hiddenTouchpadJudgeLineBottomRatio:
          next.hiddenTouchpadJudgeLineBottomRatio,
      hiddenTouchpadHeightRatio: next.hiddenTouchpadHeightRatio,
      hiddenTouchpadWidthRatio: next.hiddenTouchpadWidthRatio,
      hiddenTouchpadBottomOffsetRatio: next.hiddenTouchpadBottomOffsetRatio,
      showHiddenTouchpadGuide: next.showHiddenTouchpadGuide,
      judgePosition: next.judgePosition,
      judgeDisplayMode: next.judgeDisplayMode,
      fastLateDisplayMode: next.effectiveFastLateDisplayMode,
      fieldInfoDisplayMode: next.fieldInfoDisplayMode,
      showJudgeStatsHud: next.showJudgeStatsHud,
      bgmVolume: next.bgmVolume,
      sfxVolume: next.sfxVolume,
    );
    unawaited(widget.controller.updateSettings(persisted));
  }

  static T _cycleEnum<T>(List<T> values, T current, int delta) {
    final idx = values.indexOf(current);
    final nextIdx = (idx + delta + values.length) % values.length;
    return values[nextIdx];
  }

  @override
  void dispose() {
    _disposed = true;
    _bootGeneration++;
    _ticker?.stop();
    _ticker?.dispose();
    _setGameplayPerfMode(false);
    GameplayPerfTelemetry.instance.endSong();
    _frameNotifier.dispose();
    _hudStatsNotifier.dispose();
    _practiceTimeTenthsNotifier.dispose();
    _session?.dispose();
    _stageAtlas?.dispose();
    widget.controller.audioEngine.clearBgm();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return _ArcadeLoadingBackdrop(
        title: widget.song.translatedTitle ?? widget.song.title,
      );
    }

    if (_loadError != null || _chart == null) {
      return _ArcadeErrorBackdrop(
        message: _loadError ?? '无法初始化谱面会话',
        onExit: _exitGameplay,
      );
    }

    final chart = _chart!;
    final showPracticeInitially = !widget.showcaseMidSongMode &&
        (_liveSettings.autoPlay ||
            _liveSettings.abLoopEnabled ||
            (_liveSettings.playbackRate - 1.0).abs() > 0.01);

    return ColoredBox(
      color: const Color(0xFF10203E),
      child: LayoutBuilder(
        builder: (context, rootConstraints) {
          final rootW = rootConstraints.maxWidth.isFinite
              ? rootConstraints.maxWidth
              : MediaQuery.sizeOf(context).width;
          final topPadding = MediaQuery.paddingOf(context).top;
          final hudClearance =
              GameplayStageView.topHudHeightForWidth(rootW) + topPadding;

          return Stack(
            fit: StackFit.expand,
            children: [
              // Interactive brushed-metal 32-cell Ground Slider (or zero-space
              // HiddenImmersiveTouchpad) + 3-mode Air + Keyboard + 120fps 3D Stage
              ChuniInputSurface(
                coordinator: widget.controller.inputCoordinator,
                settings: _liveSettings,
                topSafeClearance: hudClearance,
                suppressHiddenTouchpadGuide: _isPaused,
                showKeyHints:
                    !widget.showcaseMidSongMode &&
                    defaultTargetPlatform == TargetPlatform.windows,
                autoHighlightLaneMask16: _autoHighlightLaneMask16,
                autoAirMask6: _autoAirMask6,
                autoAirMotion: _autoAirMotion,
                repaintListenable: _frameNotifier,
                autoHighlightLaneMask16Provider: () =>
                    _frameNotifier.autoHighlightLaneMask16,
                autoAirMask6Provider: () => _frameNotifier.autoAirMask6,
                autoAirMotionProvider: () => _frameNotifier.autoAirMotion,
                child: GameplayStageView(
                  chart: chart,
                  snapshot: _snapshot,
                  inputState: _inputFrame,
                  settings: _liveSettings,
                  currentTimeMs: _currentTimeMs,
                  song: widget.song,
                  wallTimeSec: _wallTimeSec,
                  textureAtlas: _stageAtlas,
                  engineBridge: widget.controller.bridge,
                  forceCanvasFallback: widget.forceCanvasFallback,
                  showBuiltInPracticeBar: false,
                  frameNotifier: _frameNotifier,
                  hudStatsListenable: _hudStatsNotifier,
                  warmupPipelineOnFirstPaint: !widget.forceCanvasFallback &&
                      !widget.showcaseMidSongMode,
                  onPausePressed:
                      widget.showcaseMidSongMode ? null : _togglePause,
                  onRestartPressed: _restartChart,
                  onExitPressed: _exitGameplay,
                ),
              ),

          // Side-docked AUTO AIR badge + Practice HUD Overlay, dynamically
          // placed in the left wing margin below JC/J/A/M stats (or upper-right
          // wing on short/compact screens) so they NEVER overlap the 3D highway!
          // LayoutBuilder runs ONLY on viewport/settings changes (NEVER 120Hz!).
          if (!widget.showcaseMidSongMode)
            LayoutBuilder(
              builder: (context, constraints) {
                final stageSize = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                final hudH = GameplayStageView.topHudHeightForWidth(
                  stageSize.width,
                );
                final showStats = _liveSettings.showJudgeStatsHud;
                final showFastLate =
                    _liveSettings.effectiveFastLateDisplayMode !=
                        FastLateDisplayMode.off;
                final showAutoAir =
                    _liveSettings.autoAir && !_liveSettings.autoPlay;

                final statsBottom = showStats
                    ? (hudH + 8.0 + (showFastLate ? 116.0 : 78.0))
                    : hudH;

                // Verify dynamically against the 3D highway left rail so the
                // side dock stays 100% outside all 16 lanes at every aspect ratio.
                final proj = HighwayProjection.fromSettings(
                  viewportSize: stageSize,
                  settings: _liveSettings,
                  topHudHeight: hudH + topPadding,
                );
                final topLeftX = proj.screenXAt(0.0, 1.0);
                final botLeftX = proj.screenXAt(0.0, 0.0);
                final spanY = math.max(1.0, proj.judgeY - proj.vanishingY);
                const double dockWidth = 124.0;
                const double dockCollapsedH = 52.0;

                return ValueListenableBuilder<HudStatsData>(
                  valueListenable: _hudStatsNotifier,
                  builder: (context, stats, _) {
                    final showHeavenOrAjc = showStats &&
                        (stats.isAllJusticeCritical || stats.heavenCombo > 0);
                    final showLiveFlFlash = showStats &&
                        showFastLate &&
                        stats.liveFastLateDir != 0;

                    double nextLeftY =
                        showStats ? (statsBottom + 8.0) : (hudH + 12.0);
                    final double heavenAjcTop = nextLeftY;
                    if (showHeavenOrAjc) {
                      nextLeftY += 28.0;
                    }
                    final double liveFlTop = nextLeftY;
                    if (showLiveFlFlash) {
                      nextLeftY += 26.0;
                    }
                    final double autoAirTop = nextLeftY;
                    final double leftDockTop = showAutoAir
                        ? (autoAirTop + 32.0)
                        : (showStats ? (nextLeftY + 2.0) : (hudH + 8.0));

                    final tBot = ((leftDockTop +
                                dockCollapsedH -
                                proj.vanishingY) /
                            spanY)
                        .clamp(0.0, 1.0);
                    final leftRailXAtBottom =
                        topLeftX + (botLeftX - topLeftX) * tBot;
                    final fitsLeftDock =
                        (leftDockTop + dockCollapsedH) < (proj.judgeY - 8.0) &&
                            (10.0 + dockWidth + 10.0) <= leftRailXAtBottom;

                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (showHeavenOrAjc)
                          Positioned(
                            top: heavenAjcTop,
                            left: 10,
                            child: SafeArea(
                              bottom: false,
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: ArcadeParallelogramStrip(
                                    key: stats.isAllJusticeCritical
                                        ? const Key('gameplay_ajc_hud_badge')
                                        : const Key(
                                            'gameplay_heaven_combo_hud_badge',
                                          ),
                                    skewOffset: 7,
                                    color: stats.isAllJusticeCritical
                                        ? const Color(0xF2FFE100)
                                        : const Color(0xE60D1C38),
                                    borderColor: stats.isAllJusticeCritical
                                        ? ArcadeXversePalette.xverseCyan
                                        : ArcadeXversePalette.xverseGold,
                                    borderWidth: 1.6,
                                    showStripes: false,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (stats.isAllJusticeCritical) ...[
                                          const Text(
                                            'AJC',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 1.2,
                                              color:
                                                  ArcadeXversePalette.xverseInk,
                                            ),
                                          ),
                                          if (stats.heavenCombo > 0)
                                            const SizedBox(width: 6),
                                        ],
                                        if (stats.heavenCombo > 0)
                                          Text(
                                            'JHV ${stats.heavenCombo}',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.8,
                                              color: stats.isAllJusticeCritical
                                                  ? const Color(0xFF0369A1)
                                                  : const Color(0xFFFFE885),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (showLiveFlFlash)
                          Positioned(
                            top: liveFlTop,
                            left: 10,
                            child: SafeArea(
                              bottom: false,
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: ArcadeParallelogramStrip(
                                    key: const Key(
                                      'gameplay_live_fast_late_badge',
                                    ),
                                    skewOffset: 7,
                                    color: stats.liveFastLateDir < 0
                                        ? const Color(0xE60B2A3D)
                                        : const Color(0xE63B0A24),
                                    borderColor: stats.liveFastLateDir < 0
                                        ? ArcadeXversePalette.xverseCyan
                                        : ArcadeXversePalette.xverseMagenta,
                                    borderWidth: 1.5,
                                    showStripes: false,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 2.5,
                                    ),
                                    child: Text(
                                      stats.liveFastLateDir < 0
                                          ? 'FAST'
                                          : 'LATE',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.4,
                                        color: stats.liveFastLateDir < 0
                                            ? const Color(0xFF56D4FF)
                                            : const Color(0xFFFF7A90),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (showAutoAir)
                          Positioned(
                            top: autoAirTop,
                            left: 10,
                            child: SafeArea(
                              bottom: false,
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: ArcadeParallelogramStrip(
                                    key: const Key(
                                      'gameplay_auto_air_hud_badge',
                                    ),
                                    skewOffset: 8,
                                    color: const Color(0xE60B2A3D),
                                    borderColor: ArcadeXversePalette.xverseCyan,
                                    borderWidth: 1.8,
                                    showStripes: false,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: Color(0xFF00E5FF),
                                            shape: BoxShape.circle,
                                          ),
                                          child: SizedBox(width: 7, height: 7),
                                        ),
                                        SizedBox(width: 6),
                                        Text(
                                          'AUTO AIR',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 1.4,
                                            color: Color(0xFFE0F9FF),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          top: fitsLeftDock ? leftDockTop : (hudH + 8.0),
                          left: fitsLeftDock ? 10.0 : null,
                          right: fitsLeftDock ? null : 10.0,
                          child: SafeArea(
                            bottom: false,
                            child: RepaintBoundary(
                              child: ValueListenableBuilder<int>(
                                valueListenable: _practiceTimeTenthsNotifier,
                                builder: (context, tenths, _) =>
                                    PracticeHudOverlay(
                                  key: const Key('gameplay_practice_hud_dock'),
                                  currentMs: tenths * 100.0,
                                  totalDurationMs:
                                      math.max(1000.0, chart.durationMs),
                                  playbackRate: _liveSettings.playbackRate,
                                  autoPlay: _liveSettings.autoPlay,
                                  isPaused: _isPaused,
                                  abLoopEnabled: _abLoopActive,
                                  abStartMs: _abPointA,
                                  abEndMs: _abPointB,
                                  dock: fitsLeftDock
                                      ? PracticeHudDock.left
                                      : PracticeHudDock.side,
                                  initiallyExpanded: showPracticeInitially,
                                  applySafeArea: false,
                                  onSeekMs: _jumpToMs,
                                  onSetPointA: _setPointA,
                                  onSetPointB: _setPointB,
                                  onClearAbLoop: _clearAbLoop,
                                  onJumpToA: _abPointA != null
                                      ? () => _jumpToMs(_abPointA!)
                                      : null,
                                  onPlaybackRateChanged: _changePlaybackRate,
                                  onToggleAutoPlay: _toggleAutoPlay,
                                  onTogglePause: _togglePause,
                                  onRestart: _restartChart,
                                  onExit: _exitGameplay,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),

          // Bright X-VERSE Slanted Arcade Pause Console (ZERO Material buttons/icons!)
          if (_isPaused)
            Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0x880C162A)),
                // Live translucent cyan touch bounds & JUDGE LINE preview while paused
                if (_liveSettings.hiddenTouchpadMode)
                  Positioned.fill(
                    child: HiddenTouchpadPreviewOverlay(
                      settings: _liveSettings,
                      topSafeClearance: hudClearance,
                      interactivePreview: true,
                    ),
                  ),
                Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: ArcadeSlantedPlate(
                    width: 430,
                    backgroundColor: ArcadeXversePalette.xverseOffWhite,
                    borderColor: ArcadeXversePalette.xverseCyan,
                    accentColor: ArcadeXversePalette.xverseYellow,
                    accentWidth: 8.0,
                    padding: const EdgeInsets.fromLTRB(26, 18, 22, 18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'TRACK PAUSED',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2.0,
                            color: ArcadeXversePalette.xverseInk,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.song.translatedTitle ?? widget.song.title,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334E7A),
                          ),
                        ),
                        if (_liveSettings.autoAir &&
                            !_liveSettings.autoPlay) ...[
                          const SizedBox(height: 6),
                          Center(
                            child: ArcadeParallelogramStrip(
                              key: const Key('gameplay_pause_auto_air_badge'),
                              skewOffset: 7,
                              color: const Color(0xFFE0F7FF),
                              borderColor: ArcadeXversePalette.xverseCyan,
                              borderWidth: 1.6,
                              showStripes: false,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 3,
                              ),
                              child: const Text(
                                'AUTO AIR · ON',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.2,
                                  color: Color(0xFF0369A1),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),

                        // Compact Live Slider & Upper Highway Geometry Controls
                        Container(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          decoration: BoxDecoration(
                            color: const Color(0xF5FFFFFF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: ArcadeXversePalette.xverseCyan,
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      '触控板与轨道尺寸 · LIVE SCALE',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.6,
                                        color: Color(0xFF0369A1),
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    key: const Key('gameplay_pause_sync_1to1'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        highwayWidthRatio:
                                            _liveSettings.hiddenTouchpadMode
                                                ? _liveSettings
                                                    .hiddenTouchpadWidthRatio
                                                : _liveSettings.sliderWidthRatio,
                                      ),
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ArcadeXversePalette.xverseYellow,
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: ArcadeXversePalette
                                              .xverseNavyOutline,
                                          width: 1.2,
                                        ),
                                      ),
                                      child: const Text(
                                        '1:1 对齐',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          color: ArcadeXversePalette.xverseInk,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              // Touchpad Mode 1-Tap Switcher: 实体手台 / 隐藏触摸板
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      '触控模式',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w900,
                                        color: ArcadeXversePalette.xverseInk,
                                      ),
                                    ),
                                  ),
                                  _PauseModePillButton(
                                    key: const Key('pause_touchpad_mode_deck'),
                                    label: '实体手台',
                                    selected: !_liveSettings.hiddenTouchpadMode,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        hiddenTouchpadMode: false,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  _PauseModePillButton(
                                    key: const Key('pause_touchpad_mode_hidden'),
                                    label: '隐藏触摸板',
                                    selected: _liveSettings.hiddenTouchpadMode,
                                    activeColor: ArcadeXversePalette.xverseCyan,
                                    activeTextColor:
                                        ArcadeXversePalette.xverseWhite,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        hiddenTouchpadMode: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (_liveSettings.hiddenTouchpadMode) ...[
                                _PauseCompactScaleRow(
                                  label: '判定线高度',
                                  valueText:
                                      '${(_liveSettings.hiddenTouchpadJudgeLineBottomRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_hidden_judge_line_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_hidden_judge_line_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadJudgeLineBottomRatio:
                                          double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadJudgeLineBottomRatio -
                                                0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadJudgeLineBottomRatio:
                                          double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadJudgeLineBottomRatio +
                                                0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _PauseCompactScaleRow(
                                  label: '触控区高度',
                                  valueText:
                                      '${(_liveSettings.hiddenTouchpadHeightRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_hidden_touch_height_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_hidden_touch_height_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadHeightRatio: double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadHeightRatio -
                                                0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadHeightRatio: double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadHeightRatio +
                                                0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _PauseCompactScaleRow(
                                  label: '触控区宽度',
                                  valueText:
                                      '${(_liveSettings.hiddenTouchpadWidthRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_hidden_touch_width_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_hidden_touch_width_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadWidthRatio: double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadWidthRatio -
                                                0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadWidthRatio: double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadWidthRatio +
                                                0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _PauseCompactScaleRow(
                                  label: '触控底边距',
                                  valueText:
                                      '${(_liveSettings.hiddenTouchpadBottomOffsetRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_hidden_touch_bottom_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_hidden_touch_bottom_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadBottomOffsetRatio:
                                          double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadBottomOffsetRatio -
                                                0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      hiddenTouchpadBottomOffsetRatio:
                                          double.parse(
                                        (_liveSettings
                                                    .hiddenTouchpadBottomOffsetRatio +
                                                0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _PauseCompactScaleRow(
                                  label: '范围引导线',
                                  valueText:
                                      _liveSettings.showHiddenTouchpadGuide
                                          ? '开'
                                          : '关',
                                  decKey: const Key(
                                    'pause_hidden_touch_guide_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_hidden_touch_guide_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      showHiddenTouchpadGuide: !_liveSettings
                                          .showHiddenTouchpadGuide,
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      showHiddenTouchpadGuide: !_liveSettings
                                          .showHiddenTouchpadGuide,
                                    ),
                                  ),
                                ),
                              ] else ...[
                                _PauseCompactScaleRow(
                                  label: '触控板高度',
                                  valueText:
                                      '${(_liveSettings.sliderHeightRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_slider_height_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_slider_height_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      sliderHeightRatio: double.parse(
                                        (_liveSettings.sliderHeightRatio - 0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      sliderHeightRatio: double.parse(
                                        (_liveSettings.sliderHeightRatio + 0.02)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                _PauseCompactScaleRow(
                                  label: '触控板宽度',
                                  valueText:
                                      '${(_liveSettings.sliderWidthRatio * 100).round()}%',
                                  decKey: const Key(
                                    'pause_slider_width_dec',
                                  ),
                                  incKey: const Key(
                                    'pause_slider_width_inc',
                                  ),
                                  onDecrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      sliderWidthRatio: double.parse(
                                        (_liveSettings.sliderWidthRatio - 0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                  onIncrement: () => _updateLiveLayoutSettings(
                                    _liveSettings.copyWith(
                                      sliderWidthRatio: double.parse(
                                        (_liveSettings.sliderWidthRatio + 0.05)
                                            .toStringAsFixed(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '上方轨道宽度',
                                valueText:
                                    '${(_liveSettings.highwayWidthRatio * 100).round()}%',
                                decKey: const Key(
                                  'pause_highway_width_dec',
                                ),
                                incKey: const Key(
                                  'pause_highway_width_inc',
                                ),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayWidthRatio: double.parse(
                                      (_liveSettings.highwayWidthRatio - 0.05)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayWidthRatio: double.parse(
                                      (_liveSettings.highwayWidthRatio + 0.05)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '上方轨道大小',
                                valueText:
                                    '${(_liveSettings.highwayHeightRatio * 100).round()}%',
                                decKey: const Key(
                                  'pause_highway_height_dec',
                                ),
                                incKey: const Key(
                                  'pause_highway_height_inc',
                                ),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayHeightRatio: double.parse(
                                      (_liveSettings.highwayHeightRatio - 0.05)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayHeightRatio: double.parse(
                                      (_liveSettings.highwayHeightRatio + 0.05)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '轨道斜度 (TILT)',
                                valueText:
                                    '${_liveSettings.highwayTiltAngle.toStringAsFixed(1)}°',
                                decKey: const Key('pause_highway_tilt_dec'),
                                incKey: const Key('pause_highway_tilt_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayTiltAngle: double.parse(
                                      (_liveSettings.highwayTiltAngle -
                                              ChuniLayoutMath
                                                  .highwayTiltAngleStep)
                                          .clamp(
                                            ChuniLayoutMath.minHighwayTiltAngle,
                                            ChuniLayoutMath.maxHighwayTiltAngle,
                                          )
                                          .toStringAsFixed(1),
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    highwayTiltAngle: double.parse(
                                      (_liveSettings.highwayTiltAngle +
                                              ChuniLayoutMath
                                                  .highwayTiltAngleStep)
                                          .clamp(
                                            ChuniLayoutMath.minHighwayTiltAngle,
                                            ChuniLayoutMath.maxHighwayTiltAngle,
                                          )
                                          .toStringAsFixed(1),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                alignment: WrapAlignment.end,
                                children: [
                                  _PauseModePillButton(
                                    key: const Key(
                                      'pause_highway_tilt_preset_low',
                                    ),
                                    label: '13.5° 低趴',
                                    selected:
                                        (_liveSettings.highwayTiltAngle - 13.5)
                                                .abs() <
                                            0.05,
                                    activeColor: ArcadeXversePalette.xverseCyan,
                                    activeTextColor:
                                        ArcadeXversePalette.xverseWhite,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        highwayTiltAngle: 13.5,
                                      ),
                                    ),
                                  ),
                                  _PauseModePillButton(
                                    key: const Key(
                                      'pause_highway_tilt_reset_arcade',
                                    ),
                                    label: '15.8° 街机',
                                    selected: (_liveSettings.highwayTiltAngle -
                                                ChuniLayoutMath
                                                    .authenticHighwayTiltPreset)
                                            .abs() <
                                        0.05,
                                    activeColor: ArcadeXversePalette.xverseSky,
                                    activeTextColor:
                                        ArcadeXversePalette.xverseWhite,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        highwayTiltAngle: ChuniLayoutMath
                                            .authenticHighwayTiltPreset,
                                      ),
                                    ),
                                  ),
                                  _PauseModePillButton(
                                    key: const Key(
                                      'pause_highway_tilt_reset_default',
                                    ),
                                    label: '20.5° 默认',
                                    selected: (_liveSettings.highwayTiltAngle -
                                                ChuniLayoutMath
                                                    .defaultHighwayTiltAngle)
                                            .abs() <
                                        0.05,
                                    activeColor:
                                        ArcadeXversePalette.xverseYellow,
                                    activeTextColor:
                                        ArcadeXversePalette.xverseInk,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        highwayTiltAngle: ChuniLayoutMath
                                            .defaultHighwayTiltAngle,
                                      ),
                                    ),
                                  ),
                                  _PauseModePillButton(
                                    key: const Key(
                                      'pause_highway_tilt_preset_steep',
                                    ),
                                    label: '26.0° 陡倾',
                                    selected:
                                        (_liveSettings.highwayTiltAngle - 26.0)
                                                .abs() <
                                            0.05,
                                    activeColor:
                                        ArcadeXversePalette.xverseMagenta,
                                    activeTextColor:
                                        ArcadeXversePalette.xverseWhite,
                                    onTap: () => _updateLiveLayoutSettings(
                                      _liveSettings.copyWith(
                                        highwayTiltAngle: 26.0,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Compact Live Authentic CHUNITHM Judge Display Controls
                        Container(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          decoration: BoxDecoration(
                            color: const Color(0xF5FFFFFF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: ArcadeXversePalette.xverseGold,
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                '判定表示設定 · JUDGE DISPLAY',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                  color: Color(0xFFB45309),
                                ),
                              ),
                              const SizedBox(height: 6),
                              _PauseCompactScaleRow(
                                label: '判定位置 (地/下/中/上/天)',
                                valueText: _liveSettings.judgePosition.labelZh,
                                decKey: const Key('pause_judge_pos_dec'),
                                incKey: const Key('pause_judge_pos_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    judgePosition: _cycleEnum(
                                      JudgePosition.values,
                                      _liveSettings.judgePosition,
                                      -1,
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    judgePosition: _cycleEnum(
                                      JudgePosition.values,
                                      _liveSettings.judgePosition,
                                      1,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '判定表示',
                                valueText:
                                    _liveSettings.judgeDisplayMode.labelZh,
                                decKey: const Key('pause_judge_disp_dec'),
                                incKey: const Key('pause_judge_disp_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    judgeDisplayMode: _cycleEnum(
                                      JudgeDisplayMode.values,
                                      _liveSettings.judgeDisplayMode,
                                      -1,
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    judgeDisplayMode: _cycleEnum(
                                      JudgeDisplayMode.values,
                                      _liveSettings.judgeDisplayMode,
                                      1,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: 'FAST / LATE',
                                valueText: _liveSettings
                                    .effectiveFastLateDisplayMode.labelZh,
                                decKey: const Key('pause_fastlate_dec'),
                                incKey: const Key('pause_fastlate_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    fastLateDisplayMode: _cycleEnum(
                                      FastLateDisplayMode.values,
                                      _liveSettings
                                          .effectiveFastLateDisplayMode,
                                      -1,
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    fastLateDisplayMode: _cycleEnum(
                                      FastLateDisplayMode.values,
                                      _liveSettings
                                          .effectiveFastLateDisplayMode,
                                      1,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '轨道中央信息',
                                valueText:
                                    _liveSettings.fieldInfoDisplayMode.labelZh,
                                decKey: const Key('pause_field_info_dec'),
                                incKey: const Key('pause_field_info_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    fieldInfoDisplayMode: _cycleEnum(
                                      FieldInfoDisplayMode.values,
                                      _liveSettings.fieldInfoDisplayMode,
                                      -1,
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    fieldInfoDisplayMode: _cycleEnum(
                                      FieldInfoDisplayMode.values,
                                      _liveSettings.fieldInfoDisplayMode,
                                      1,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '实时判定统计 HUD',
                                valueText:
                                    _liveSettings.showJudgeStatsHud ? 'ON' : 'OFF',
                                decKey: const Key('pause_judge_hud_dec'),
                                incKey: const Key('pause_judge_hud_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    showJudgeStatsHud:
                                        !_liveSettings.showJudgeStatsHud,
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    showJudgeStatsHud:
                                        !_liveSettings.showJudgeStatsHud,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Compact Live BGM & Hit-SFX Volume Steppers (0% - 100%)
                        Container(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          decoration: BoxDecoration(
                            color: const Color(0xF5FFFFFF),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: ArcadeXversePalette.xverseMagenta,
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                '音量設定 · AUDIO VOLUME',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                  color: Color(0xFFBE185D),
                                ),
                              ),
                              const SizedBox(height: 6),
                              _PauseCompactScaleRow(
                                label: 'BGM 音量',
                                valueText:
                                    '${(_liveSettings.bgmVolume * 100).round()}%',
                                decKey: const Key('pause_bgm_vol_dec'),
                                incKey: const Key('pause_bgm_vol_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    bgmVolume: double.parse(
                                      (_liveSettings.bgmVolume - 0.05)
                                          .clamp(0.0, 1.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    bgmVolume: double.parse(
                                      (_liveSettings.bgmVolume + 0.05)
                                          .clamp(0.0, 1.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              _PauseCompactScaleRow(
                                label: '按键音音量',
                                valueText:
                                    '${(_liveSettings.sfxVolume * 100).round()}%',
                                decKey: const Key('pause_sfx_vol_dec'),
                                incKey: const Key('pause_sfx_vol_inc'),
                                onDecrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    sfxVolume: double.parse(
                                      (_liveSettings.sfxVolume - 0.05)
                                          .clamp(0.0, 1.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                                onIncrement: () => _updateLiveLayoutSettings(
                                  _liveSettings.copyWith(
                                    sfxVolume: double.parse(
                                      (_liveSettings.sfxVolume + 0.05)
                                          .clamp(0.0, 1.0)
                                          .toStringAsFixed(2),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        ArcadeTactileButton(
                          key: const Key('gameplay_pause_resume'),
                          onPressed: _togglePause,
                          primaryColor: ArcadeXversePalette.xverseYellow,
                          secondaryColor: ArcadeXversePalette.xverseGold,
                          child: const Center(
                            child: Text(
                              'RESUME · 继续游玩',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: ArcadeXversePalette.xverseInk,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ArcadeTactileButton(
                          key: const Key('gameplay_pause_restart'),
                          onPressed: _restartChart,
                          primaryColor: ArcadeXversePalette.xverseWhite,
                          secondaryColor: ArcadeXversePalette.xverseSilver,
                          child: const Center(
                            child: Text(
                              'RETRY · 重新开始',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: ArcadeXversePalette.xverseInk,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ArcadeTactileButton(
                          key: const Key('gameplay_pause_finish_now'),
                          onPressed: _completeChart,
                          primaryColor: ArcadeXversePalette.xverseSky,
                          secondaryColor: ArcadeXversePalette.xverseCyan,
                          child: const Center(
                            child: Text(
                              'RESULT · 提前结算',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: ArcadeXversePalette.xverseWhite,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ArcadeTactileButton(
                          key: const Key('gameplay_pause_exit'),
                          onPressed: _exitGameplay,
                          primaryColor: const Color(0xFFFF5277),
                          secondaryColor: const Color(0xFFD6284F),
                          child: const Center(
                            child: Text(
                              'MUSIC SELECT · 返回选曲',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: ArcadeXversePalette.xverseWhite,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                ),
              ],
            ),
            ],
          );
        },
      ),
    );
  }
}

class _PauseModePillButton extends StatelessWidget {
  const _PauseModePillButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.activeColor = ArcadeXversePalette.xverseYellow,
    this.activeTextColor = ArcadeXversePalette.xverseInk,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color activeColor;
  final Color activeTextColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? activeColor : ArcadeXversePalette.xverseOffWhite,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: selected
                ? ArcadeXversePalette.xverseNavyOutline
                : const Color(0xFF94A3B8),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w900,
            color: selected ? activeTextColor : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }
}

class _PauseCompactScaleRow extends StatelessWidget {
  const _PauseCompactScaleRow({
    required this.label,
    required this.valueText,
    required this.decKey,
    required this.incKey,
    required this.onDecrement,
    required this.onIncrement,
  });

  final String label;
  final String valueText;
  final Key decKey;
  final Key incKey;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w900,
              color: ArcadeXversePalette.xverseInk,
            ),
          ),
        ),
        GestureDetector(
          key: decKey,
          behavior: HitTestBehavior.opaque,
          onTap: onDecrement,
          child: Container(
            width: 26,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ArcadeXversePalette.xverseOffWhite,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: ArcadeXversePalette.xverseNavyOutline,
                width: 1.4,
              ),
            ),
            child: const Text(
              '−',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseInk,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 62,
          child: Text(
            valueText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0369A1),
            ),
          ),
        ),
        GestureDetector(
          key: incKey,
          behavior: HitTestBehavior.opaque,
          onTap: onIncrement,
          child: Container(
            width: 26,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ArcadeXversePalette.xverseOffWhite,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: ArcadeXversePalette.xverseNavyOutline,
                width: 1.4,
              ),
            ),
            child: const Text(
              '+',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: ArcadeXversePalette.xverseInk,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ArcadeLoadingBackdrop extends StatelessWidget {
  const _ArcadeLoadingBackdrop({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFFFF8D6),
            Color(0xFFE6F4FF),
            Color(0xFFCFE8FF),
          ],
        ),
      ),
      child: Center(
        child: ArcadeSlantedPlate(
          width: 440,
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseCyan,
          accentColor: ArcadeXversePalette.xverseYellow,
          accentWidth: 8.0,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'NOW LOADING...',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 3.0,
                  color: ArcadeXversePalette.xverseCyan,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArcadeErrorBackdrop extends StatelessWidget {
  const _ArcadeErrorBackdrop({
    required this.message,
    required this.onExit,
  });

  final String message;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFFFF5D6),
            Color(0xFFEAF4FF),
          ],
        ),
      ),
      child: Center(
        child: ArcadeSlantedPlate(
          width: 420,
          backgroundColor: ArcadeXversePalette.xverseWhite,
          borderColor: ArcadeXversePalette.xverseMagenta,
          accentColor: ArcadeXversePalette.xverseMagenta,
          accentWidth: 8.0,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'CHART LOAD ERROR',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.8,
                  color: ArcadeXversePalette.xverseMagenta,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: ArcadeXversePalette.xverseInk,
                ),
              ),
              const SizedBox(height: 18),
              ArcadeTactileButton(
                onPressed: onExit,
                primaryColor: ArcadeXversePalette.xverseYellow,
                secondaryColor: ArcadeXversePalette.xverseGold,
                child: const Text(
                  'RETURN · 返回选曲',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: ArcadeXversePalette.xverseInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
