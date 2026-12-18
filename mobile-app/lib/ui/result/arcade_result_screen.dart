import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../arcade_assets/arcade_assets.dart';
import '../../audio/audio.dart';
import '../../core_types/interfaces.dart';
import '../../core_types/models.dart';
import 'result_atlas_specs.dart';
import 'result_backdrop_and_portrait.dart';
import 'result_rank_stamp.dart';
import 'result_telemetry_panels.dart';

/// 100% Authentic Bright CHUNITHM X-VERSE (`v2.50` / `Mate`) Arcade Result
/// Screen (Screen 6 in `specs/authentic_ui_blueprint.md`).
///
/// Built exclusively on `package:flutter/widgets.dart` (ZERO Material widgets,
/// ZERO dark `#070A14` panels, ZERO vertical page scroll):
/// - Bright sunlit X-VERSE sky backdrop (`CHU_UI_Common_BK_00_Mate.dds` +
///   scrolling clouds + `x_verse_x` prism + diagonal mecha light rays)
/// - Optional top `headerBar` slot (mounts `ArcadePlayerHeaderBar`)
/// - Left stage: Giant `1080x1080` authentic character portrait
///   (`A000/ddsImage/*_00.dds` + `CHU_Result_chara_mask_00_v10.dds`)
/// - Center-right: Song Jacket + Difficulty slanted tag + Giant metallic bitmap
///   score (`CHU_UI_Result_score_NUM_01_v250.dds`) + `NEW RECORD!!` / `+DELTA`
///   + slam-in Rank Stamp (`CHU_UI_Result_Rank_00.dds`) + Clear/FC/AJ/AJC ribbons
/// - Lower telemetry row: 4-color bitmap Judge Breakdown (`C_judge_window_v250`),
///   embedded 7-column Fast/Late Bias Graph (`graph_s`) with one-tap offset
///   apply, and 10-tier Rating Delta (`CHU_UI_Result_score_NUM_00.dds`) +
///   expandable pure-arcade Best 30 / New 20 drawer
/// - Bottom slanted `RETRY` and `NEXT / SONG SELECT` arcade pedals
/// - Supports `skipEntryAnimations: true` for instant crisp settled captures.
class ArcadeResultScreen extends StatefulWidget {
  const ArcadeResultScreen({
    super.key,
    required this.result,
    this.song,
    this.profile,
    this.best30,
    this.new20,
    this.previousBestScore,
    this.previousProfileRating,
    this.previousBestRating,
    this.currentJudgeOffsetMs = 0.0,
    this.clearLabel,
    this.isCleared,
    this.characterPortraitPath,
    this.jacketPath,
    this.headerBar,
    this.atlas,
    this.audioEngine,
    this.bridge,
    this.skipEntryAnimations = false,
    this.initiallyExpandedRatingDrawer = false,
    this.onApplyJudgeOffsetSuggestion,
    this.onRetry,
    this.onReturnToSelect,
  });

  final PlayResult result;
  final SongEntry? song;
  final PlayerProfile? profile;
  final List<RatingRecord>? best30;
  final List<RatingRecord>? new20;
  final int? previousBestScore;

  /// Player's total profile rating *before* this play (e.g. `16.72`), enabling
  /// `16.72 -> 16.85  ▲+0.13` animated rating delta & `SfxKind.ratingUp`.
  final double? previousProfileRating;

  /// Optional previous single-song rating best for this chart.
  final double? previousBestRating;

  final double currentJudgeOffsetMs;

  /// Optional explicit Clear Stamp label (`CLEAR`, `HARD`, `BRAVE`, `ABSOLUTE`,
  /// `CATASTROPHY`, `FAILED`).
  final String? clearLabel;

  /// Optional explicit clear status override. Defaults to
  /// `result.score >= 500000 && result.rank.toUpperCase() != 'D'`.
  final bool? isCleared;

  /// Optional explicit VFS/DDS path for the giant left-stage character portrait.
  final String? characterPortraitPath;

  /// Optional explicit VFS/DDS path for the `300x300` song jacket.
  final String? jacketPath;

  /// Optional top persistent header slot (e.g., `ArcadePlayerHeaderBar`).
  final Widget? headerBar;

  /// Injectable [ArcadeTextureAtlas] (defaults to [ArcadeTextureAtlas.instance]).
  final ArcadeTextureAtlas? atlas;

  /// Optional [ChuniAudioEngine] for result BGM, rank stamp SFX, and rating-up SFX.
  final ChuniAudioEngine? audioEngine;

  /// Optional [ChuniEngineBridge] forwarded for VFS/jacket fallback decoding.
  final ChuniEngineBridge? bridge;

  /// When `true`, settles all entry animations immediately (`1.0`) and freezes
  /// background loop phase so `--capture-showcase` captures frame-1 cleanly.
  final bool skipEntryAnimations;

  /// Opens the custom Best 30 / New 20 arcade drawer immediately on mount.
  final bool initiallyExpandedRatingDrawer;

  /// Called with the suggested new `judgeOffsetMs` on one-tap offset apply.
  final ValueChanged<double>? onApplyJudgeOffsetSuggestion;
  final VoidCallback? onRetry;
  final VoidCallback? onReturnToSelect;

  @override
  State<ArcadeResultScreen> createState() => _ArcadeResultScreenState();
}

