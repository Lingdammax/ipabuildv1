import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core_types/core_types.dart';
import 'chuni_audio_engine.dart';
import 'sfx_synthesizer.dart';

/// Statistical outcome of a tap-to-beat offset calibration pass.
class CalibrationAnalysis {
  const CalibrationAnalysis({
    required this.rawDeltasMs,
    required this.inliersMs,
    required this.outliersMs,
    required this.recommendedOffsetMs,
    required this.medianMs,
    required this.meanMs,
    required this.stdDevMs,
    required this.iqrMs,
    required this.stabilityScore,
    required this.stabilityGrade,
  });

  final List<double> rawDeltasMs;
  final List<double> inliersMs;
  final List<double> outliersMs;

  /// Recommended offset in ms (clamped to `[-200, +200]`, rounded to 0.5 ms).
  final double recommendedOffsetMs;
  final double medianMs;
  final double meanMs;

  /// Standard deviation (ms) of filtered inliers.
  final double stdDevMs;
  final double iqrMs;

  /// Stability rating from 0 to 100 (100 = rock-solid timing).
  final double stabilityScore;
  final String stabilityGrade;

  int get totalCount => rawDeltasMs.length;
  int get inlierCount => inliersMs.length;
  int get outlierCount => outliersMs.length;
}

/// Final pair of offsets returned when the user applies calibration results.
class CalibrationApplyResult {
  const CalibrationApplyResult({
    required this.audioOffsetMs,
    required this.judgeOffsetMs,
  });

  final double audioOffsetMs;
  final double judgeOffsetMs;
}

/// Pure-Dart statistical analyzer for tap-to-beat latency calibration.
///
/// Uses Tukey IQR fences combined with MAD (Median Absolute Deviation) fallback
/// so erratic early/late mis-taps are cleanly rejected before computing the
/// recommended offset and stability score.
class OffsetCalibrationAnalyzer {
  const OffsetCalibrationAnalyzer({
    this.bpm = 120.0,
    this.iqrMultiplier = 1.5,
    this.maxPlausibleSpreadMs = 150.0,
  });

  final double bpm;
  final double iqrMultiplier;
  final double maxPlausibleSpreadMs;

  double get beatPeriodMs => 60000.0 / bpm;

  /// Computes the signed phase error (ms) between [tapTimeMs] and the nearest
  /// scheduled beat originating at [beatOriginMs].
  ///
  /// Positive = player tapped LATE; Negative = player tapped EARLY.
  double signedBeatErrorMs({
    required double tapTimeMs,
    double beatOriginMs = 0.0,
  }) {
    final period = beatPeriodMs;
    final relative = tapTimeMs - beatOriginMs;
    var wrapped = relative % period;
    if (wrapped < 0.0) wrapped += period;
    if (wrapped > period * 0.5) {
      wrapped -= period;
    }
    return wrapped;
  }

  /// Analyzes a sequence of signed tap deviations (in ms), filtering outliers
  /// via IQR + MAD median fencing and calculating stability statistics.
  CalibrationAnalysis analyze(List<double> rawDeltasMs) {
    if (rawDeltasMs.isEmpty) {
      return const CalibrationAnalysis(
        rawDeltasMs: [],
        inliersMs: [],
        outliersMs: [],
        recommendedOffsetMs: 0.0,
        medianMs: 0.0,
        meanMs: 0.0,
        stdDevMs: 0.0,
        iqrMs: 0.0,
        stabilityScore: 0.0,
        stabilityGrade: '-',
      );
    }

    final sorted = List<double>.from(rawDeltasMs)..sort();
    final median = _percentile(sorted, 0.50);
    final q1 = _percentile(sorted, 0.25);
    final q3 = _percentile(sorted, 0.75);
    final iqr = q3 - q1;

    // Compute MAD as a robust scale backup when tightly clustered taps yield IQR ~ 0.
    final absDevs = sorted.map((v) => (v - median).abs()).toList()..sort();
    final mad = _percentile(absDevs, 0.50);

    final double lowFence;
    final double highFence;
    if (sorted.length < 4) {
      lowFence = median - maxPlausibleSpreadMs;
      highFence = median + maxPlausibleSpreadMs;
    } else if (iqr >= 1.5) {
      final iqrLow = q1 - iqrMultiplier * iqr;
      final iqrHigh = q3 + iqrMultiplier * iqr;
      lowFence = math.max(iqrLow, median - maxPlausibleSpreadMs);
      highFence = math.min(iqrHigh, median + maxPlausibleSpreadMs);
    } else {
      // Degenerate zero/tiny IQR fallback: use robust 3.5*sigma_MAD (minimum ±20 ms).
      final robustHalfWidth = math.max(20.0, 3.5 * (mad * 1.4826));
      lowFence = median - math.min(robustHalfWidth, maxPlausibleSpreadMs);
      highFence = median + math.min(robustHalfWidth, maxPlausibleSpreadMs);
    }

    final inliers = <double>[];
    final outliers = <double>[];
    for (final v in rawDeltasMs) {
      if (v >= lowFence && v <= highFence) {
        inliers.add(v);
      } else {
        outliers.add(v);
      }
    }

    // Safety fallback: never discard everything.
    final active = inliers.isEmpty ? List<double>.from(rawDeltasMs) : inliers;
    final activeSorted = List<double>.from(active)..sort();
    final filteredMedian = _percentile(activeSorted, 0.50);

    var sum = 0.0;
    for (final v in active) {
      sum += v;
    }
    final mean = sum / active.length;

    double variance = 0.0;
    if (active.length > 1) {
      for (final v in active) {
        final d = v - mean;
        variance += d * d;
      }
      variance /= (active.length - 1);
    }
    final stdDev = math.sqrt(variance);

    // Blend filtered median and mean (70% median / 30% mean) for outlier immunity
    // plus sub-ms smoothness, rounded to nearest 0.5 ms and clamped to [-200, 200].
    final blended = filteredMedian * 0.7 + mean * 0.3;
    final recommended =
        ((blended * 2.0).round() / 2.0).clamp(-200.0, 200.0).toDouble();

    // Stability score (0..100): <= 4 ms stdDev => 100; >= 54 ms => 0.
    final score =
        (100.0 - math.max(0.0, stdDev - 4.0) * 2.0).clamp(0.0, 100.0);
    final grade = _gradeForScore(score);

    return CalibrationAnalysis(
      rawDeltasMs: List<double>.unmodifiable(rawDeltasMs),
      inliersMs: List<double>.unmodifiable(active),
      outliersMs: List<double>.unmodifiable(outliers),
      recommendedOffsetMs: recommended,
      medianMs: filteredMedian,
      meanMs: mean,
      stdDevMs: stdDev,
      iqrMs: iqr,
      stabilityScore: score,
      stabilityGrade: grade,
    );
  }

  static double _percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0.0;
    if (sorted.length == 1) return sorted.first;
    final index = p * (sorted.length - 1);
    final lo = index.floor();
    final hi = index.ceil();
    if (lo == hi) return sorted[lo];
    final frac = index - lo;
    return sorted[lo] * (1.0 - frac) + sorted[hi] * frac;
  }

  static String _gradeForScore(double score) {
    if (score >= 92.0) return 'S 极稳';
    if (score >= 80.0) return 'A 优秀';
    if (score >= 65.0) return 'B 良好';
    if (score >= 45.0) return 'C 偏散';
    return 'D 重测建议';
  }
}

enum _CalibrationStage {
  audioOffset,
  judgeOffset,
}

/// Interactive 120 BPM tap-to-beat dual offset calibration wizard dialog.
///
/// Features:
/// - Precision 120 BPM audiovisual metronome pulse (animated flash bar + hit line
///   driven by a high-resolution [Stopwatch] + [Ticker]).
/// - Low-latency [Listener.onPointerDown] tap pad bypassing gesture-arena delay.
/// - 8~16 tap collection with live IQR/median outlier rejection, standard
///   deviation & stability rating, and dual `audioOffsetMs` / `judgeOffsetMs`
///   fine-tuning sliders with one-click apply.
class CalibrationWizardDialog extends StatefulWidget {
  const CalibrationWizardDialog({
    super.key,
    this.audioEngine,
    this.initialAudioOffsetMs = 0.0,
    this.initialJudgeOffsetMs = 0.0,
    this.bpm = 120.0,
    this.minSamples = 8,
    this.targetSamples = 12,
    this.maxSamples = 16,
    this.onApply,
  });