class _ArcadeResultScreenState extends State<ArcadeResultScreen>
    with TickerProviderStateMixin {
  late final AnimationController _entryController;
  late final AnimationController _loopController;
  late ArcadeTextureAtlas _atlas;
  late ResultTimingAnalysis _timingAnalysis;

  ui.Image? _portraitImage;
  ui.Image? _jacketImage;
  int _assetLoadToken = 0;

  bool _rankStampSfxFired = false;
  bool _ratingUpSfxFired = false;

  bool _ratingDrawerOpen = false;
  int _selectedRatingTab = 0; // 0 = Best 30, 1 = New 20
  bool _offsetApplied = false;

  bool get _effectiveCleared {
    if (widget.isCleared != null) return widget.isCleared!;
    return widget.result.score >= 500000 &&
        widget.result.rank.trim().toUpperCase() != 'D';
  }

  bool get _isNewRecord {
    if (widget.result.practiceMode) return false;
    if (widget.previousBestScore == null) return true;
    return widget.result.score > widget.previousBestScore!;
  }

  List<RatingRecord> get _effectiveBest30 =>
      widget.best30 ?? widget.profile?.best30 ?? const <RatingRecord>[];

  List<RatingRecord> get _effectiveNew20 =>
      widget.new20 ?? widget.profile?.new20 ?? const <RatingRecord>[];

  double get _currentProfileRating {
    final profileRating = widget.profile?.totalRating;
    if (profileRating != null && profileRating > 0) return profileRating;
    final calc = ChuniRatingMath.calculateTotalRating(
      _effectiveBest30,
      _effectiveNew20,
    );
    return calc > 0 ? calc : widget.result.singleRating;
  }

  double? get _effectivePrevProfileRating => widget.previousProfileRating;

  double get _profileRatingDelta {
    final prev = _effectivePrevProfileRating;
    if (prev == null) return 0.0;
    return _currentProfileRating - prev;
  }

  @override
  void initState() {
    super.initState();
    _atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
    if (widget.bridge != null && _atlas.bridge == null) {
      _atlas.configure(bridge: widget.bridge);
    }
    _timingAnalysis = _buildAuthenticTimingAnalysis(widget.result);
    _ratingDrawerOpen = widget.initiallyExpandedRatingDrawer;

    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _loopController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    );

    _startAudioBgm();

    if (widget.skipEntryAnimations) {
      _entryController.value = 1.0;
      _loopController.value = 0.25;
      _fireSettledAudioCuesImmediately();
    } else {
      _entryController.addListener(_onEntryTick);
      _entryController.forward();
      _loopController.repeat();
    }

    _warmResultTextures();
  }

  @override
  void didUpdateWidget(covariant ArcadeResultScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.atlas != widget.atlas) {
      _atlas = widget.atlas ?? ArcadeTextureAtlas.instance;
      _warmResultTextures();
    }
    if (oldWidget.result != widget.result) {
      _timingAnalysis = _buildAuthenticTimingAnalysis(widget.result);
      _offsetApplied = false;
      _warmResultTextures();
    }
    if (oldWidget.characterPortraitPath != widget.characterPortraitPath ||
        oldWidget.jacketPath != widget.jacketPath ||
        oldWidget.profile?.characterId != widget.profile?.characterId ||
        oldWidget.song?.jacketRelPath != widget.song?.jacketRelPath) {
      _warmResultTextures();
    }
  }

  @override
  void dispose() {
    _entryController.removeListener(_onEntryTick);
    _entryController.dispose();
    _loopController.dispose();
    super.dispose();
  }

  void _startAudioBgm() {
    final audio = widget.audioEngine;
    if (audio == null) return;
    final bgmKind = _effectiveCleared
        ? ArcadeBgmKind.resultClear
        : ArcadeBgmKind.resultFail;
    unawaited(audio.playSystemBgm(bgmKind, bridge: widget.bridge));
  }

  void _fireSettledAudioCuesImmediately() {
    final audio = widget.audioEngine;
    if (audio == null) return;
    if (!_rankStampSfxFired) {
      _rankStampSfxFired = true;
      audio.triggerRankStamp();
    }
    if (!_ratingUpSfxFired && _profileRatingDelta > 0.004) {
      _ratingUpSfxFired = true;
      audio.triggerRatingUp();
    }
  }

  void _onEntryTick() {
    final audio = widget.audioEngine;
    if (audio == null) return;
    final t = _entryController.value;
    if (!_rankStampSfxFired && t >= 0.44) {
      _rankStampSfxFired = true;
      audio.triggerRankStamp();
    }
    if (!_ratingUpSfxFired && t >= 0.68 && _profileRatingDelta > 0.004) {
      _ratingUpSfxFired = true;
      audio.triggerRatingUp();
    }
  }

  void _warmResultTextures() {
    final token = ++_assetLoadToken;

    // 1. Preload all Screen 6 surfboard textures into atlas cache
    final futures = <Future<ui.Image?>>[];
    for (final path in ResultAtlasSpecs.allResultTextures) {
      if (_atlas.getCached(path) == null) {
        futures.add(_atlas.loadTexture(path));
      }
    }
    if (futures.isNotEmpty) {
      Future.wait<ui.Image?>(futures).then((_) {
        if (!mounted || token != _assetLoadToken) return;
        setState(() {});
      });
    }

    // 2. Load song jacket (300x300 DDS)
    final jacketRel = ResultAtlasSpecs.jacketPathFor(
      song: widget.song,
      musicId: widget.result.musicId,
      explicitJacketPath: widget.jacketPath,
    );
    final cachedJacket = _atlas.getCached(jacketRel);
    if (cachedJacket != null) {
      _jacketImage = cachedJacket;
    } else {
      _atlas.loadTexture(jacketRel).then((img) {
        if (!mounted || token != _assetLoadToken) return;
        if (img != null && img != _jacketImage) {
          setState(() => _jacketImage = img);
        }
      });
    }

    // 3. Load giant 1080x1080 character portrait (A000/ddsImage/*_00.dds)
    final candidates = ResultAtlasSpecs.characterPortraitCandidates(
      explicitPortraitPath: widget.characterPortraitPath,
      characterId: widget.profile?.characterId,
    );
    for (final c in candidates) {
      final cached = _atlas.getCached(c);
      if (cached != null) {
        _portraitImage = cached;
        return;
      }
    }
    _loadFirstAvailablePortrait(candidates, token);
  }

  Future<void> _loadFirstAvailablePortrait(
    List<String> candidates,
    int token,
  ) async {
    for (final path in candidates) {
      final img = await _atlas.loadTexture(path);
      if (!mounted || token != _assetLoadToken) return;
      if (img != null) {
        if (img != _portraitImage) {
          setState(() => _portraitImage = img);
        }
        return;
      }
    }
  }

  void _handleRetry() {
    widget.audioEngine?.triggerConfirm();
    widget.onRetry?.call();
  }

  void _handleReturnToSelect() {
    widget.audioEngine?.triggerConfirm();
    widget.onReturnToSelect?.call();
  }

  void _handleApplyOffset(double suggestedTotal) {
    widget.audioEngine?.triggerConfirm();
    setState(() => _offsetApplied = true);
    widget.onApplyJudgeOffsetSuggestion?.call(suggestedTotal);
  }

  void _toggleRatingDrawer() {
    widget.audioEngine?.triggerConfirm();
    setState(() => _ratingDrawerOpen = !_ratingDrawerOpen);
  }

  double _interval(double t, double begin, double end) {
    if (t <= begin) return 0.0;
    if (t >= end) return 1.0;
    return ((t - begin) / (end - begin)).clamp(0.0, 1.0);
  }

  /// Resolves authentic Combo Honor Ribbon (`AJC` / `AJ` / `FC`), prioritizing
  /// the explicit `isAllJusticeCritical` flag from native/Dart `ScoreCalc`.
  static ArcadeComboHonorKind _resolveComboHonor(PlayResult r) {
    if (r.isAllJusticeCritical) {
      return ArcadeComboHonorKind.allJusticeCritical;
    }
    return ResultAtlasSpecs.comboHonorFor(r);
  }

  /// Builds 7-column timing analysis backed directly by authentic `Cat 0`
  /// `cat0JudgeDetail` (`[fastAtk, fastJus, fastJcr, jhv, lateJcr, lateJus, lateAtk]`)
  /// and strictly `Cat 0` `fastCount` / `lateCount` when available, falling back
  /// cleanly to [ResultTimingAnalysis.fromResult] for legacy/synthetic results.
  static ResultTimingAnalysis _buildAuthenticTimingAnalysis(PlayResult result) {
    final detail = result.cat0JudgeDetail;
    if (detail.length == 7) {
      final cat0Total = detail.fold<int>(0, (a, b) => a + b);
      if (cat0Total > 0) {
        final cols = List<int>.unmodifiable(detail);
        final cat0Fast = cols[0] + cols[1] + cols[2];
        final cat0Late = cols[4] + cols[5] + cols[6];
        final useResultFl =
            (result.fastCount + result.lateCount) > 0 || (cat0Fast + cat0Late) == 0;
        final fastCount = useResultFl ? result.fastCount : cat0Fast;
        final lateCount = useResultFl ? result.lateCount : cat0Late;

        final deltas = result.deltaHistoryMs;
        double meanMs;
        double stdDevMs;
        if (deltas.isNotEmpty) {
          double sum = 0.0;
          for (final d in deltas) {
            sum += d;
          }
          meanMs = sum / deltas.length;
          double sq = 0.0;
          for (final d in deltas) {
            final diff = d - meanMs;
            sq += diff * diff;
          }
          stdDevMs = math.sqrt(sq / deltas.length);
        } else {
          final weightedSum = (cols[0] * -78.0) +
              (cols[1] * -48.0) +
              (cols[2] * -24.0) +
              (cols[4] * 24.0) +
              (cols[5] * 48.0) +
              (cols[6] * 78.0);
          meanMs = weightedSum / cat0Total;
          stdDevMs = (fastCount + lateCount) > 0 ? 18.5 : 4.2;
        }
        final suggested = (-meanMs).clamp(-50.0, 50.0);
        return ResultTimingAnalysis(
          sampleCount: cat0Total,
          meanMs: meanMs,
          stdDevMs: stdDevMs,
          fastCount: fastCount,
          lateCount: lateCount,
          sevenColumnCounts: cols,
          suggestedOffsetDeltaMs: (suggested * 10).round() / 10.0,
        );
      }
    }
    return ResultTimingAnalysis.fromResult(result);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final diff = Difficulty.fromIndex(r.diffIdx);
    final clearStamp = ArcadeResultClearStamp.resolve(
      clearLabel: widget.clearLabel,
      isCleared: _effectiveCleared,
    );
    final comboHonor = _resolveComboHonor(r);

    return FocusableActionDetector(
      autofocus: true,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): _ResultNextIntent(),
        SingleActivator(LogicalKeyboardKey.space): _ResultNextIntent(),
        SingleActivator(LogicalKeyboardKey.keyR): _ResultRetryIntent(),
        SingleActivator(LogicalKeyboardKey.escape): _ResultCloseDrawerIntent(),
      },
      actions: <Type, Action<Intent>>{
        _ResultNextIntent: CallbackAction<_ResultNextIntent>(
          onInvoke: (_) {
            if (_ratingDrawerOpen) {
              setState(() => _ratingDrawerOpen = false);
            } else {
              _handleReturnToSelect();
            }
            return null;
          },
        ),
        _ResultRetryIntent: CallbackAction<_ResultRetryIntent>(
          onInvoke: (_) {
            _handleRetry();
            return null;
          },
        ),
        _ResultCloseDrawerIntent: CallbackAction<_ResultCloseDrawerIntent>(
          onInvoke: (_) {
            if (_ratingDrawerOpen) {
              setState(() => _ratingDrawerOpen = false);
            }
            return null;
          },
        ),
      },
      child: DefaultTextStyle(
        style: const TextStyle(
          color: ArcadeXversePalette.xverseInk,
          fontFamily: 'Segoe UI',
          decoration: TextDecoration.none,
        ),
        child: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            _entryController,
            _loopController,
          ]),
          builder: (context, _) {
            final entryT = _entryController.value;
            final loopT = _loopController.value;

            final charaProgress = _interval(entryT, 0.0, 0.36);
            final scoreProgress = Curves.easeOutCubic.transform(
              _interval(entryT, 0.04, 0.50),
            );
            final rankSlamProgress = _interval(entryT, 0.44, 0.68);
            final ratingProgress = _interval(entryT, 0.60, 0.96);

            final animatedScore = widget.skipEntryAnimations
                ? r.score
                : (r.score * scoreProgress).round();

            return Stack(
              key: const Key('arcade_result_screen_root'),
              fit: StackFit.expand,
              children: <Widget>[
                // Z0: Edge-to-edge bright sunlit X-VERSE sky backdrop
                ArcadeResultBackdrop(
                  atlas: _atlas,
                  loopPhase: loopT,
                  isCleared: _effectiveCleared,
                ),

                // Z1..Z4: Canonical 1920x1080 fixed-viewport arcade composition
                SafeArea(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.contain,
                      alignment: Alignment.center,
                      child: SizedBox(
                        width: 1920,
                        height: 1080,
                        child: _buildCanonical1080pCanvas(
                          result: r,
                          diff: diff,
                          clearStamp: clearStamp,
                          comboHonor: comboHonor,
                          animatedScore: animatedScore,
                          charaProgress: charaProgress,
                          rankSlamProgress: rankSlamProgress,
                          ratingProgress: ratingProgress,
                          loopPhase: loopT,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCanonical1080pCanvas({
    required PlayResult result,
    required Difficulty diff,
    required ArcadeResultClearStamp clearStamp,
    required ArcadeComboHonorKind comboHonor,
    required int animatedScore,
    required double charaProgress,
    required double rankSlamProgress,
    required double ratingProgress,
    required double loopPhase,
  }) {
    final result01Img = _atlas.getCached(ResultAtlasSpecs.resultFrame01);
    final scoreBannerImg = _atlas.getCached(ResultAtlasSpecs.resultScoreBanner);
    final largeScoreImg = _atlas.getCached(ResultAtlasSpecs.resultScoreNumLarge);
    final smallNumImg = _atlas.getCached(ResultAtlasSpecs.resultScoreNumSmall);
    final scoreBatchImg = _atlas.getCached(ResultAtlasSpecs.resultScoreBatch);
    final rankAtlasImg = _atlas.getCached(ResultAtlasSpecs.resultRanks);
    final ratingPlatesImg =
        _atlas.getCached(ResultAtlasSpecs.commonRatingPlates);
    final timeTitleImg = _atlas.getCached(ResultAtlasSpecs.timeTitleSheet);
    final charaMaskImg = _atlas.getCached(ResultAtlasSpecs.resultCharaMask);

    final scoreDelta = widget.previousBestScore != null
        ? result.score - widget.previousBestScore!
        : null;

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        // Z1: Left Stage — Giant Authentic 1080x1080 Character Portrait
        Positioned(
          left: -48,
          top: 175,
          child: ArcadeResultCharacterStage(
            characterName: ResultAtlasSpecs.friendlyCharacterName(
              widget.profile?.characterName,
              characterId: widget.profile?.characterId,
            ),
            portraitImage: _portraitImage,
            maskImage: charaMaskImg,
            entryProgress: charaProgress,
            loopPhase: loopPhase,
          ),
        ),

        // Z1.5: Top Persistent Header Bar Slot (or built-in authentic RESULT marquee)
        if (widget.headerBar != null)
          Positioned(
            key: const Key('arcade_result_header_slot'),
            left: 0,
            top: 0,
            right: 0,
            height: 165,
            child: widget.headerBar!,
          )
        else
          Positioned(
            left: 0,
            top: 0,
            right: 0,
            height: 150,
            child: _buildBuiltInResultHeader(
              timeTitleImg: timeTitleImg,
              isPractice: result.practiceMode,
            ),
          ),

        // Z2a: Song Info Banner (300x300 Jacket + Slanted Difficulty Tag + Title/Artist)
        Positioned(
          left: 540,
          top: 168,
          width: 1336,
          height: 112,
          child: _buildSongInfoBanner(result: result, diff: diff),
        ),

        // Z2b: Hero Giant Bitmap Score, NEW RECORD/Delta, Honor Ribbons & Slam-In Rank Stamp
        Positioned(
          left: 540,
          top: 290,
          width: 1336,
          height: 264,
          child: _buildHeroScoreShowcase(
            result: result,
            animatedScore: animatedScore,
            scoreDelta: scoreDelta,
            clearStamp: clearStamp,
            comboHonor: comboHonor,
            rankSlamProgress: rankSlamProgress,
            result01Img: result01Img,
            scoreBannerImg: scoreBannerImg,
            largeScoreImg: largeScoreImg,
            smallNumImg: smallNumImg,
            scoreBatchImg: scoreBatchImg,
            rankAtlasImg: rankAtlasImg,
          ),
        ),

        // Z3: Lower Telemetry Row (Judge Breakdown | Fast/Late Bias | Rating Delta)
        Positioned(
          left: 540,
          top: 566,
          width: 1336,
          height: 398,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ArcadeJudgeBreakdownPanel(
                result: result,
                result01Image: result01Img,
                smallNumImage: smallNumImg,
                width: 406,
                height: 398,
              ),
              const SizedBox(width: 18),
              ArcadeFastLateBiasPanel(
                analysis: _timingAnalysis,
                currentJudgeOffsetMs: widget.currentJudgeOffsetMs,
                offsetApplied: _offsetApplied,
                result01Image: result01Img,
                onApplyJudgeOffset: widget.onApplyJudgeOffsetSuggestion != null
                    ? _handleApplyOffset
                    : null,
                width: 456,
                height: 398,
              ),
              const SizedBox(width: 18),
              ArcadeRatingDeltaPanel(
                singleSongRating: result.singleRating,
                currentProfileRating: _currentProfileRating,
                previousProfileRating: _effectivePrevProfileRating,
                animationProgress: ratingProgress,
                best30Count: _effectiveBest30.length,
                new20Count: _effectiveNew20.length,
                result01Image: result01Img,
                ratingPlatesImage: ratingPlatesImg,
                smallNumImage: smallNumImg,
                onToggleRatingDrawer: _toggleRatingDrawer,
                width: 438,
                height: 398,
              ),
            ],
          ),
        ),

        // Z4: Bottom Slanted Arcade Action Buttons (RETRY & NEXT / SONG SELECT)
        Positioned(
          left: 540,
          top: 976,
          width: 1336,
          height: 82,
          child: _buildBottomActionPedals(result: result),
        ),

        // Z5: Optional Expandable Best 30 / New 20 Custom Arcade Drawer
        if (_ratingDrawerOpen)
          ArcadeRatingDrawerOverlay(
            selectedTab: _selectedRatingTab,
            best30: _effectiveBest30,
            new20: _effectiveNew20,
            highlightMusicId: result.musicId,
            highlightDiffIdx: result.diffIdx,
            onSelectTab: (tab) {
              widget.audioEngine?.triggerDiffSwitch();
              setState(() => _selectedRatingTab = tab);
            },
            onClose: () {
              widget.audioEngine?.triggerCancel();
              setState(() => _ratingDrawerOpen = false);
            },
          ),
      ],
    );
  }

  Widget _buildBuiltInResultHeader({
    required ui.Image? timeTitleImg,
    required bool isPractice,
  }) {
    final playerName = widget.profile?.displayName ?? 'CHUNIMATE';
    return Stack(
      children: <Widget>[
        // Top-Left compact player nameplate tag
        Positioned(
          left: 28,
          top: 22,
          child: ArcadeSlantedPlate(
            backgroundColor: const Color(0xF5FFFFFF),
            borderColor: ArcadeXversePalette.xverseCyan,
            accentColor: ArcadeXversePalette.xverseYellow,
            accentWidth: 8,
            borderWidth: 2.5,
            skewOffset: 16,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Text(
                  'PLAYER',
                  style: TextStyle(
                    color: Color(0xFF0284C7),
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  playerName,
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(width: 16),
                ArcadeParallelogramStrip(
                  color: ArcadeXversePalette.xverseYellow,
                  borderColor: ArcadeXversePalette.xverseNavyOutline,
                  borderWidth: 1.5,
                  skewOffset: 8,
                  showStripes: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  child: Text(
                    'RATING ${_currentProfileRating.toStringAsFixed(2)}',
                    style: const TextStyle(
                      color: ArcadeXversePalette.xverseInk,
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Top-Center authentic RESULT title marquee
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: timeTitleImg != null
                ? SizedBox(
                    width: 680,
                    height: 112,
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        Positioned(
                          top: 0,
                          child: ArcadeSprite(
                            image: timeTitleImg,
                            crop: ResultAtlasSpecs.headerTitleAccentCrop,
                            width: 660,
                            height: 28,
                            fit: BoxFit.contain,
                          ),
                        ),
                        Positioned(
                          top: 18,
                          child: ArcadeSprite(
                            image: timeTitleImg,
                            crop: ResultAtlasSpecs.headerResultTitleCrop,
                            width: 660,
                            height: 92,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ],
                    ),
                  )
                : ArcadeParallelogramStrip(
                    width: 540,
                    height: 68,
                    skewOffset: 24,
                    gradient: const LinearGradient(
                      colors: <Color>[
                        Color(0xFFFFE100),
                        Color(0xFFFFF59D),
                        Color(0xFFFFFFFF),
                      ],
                    ),
                    borderColor: ArcadeXversePalette.xverseNavyOutline,
                    borderWidth: 3.0,
                    child: const Center(
                      child: ArcadeOutlinedText(
                        'TRACK RESULT',
                        fontSize: 32,
                        letterSpacing: 6.0,
                        fillColor: ArcadeXversePalette.xverseWhite,
                        outlineColor: ArcadeXversePalette.xverseNavyOutline,
                        outlineWidth: 5.0,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
          ),
        ),

        // Top-Right mode badge
        Positioned(
          right: 44,
          top: 26,
          child: ArcadeParallelogramStrip(
            color: isPractice
                ? const Color(0xFFFF4081)
                : ArcadeXversePalette.xverseCyan,
            borderColor: ArcadeXversePalette.xverseWhite,
            borderWidth: 2.0,
            skewOffset: 14,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              isPractice ? 'PRACTICE MODE' : 'CHUNITHM X-VERSE',
              style: const TextStyle(
                color: ArcadeXversePalette.xverseWhite,
                fontSize: 14,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.6,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSongInfoBanner({
    required PlayResult result,
    required Difficulty diff,
  }) {
    final diffPalette = ResultAtlasSpecs.difficultyColors(diff);
    final artist = (widget.song?.artist.trim().isNotEmpty ?? false)
        ? widget.song!.artist
        : 'CHUNITHM X-VERSE ORIGINAL';

    return ArcadeSlantedPlate(
      key: const Key('arcade_result_song_banner'),
      backgroundColor: const Color(0xF8FFFFFF),
      borderColor: diffPalette.primary,
      accentColor: diffPalette.primary,
      accentWidth: 10,
      borderWidth: 2.8,
      skewOffset: 16,
      chamfer: 10,
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 10),
      child: Row(
        children: <Widget>[
          // Authentic 300x300 Song Jacket DDS
          Container(
            key: const Key('arcade_result_song_jacket'),
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              color: const Color(0xFFE0F2FE),
              border: Border.all(
                color: ArcadeXversePalette.xverseNavyOutline,
                width: 2.5,
              ),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0x330F1B33),
                  offset: Offset(2, 3),
                  blurRadius: 4,
                ),
              ],
            ),
            child: _jacketImage != null
                ? ArcadeSprite(
                    image: _jacketImage,
                    width: 88,
                    height: 88,
                    fit: BoxFit.cover,
                  )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          diff.shortLabel,
                          style: TextStyle(
                            color: diffPalette.primary,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          result.constant.toStringAsFixed(1),
                          style: const TextStyle(
                            color: ArcadeXversePalette.xverseInk,
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),

          const SizedBox(width: 18),

          // Difficulty Slanted Tag + Decimal Constant + Title & Artist
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    ArcadeParallelogramStrip(
                      key: const Key('arcade_result_difficulty_tag'),
                      color: diffPalette.primary,
                      borderColor: diffPalette.border,
                      borderWidth: 2.0,
                      skewOffset: 10,
                      showStripes: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 3,
                      ),
                      child: Text(
                        '${diff.shortLabel}  ${result.constant.toStringAsFixed(1)}',
                        style: const TextStyle(
                          color: ArcadeXversePalette.xverseWhite,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      diff.displayName,
                      style: TextStyle(
                        color: diffPalette.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                    if (widget.song?.genre.isNotEmpty ?? false) ...<Widget>[
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          border: Border.all(
                            color: const Color(0xFFCBD5E1),
                            width: 1.2,
                          ),
                        ),
                        child: Text(
                          widget.song!.translatedGenre ?? widget.song!.genre,
                          style: const TextStyle(
                            color: Color(0xFF475569),
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  result.songTitle,
                  key: const Key('arcade_result_song_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ArcadeXversePalette.xverseInk,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 14),

          // Constant & Sync summary block on right edge
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                'CONST ${result.constant.toStringAsFixed(1)}',
                style: const TextStyle(
                  color: Color(0xFF0284C7),
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: result.syncedOnline
                      ? const Color(0xFFE6FAEC)
                      : const Color(0xFFFFF8D6),
                  border: Border.all(
                    color: result.syncedOnline
                        ? const Color(0xFF22B84A)
                        : ArcadeXversePalette.xverseGold,
                    width: 1.5,
                  ),
                ),
                child: Text(
                  result.practiceMode
                      ? 'PRACTICE'
                      : (result.syncedOnline ? 'ONLINE SYNCED' : 'LOCAL SAVED'),
                  style: TextStyle(
                    color: result.syncedOnline
                        ? const Color(0xFF15803D)
                        : const Color(0xFFB45309),
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeroScoreShowcase({
    required PlayResult result,
    required int animatedScore,
    required int? scoreDelta,
    required ArcadeResultClearStamp clearStamp,
    required ArcadeComboHonorKind comboHonor,
    required double rankSlamProgress,
    required ui.Image? result01Img,
    required ui.Image? scoreBannerImg,
    required ui.Image? largeScoreImg,
    required ui.Image? smallNumImg,
    required ui.Image? scoreBatchImg,
    required ui.Image? rankAtlasImg,
  }) {
    final scoreFontSpec = ResultAtlasSpecs.giantScoreFontSpec(result.score);
    final smallSpec = ResultAtlasSpecs.smallDeltaFontSpec();
    final formattedScore = ArcadeBitmapNumberText.formatScore(animatedScore);
    final isNewRecord = _isNewRecord;

    final String? formattedDelta;
    if (scoreDelta != null) {
      final sign = scoreDelta >= 0 ? '+' : '-';
      formattedDelta =
          '$sign${ArcadeBitmapNumberText.formatScore(scoreDelta.abs())}';
    } else {
      formattedDelta = null;
    }

    return ArcadeSlantedPlate(
      key: const Key('arcade_result_hero_score_panel'),
      backgroundColor: const Color(0xFAFFFFFF),
      borderColor: ArcadeXversePalette.xverseGold,
      accentColor: ArcadeXversePalette.xverseYellow,
      accentWidth: 10,
      borderWidth: 3.0,
      skewOffset: 16,
      chamfer: 12,
      padding: EdgeInsets.zero,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          // Subtle authentic 9-slice score window texture overlay
          if (result01Img != null)
            Opacity(
              opacity: 0.16,
              child: ArcadeNineSlice(
                image: result01Img,
                sourceRect: ResultAtlasSpecs.scoreFrameSourceRect,
                centerSlice: ResultAtlasSpecs.scoreFrameCenterSlice,
              ),
            ),

          // Corner mecha decals from CHU_UI_Result_01_v16.dds
          if (result01Img != null) ...<Widget>[
            Positioned(
              left: 16,
              top: 8,
              child: Opacity(
                opacity: 0.55,
                child: ArcadeSprite(
                  image: result01Img,
                  crop: ResultAtlasSpecs.scoreDecoLeftCrop,
                  width: 96,
                  height: 54,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned(
              right: 16,
              bottom: 8,
              child: Opacity(
                opacity: 0.55,
                child: ArcadeSprite(
                  image: result01Img,
                  crop: ResultAtlasSpecs.scoreDecoRightCrop,
                  width: 96,
                  height: 52,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ],

          // Main two-column hero score + slam-in rank stamp layout
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 16, 26, 14),
            child: Row(
              children: <Widget>[
                // Left/Center: Score Header, NEW RECORD + Delta, Giant Bitmap Score, Honor Ribbons
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      // Top row: High-contrast SCORE header tab + NEW RECORD!! + score delta
                      Row(
                        children: <Widget>[
                          ArcadeParallelogramStrip(
                            color: const Color(0xFFFF6D00),
                            borderColor: ArcadeXversePalette.xverseNavyOutline,
                            borderWidth: 2.0,
                            skewOffset: 10,
                            showStripes: false,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 3,
                            ),
                            child: result01Img != null
                                ? ArcadeSprite(
                                    image: result01Img,
                                    crop: ResultAtlasSpecs.scoreLabelHeaderCrop,
                                    width: 104,
                                    height: 28,
                                    fit: BoxFit.contain,
                                  )
                                : const ArcadeOutlinedText(
                                    'SCORE',
                                    fontSize: 20,
                                    letterSpacing: 2.4,
                                    fillColor: ArcadeXversePalette.xverseWhite,
                                    outlineColor:
                                        ArcadeXversePalette.xverseNavyOutline,
                                    outlineWidth: 3.5,
                                  ),
                          ),
                          const SizedBox(width: 14),
                          if (isNewRecord)
                            _buildNewRecordBadge(scoreBannerImg),
                          if (formattedDelta != null) ...<Widget>[
                            const SizedBox(width: 14),
                            _buildScoreDeltaBadge(
                              formattedDelta: formattedDelta,
                              positive: scoreDelta! >= 0,
                              smallSpec: smallSpec,
                              smallNumImg: smallNumImg,
                            ),
                          ],
                        ],
                      ),

                      // Middle row: GIANT AUTHENTIC BITMAP SCORE (CHU_UI_Result_score_NUM_01_v250.dds)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: ArcadeBitmapNumberText(
                            key: const Key('arcade_result_giant_score'),
                            value: formattedScore,
                            fontSpec: scoreFontSpec,
                            image: largeScoreImg,
                            digitHeight: 112,
                            alignment: TextAlign.left,
                            skewX: -0.05,
                            fallbackColor: (result.isAllJusticeCritical ||
                                    result.score >= 1009000)
                                ? const Color(0xFFFFD000)
                                : ArcadeXversePalette.xverseInk,
                            fallbackOutlineColor:
                                ArcadeXversePalette.xverseNavyOutline,
                            glowColor: (result.isAllJusticeCritical ||
                                    result.score >= 1005000)
                                ? const Color(0x88FFE100)
                                : null,
                            glowSigma: (result.isAllJusticeCritical ||
                                    result.score >= 1005000)
                                ? 6.0
                                : 0.0,
                          ),
                        ),
                      ),

                      // Bottom row: Clear Stamp + FC/AJ/AJC Honor Ribbon + JHV/Heaven Combo
                      Row(
                        children: <Widget>[
                          ArcadeClearHonorRibbons(
                            clearStamp: clearStamp,
                            comboHonor: comboHonor,
                            scoreBatchImage: scoreBatchImg,
                            result01Image: result01Img,
                          ),
                          if (result.justiceHeaven > 0 ||
                              result.heavenCombo > 0) ...<Widget>[
                            const SizedBox(width: 12),
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: _buildHeavenTelemetryStrip(result),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 16),

                // Vertical bright prism divider
                Container(
                  width: 3,
                  height: 210,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Color(0x0000C8FF),
                        Color(0xFF00C8FF),
                        Color(0xFFFFE100),
                        Color(0x00FFE100),
                      ],
                    ),
                  ),
                ),

                const SizedBox(width: 16),

                // Right: Slam-In Rank Stamp Showcase
                ArcadeRankStamp(
                  rank: result.rank,
                  rankAtlasImage: rankAtlasImg,
                  slamProgress: rankSlamProgress,
                  width: 400,
                  height: 230,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNewRecordBadge(ui.Image? scoreBannerImg) {
    if (scoreBannerImg != null) {
      return Semantics(
        label: 'NEW RECORD!',
        child: ArcadeSprite(
          key: const Key('arcade_result_new_record_badge'),
          image: scoreBannerImg,
          crop: ResultAtlasSpecs.newRecordBannerCrop,
          width: 280,
          height: 30,
          fit: BoxFit.contain,
        ),
      );
    }
    return ArcadeParallelogramStrip(
      key: const Key('arcade_result_new_record_badge'),
      gradient: const LinearGradient(
        colors: <Color>[Color(0xFFFFE100), Color(0xFFFF9800)],
      ),
      borderColor: ArcadeXversePalette.xverseNavyOutline,
      borderWidth: 2.0,
      skewOffset: 12,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      child: const Text(
        '★ NEW RECORD!',
        style: TextStyle(
          color: ArcadeXversePalette.xverseInk,
          fontSize: 15,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.4,
        ),
      ),
    );
  }

  Widget _buildHeavenTelemetryStrip(PlayResult result) {
    final isAjc = result.isAllJusticeCritical;
    return Semantics(
      label:
          'JHV ${result.justiceHeaven} HEAVEN COMBO ${result.heavenCombo}',
      child: ArcadeParallelogramStrip(
        key: const Key('arcade_result_heaven_telemetry'),
        skewOffset: 10,
        showStripes: false,
        gradient: isAjc
            ? const LinearGradient(
                colors: <Color>[
                  Color(0xFFFFF8C5),
                  Color(0xFFE0F7FF),
                ],
              )
            : const LinearGradient(
                colors: <Color>[
                  Color(0xFFFFF8D6),
                  Color(0xFFFFFFFF),
                ],
              ),
        borderColor: isAjc
            ? ArcadeXversePalette.xverseCyan
            : ArcadeXversePalette.xverseGold,
        borderWidth: 2.0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (result.justiceHeaven > 0) ...<Widget>[
              const Text(
                'JHV',
                style: TextStyle(
                  color: Color(0xFFB45309),
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${result.justiceHeaven}',
                key: const Key('arcade_result_jhv_count'),
                style: const TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
            if (result.justiceHeaven > 0 && result.heavenCombo > 0)
              Container(
                width: 1.5,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                color: const Color(0x660F1B33),
              ),
            if (result.heavenCombo > 0) ...<Widget>[
              const Text(
                'MAX JHV',
                style: TextStyle(
                  color: Color(0xFF0284C7),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.9,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${result.heavenCombo}',
                key: const Key('arcade_result_heaven_combo'),
                style: const TextStyle(
                  color: ArcadeXversePalette.xverseInk,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildScoreDeltaBadge({
    required String formattedDelta,
    required bool positive,
    required ArcadeBitmapFontSpec smallSpec,
    required ui.Image? smallNumImg,
  }) {
    final accent = positive ? const Color(0xFFD97706) : const Color(0xFFE11D48);
    return Container(
      key: const Key('arcade_result_score_delta_badge'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      decoration: BoxDecoration(
        color: positive ? const Color(0xFFFFF8D6) : const Color(0xFFFFEBF2),
        border: Border.all(color: accent, width: 1.8),
      ),
      child: ArcadeBitmapNumberText(
        value: formattedDelta,
        fontSpec: smallSpec,
        image: smallNumImg,
        digitHeight: 24,
        tintColor: accent,
        fallbackColor: accent,
        fallbackOutlineColor: ArcadeXversePalette.xverseWhite,
      ),
    );
  }

  Widget _buildBottomActionPedals({required PlayResult result}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        // Subtle arcade key-hint strip
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: ArcadeSlantedPlate(
              backgroundColor: const Color(0xEBFFFFFF),
              borderColor: const Color(0xFF94A3B8),
              accentColor: ArcadeXversePalette.xverseCyan,
              accentWidth: 5,
              borderWidth: 1.8,
              skewOffset: 10,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: const Text(
                '[R] RETRY TRACK   •   [ENTER] NEXT / SONG SELECT',
                style: TextStyle(
                  color: Color(0xFF334155),
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ),
        ),

        const SizedBox(width: 16),

        // Right-aligned slanted arcade RETRY & NEXT / SONG SELECT buttons
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ArcadeTactileButton(
              key: const Key('arcade_result_btn_retry'),
              width: 240,
              height: 70,
              onPressed: widget.onRetry != null ? _handleRetry : null,
              enabled: widget.onRetry != null,
              primaryColor: ArcadeXversePalette.xverseCyan,
              secondaryColor: const Color(0xFF0284C7),
              borderColor: ArcadeXversePalette.xverseNavyOutline,
              glowColor: ArcadeXversePalette.xverseYellow,
              skewOffset: 16,
              semanticLabel: 'RETRY',
              child: const Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ArcadeOutlinedText(
                    'RETRY',
                    fontSize: 26,
                    letterSpacing: 3.0,
                    fillColor: ArcadeXversePalette.xverseWhite,
                    outlineColor: ArcadeXversePalette.xverseNavyOutline,
                    outlineWidth: 4.5,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 18),
            ArcadeTactileButton(
              key: const Key('arcade_result_btn_next'),
              width: 344,
              height: 70,
              onPressed:
                  widget.onReturnToSelect != null ? _handleReturnToSelect : null,
              enabled: widget.onReturnToSelect != null,
              primaryColor: ArcadeXversePalette.xverseYellow,
              secondaryColor: ArcadeXversePalette.xverseGold,
              borderColor: ArcadeXversePalette.xverseNavyOutline,
              glowColor: ArcadeXversePalette.xverseCyan,
              skewOffset: 16,
              semanticLabel: 'NEXT / SONG SELECT',
              child: const Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ArcadeOutlinedText(
                    'NEXT / SONG SELECT ▶',
                    fontSize: 22,
                    letterSpacing: 1.4,
                    fillColor: ArcadeXversePalette.xverseInk,
                    outlineColor: ArcadeXversePalette.xverseWhite,
                    outlineWidth: 4.0,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ResultNextIntent extends Intent {
  const _ResultNextIntent();
}

class _ResultRetryIntent extends Intent {
  const _ResultRetryIntent();
}

class _ResultCloseDrawerIntent extends Intent {
  const _ResultCloseDrawerIntent();
}