  final ChuniAudioController? audioEngine;
  final double initialAudioOffsetMs;
  final double initialJudgeOffsetMs;
  final double bpm;
  final int minSamples;
  final int targetSamples;
  final int maxSamples;
  final ValueChanged<CalibrationApplyResult>? onApply;

  /// Convenience helper to open the wizard as a modal dialog.
  static Future<CalibrationApplyResult?> show(
    BuildContext context, {
    ChuniAudioController? audioEngine,
    double initialAudioOffsetMs = 0.0,
    double initialJudgeOffsetMs = 0.0,
    ValueChanged<CalibrationApplyResult>? onApply,
  }) {
    return showDialog<CalibrationApplyResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CalibrationWizardDialog(
        audioEngine: audioEngine,
        initialAudioOffsetMs: initialAudioOffsetMs,
        initialJudgeOffsetMs: initialJudgeOffsetMs,
        onApply: onApply,
      ),
    );
  }

  @override
  State<CalibrationWizardDialog> createState() =>
      _CalibrationWizardDialogState();
}

class _CalibrationWizardDialogState extends State<CalibrationWizardDialog>
    with SingleTickerProviderStateMixin {
  late final OffsetCalibrationAnalyzer _analyzer;
  late final Ticker _ticker;
  final Stopwatch _stopwatch = Stopwatch();

  _CalibrationStage _stage = _CalibrationStage.audioOffset;
  bool _isMetronomeRunning = true;
  int _lastBeatIndex = -1;
  double _beatPhase = 0.0; // 0.0 .. 1.0 within current beat
  double _flashIntensity = 0.0;
  double _tapFlashIntensity = 0.0;

  final List<double> _audioRawDeltas = [];
  final List<double> _judgeRawDeltas = [];

  CalibrationAnalysis? _audioAnalysis;
  CalibrationAnalysis? _judgeAnalysis;

  late double _audioOffsetMs;
  late double _judgeOffsetMs;
  double? _lastTapDeltaMs;

  @override
  void initState() {
    super.initState();
    _analyzer = OffsetCalibrationAnalyzer(bpm: widget.bpm);
    _audioOffsetMs = widget.initialAudioOffsetMs.clamp(-200.0, 200.0);
    _judgeOffsetMs = widget.initialJudgeOffsetMs.clamp(-200.0, 200.0);

    _stopwatch.start();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _stopwatch.stop();
    super.dispose();
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    final elapsedMs = _stopwatch.elapsedMicroseconds / 1000.0;
    final periodMs = _analyzer.beatPeriodMs;

    if (_isMetronomeRunning) {
      final beatFloat = elapsedMs / periodMs;
      final beatIdx = beatFloat.floor();
      final phase = beatFloat - beatIdx;

      if (beatIdx > _lastBeatIndex) {
        _lastBeatIndex = beatIdx;
        _flashIntensity = 1.0;
        final audio = widget.audioEngine;
        if (audio is ChuniAudioEngine) {
          audio.playMetronomeTick(accent: beatIdx % 4 == 0);
        } else {
          audio?.triggerHitSfx(
            beatIdx % 4 == 0 ? NoteType.exTap : NoteType.tap,
            JudgeKind.justiceCritical,
          );
        }
      } else {
        _flashIntensity = math.exp(-phase * 7.0);
      }
      _beatPhase = phase;
    } else {
      _flashIntensity = (_flashIntensity * 0.85).clamp(0.0, 1.0);
    }

    if (_tapFlashIntensity > 0.01) {
      _tapFlashIntensity = (_tapFlashIntensity * 0.82).clamp(0.0, 1.0);
    } else {
      _tapFlashIntensity = 0.0;
    }

    setState(() {});
  }

  List<double> get _activeRawList =>
      _stage == _CalibrationStage.audioOffset ? _audioRawDeltas : _judgeRawDeltas;

  CalibrationAnalysis? get _activeAnalysis =>
      _stage == _CalibrationStage.audioOffset ? _audioAnalysis : _judgeAnalysis;

  void _handleTapDown() {
    if (!_isMetronomeRunning) {
      _toggleMetronome();
      return;
    }

    final list = _activeRawList;
    if (list.length >= widget.maxSamples) return;

    final nowMs = _stopwatch.elapsedMicroseconds / 1000.0;
    // In judge-offset stage, compensate for the already calibrated audioOffsetMs
    // so the user measures pure visual/judge residual timing.
    final referenceOriginMs =
        _stage == _CalibrationStage.judgeOffset ? _audioOffsetMs : 0.0;
    final deltaMs = _analyzer.signedBeatErrorMs(
      tapTimeMs: nowMs,
      beatOriginMs: referenceOriginMs,
    );

    list.add(deltaMs);
    _lastTapDeltaMs = deltaMs;
    _tapFlashIntensity = 1.0;

    // Trigger subtle tap feedback on judge stage for tactile feel.
    if (_stage == _CalibrationStage.judgeOffset) {
      final audio = widget.audioEngine;
      if (audio is ChuniAudioEngine) {
        audio.triggerSfx(SfxKind.tap, volumeScale: 0.65);
      } else {
        audio?.triggerHitSfx(NoteType.tap, JudgeKind.justice);
      }
    }

    final analysis = _analyzer.analyze(list);
    setState(() {
      if (_stage == _CalibrationStage.audioOffset) {
        _audioAnalysis = analysis;
        if (list.length >= widget.minSamples) {
          _audioOffsetMs = analysis.recommendedOffsetMs;
        }
      } else {
        _judgeAnalysis = analysis;
        if (list.length >= widget.minSamples) {
          _judgeOffsetMs = analysis.recommendedOffsetMs;
        }
      }

      if (list.length >= widget.maxSamples) {
        _isMetronomeRunning = false;
      }
    });
  }

  void _toggleMetronome() {
    setState(() {
      _isMetronomeRunning = !_isMetronomeRunning;
      if (_isMetronomeRunning) {
        _stopwatch
          ..reset()
          ..start();
        _lastBeatIndex = -1;
      } else {
        _stopwatch.stop();
      }
    });
  }

  void _resetCurrentStage() {
    setState(() {
      _activeRawList.clear();
      _lastTapDeltaMs = null;
      if (_stage == _CalibrationStage.audioOffset) {
        _audioAnalysis = null;
      } else {
        _judgeAnalysis = null;
      }
      _stopwatch
        ..reset()
        ..start();
      _lastBeatIndex = -1;
      _isMetronomeRunning = true;
    });
  }

  void _switchStage(_CalibrationStage next) {
    if (_stage == next) return;
    setState(() {
      _stage = next;
      _lastTapDeltaMs = null;
      _stopwatch
        ..reset()
        ..start();
      _lastBeatIndex = -1;
      _isMetronomeRunning = true;
    });
  }

  void _applyAndClose() {
    final result = CalibrationApplyResult(
      audioOffsetMs: double.parse(_audioOffsetMs.toStringAsFixed(1)),
      judgeOffsetMs: double.parse(_judgeOffsetMs.toStringAsFixed(1)),
    );
    final audio = widget.audioEngine;
    if (audio is ChuniAudioEngine) {
      audio.audioOffsetMs = result.audioOffsetMs;
    }
    widget.onApply?.call(result);
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final analysis = _activeAnalysis;
    final sampleCount = _activeRawList.length;
    final hasEnoughSamples = sampleCount >= widget.minSamples;

    return Dialog(
      backgroundColor: ChuniColors.bgPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: ChuniColors.borderGlow, width: 1.5),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              const SizedBox(height: 14),
              _buildStageSwitcher(),
              const SizedBox(height: 14),
              _buildMetronomePulseVisualizer(),
              const SizedBox(height: 14),
              _buildTapPad(sampleCount),
              const SizedBox(height: 12),
              _buildSampleDotStrip(analysis),
              const SizedBox(height: 14),
              _buildMetricsCard(analysis, hasEnoughSamples),
              const SizedBox(height: 14),
              _buildOffsetFineTuner(),
              const SizedBox(height: 16),
              _buildFooterButtons(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            gradient: const LinearGradient(
              colors: [ChuniColors.cyanAccent, ChuniColors.purpleAccent],
            ),
          ),
          child: const Icon(Icons.tune_rounded, color: Colors.black, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '音画 / 判定双延迟校准向导',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                '${widget.bpm.toStringAsFixed(0)} BPM 声光同步脉冲 · 连续点击 ${widget.minSamples}~${widget.maxSamples} 拍自动 IQR 滤波',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: _isMetronomeRunning ? '暂停节拍器' : '启动节拍器',
          onPressed: _toggleMetronome,
          icon: Icon(
            _isMetronomeRunning
                ? Icons.pause_circle_outline_rounded
                : Icons.play_circle_outline_rounded,
            color: ChuniColors.cyanAccent,
          ),
        ),
      ],
    );
  }

  Widget _buildStageSwitcher() {
    return Row(
      children: [
        Expanded(
          child: _StageChip(
            selected: _stage == _CalibrationStage.audioOffset,
            title: '1. 音频延迟 (Audio)',
            subtitle: '${_audioOffsetMs >= 0 ? '+' : ''}${_audioOffsetMs.toStringAsFixed(1)} ms',
            accent: ChuniColors.cyanAccent,
            onTap: () => _switchStage(_CalibrationStage.audioOffset),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StageChip(
            selected: _stage == _CalibrationStage.judgeOffset,
            title: '2. 判定偏移 (Judge)',
            subtitle: '${_judgeOffsetMs >= 0 ? '+' : ''}${_judgeOffsetMs.toStringAsFixed(1)} ms',
            accent: ChuniColors.goldAccent,
            onTap: () => _switchStage(_CalibrationStage.judgeOffset),
          ),
        ),
      ],
    );
  }

  Widget _buildMetronomePulseVisualizer() {
    final accent = _stage == _CalibrationStage.audioOffset
        ? ChuniColors.cyanAccent
        : ChuniColors.goldAccent;
    final beatInBar = _lastBeatIndex < 0 ? 0 : (_lastBeatIndex % 4);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: ChuniColors.bgDeep,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withValues(alpha: 0.25 + 0.55 * _flashIntensity),
          width: 1.5,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: List.generate(4, (idx) {
                  final active = _isMetronomeRunning && idx == beatInBar;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 60),
                    margin: const EdgeInsets.only(right: 8),
                    width: active ? 22 : 10,
                    height: 10,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      color: active
                          ? (idx == 0 ? ChuniColors.goldAccent : accent)
                          : Colors.white.withValues(alpha: 0.16),
                    ),
                  );
                }),
              ),
              Text(
                _lastTapDeltaMs == null
                    ? '跟随节拍闪光点击下方区域'
                    : '本次偏差: ${_lastTapDeltaMs! >= 0 ? '+' : ''}${_lastTapDeltaMs!.toStringAsFixed(1)} ms (${_lastTapDeltaMs! >= 0 ? 'LATE' : 'FAST'})',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _lastTapDeltaMs == null
                      ? Colors.white70
                      : (_lastTapDeltaMs! >= 0
                          ? ChuniColors.lateColor
                          : ChuniColors.fastColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 36,
            child: CustomPaint(
              size: const Size(double.infinity, 36),
              painter: _MetronomeBarPainter(
                beatPhase: _beatPhase,
                flashIntensity: _flashIntensity,
                tapFlashIntensity: _tapFlashIntensity,
                accentColor: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTapPad(int sampleCount) {
    final accent = _stage == _CalibrationStage.audioOffset
        ? ChuniColors.cyanAccent
        : ChuniColors.goldAccent;
    final isComplete = sampleCount >= widget.maxSamples;

    return Listener(
      key: const Key('calibration_tap_pad'),
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => _handleTapDown(),
      child: Container(
        height: 92,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              accent.withValues(alpha: 0.16 + 0.28 * _tapFlashIntensity),
              ChuniColors.bgCard,
            ],
          ),
          border: Border.all(
            color: accent.withValues(alpha: 0.55 + 0.45 * _tapFlashIntensity),
            width: 2,
          ),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                isComplete
                    ? '采样已完成 (${widget.maxSamples}/${widget.maxSamples})'
                    : '按节拍点击此处 (TAP)',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                  color: isComplete ? ChuniColors.limeAccent : Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '已采集 $sampleCount / ${widget.targetSamples} 拍（满 ${widget.minSamples} 拍自动解算，上限 ${widget.maxSamples} 拍）',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSampleDotStrip(CalibrationAnalysis? analysis) {
    final raw = _activeRawList;
    final outlierSet = <double>[...(analysis?.outliersMs ?? const [])];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: raw.isEmpty
            ? [
                Text(
                  '等待采样点...',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.45),
                  ),
                ),
              ]
            : raw.map((delta) {
                final isOutlier = outlierSet.remove(delta);
                return Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: isOutlier
                        ? ChuniColors.lateColor.withValues(alpha: 0.18)
                        : ChuniColors.cyanAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isOutlier
                          ? ChuniColors.lateColor.withValues(alpha: 0.7)
                          : ChuniColors.cyanAccent.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Text(
                    '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(0)}ms',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      decoration: isOutlier ? TextDecoration.lineThrough : null,
                      color: isOutlier ? ChuniColors.lateColor : Colors.white,
                    ),
                  ),
                );
              }).toList(),
      ),
    );
  }

  Widget _buildMetricsCard(
    CalibrationAnalysis? analysis,
    bool hasEnoughSamples,
  ) {
    final score = analysis?.stabilityScore ?? 0.0;
    final stdDev = analysis?.stdDevMs ?? 0.0;
    final grade = analysis?.stabilityGrade ?? '-';
    final rejected = analysis?.outlierCount ?? 0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Row(
        children: [
          Expanded(
            child: _MetricTile(
              label: '建议偏移',
              value: analysis == null
                  ? '-- ms'
                  : '${analysis.recommendedOffsetMs >= 0 ? '+' : ''}${analysis.recommendedOffsetMs.toStringAsFixed(1)} ms',
              valueColor: hasEnoughSamples
                  ? ChuniColors.limeAccent
                  : ChuniColors.cyanAccent,
            ),
          ),
          Expanded(
            child: _MetricTile(
              label: '标准差 σ',
              value: analysis == null ? '-- ms' : '±${stdDev.toStringAsFixed(1)} ms',
              valueColor: Colors.white,
            ),
          ),
          Expanded(
            child: _MetricTile(
              label: '稳定性评分',
              value: analysis == null
                  ? '--'
                  : '${score.toStringAsFixed(0)} ($grade)',
              valueColor: score >= 80
                  ? ChuniColors.limeAccent
                  : (score >= 60
                      ? ChuniColors.goldAccent
                      : ChuniColors.lateColor),
            ),
          ),
          Expanded(
            child: _MetricTile(
              label: '已剔除离群',
              value: '$rejected 拍',
              valueColor: rejected > 0 ? ChuniColors.lateColor : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOffsetFineTuner() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ChuniColors.bgDeep,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        children: [
          _OffsetSliderRow(
            label: '音频同步偏移 (audioOffsetMs)',
            value: _audioOffsetMs,
            accent: ChuniColors.cyanAccent,
            onChanged: (v) => setState(() => _audioOffsetMs = v),
          ),
          const SizedBox(height: 10),
          _OffsetSliderRow(
            label: '判定偏移微调 (judgeOffsetMs)',
            value: _judgeOffsetMs,
            accent: ChuniColors.goldAccent,
            onChanged: (v) => setState(() => _judgeOffsetMs = v),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterButtons() {
    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: _resetCurrentStage,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('重新采样'),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white70,
            side: const BorderSide(color: ChuniColors.borderGlow),
          ),
        ),
        const Spacer(),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        const SizedBox(width: 10),
        FilledButton.icon(
          key: const Key('calibration_apply_button'),
          onPressed: _applyAndClose,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('一键应用并保存'),
          style: FilledButton.styleFrom(
            backgroundColor: ChuniColors.cyanAccent,
            foregroundColor: Colors.black,
            textStyle: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _StageChip extends StatelessWidget {
  const _StageChip({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.16) : ChuniColors.bgCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accent : ChuniColors.borderGlow,
            width: selected ? 1.6 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? accent : Colors.white70,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _OffsetSliderRow extends StatelessWidget {
  const _OffsetSliderRow({
    required this.label,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final String label;
  final double value;
  final Color accent;
  final ValueChanged<double> onChanged;

  void _nudge(double delta) {
    final next = ((value + delta) * 2.0).round() / 2.0;
    onChanged(next.clamp(-200.0, 200.0));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
            ),
            _MiniStepButton(label: '-5', onTap: () => _nudge(-5)),
            _MiniStepButton(label: '-1', onTap: () => _nudge(-1)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                width: 68,
                child: Text(
                  '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)} ms',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ),
            _MiniStepButton(label: '+1', onTap: () => _nudge(1)),
            _MiniStepButton(label: '+5', onTap: () => _nudge(5)),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: accent,
            thumbColor: accent,
            inactiveTrackColor: Colors.white12,
            overlayColor: accent.withValues(alpha: 0.2),
            trackHeight: 3.5,
          ),
          child: Slider(
            min: -200.0,
            max: 200.0,
            divisions: 800,
            value: value.clamp(-200.0, 200.0),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _MiniStepButton extends StatelessWidget {
  const _MiniStepButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: ChuniColors.bgCard,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: ChuniColors.borderGlow),
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _MetronomeBarPainter extends CustomPainter {
  const _MetronomeBarPainter({
    required this.beatPhase,
    required this.flashIntensity,
    required this.tapFlashIntensity,
    required this.accentColor,
  });

  final double beatPhase;
  final double flashIntensity;
  final double tapFlashIntensity;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width * 0.5;
    final centerY = size.height * 0.5;

    // Background rail.
    final railPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(12, centerY),
      Offset(size.width - 12, centerY),
      railPaint,
    );

    // Beat flash aura around center judge target.
    if (flashIntensity > 0.02) {
      final auraPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.35 * flashIntensity)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(centerX, centerY),
            width: 26 + 52 * flashIntensity,
            height: size.height * 0.85,
          ),
          const Radius.circular(8),
        ),
        auraPaint,
      );
    }

    // Converging dual visual bars that collide at center exactly on beatPhase == 0 / 1.
    final distFromEdge = (1.0 - beatPhase) * (size.width * 0.5 - 16);
    final cursorPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.9)
      ..strokeWidth = 4.0
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(centerX - distFromEdge, 5),
      Offset(centerX - distFromEdge, size.height - 5),
      cursorPaint,
    );
    canvas.drawLine(
      Offset(centerX + distFromEdge, 5),
      Offset(centerX + distFromEdge, size.height - 5),
      cursorPaint,
    );

    // Center target judge line.
    final centerPaint = Paint()
      ..color = tapFlashIntensity > 0.1
          ? ChuniColors.limeAccent
          : Colors.white.withValues(alpha: 0.92)
      ..strokeWidth = 3.0;
    canvas.drawLine(
      Offset(centerX, 2),
      Offset(centerX, size.height - 2),
      centerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _MetronomeBarPainter oldDelegate) =>
      oldDelegate.beatPhase != beatPhase ||
      oldDelegate.flashIntensity != flashIntensity ||
      oldDelegate.tapFlashIntensity != tapFlashIntensity ||
      oldDelegate.accentColor != accentColor;
}
