import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeBridge implements ChuniEngineBridge {
  _FakeBridge({required this.onTranscode});

  final Future<String?> Function(int cueId, String outWavPath) onTranscode;
  final List<int> requestedCueIds = [];

  @override
  VfsVersionInfo? get versionInfo => null;

  @override
  bool get isUsingNativeFfi => false;

  @override
  Future<String?> transcodeAudioToWav(int cueId, String outWavPath) {
    requestedCueIds.add(cueId);
    return onTranscode(cueId, outWavPath);
  }

  @override
  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<SongEntry>> queryCatalog({
    String? search,
    String? genre,
    String? versionTag,
    double? minConst,
    double? maxConst,
    bool includeLocked = true,
  }) =>
      throw UnimplementedError();

  @override
  Future<CompiledChart> loadChart(
    int musicId,
    int diffIdx, {
    bool mirror = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<ChuniJudgeSession> createSession(
    CompiledChart chart, {
    Map<String, dynamic>? judgeConfig,
  }) =>
      throw UnimplementedError();

  @override
  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath) =>
      throw UnimplementedError();

  @override
  Future<SegatoolsConfig> loadSegatools(String iniPath) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  ) =>
      throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  }) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

class _FakeSfxAudioPlayer implements AudioPlayer {
  _FakeSfxAudioPlayer(this.playerId);

  @override
  final String playerId;

  @override
  PlayerState state = PlayerState.stopped;

  final List<double> setVolumeCalls = <double>[];
  int resumeCalls = 0;
  int stopCalls = 0;
  int playCalls = 0;
  int disposeCalls = 0;

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls.add(volume);
  }

  @override
  Future<void> resume() async {
    resumeCalls++;
    state = PlayerState.playing;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    state = PlayerState.stopped;
  }

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    playCalls++;
    state = PlayerState.playing;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('SfxSynthesizer & WAV PCM Header Validation', () {
    test('all SfxKind buffers produce valid 48kHz 16-bit PCM WAV headers', () {
      final bank = SfxBank.generate();
      expect(bank.sampleRate, equals(48000));
      expect(bank.totalMemoryBytes, greaterThan(10000));

      for (final kind in SfxKind.values) {
        final bytes = bank.bytesFor(kind);
        final header = SfxSynthesizer.parseWavHeader(bytes);
        expect(header, isNotNull, reason: 'Failed to parse header for $kind');
        expect(header!.isValidPcm16, isTrue, reason: 'Invalid WAV for $kind');
        expect(header.riffTag, equals('RIFF'));
        expect(header.waveTag, equals('WAVE'));
        expect(header.fmtTag, equals('fmt '));
        expect(header.dataTag, equals('data'));
        expect(header.audioFormat, equals(1)); // Linear PCM
        expect(header.sampleRate, equals(48000));
        expect(header.bitsPerSample, equals(16));
        expect(header.chunkSize, equals(bytes.length - 8));
        expect(header.dataSize, equals(bytes.length - 44));
        expect(header.durationMs, inInclusiveRange(30.0, 200.0));

        // Verify waveform has strong audible energy, no clipping, near-zero DC.
        final bd = ByteData.sublistView(bytes, 44);
        final sampleCount = header.dataSize ~/ 2;
        double sum = 0.0;
        double sumSq = 0.0;
        int peakAbs = 0;
        for (var i = 0; i < sampleCount; i++) {
          final s = bd.getInt16(i * 2, Endian.little);
          sum += s;
          sumSq += s * s;
          if (s.abs() > peakAbs) peakAbs = s.abs();
        }
        final rms = math.sqrt(sumSq / sampleCount) / 32767.0;
        final dcMean = (sum / sampleCount).abs() / 32767.0;
        expect(peakAbs, greaterThan(18000), reason: '$kind too quiet');
        expect(peakAbs, lessThanOrEqualTo(32767), reason: '$kind clipped');
        expect(rms, greaterThan(0.03), reason: '$kind RMS too low');
        expect(dcMean, lessThan(0.01), reason: '$kind has DC offset');
      }
    });

    test('AIR and ExTAP effects are stereo with distinct L/R spatial image', () {
      final synth = const SfxSynthesizer();
      for (final kind in [SfxKind.air, SfxKind.exTap, SfxKind.flick]) {
        final bytes = synth.synthesize(kind);
        final header = SfxSynthesizer.parseWavHeader(bytes)!;
        expect(header.numChannels, equals(2), reason: '$kind should be stereo');

        final bd = ByteData.sublistView(bytes, 44);
        final frames = header.frameCount;
        double diffEnergy = 0.0;
        for (var i = 0; i < frames; i++) {
          final l = bd.getInt16(i * 4, Endian.little);
          final r = bd.getInt16(i * 4 + 2, Endian.little);
          diffEnergy += (l - r).abs();
        }
        expect(
          diffEnergy / frames,
          greaterThan(100.0),
          reason: '$kind stereo channels should differ',
        );
      }
    });
  });

  group('AudioClockPll Anti-Jitter Synchronization (highway_3d_sync.md Sec 4)', () {
    test('matches exact critically damped alpha-beta gains at dt=20ms', () {
      const cfg = AudioClockPllConfig();
      expect(cfg.alphaForDtMs(20.0), closeTo(0.1821, 0.0005));
      expect(cfg.betaForDtMs(20.0) * 20.0, closeTo(0.00917, 0.0002));
    });

    test('Invariant #8: 180s +100ppm drift + +/-15ms jitter stays strictly monotonic with <0.5ms mean error', () {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      pll.start(startMs: 0.0, playbackRate: 1.0);

      final rng = math.Random(2026);
      const frameUs = 8333; // 120 Hz (~8.333 ms)
      const totalSeconds = 180;
      const totalFrames = totalSeconds * 120; // 21,600 frames
      const trueRate = 1.0001; // +100 ppm audio DAC frequency offset

      double prevClock = pll.getRawBgmClockMs();
      double steadyErrSum = 0.0;
      int steadyCount = 0;
      int hwCallbackIdx = 0;

      for (var frame = 1; frame <= totalFrames; frame++) {
        fakeUs += frameUs;
        final wallMs = fakeUs / 1000.0;
        final trueAudioMs = wallMs * trueRate;

        // Hardware audio callback every ~25 ms (every 3 frames) with ±15 ms uniform jitter.
        if (frame % 3 == 0) {
          hwCallbackIdx++;
          final jitterMs = (rng.nextDouble() * 2.0 - 1.0) * 15.0;
          pll.onHardwarePosition(
            trueAudioMs + jitterMs,
            epoch: pll.clockEpoch,
          );
        }

        final xBgm = pll.getRawBgmClockMs();
        expect(
          xBgm,
          greaterThan(prevClock),
          reason: 'Frame $frame violated strict monotonicity: $xBgm <= $prevClock',
        );
        prevClock = xBgm;

        // Measure steady-state mean error after initial 10 s lock-in.
        if (frame >= 1200) {
          steadyErrSum += (xBgm - trueAudioMs);
          steadyCount++;
        }
      }

      final meanErr = (steadyErrSum / steadyCount).abs();
      expect(hwCallbackIdx, greaterThan(5000));
      expect(pll.hardSyncCount, equals(0));
      expect(
        meanErr,
        lessThan(0.5),
        reason: 'Steady-state mean tracking error ($meanErr ms) must be < 0.5 ms',
      );
    });

    test('integral trim converges on persistent +0.5% DAC clock skew', () {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      pll.start(startMs: 0.0, playbackRate: 1.0);

      // Hardware audio clock runs 0.5% faster than CPU Stopwatch.
      const trueSkew = 1.005;
      for (var i = 1; i <= 250; i++) {
        fakeUs += 20000; // +20 ms steps (5 s total)
        final hwMs = (fakeUs / 1000.0) * trueSkew;
        pll.onHardwarePosition(hwMs, epoch: pll.clockEpoch);
        pll.getRawBgmClockMs();
      }

      final finalHwMs = (fakeUs / 1000.0) * trueSkew;
      final finalClock = pll.getRawBgmClockMs();
      expect(pll.rateTrim, greaterThan(0.003));
      expect(
        (finalClock - finalHwMs).abs(),
        lessThan(2.5),
        reason: 'PLL should track drifted DAC within 2.5 ms',
      );
    });

    test('rejects single >45ms glitch spike and executes 2-edge confirmed hard sync', () {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      pll.start(startMs: 1000.0, playbackRate: 1.0);

      // Advance past 250ms warmup window with clean tracking edges.
      for (var i = 1; i <= 20; i++) {
        fakeUs += 20000; // +20ms
        pll.onHardwarePosition(1000.0 + i * 20.0, epoch: pll.clockEpoch);
        pll.getRawBgmClockMs();
      }
      expect(pll.phase, equals(AudioClockPhase.tracking));

      // Single isolated +120ms OS scheduling spike => ignored, 0 hard syncs.
      fakeUs += 20000; // true ~1420ms
      pll.onHardwarePosition(1540.0, epoch: pll.clockEpoch);
      expect(pll.hardSyncCount, equals(0));
      expect(pll.getRawBgmClockMs(), closeTo(1420.0, 5.0));

      // Next normal edge clears confirmation counter.
      fakeUs += 20000; // true ~1440ms
      pll.onHardwarePosition(1440.0, epoch: pll.clockEpoch);
      expect(pll.hardSyncCount, equals(0));

      // Genuine discontinuity: 2 consecutive >45ms edges => instant hard sync.
      fakeUs += 20000; // true ~1460ms, jumped +140ms to 1600ms
      pll.onHardwarePosition(1600.0, epoch: pll.clockEpoch);
      expect(pll.hardSyncCount, equals(0));
      fakeUs += 20000; // second consecutive edge at 1620ms
      pll.onHardwarePosition(1620.0, epoch: pll.clockEpoch);
      expect(pll.hardSyncCount, equals(1));
      expect(pll.getRawBgmClockMs(), closeTo(1620.0, 0.5));
      expect(pll.rateTrim, closeTo(0.0, 1e-6));
    });

    test('Invariant #9: A-B loop seek fence & epoch drop stale pre-seek callbacks', () {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      pll.start(startMs: 29900.0, playbackRate: 1.0);
      final oldEpoch = pll.clockEpoch;

      fakeUs += 100000; // 30000 ms
      expect(pll.getRawBgmClockMs(), closeTo(30000.0, 0.5));

      // Trigger A-B loop jump back to abStartMs = 10000 ms.
      pll.onSeek(10000.0);
      expect(pll.clockEpoch, greaterThan(oldEpoch));
      expect(pll.getRawBgmClockMs(), closeTo(10000.0, 0.1));

      // 1) Delayed callback carrying stale epoch is dropped immediately.
      fakeUs += 10000; // +10 ms
      pll.onHardwarePosition(29998.0, epoch: oldEpoch);
      expect(pll.getRawBgmClockMs(), closeTo(10010.0, 0.5));
      expect(pll.droppedStaleCount, greaterThanOrEqualTo(1));

      // 2) Delayed callback without epoch within 60 ms seek fence is also dropped!
      fakeUs += 10000; // +20 ms after seek
      pll.onHardwarePosition(29998.0);
      expect(pll.getRawBgmClockMs(), closeTo(10020.0, 0.5));
      expect(pll.droppedStaleCount, greaterThanOrEqualTo(2));
    });

    test('supports lead-in, 0.5x~1.5x continuous rate transition, and offset sign contract', () {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      // Bluetooth +120ms lag => t_vis = x_bgm - 120ms (notes arrive 120ms later).
      pll.audioOffsetMs = 120.0;

      // Negative lead-in countdown from -500 ms.
      pll.start(startMs: -500.0, playbackRate: 1.0);
      expect(pll.phase, equals(AudioClockPhase.leadIn));
      expect(pll.getRawBgmClockMs(), closeTo(-500.0, 0.01));

      fakeUs += 600000; // +600 ms => crosses 0 into warmupLock at +100 ms.
      expect(pll.getRawBgmClockMs(), closeTo(100.0, 0.1));
      expect(pll.phase, equals(AudioClockPhase.warmupLock));
      expect(pll.getSynchronizedClockMs(), closeTo(100.0 - 120.0, 0.1));
      expect(
        pll.getJudgeClockMs(judgeOffsetMs: 10.0),
        closeTo(100.0 - 120.0 - 10.0, 0.1),
      );

      // Jump to 10000 ms for rate transition tests.
      pll.onSeek(10000.0);
      fakeUs += 1000000; // +1000 ms at 1.0x => 11000 ms raw.
      expect(pll.getRawBgmClockMs(), closeTo(11000.0, 0.1));

      // Switch to 0.75x practice speed with zero visual jump.
      pll.onPlaybackRateChanged(0.75);
      expect(pll.phase, equals(AudioClockPhase.rateSettle));
      expect(pll.getRawBgmClockMs(), closeTo(11000.0, 0.1));

      // Advance 2000 ms wall clock at 0.75x => +1500 ms => 12500 ms raw.
      fakeUs += 2000000;
      expect(pll.getRawBgmClockMs(), closeTo(12500.0, 0.1));

      // Switch to 1.5x (clamps 2.5x -> 1.5x).
      pll.onPlaybackRateChanged(2.5);
      expect(pll.playbackRate, equals(1.5));
      fakeUs += 1000000; // +1500 ms => 14000 ms raw.
      expect(pll.getRawBgmClockMs(), closeTo(14000.0, 0.1));

      // Pause & resume without drift during paused wall time.
      pll.pause();
      fakeUs += 5000000; // 5 s paused
      expect(pll.getRawBgmClockMs(), closeTo(14000.0, 0.1));
      pll.resume();
      fakeUs += 1000000; // +1500 ms at 1.5x => 15500 ms raw.
      expect(pll.getRawBgmClockMs(), closeTo(15500.0, 0.1));
    });
  });

  group('OffsetCalibrationAnalyzer Outlier Rejection', () {
    const analyzer = OffsetCalibrationAnalyzer(bpm: 120.0);

    test('wraps signedBeatErrorMs accurately across 120BPM (500ms) boundaries', () {
      expect(analyzer.beatPeriodMs, closeTo(500.0, 1e-6));
      expect(analyzer.signedBeatErrorMs(tapTimeMs: 515.0), closeTo(15.0, 1e-6));
      expect(analyzer.signedBeatErrorMs(tapTimeMs: 488.0), closeTo(-12.0, 1e-6));
      expect(analyzer.signedBeatErrorMs(tapTimeMs: 1000.0), closeTo(0.0, 1e-6));
      expect(
        analyzer.signedBeatErrorMs(tapTimeMs: 1025.0, beatOriginMs: 20.0),
        closeTo(5.0, 1e-6),
      );
    });

    test('IQR filtering rejects extreme mis-taps and recovers true offset', () {
      // True latency ~ +24ms, contaminated by two extreme mis-taps (+190ms, -135ms).
      final samples = <double>[
        22.0, 25.0, 23.5, 190.0, 24.0, 26.5, -135.0, 21.5, 24.5, 25.5, 23.0, 24.0,
      ];
      final result = analyzer.analyze(samples);

      expect(result.outlierCount, equals(2));
      expect(result.outliersMs, containsAll([190.0, -135.0]));
      expect(result.inlierCount, equals(10));
      expect(result.recommendedOffsetMs, closeTo(24.0, 1.0));
      expect(result.stdDevMs, lessThan(2.5));
      expect(result.stabilityScore, greaterThanOrEqualTo(95.0));
    });

    test('MAD fallback rejects wild outlier even when inliers have zero IQR', () {
      final samples = <double>[
        -15.0, -15.0, -15.0, -15.0, -15.0, -15.0, -15.0, 120.0,
      ];
      final result = analyzer.analyze(samples);

      expect(result.outlierCount, equals(1));
      expect(result.outliersMs.first, equals(120.0));
      expect(result.recommendedOffsetMs, closeTo(-15.0, 0.5));
      expect(result.stabilityScore, equals(100.0));
    });
  });

  group('ChuniAudioEngine Lifecycle & Graceful Degradation', () {
    test('degrades cleanly without throwing in headless test environment', () async {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      final engine = ChuniAudioEngine(
        clockPll: pll,
        enableHardwareAudio: true,
      );

      // Should cleanly catch MissingPluginException / missing binding and stay operational.
      await engine.initialize();
      expect(engine.isInitialized, isTrue);
      expect(engine.isHardwareAudioAvailable, isFalse);

      await engine.loadBgm('non_existent_track.wav');
      await engine.playBgm(startMs: 500.0, playbackRate: 1.0);
      expect(engine.isBgmPlaying, isTrue);

      fakeUs += 250000;
      expect(engine.getSynchronizedClockMs(), closeTo(750.0, 0.1));

      await engine.setPlaybackRate(1.25);
      expect(engine.playbackRate, equals(1.25));
      fakeUs += 400000; // +500ms media => 1250ms
      expect(engine.getSynchronizedClockMs(), closeTo(1250.0, 0.1));

      await engine.seekBgm(3000.0);
      expect(engine.getSynchronizedClockMs(), closeTo(3000.0, 0.1));

      engine.setVolumes(bgm: 0.7, sfx: 0.8);
      expect(engine.bgmVolume, closeTo(0.7, 1e-6));
      expect(engine.sfxVolume, closeTo(0.8, 1e-6));

      // Hit SFX routing & miss/damage filtering.
      engine.triggerHitSfx(NoteType.tap, JudgeKind.miss);
      expect(engine.triggeredSfxCount, equals(0));

      engine.triggerHitSfx(NoteType.damage, JudgeKind.justiceCritical);
      expect(engine.triggeredSfxCount, equals(0));

      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      expect(engine.lastTriggeredSfx, equals(SfxKind.exTap));
      expect(engine.triggeredSfxCount, equals(1));

      engine.triggerHitSfx(NoteType.airUp, JudgeKind.justice);
      expect(engine.lastTriggeredSfx, equals(SfxKind.airUp));

      engine.triggerHitSfx(NoteType.airDown, JudgeKind.justice);
      expect(engine.lastTriggeredSfx, equals(SfxKind.airDown));

      engine.triggerHitSfx(NoteType.airAction, JudgeKind.justiceCritical);
      expect(engine.lastTriggeredSfx, equals(SfxKind.airAction));

      engine.triggerHitSfx(NoteType.damage, JudgeKind.miss);
      expect(engine.lastTriggeredSfx, equals(SfxKind.damage));

      engine.triggerHitSfx(NoteType.flick, JudgeKind.attack);
      expect(engine.lastTriggeredSfx, equals(SfxKind.flick));

      await engine.playMetronomeTick(accent: true);
      expect(engine.lastTriggeredSfx, equals(SfxKind.metronomeAccent));

      await engine.pauseBgm();
      expect(engine.isBgmPlaying, isFalse);
      await engine.resumeBgm();
      expect(engine.isBgmPlaying, isTrue);
      await engine.stopBgm();
      expect(engine.isBgmPlaying, isFalse);

      engine.dispose();
    });
  });

  group('CalibrationWizardDialog Widget Smoke Test', () {
    testWidgets('collects taps via pointer down and applies offsets', (tester) async {
      final engine = ChuniAudioEngine(enableHardwareAudio: false);
      await engine.initialize();

      CalibrationApplyResult? applied;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildChuniTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  applied = await CalibrationWizardDialog.show(
                    context,
                    audioEngine: engine,
                    initialAudioOffsetMs: 10.0,
                    initialJudgeOffsetMs: -5.0,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('音画 / 判定双延迟校准向导'), findsOneWidget);

      final pad = find.byKey(const Key('calibration_tap_pad'));
      expect(pad, findsOneWidget);

      for (var i = 0; i < 8; i++) {
        await tester.tap(pad);
        await tester.pump(const Duration(milliseconds: 500));
      }

      final applyBtn = find.byKey(const Key('calibration_apply_button'));
      await tester.ensureVisible(applyBtn);
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      expect(applied, isNotNull);
      expect(applied!.audioOffsetMs, inInclusiveRange(-200.0, 200.0));
      expect(applied!.judgeOffsetMs, closeTo(-5.0, 0.1));
      expect(engine.audioOffsetMs, closeTo(applied!.audioOffsetMs, 0.1));

      engine.dispose();
    });
  });

  group('ChuSfxResolver & Native Bridge SFX Priority Loader (Anti-Contamination)', () {
    /// Helper to synthesize a valid PCM16 WAV of arbitrary [durationSec] and [sampleRate].
    Uint8List makeDummyPcmWav({
      required double durationSec,
      int sampleRate = 48000,
      int channels = 1,
    }) {
      final frames = (sampleRate * durationSec).round();
      final dataSize = frames * channels * 2;
      final bytes = Uint8List(44 + dataSize);
      final bd = ByteData.sublistView(bytes);
      final blockAlign = channels * 2;
      final byteRate = sampleRate * blockAlign;
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      bd.setUint32(4, 36 + dataSize, Endian.little);
      bytes.setRange(8, 12, 'WAVE'.codeUnits);
      bytes.setRange(12, 16, 'fmt '.codeUnits);
      bd.setUint32(16, 16, Endian.little);
      bd.setUint16(20, 1, Endian.little);
      bd.setUint16(22, channels, Endian.little);
      bd.setUint32(24, sampleRate, Endian.little);
      bd.setUint32(28, byteRate, Endian.little);
      bd.setUint16(32, blockAlign, Endian.little);
      bd.setUint16(34, 16, Endian.little);
      bytes.setRange(36, 40, 'data'.codeUnits);
      bd.setUint32(40, dataSize, Endian.little);
      return bytes;
    }

    test('provides strictly negative native SFX cue IDs and parses chu.h macros', () async {
      final defaults = ChuSfxResolver.defaults();
      expect(defaults.cueIdFor(SfxKind.tap), equals(44));
      expect(defaults.cueIdFor(SfxKind.exTap), equals(46));
      expect(defaults.cueIdFor(SfxKind.flick), equals(98));
      expect(defaults.cueIdFor(SfxKind.air), equals(58));
      expect(defaults.cueIdFor(SfxKind.slide), equals(72));
      expect(defaults.cueIdFor(SfxKind.hold), equals(71));

      // Native M3 FFI cue IDs MUST be strictly negative -(id + 1) < 0!
      expect(defaults.nativeSfxCueIdFor(SfxKind.tap), equals(-45));
      expect(defaults.nativeSfxCueIdFor(SfxKind.exTap), equals(-47));
      expect(defaults.nativeSfxCueIdFor(SfxKind.flick), equals(-99));
      expect(defaults.nativeSfxCueIdFor(SfxKind.air), equals(-59));
      expect(defaults.nativeSfxCueIdFor(SfxKind.slide), equals(-73));
      expect(defaults.nativeSfxCueIdFor(SfxKind.hold), equals(-72));
      for (final kind in ChuSfxResolver.gameplaySfxKinds) {
        expect(
          defaults.nativeSfxCueIdFor(kind),
          lessThan(0),
          reason: 'Native SFX cue ID for $kind must never be >= 0 (BGM space)',
        );
      }

      const mockHeader = '''
        #define CRI_CHU_SE_TOUCH_ANSWER               (  144) /* tap answer */
        #define CRI_CHU_SE_TOUCH_CHARA_LASER          (  146) /* extap */
        #define CRI_CHU_SE_AIR_CUT_UP                 (  158) /* air */
        #define CRI_CHU_SE_TOUCH_FLICK_JUSTICE        (  198) /* flick */
      ''';
      final parsed = ChuSfxResolver.fromHeaderContent(mockHeader);
      expect(parsed.cueIdFor(SfxKind.tap), equals(144));
      expect(parsed.nativeSfxCueIdFor(SfxKind.tap), equals(-145));
      expect(parsed.cueIdFor(SfxKind.exTap), equals(146));
      expect(parsed.nativeSfxCueIdFor(SfxKind.exTap), equals(-147));
      expect(parsed.cueIdFor(SfxKind.air), equals(158));
      expect(parsed.cueIdFor(SfxKind.flick), equals(198));
      // Unspecified macros gracefully fall back to built-in defaults.
      expect(parsed.cueIdFor(SfxKind.slide), equals(72));
      expect(parsed.cueIdFor(SfxKind.hold), equals(71));

      // Verify real plaintext chu.h when present in local workspace drive.
      const localChuHeader = 'E:/Game/mate/data/sound/chu.h';
      if (await File(localChuHeader).exists()) {
        final realResolver = await ChuSfxResolver.fromHeaderFile(localChuHeader);
        expect(realResolver.allMacroCueIds.length, greaterThan(50));
        expect(realResolver.cueIdFor(SfxKind.tap), equals(44));
        expect(realResolver.nativeSfxCueIdFor(SfxKind.tap), equals(-45));
        expect(realResolver.cueIdFor(SfxKind.exTap), equals(46));
        expect(realResolver.nativeSfxCueIdFor(SfxKind.exTap), equals(-47));
        expect(realResolver.cueIdFor(SfxKind.flick), equals(98));
        expect(realResolver.cueIdFor(SfxKind.air), equals(58));
        expect(realResolver.cueIdFor(SfxKind.slide), equals(72));
        expect(realResolver.cueIdFor(SfxKind.hold), equals(71));
      }
    });

    test('isValidSfxWavBytes rejects corrupt, >2.5s duration, and >600KB WAVs', () {
      final validShort = const SfxSynthesizer().synthesize(SfxKind.tap);
      expect(ChuSfxResolver.isValidWavBytes(validShort), isTrue);
      expect(ChuSfxResolver.isValidSfxWavBytes(validShort), isTrue);

      // Corrupt / empty buffers.
      expect(ChuSfxResolver.isValidSfxWavBytes(Uint8List(0)), isFalse);
      expect(ChuSfxResolver.isValidSfxWavBytes(Uint8List(44)), isFalse);
      expect(
        ChuSfxResolver.isValidSfxWavBytes(Uint8List.fromList(List.filled(128, 0))),
        isFalse,
      );

      // Small byte size (~51 KB at 8kHz mono) yet > 2.5 s duration (3.2 s) => REJECTED!
      final tooLongLowRate = makeDummyPcmWav(
        durationSec: 3.2,
        sampleRate: 8000,
        channels: 1,
      );
      expect(tooLongLowRate.length, lessThan(600 * 1024));
      expect(ChuSfxResolver.isValidWavBytes(tooLongLowRate), isTrue);
      expect(ChuSfxResolver.isValidSfxWavBytes(tooLongLowRate), isFalse);

      // Oversized > 600 KB (e.g. 3.5 s 48kHz stereo = 672 KB) => REJECTED!
      final tooLarge = makeDummyPcmWav(
        durationSec: 3.5,
        sampleRate: 48000,
        channels: 2,
      );
      expect(tooLarge.length, greaterThan(600 * 1024));
      expect(ChuSfxResolver.isValidSfxWavBytes(tooLarge), isFalse);

      // Crisp 1.5 s 48kHz stereo (~288 KB) => ACCEPTED!
      final validBorderline = makeDummyPcmWav(
        durationSec: 1.5,
        sampleRate: 48000,
        channels: 2,
      );
      expect(ChuSfxResolver.isValidSfxWavBytes(validBorderline), isTrue);
    });

    test('loadNativeSfxFromBridge only passes negative cueIds, purges contaminated cache, and falls back safely', () async {
      final tempDir = await Directory.systemTemp.createTemp('chuni_sfx_test_');
      try {
        final synth = const SfxSynthesizer();
        final validCachedTapWav = synth.synthesize(SfxKind.metronomeAccent);
        final transcodedExTapWav = synth.synthesize(SfxKind.flick);
        final contaminatedBgmWav = makeDummyPcmWav(
          durationSec: 4.0,
          sampleRate: 48000,
          channels: 2,
        ); // > 600 KB & > 2.5 s (simulates old positive-ID full-song pollution)
        final longOver25sWav = makeDummyPcmWav(
          durationSec: 3.1,
          sampleRate: 8000,
          channels: 1,
        ); // > 2.5 s duration

        final tapPath = p.join(tempDir.path, 'sfx_tap.wav');
        final airPath = p.join(tempDir.path, 'sfx_air.wav');
        final slidePath = p.join(tempDir.path, 'sfx_slide.wav');

        // Pre-populate: valid sfx_tap.wav, contaminated 4s sfx_air.wav, corrupt sfx_slide.wav.
        await File(tapPath).writeAsBytes(validCachedTapWav);
        await File(airPath).writeAsBytes(contaminatedBgmWav);
        await File(slidePath).writeAsBytes([1, 2, 3, 4]);

        final fakeBridge = _FakeBridge(
          onTranscode: (cueId, outPath) async {
            // Regression assertion: SFX loader must NEVER pass non-negative cueId >= 0!
            expect(
              cueId,
              lessThan(0),
              reason: 'SFX transcode received non-negative BGM cueId=$cueId!',
            );

            if (cueId == -47) {
              // Valid short native transcode for ExTAP (-(46+1), CRI_CHU_SE_TOUCH_CHARA_LASER).
              await File(outPath).writeAsBytes(transcodedExTapWav);
              return outPath;
            }
            if (cueId == -59) {
              // Simulate native AIR returning a 3.1 s clip (> 2.5 s) -> must be purged & fallback!
              await File(outPath).writeAsBytes(longOver25sWav);
              return outPath;
            }
            if (cueId == -99) {
              // Simulate bridge throwing on FLICK (-(98+1)).
              throw StateError('transcoder unavailable');
            }
            return null;
          },
        );

        final engine = ChuniAudioEngine(enableHardwareAudio: false);
        await engine.initialize();

        final report = await engine.loadNativeSfxFromBridge(
          fakeBridge,
          cacheDir: tempDir.path,
        );

        // Every single cue ID sent to bridge MUST be strictly negative (< 0).
        expect(fakeBridge.requestedCueIds, isNotEmpty);
        expect(fakeBridge.requestedCueIds.every((id) => id < 0), isTrue);

        // TAP loaded directly from valid short cache (never invoked bridge for -45).
        expect(fakeBridge.requestedCueIds, isNot(contains(-45)));
        expect(report.loadedNativeKinds, contains(SfxKind.tap));
        expect(engine.isUsingNativeSfx(SfxKind.tap), isTrue);
        expect(engine.activeSfxBytesFor(SfxKind.tap), equals(validCachedTapWav));

        // ExTAP transcoded via negative cueId -47 (CRI_CHU_SE_TOUCH_CHARA_LASER).
        expect(fakeBridge.requestedCueIds, contains(-47));
        expect(report.loadedNativeKinds, contains(SfxKind.exTap));
        expect(engine.isUsingNativeSfx(SfxKind.exTap), isTrue);
        expect(engine.activeSfxBytesFor(SfxKind.exTap), equals(transcodedExTapWav));

        // Contaminated sfx_air.wav & corrupt sfx_slide.wav were auto-purged from disk!
        expect(report.purgedContaminatedPaths, contains(airPath));
        expect(report.purgedContaminatedPaths, contains(slidePath));
        expect(await File(airPath).exists(), isFalse);
        expect(await File(slidePath).exists(), isFalse);

        // AIR (>2.5s), FLICK (error), SLIDE (null), HOLD (null) remain cleanly SILENT
        // (zero procedural/AI synthetic fallback audio!).
        expect(engine.hasAnySyntheticSfx, isFalse);
        expect(
          report.fallbackSynthKinds,
          containsAll([SfxKind.flick, SfxKind.air, SfxKind.slide, SfxKind.hold]),
        );
        expect(engine.isUsingNativeSfx(SfxKind.air), isFalse);
        expect(engine.activeSfxBytesFor(SfxKind.air), isNull);

        engine.dispose();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('clearBgm, stopAllSfx, and _bgmGeneration guard prevent cross-song overlap on rapid switch', () async {
      var fakeUs = 0;
      final pll = AudioClockPll(monotonicMicros: () => fakeUs);
      final engine = ChuniAudioEngine(
        clockPll: pll,
        enableHardwareAudio: false,
      );
      await engine.initialize();

      // Load and play Song A.
      await engine.loadBgm('song_a.wav');
      final genAfterLoadA = engine.bgmGeneration;
      await engine.playBgm(startMs: 1200.0, playbackRate: 1.0);
      expect(engine.isBgmPlaying, isTrue);
      expect(engine.loadedBgmPath, equals('song_a.wav'));
      expect(engine.bgmGeneration, greaterThan(genAfterLoadA));

      // Trigger SFX then clearBgm() (e.g. switching to a song without BGM WAV).
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await engine.clearBgm();
      final genAfterClear = engine.bgmGeneration;
      expect(engine.isBgmPlaying, isFalse);
      expect(engine.isBgmSourceReady, isFalse);
      expect(engine.loadedBgmPath, isNull);
      expect(engine.getRawBgmClockMs(), closeTo(0.0, 0.01));

      // Rapidly fire overlapping async loadBgm calls; latest call wins deterministically.
      final f1 = engine.loadBgm('song_stale_1.wav');
      final f2 = engine.loadBgm('song_stale_2.wav');
      final f3 = engine.loadBgm('song_final.wav');
      await Future.wait([f1, f2, f3]);

      expect(engine.loadedBgmPath, equals('song_final.wav'));
      expect(engine.bgmGeneration, equals(genAfterClear + 3));
      expect(engine.isBgmPlaying, isFalse);

      // stopAllSfx & stopBgm complete cleanly without throwing.
      await engine.playBgm(startMs: 0.0, playbackRate: 1.0);
      expect(engine.isBgmPlaying, isTrue);
      await engine.stopAllSfx();
      await engine.stopBgm();
      expect(engine.isBgmPlaying, isFalse);

      engine.dispose();
    });
  });

  group('Phase 2 Authentic Arcade BGM, 250ms Preview, UI/Shutter SFX & Voices', () {
    Uint8List makeDummyPcmWav({
      required double durationSec,
      int sampleRate = 8000,
      int channels = 1,
    }) {
      final frames = (sampleRate * durationSec).round();
      final dataSize = frames * channels * 2;
      final bytes = Uint8List(44 + dataSize);
      final bd = ByteData.sublistView(bytes);
      final blockAlign = channels * 2;
      final byteRate = sampleRate * blockAlign;
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      bd.setUint32(4, 36 + dataSize, Endian.little);
      bytes.setRange(8, 12, 'WAVE'.codeUnits);
      bytes.setRange(12, 16, 'fmt '.codeUnits);
      bd.setUint32(16, 16, Endian.little);
      bd.setUint16(20, 1, Endian.little);
      bd.setUint16(22, channels, Endian.little);
      bd.setUint32(24, sampleRate, Endian.little);
      bd.setUint32(28, byteRate, Endian.little);
      bd.setUint16(32, blockAlign, Endian.little);
      bd.setUint16(34, 16, Endian.little);
      bytes.setRange(36, 40, 'data'.codeUnits);
      bd.setUint32(40, dataSize, Endian.little);
      return bytes;
    }

    SongEntry makeSong(int id, {int? cueId}) => SongEntry(
          musicId: id,
          cueId: cueId ?? id,
          title: 'Test Song #$id',
          artist: 'Arcade Composer',
          genre: 'ORIGINAL',
          fumens: const {},
        );

    test('all ArcadeVoiceKind fallback stingers are valid 48kHz stereo PCM WAVs', () {
      final bank = SfxBank.generate();
      for (final kind in ArcadeVoiceKind.values) {
        final bytes = bank.voiceBytesFor(kind);
        final header = SfxSynthesizer.parseWavHeader(bytes);
        expect(header, isNotNull, reason: 'Missing WAV header for $kind');
        expect(header!.isValidPcm16, isTrue);
        expect(header.sampleRate, equals(48000));
        expect(header.numChannels, equals(2));
        expect(header.durationMs, inInclusiveRange(200.0, 500.0));
        expect(ChuSfxResolver.isValidVoiceWavBytes(bytes), isTrue);
      }
    });

    test('ChuSfxResolver maps all UI, shutter, gameplay, BGM & voice cues against real chu.h', () async {
      final defaults = ChuSfxResolver.defaults();

      // Verify every native SFX, BGM, and Voice cue ID encodes strictly negative (< 0).
      for (final kind in ChuSfxResolver.allNativeSfxKinds) {
        expect(defaults.cueIdFor(kind), isNotNull, reason: 'Missing cue for $kind');
        expect(defaults.nativeSfxCueIdFor(kind), lessThan(0));
        expect(defaults.cacheFileNameFor(kind), isNotNull);
      }
      for (final kind in ChuSfxResolver.playableBgmKinds) {
        expect(defaults.bgmCueIdFor(kind), isNotNull, reason: 'Missing BGM cue for $kind');
        expect(defaults.nativeBgmCueIdFor(kind), lessThan(0));
        expect(defaults.bgmCacheFileNameFor(kind), isNotNull);
      }
      expect(defaults.bgmCueIdFor(ArcadeBgmKind.testMenuSilent), isNull);
      expect(defaults.nativeBgmCueIdFor(ArcadeBgmKind.testMenuSilent), isNull);

      for (final kind in ArcadeVoiceKind.values) {
        expect(defaults.voiceCueIdFor(kind), isNotNull, reason: 'Missing voice cue for $kind');
        expect(defaults.nativeVoiceCueIdFor(kind), lessThan(0));
        expect(defaults.voiceCacheFileNameFor(kind), isNotNull);
      }

      // Verify exact real chu.h macro IDs when E:/Game/mate/data/sound/chu.h exists.
      if (await File(ChuSfxResolver.defaultChuHeaderPath).exists()) {
        final real = await ChuSfxResolver.fromHeaderFile(
          ChuSfxResolver.defaultChuHeaderPath,
        );
        expect(real.allMacroCueIds.length, greaterThan(500));
        expect(real.cueIdFor(SfxKind.airUp), equals(58));
        expect(real.cueIdFor(SfxKind.airDown), equals(306));
        expect(real.cueIdFor(SfxKind.airAction), equals(88));
        expect(real.cueIdFor(SfxKind.holdTick), equals(47));
        expect(real.cueIdFor(SfxKind.damage), equals(303));
        expect(real.cueIdFor(SfxKind.wheelTick), equals(66));
        expect(real.cueIdFor(SfxKind.genreSwitch), equals(475));
        expect(real.cueIdFor(SfxKind.diffSwitch), equals(63));
        expect(real.cueIdFor(SfxKind.confirm), equals(143));
        expect(real.cueIdFor(SfxKind.cancel), equals(144));
        expect(real.cueIdFor(SfxKind.shutterClose), equals(292));
        expect(real.cueIdFor(SfxKind.shutterOpen), equals(69));
        expect(real.cueIdFor(SfxKind.cardScan), equals(146));
        expect(real.cueIdFor(SfxKind.rankStamp), equals(588));
        expect(real.cueIdFor(SfxKind.ratingUp), equals(164));

        expect(real.bgmCueIdFor(ArcadeBgmKind.titleAttract), equals(186));
        expect(real.bgmCueIdFor(ArcadeBgmKind.songSelect), equals(1057));
        expect(real.bgmCueIdFor(ArcadeBgmKind.resultClear), equals(841));
        expect(real.bgmCueIdFor(ArcadeBgmKind.resultFail), equals(1067));

        expect(real.voiceCueIdFor(ArcadeVoiceKind.titleCall), equals(73));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.songStart), equals(102));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.fullCombo), equals(161));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.allJustice), equals(163));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.trackClear), equals(101));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.trackFail), equals(159));
        expect(real.voiceCueIdFor(ArcadeVoiceKind.newRecord), equals(166));
      }
    });

    test('System BGM switches cleanly across arcade screens and testMenuSilent halts audio', () async {
      final tempDir = await Directory.systemTemp.createTemp('chuni_bgm_test_');
      try {
        final fakeBridge = _FakeBridge(
          onTranscode: (cueId, outPath) async {
            expect(cueId, lessThan(0), reason: 'System BGM from chu.awb must use negative cueId');
            await File(outPath).writeAsBytes(makeDummyPcmWav(durationSec: 2.0));
            return outPath;
          },
        );

        final engine = ChuniAudioEngine(enableHardwareAudio: false);
        await engine.initialize();

        await engine.playSystemBgm(
          ArcadeBgmKind.titleAttract,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.activeSystemBgm, equals(ArcadeBgmKind.titleAttract));
        expect(engine.isSystemBgmPlaying, isTrue);
        expect(engine.activeSystemBgmPath, isNotNull);
        expect(fakeBridge.requestedCueIds, contains(-187)); // -(186 + 1)

        await engine.playSystemBgm(
          ArcadeBgmKind.songSelect,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.activeSystemBgm, equals(ArcadeBgmKind.songSelect));
        expect(engine.isSystemBgmPlaying, isTrue);
        expect(fakeBridge.requestedCueIds, contains(-1058)); // -(1057 + 1)

        // Switching to resultClear & resultFail works seamlessly.
        await engine.playSystemBgm(
          ArcadeBgmKind.resultClear,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.activeSystemBgm, equals(ArcadeBgmKind.resultClear));
        expect(engine.isSystemBgmPlaying, isTrue);

        await engine.playSystemBgm(
          ArcadeBgmKind.resultFail,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.activeSystemBgm, equals(ArcadeBgmKind.resultFail));

        // testMenuSilent strictly silences System BGM without touching bridge.
        final callsBeforeSilent = fakeBridge.requestedCueIds.length;
        await engine.playSystemBgm(
          ArcadeBgmKind.testMenuSilent,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.activeSystemBgm, equals(ArcadeBgmKind.testMenuSilent));
        expect(engine.isSystemBgmPlaying, isFalse);
        expect(engine.activeSystemBgmPath, isNull);
        expect(fakeBridge.requestedCueIds.length, equals(callsBeforeSilent));

        // Starting gameplay BGM automatically stops any active System BGM.
        await engine.playSystemBgm(
          ArcadeBgmKind.songSelect,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.isSystemBgmPlaying, isTrue);
        await engine.playBgm(startMs: 0.0);
        expect(engine.isSystemBgmPlaying, isFalse);
        expect(engine.isBgmPlaying, isTrue);

        engine.dispose();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('250ms debounced song preview cancels rapid scrolls, ducks Select BGM, seeks chorus, and restores on stop', () async {
      final tempDir = await Directory.systemTemp.createTemp('chuni_preview_test_');
      try {
        // Full 100s song track at 8kHz mono (~1.6 MB) vs short 15s dedicated preview clip.
        final fullTrackWav = makeDummyPcmWav(durationSec: 100.0, sampleRate: 8000, channels: 1);
        final shortPreviewWav = makeDummyPcmWav(durationSec: 15.0, sampleRate: 8000, channels: 1);

        final fakeBridge = _FakeBridge(
          onTranscode: (cueId, outPath) async {
            if (cueId < 0) {
              await File(outPath).writeAsBytes(makeDummyPcmWav(durationSec: 2.0));
              return outPath;
            }
            if (cueId == 104) {
              await File(outPath).writeAsBytes(fullTrackWav);
              return outPath;
            }
            if (cueId == 205) {
              await File(outPath).writeAsBytes(shortPreviewWav);
              return outPath;
            }
            return null;
          },
        );

        final engine = ChuniAudioEngine(
          enableHardwareAudio: false,
          previewDebounceDuration: const Duration(milliseconds: 250),
          previewFadeDuration: Duration.zero,
        );
        await engine.initialize();

        // Start Song Select BGM first.
        await engine.playSystemBgm(
          ArcadeBgmKind.songSelect,
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          crossfade: Duration.zero,
        );
        expect(engine.isSystemBgmPlaying, isTrue);
        expect(engine.systemBgmDuckFactor, closeTo(1.0, 1e-6));
        expect(engine.previewDuckLevel, closeTo(0.0, 1e-6));

        // Rapidly scroll across 4 songs within 120ms (< 250ms debounce):
        engine.requestSongPreview(makeSong(101), bridge: fakeBridge, cacheDir: tempDir.path);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        engine.requestSongPreview(makeSong(102), bridge: fakeBridge, cacheDir: tempDir.path);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        engine.requestSongPreview(makeSong(103), bridge: fakeBridge, cacheDir: tempDir.path);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        engine.requestSongPreview(makeSong(104), bridge: fakeBridge, cacheDir: tempDir.path);

        // Immediately after scroll, preview is still pending and NO song was transcoded yet!
        expect(engine.isSongPreviewPending, isTrue);
        expect(engine.pendingPreviewMusicId, equals(104));
        expect(engine.isSongPreviewPlaying, isFalse);
        expect(fakeBridge.requestedCueIds.where((id) => id > 0), isEmpty);

        // Wait >250ms dwell so song 104 fires.
        await Future<void>.delayed(const Duration(milliseconds: 340));

        // ONLY song 104 was decoded (101, 102, 103 were canceled by debounce!).
        expect(fakeBridge.requestedCueIds.where((id) => id > 0).toList(), equals([104]));
        expect(engine.isSongPreviewPending, isFalse);
        expect(engine.isSongPreviewPlaying, isTrue);
        expect(engine.activePreviewMusicId, equals(104));
        // Full 100s track automatically seeks into the 25-35s chorus range (~28s).
        expect(engine.activePreviewStartMs, inInclusiveRange(25000.0, 35000.0));
        // Select BGM is cleanly ducked out while preview plays!
        expect(engine.systemBgmDuckFactor, closeTo(0.0, 1e-6));
        expect(engine.previewDuckLevel, closeTo(1.0, 1e-6));

        // Stop preview -> Select BGM fades cleanly back in!
        await engine.stopSongPreview(fadeOut: Duration.zero);
        expect(engine.isSongPreviewPlaying, isFalse);
        expect(engine.activePreviewMusicId, isNull);
        expect(engine.systemBgmDuckFactor, closeTo(1.0, 1e-6));
        expect(engine.previewDuckLevel, closeTo(0.0, 1e-6));

        // Short 15s dedicated preview clip starts at 0 ms (not 28s past EOF!).
        engine.requestSongPreview(
          makeSong(205),
          bridge: fakeBridge,
          cacheDir: tempDir.path,
          debounce: const Duration(milliseconds: 40),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(engine.isSongPreviewPlaying, isTrue);
        expect(engine.activePreviewMusicId, equals(205));
        expect(engine.activePreviewStartMs, closeTo(0.0, 0.1));

        // testMenuSilent cancels preview and silences Select BGM.
        await engine.playSystemBgm(ArcadeBgmKind.testMenuSilent, crossfade: Duration.zero);
        expect(engine.isSongPreviewPlaying, isFalse);
        expect(engine.isSystemBgmPlaying, isFalse);

        engine.dispose();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('discoverAudioKit hot-discovers extracted_audio_kit (.wav/.ogg/.mp3 + manifest) and UI/voice dispatch works', () async {
      final tempKit = await Directory.systemTemp.createTemp('chuni_audio_kit_');
      try {
        final synth = const SfxSynthesizer();
        await Directory(p.join(tempKit.path, 'bgm')).create(recursive: true);
        await Directory(p.join(tempKit.path, 'sfx')).create(recursive: true);
        await Directory(p.join(tempKit.path, 'voice')).create(recursive: true);
        await Directory(p.join(tempKit.path, 'preview')).create(recursive: true);

        // Drop authentic WAV/OGG/MP3 style files matching cue names, macro names, and IDs.
        final wheelWav = synth.synthesize(SfxKind.wheelTick);
        final shutterCloseWav = synth.synthesize(SfxKind.shutterClose);
        final cardScanOgg = Uint8List.fromList([
          0x4F, 0x67, 0x67, 0x53, // "OggS"
          ...List<int>.filled(64, 1),
        ]);
        final fullComboWav = synth.synthesizeVoice(ArcadeVoiceKind.fullCombo);
        final selectBgmWav = makeDummyPcmWav(durationSec: 3.0);
        final preview0003Wav = makeDummyPcmWav(durationSec: 12.0);

        await File(p.join(tempKit.path, 'sfx', 'wheel_tick.wav'))
            .writeAsBytes(wheelWav);
        await File(p.join(tempKit.path, 'sfx', 'CRI_CHU_SE_SYSTEM_TRANSITION.wav'))
            .writeAsBytes(shutterCloseWav);
        await File(p.join(tempKit.path, 'sfx', 'aime_scan.ogg'))
            .writeAsBytes(cardScanOgg);
        await File(p.join(tempKit.path, 'voice', 'full_combo.wav'))
            .writeAsBytes(fullComboWav);
        await File(p.join(tempKit.path, 'bgm', 'bgm_song_select.wav'))
            .writeAsBytes(selectBgmWav);
        await File(p.join(tempKit.path, 'preview', 'preview_0003.wav'))
            .writeAsBytes(preview0003Wav);

        final engine = ChuniAudioEngine(enableHardwareAudio: false);
        await engine.initialize();

        final report = await engine.discoverAudioKit(
          extractedAudioKitDir: tempKit.path,
        );

        expect(engine.hasAnySyntheticSfx, isFalse);
        expect(report.hasExtractedKit, isTrue);
        expect(report.anyAuthenticAssetsLoaded, isTrue);
        expect(report.loadedSfxKinds, containsAll([
          SfxKind.wheelTick,
          SfxKind.shutterClose,
          SfxKind.cardScan,
        ]));
        expect(engine.isUsingNativeSfx(SfxKind.wheelTick), isTrue);
        expect(engine.isUsingNativeSfx(SfxKind.shutterClose), isTrue);
        expect(engine.isUsingNativeSfx(SfxKind.cardScan), isTrue);
        // Unloaded cues stay cleanly silent (no synthetic bytes).
        expect(engine.isUsingNativeSfx(SfxKind.tap), isFalse);
        expect(engine.activeSfxBytesFor(SfxKind.tap), isNull);

        // Mismatched entry & song-end voices are NOT auto-loaded by default!
        expect(report.loadedVoiceKinds, isEmpty);
        expect(engine.isUsingNativeVoice(ArcadeVoiceKind.fullCombo), isFalse);
        expect(engine.activeVoiceBytesFor(ArcadeVoiceKind.fullCombo), isNull);
        expect(
          report.resolvedBgmPaths[ArcadeBgmKind.songSelect],
          equals(p.join(tempKit.path, 'bgm', 'bgm_song_select.wav')),
        );
        expect(report.discoveredPreviewCount, equals(1));
        expect(
          engine.resolvedSongPreviewPaths[3],
          equals(p.join(tempKit.path, 'preview', 'preview_0003.wav')),
        );

        // UI helper dispatch in headless mode never throws and updates telemetry.
        engine.triggerWheelTick();
        expect(engine.lastTriggeredSfx, equals(SfxKind.wheelTick));
        engine.triggerGenreSwitch();
        expect(engine.lastTriggeredSfx, equals(SfxKind.genreSwitch));
        engine.triggerDiffSwitch();
        expect(engine.lastTriggeredSfx, equals(SfxKind.diffSwitch));
        engine.triggerConfirm();
        expect(engine.lastTriggeredSfx, equals(SfxKind.confirm));
        engine.triggerCancel();
        expect(engine.lastTriggeredSfx, equals(SfxKind.cancel));
        engine.triggerShutterClose();
        expect(engine.lastTriggeredSfx, equals(SfxKind.shutterClose));
        engine.triggerShutterOpen();
        expect(engine.lastTriggeredSfx, equals(SfxKind.shutterOpen));
        engine.triggerCardScan();
        expect(engine.lastTriggeredSfx, equals(SfxKind.cardScan));
        engine.triggerRankStamp();
        expect(engine.lastTriggeredSfx, equals(SfxKind.rankStamp));
        engine.triggerRatingUp();
        expect(engine.lastTriggeredSfx, equals(SfxKind.ratingUp));
        engine.triggerHoldTickSfx();
        expect(engine.lastTriggeredSfx, equals(SfxKind.holdTick));

        // Unregistered/disabled voices are a clean silent no-op!
        for (final voice in ArcadeVoiceKind.values) {
          await engine.playVoice(voice);
        }
        expect(engine.lastTriggeredVoice, isNull);
        expect(engine.triggeredVoiceCount, equals(0));

        // Explicit unit-test voice registration still works when called directly.
        final registered = await engine.registerVoicePath(
          ArcadeVoiceKind.fullCombo,
          p.join(tempKit.path, 'voice', 'full_combo.wav'),
        );
        expect(registered, isTrue);
        expect(engine.isUsingNativeVoice(ArcadeVoiceKind.fullCombo), isTrue);
        await engine.playVoice(ArcadeVoiceKind.fullCombo);
        expect(engine.lastTriggeredVoice, equals(ArcadeVoiceKind.fullCombo));
        expect(engine.triggeredVoiceCount, equals(1));
        await engine.stopVoice();

        engine.dispose();
      } finally {
        if (await tempKit.exists()) {
          await tempKit.delete(recursive: true);
        }
      }
    });

    test('ChuniAudioEngine starts with ZERO synthetic SFX/voices and stays silent when no assets are mounted', () async {
      final engine = ChuniAudioEngine(enableHardwareAudio: false);
      await engine.initialize();

      expect(engine.hasAnySyntheticSfx, isFalse);
      expect(engine.nativeLoadedSfxKinds, isEmpty);
      expect(engine.nativeLoadedVoiceKinds, isEmpty);

      for (final kind in SfxKind.values) {
        expect(engine.isUsingNativeSfx(kind), isFalse);
        expect(engine.activeSfxBytesFor(kind), isNull);
      }
      for (final voice in ArcadeVoiceKind.values) {
        expect(engine.isUsingNativeVoice(voice), isFalse);
        expect(engine.activeVoiceBytesFor(voice), isNull);
        await engine.playVoice(voice);
      }
      expect(engine.triggeredVoiceCount, equals(0));
      expect(engine.lastTriggeredVoice, isNull);

      engine.dispose();
    });

    test('real E:/ChuniPort/dist/extracted_audio_kit/ binds 21/21 authentic SFX + metronome + 4 BGM (WAV) with ZERO synth & ZERO mismatched voices', () async {
      final realKitDir = Directory(ChuSfxResolver.defaultExtractedAudioKitDir);
      if (!await realKitDir.exists()) return;

      final engine = ChuniAudioEngine(enableHardwareAudio: false);
      await engine.initialize();

      final report = await engine.discoverAudioKit(
        extractedAudioKitDir: ChuSfxResolver.defaultExtractedAudioKitDir,
      );

      expect(engine.hasAnySyntheticSfx, isFalse);
      expect(report.hasExtractedKit, isTrue);
      expect(report.extractedKitIndex.manifestPath, isNotNull);
      expect(report.extractedKitIndex.totalAudioFilesScanned, greaterThanOrEqualTo(80));
      expect(report.extractedKitIndex.slotPaths.length, equals(40));

      // All 4 playable System BGM channels bound to authentic WAVs.
      expect(
        report.resolvedBgmPaths.keys,
        containsAll(ChuSfxResolver.playableBgmKinds),
      );
      expect(
        report.resolvedBgmPaths[ArcadeBgmKind.titleAttract],
        endsWith('bgm_advertise.wav'),
      );
      expect(
        report.resolvedBgmPaths[ArcadeBgmKind.songSelect],
        endsWith('bgm_select_loop.wav'),
      );
      expect(
        report.resolvedBgmPaths[ArcadeBgmKind.resultClear],
        endsWith('bgm_result.wav'),
      );
      expect(
        report.resolvedBgmPaths[ArcadeBgmKind.resultFail],
        endsWith('bgm_select_loop_nomelody.wav'),
      );

      // 21/21 Gameplay + UI SFX bound to real game WAV files — ZERO fallback/synth!
      expect(report.fallbackSfxKinds, isEmpty);
      expect(report.loadedSfxKinds.length, equals(21));
      expect(report.loadedSfxKinds, containsAll(ChuSfxResolver.allNativeSfxKinds));
      for (final kind in ChuSfxResolver.allNativeSfxKinds) {
        expect(engine.isUsingNativeSfx(kind), isTrue, reason: 'Expected authentic kit SFX for $kind');
        expect(engine.activeSfxBytesFor(kind), isNotNull, reason: 'Missing bytes for $kind');
        expect(
          report.extractedKitIndex.sfxPaths[kind],
          endsWith('.wav'),
          reason: 'Expected WAV file for $kind',
        );
      }

      // Dedicated authentic SEGA waves for AirDown (306), AirAction (88), ExTap (46), Tap (54), plus cardScan & metronome.
      expect(report.extractedKitIndex.sfxPaths[SfxKind.exTap], endsWith('se_extap.wav'));
      expect(
        report.extractedKitIndex.pathToNativeCueId[
            report.extractedKitIndex.sfxPaths[SfxKind.exTap]!],
        equals(-47),
      );
      expect(
        report.extractedKitIndex.pathToNativeCueId[
            report.extractedKitIndex.sfxPaths[SfxKind.tap]!],
        equals(-55),
      );
      expect(report.extractedKitIndex.sfxPaths[SfxKind.airDown], endsWith('se_air_down.wav'));
      expect(report.extractedKitIndex.sfxPaths[SfxKind.airAction], endsWith('se_air_action.wav'));
      expect(report.extractedKitIndex.sfxPaths[SfxKind.cardScan], endsWith('se_start.wav'));
      expect(report.extractedKitIndex.sfxPaths[SfxKind.metronome], endsWith('se_click.wav'));
      expect(report.extractedKitIndex.sfxPaths[SfxKind.metronomeAccent], endsWith('se_tap.wav'));
      expect(engine.isUsingNativeSfx(SfxKind.metronome), isTrue);
      expect(engine.isUsingNativeSfx(SfxKind.metronomeAccent), isTrue);

      // ZERO mismatched entry & song-end voices auto-loaded or played!
      expect(report.loadedVoiceKinds, isEmpty);
      expect(report.fallbackVoiceKinds, isEmpty);
      expect(engine.nativeLoadedVoiceKinds, isEmpty);
      for (final voice in ArcadeVoiceKind.values) {
        expect(engine.isUsingNativeVoice(voice), isFalse);
        await engine.playVoice(voice);
      }
      expect(engine.triggeredVoiceCount, equals(0));
      expect(engine.lastTriggeredVoice, isNull);

      // Extra raw semantic SFX slots playable directly if invoked explicitly.
      expect(await engine.playExtractedSlot('se_start'), isTrue);
      expect(engine.lastPlayedExtractedSlot, equals('se_start'));

      engine.dispose();
    });

    test('Android OGG-only extracted_audio_kit (.chupack layout) binds 21/21 authentic SFX + metronome + 4 BGM with ZERO synth & ZERO voices', () async {
      final realKitDir = Directory(ChuSfxResolver.defaultExtractedAudioKitDir);
      final realOggDir = Directory(p.join(realKitDir.path, 'ogg'));
      final realManifest = File(p.join(realKitDir.path, 'audio_kit_manifest.json'));
      if (!await realOggDir.exists() || !await realManifest.exists()) return;

      final tempOggKit = await Directory.systemTemp.createTemp('chuni_android_ogg_kit_');
      try {
        // Mirror Android .chupack layout: audio_kit_manifest.json + ogg/*.ogg ONLY (no wav/ folder).
        await realManifest.copy(p.join(tempOggKit.path, 'audio_kit_manifest.json'));
        final outOggDir = await Directory(p.join(tempOggKit.path, 'ogg')).create(recursive: true);
        await for (final entity in realOggDir.list()) {
          if (entity is File && entity.path.toLowerCase().endsWith('.ogg')) {
            await entity.copy(p.join(outOggDir.path, p.basename(entity.path)));
          }
        }

        final engine = ChuniAudioEngine(enableHardwareAudio: false);
        await engine.initialize();

        final report = await engine.discoverAudioKit(
          extractedAudioKitDir: tempOggKit.path,
        );

        expect(engine.hasAnySyntheticSfx, isFalse);
        expect(report.hasExtractedKit, isTrue);
        expect(report.fallbackSfxKinds, isEmpty);
        expect(report.loadedSfxKinds.length, equals(21));
        expect(report.loadedSfxKinds, containsAll(ChuSfxResolver.allNativeSfxKinds));

        for (final kind in SfxKind.values) {
          final boundPath = report.extractedKitIndex.sfxPaths[kind];
          expect(boundPath, isNotNull, reason: 'Missing OGG binding for $kind');
          expect(boundPath!, endsWith('.ogg'), reason: 'Expected .ogg for $kind, got $boundPath');
          expect(
            p.isWithin(tempOggKit.path, boundPath),
            isTrue,
            reason: 'Expected kit-local OGG path inside tempOggKit, got $boundPath',
          );
          expect(engine.isUsingNativeSfx(kind), isTrue);
        }

        // All 4 playable System BGM channels bound to kit-local .ogg files.
        for (final bgmKind in ChuSfxResolver.playableBgmKinds) {
          final bgmPath = report.resolvedBgmPaths[bgmKind];
          expect(bgmPath, isNotNull, reason: 'Missing OGG BGM for $bgmKind');
          expect(bgmPath!, endsWith('.ogg'));
          expect(p.isWithin(tempOggKit.path, bgmPath), isTrue);
        }

        // ZERO mismatched voices loaded or played!
        expect(report.loadedVoiceKinds, isEmpty);
        expect(engine.nativeLoadedVoiceKinds, isEmpty);
        await engine.playVoice(ArcadeVoiceKind.titleCall);
        await engine.playVoice(ArcadeVoiceKind.songStart);
        await engine.playVoice(ArcadeVoiceKind.trackClear);
        await engine.playVoice(ArcadeVoiceKind.trackFail);
        expect(engine.triggeredVoiceCount, equals(0));

        engine.dispose();
      } finally {
        if (await tempOggKit.exists()) {
          await tempOggKit.delete(recursive: true);
        }
      }
    });
  });

  group('iOS Low-Latency AVAudioEngine SFX Bridge & Cross-Platform Tightening', () {
    test('IosLowLatencySfxBridge dispatches initialize/preload/play/stopAll/dispose cleanly', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_unit_test');
      final recordedCalls = <MethodCall>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'initialize':
            return true;
          case 'preload':
            return true;
          case 'play':
            return true;
          case 'stopAll':
            return null;
          case 'dispose':
            return null;
          default:
            return null;
        }
      });

      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = IosLowLatencySfxBridge(
        channel: channel,
        isIosOverride: true,
      );

      expect(bridge.isSupported, isTrue);
      expect(await bridge.initialize(), isTrue);
      expect(bridge.isAvailable, isTrue);

      final preloaded = await bridge.preload(SfxKind.tap, '/tmp/se_tap.wav');
      expect(preloaded, isTrue);
      expect(bridge.isKindPreloaded(SfxKind.tap), isTrue);

      // Fire-and-forget play (clamps >1.0 to 1.0, skips silent <= 0.001).
      bridge.play(SfxKind.tap, 1.4);
      bridge.play(SfxKind.tap, 0.0);
      await Future<void>.delayed(Duration.zero);

      await bridge.stopAll();
      await bridge.dispose();
      expect(bridge.isAvailable, isFalse);
      expect(bridge.preloadedKinds, isEmpty);

      // Further calls after dispose are safe no-ops.
      bridge.play(SfxKind.tap, 0.9);
      await bridge.stopAll();
      await Future<void>.delayed(Duration.zero);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        equals(['initialize', 'preload', 'play', 'stopAll', 'dispose']),
      );
      expect(
        recordedCalls[1].arguments,
        equals(<String, Object>{'kind': 'tap', 'path': '/tmp/se_tap.wav'}),
      );
      expect(
        recordedCalls[2].arguments,
        equals(<String, Object>{'kind': 'tap', 'volume': 1.0}),
      );
    });

    test('IosLowLatencySfxBridge is a zero-call no-op on non-iOS and degrades on MissingPluginException', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const nonIosChannel = MethodChannel('chuniport/ios_sfx_non_ios_test');
      var callCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nonIosChannel, (MethodCall call) async {
        callCount++;
        return true;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(nonIosChannel, null);
      });

      final nonIosBridge = IosLowLatencySfxBridge(
        channel: nonIosChannel,
        isIosOverride: false,
      );
      expect(nonIosBridge.isSupported, isFalse);
      expect(nonIosBridge.isAvailable, isFalse);
      expect(await nonIosBridge.initialize(), isFalse);
      expect(await nonIosBridge.preload(SfxKind.tap, '/tmp/se_tap.wav'), isFalse);
      nonIosBridge.play(SfxKind.tap, 0.9);
      await nonIosBridge.stopAll();
      await nonIosBridge.dispose();
      expect(callCount, equals(0));

      // Unregistered channel triggers MissingPluginException -> safe fallback.
      final missingBridge = IosLowLatencySfxBridge(
        channel: const MethodChannel('chuniport/ios_sfx_missing_plugin_test'),
        isIosOverride: true,
      );
      expect(await missingBridge.initialize(), isFalse);
      expect(missingBridge.isAvailable, isFalse);
      expect(await missingBridge.preload(SfxKind.tap, '/tmp/se_tap.wav'), isFalse);
      missingBridge.play(SfxKind.tap, 0.9);
      await missingBridge.stopAll();
      await missingBridge.dispose();
    });

    test('ChuniAudioEngine routes iOS preload, play, metronome fallback, stopAll, and dispose through IosLowLatencySfxBridge', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_engine_test');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        if (call.method == 'initialize' || call.method == 'preload' || call.method == 'play') {
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final tempKit = await Directory.systemTemp.createTemp('chuni_ios_bridge_kit_');
      try {
        final synth = const SfxSynthesizer();
        final sfxDir = await Directory(p.join(tempKit.path, 'sfx')).create(recursive: true);
        final tapPath = p.join(sfxDir.path, 'se_tap.wav');
        await File(tapPath).writeAsBytes(synth.synthesize(SfxKind.tap));

        var fakeUs = 0;
        final bridge = IosLowLatencySfxBridge(
          channel: channel,
          isIosOverride: true,
        );
        final engine = ChuniAudioEngine(
          enableHardwareAudio: false,
          iosSfxBridge: bridge,
          monotonicMicros: () => fakeUs,
        );
        await engine.initialize();
        engine.debugSetIosNativeSfxEnabledForTest(true);

        final report = await engine.discoverAudioKit(
          extractedAudioKitDir: tempKit.path,
          transcodeOggToWav: true,
        );
        expect(report.loadedSfxKinds, contains(SfxKind.tap));
        expect(bridge.isKindPreloaded(SfxKind.tap), isTrue);

        // Trigger Tap hit -> single fire-and-forget native play call.
        engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
        // Trigger Metronome Accent -> directly preloaded from se_tap.wav by discoverAudioKit.
        fakeUs += 20000;
        await engine.playMetronomeTick(accent: true);
        await Future<void>.delayed(Duration.zero);

        await engine.stopAllSfx();
        engine.dispose();
        await Future<void>.delayed(Duration.zero);

        final setVolumeCalls = recordedCalls.where((c) => c.method == 'setVolume').toList();
        final preloadCalls = recordedCalls.where((c) => c.method == 'preload').toList();
        final playCalls = recordedCalls.where((c) => c.method == 'play').toList();
        expect(setVolumeCalls, isNotEmpty);
        expect((setVolumeCalls.last.arguments as Map)['volume'], closeTo(0.90, 1e-6));
        expect(preloadCalls, isNotEmpty);
        expect(
          preloadCalls.any(
            (c) =>
                (c.arguments as Map)['kind'] == 'tap' &&
                (c.arguments as Map)['path'] == tapPath,
          ),
          isTrue,
        );
        expect(playCalls.length, equals(2));
        expect((playCalls[0].arguments as Map)['kind'], equals('tap'));
        // Per-hit gain multiplier is 1.0 for JC; master sfxVolume (0.90) is synced via setVolume.
        expect((playCalls[0].arguments as Map)['volume'], closeTo(1.0, 1e-6));
        expect((playCalls[1].arguments as Map)['kind'], equals('metronomeAccent'));
        expect(recordedCalls.any((c) => c.method == 'stopAll'), isTrue);
        expect(recordedCalls.any((c) => c.method == 'dispose'), isTrue);

        // Verify native metronome fallback when only SfxKind.tap is preloaded.
        recordedCalls.clear();
        final tapOnlyBridge = IosLowLatencySfxBridge(
          channel: channel,
          isIosOverride: true,
        );
        final tapOnlyEngine = ChuniAudioEngine(
          enableHardwareAudio: false,
          iosSfxBridge: tapOnlyBridge,
          monotonicMicros: () => fakeUs,
        );
        await tapOnlyEngine.initialize();
        tapOnlyEngine.debugSetIosNativeSfxEnabledForTest(true);
        expect(await tapOnlyBridge.preload(SfxKind.tap, tapPath), isTrue);
        fakeUs += 20000;
        await tapOnlyEngine.playMetronomeTick(accent: false);
        await Future<void>.delayed(Duration.zero);
        final fallbackPlays = recordedCalls.where((c) => c.method == 'play').toList();
        expect(fallbackPlays.length, equals(1));
        expect((fallbackPlays.first.arguments as Map)['kind'], equals('tap'));
        tapOnlyEngine.dispose();
        await Future<void>.delayed(Duration.zero);
      } finally {
        if (await tempKit.exists()) {
          await tempKit.delete(recursive: true);
        }
      }
    });

    test('12ms same-frame chord coalesce guard collapses duplicate SfxKind hits while preserving telemetry and distinct kinds', () async {
      var fakeUs = 100000;
      final engine = ChuniAudioEngine(
        enableHardwareAudio: false,
        monotonicMicros: () => fakeUs,
      );
      await engine.initialize();

      final tapPlayer = _FakeSfxAudioPlayer('test_tap_0');
      final exTapPlayer = _FakeSfxAudioPlayer('test_extap_0');
      final airPlayer = _FakeSfxAudioPlayer('test_air_0');
      final dummyBytes = const SfxSynthesizer().synthesize(SfxKind.tap);

      engine.debugInstallTestSfxPool(
        SfxKind.tap,
        [tapPlayer],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        initialVolume: engine.sfxVolume,
      );
      engine.debugInstallTestSfxPool(
        SfxKind.exTap,
        [exTapPlayer],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        initialVolume: engine.sfxVolume,
      );
      engine.debugInstallTestSfxPool(
        SfxKind.airUp,
        [airPlayer],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        initialVolume: engine.sfxVolume,
      );

      // 3-note simultaneous Tap chord within 12ms (0ms, +3ms, +11ms).
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      fakeUs += 3000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      fakeUs += 8000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justice);
      await Future<void>.delayed(Duration.zero);

      // Telemetry still records all 3 logical hits; hardware only fires ONCE!
      expect(engine.triggeredSfxCount, equals(3));
      expect(engine.lastTriggeredSfx, equals(SfxKind.tap));
      expect(engine.dispatchedSfxCount, equals(1));
      expect(engine.coalescedSfxCount, equals(2));
      expect(tapPlayer.resumeCalls, equals(1));

      // Different SfxKinds at the exact same microsecond all fire independently.
      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      engine.triggerHitSfx(NoteType.airUp, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);

      expect(engine.triggeredSfxCount, equals(5));
      expect(engine.dispatchedSfxCount, equals(3));
      expect(engine.coalescedSfxCount, equals(2));
      expect(exTapPlayer.resumeCalls, equals(1));
      expect(airPlayer.resumeCalls, equals(1));

      // Crossing the 12ms window from the first Tap dispatch (+1ms more => 12ms) fires again.
      fakeUs += 1000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);

      expect(engine.triggeredSfxCount, equals(6));
      expect(engine.dispatchedSfxCount, equals(4));
      expect(tapPlayer.resumeCalls, equals(2));

      // stopAllSfx clears the coalesce timestamps so an immediate hit fires cleanly.
      await engine.stopAllSfx();
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);

      expect(engine.dispatchedSfxCount, equals(5));
      expect(tapPlayer.resumeCalls, equals(3));

      engine.dispose();
    });

    test('_fireSfxSlot skips redundant setVolume calls when per-slot volume is unchanged', () async {
      var fakeUs = 0;
      final engine = ChuniAudioEngine(
        enableHardwareAudio: false,
        monotonicMicros: () => fakeUs,
      );
      await engine.initialize();

      final slot0 = _FakeSfxAudioPlayer('test_vol_slot_0');
      final dummyBytes = const SfxSynthesizer().synthesize(SfxKind.tap);

      // Simulate pool initialized at engine.sfxVolume (0.90), already preloaded.
      engine.debugInstallTestSfxPool(
        SfxKind.tap,
        [slot0],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        preloaded: true,
        initialVolume: engine.sfxVolume,
      );

      // 4 consecutive JC Tap hits (same effective volume 0.90) -> ZERO setVolume calls!
      for (var i = 0; i < 4; i++) {
        fakeUs += 20000;
        engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
        await Future<void>.delayed(Duration.zero);
      }
      expect(slot0.resumeCalls, equals(4));
      expect(slot0.setVolumeCalls, isEmpty);

      // Attack hit changes volumeScale to 0.82 (0.90 * 0.82 = 0.738) -> ONE setVolume call.
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.attack);
      await Future<void>.delayed(Duration.zero);
      expect(slot0.resumeCalls, equals(5));
      expect(slot0.setVolumeCalls.length, equals(1));
      expect(slot0.setVolumeCalls.last, closeTo(0.90 * 0.82, 1e-6));

      // Second consecutive Attack hit (still 0.738) -> skips redundant setVolume!
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.attack);
      await Future<void>.delayed(Duration.zero);
      expect(slot0.resumeCalls, equals(6));
      expect(slot0.setVolumeCalls.length, equals(1));

      // Returning to JC hit (0.90) -> updates setVolume once more.
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      expect(slot0.resumeCalls, equals(7));
      expect(slot0.setVolumeCalls.length, equals(2));
      expect(slot0.setVolumeCalls.last, closeTo(0.90, 1e-6));

      // Slot with unknown initial volume calls setVolume once, then skips repeats.
      final slotUnknown = _FakeSfxAudioPlayer('test_vol_slot_unknown');
      engine.debugInstallTestSfxPool(
        SfxKind.exTap,
        [slotUnknown],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        preloaded: true,
        initialVolume: null,
      );
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      expect(slotUnknown.resumeCalls, equals(2));
      expect(slotUnknown.setVolumeCalls.length, equals(1));
      expect(slotUnknown.setVolumeCalls.first, closeTo(0.90, 1e-6));

      engine.dispose();
    });

    test('iOS AudioContext configures playback + mixWithOthers to coexist with AVAudioEngine SFX', () {
      final ctx = ChuniAudioEngine.buildGameAudioContext();
      expect(ctx.iOS.category, equals(AVAudioSessionCategory.playback));
      expect(
        ctx.iOS.options,
        contains(AVAudioSessionOptions.mixWithOthers),
      );
      expect(ctx.android.audioFocus, equals(AndroidAudioFocus.none));
      expect(ctx.android.stayAwake, isFalse);
    });

    test('iOS sfxVolume changes from UserBox/Pause Menu sync in real time to IosLowLatencySfxBridge without double-attenuation', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_volume_sync_test');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        if (call.method == 'initialize' ||
            call.method == 'preload' ||
            call.method == 'play') {
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var fakeUs = 0;
      final bridge = IosLowLatencySfxBridge(
        channel: channel,
        isIosOverride: true,
      );
      final engine = ChuniAudioEngine(
        enableHardwareAudio: false,
        iosSfxBridge: bridge,
        monotonicMicros: () => fakeUs,
      );

      // Apply persisted settings BEFORE initialize() (exact app boot sequence).
      engine.applySettings(const GameplaySettings(bgmVolume: 0.70, sfxVolume: 0.65));
      expect(bridge.masterVolume, closeTo(0.65, 1e-6));

      await engine.initialize();
      expect(await bridge.initialize(), isTrue);
      engine.debugSetIosNativeSfxEnabledForTest(true);
      expect(await bridge.preload(SfxKind.tap, '/tmp/se_tap.wav'), isTrue);
      await Future<void>.delayed(Duration.zero);

      // Pause Menu / UserBox adjusts sfxVolume live to 0.40.
      engine.setVolumes(sfx: 0.40);
      await Future<void>.delayed(Duration.zero);
      expect(bridge.masterVolume, closeTo(0.40, 1e-6));

      // Attack hit passes per-hit multiplier 0.82 (native multiplies by master 0.40).
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.attack);
      await Future<void>.delayed(Duration.zero);

      // Muting sfxVolume to 0.0 syncs setVolume(0.0) and skips play dispatch.
      engine.setVolumes(sfx: 0.0);
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);

      final volumeCalls = recordedCalls
          .where((c) => c.method == 'setVolume')
          .map((c) => ((c.arguments as Map)['volume'] as num).toDouble())
          .toList();
      final playCalls = recordedCalls.where((c) => c.method == 'play').toList();

      expect(volumeCalls, contains(closeTo(0.65, 1e-6)));
      expect(volumeCalls, contains(closeTo(0.40, 1e-6)));
      expect(volumeCalls.last, closeTo(0.0, 1e-6));
      expect(playCalls.length, equals(1));
      expect((playCalls.first.arguments as Map)['volume'], closeTo(0.82, 1e-6));

      engine.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('iOS native play() false/exception and preload() failure gracefully fall back to audioplayers pool without throwing', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_fallback_test');
      var playShouldThrow = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        switch (call.method) {
          case 'initialize':
            return true;
          case 'preload':
            final kind = (call.arguments as Map)['kind'] as String;
            // Tap preloads into native mixer; ExTap fails native preload.
            return kind == 'tap';
          case 'play':
            if (playShouldThrow) {
              throw PlatformException(
                code: 'AUDIO_ENGINE_STOPPED',
                message: 'Simulated route transition error',
              );
            }
            // Simulate engine temporarily refusing playback.
            return false;
          default:
            return null;
        }
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var fakeUs = 0;
      final bridge = IosLowLatencySfxBridge(
        channel: channel,
        isIosOverride: true,
      );
      final engine = ChuniAudioEngine(
        enableHardwareAudio: false,
        iosSfxBridge: bridge,
        monotonicMicros: () => fakeUs,
      );
      await engine.initialize();
      engine.debugSetIosNativeSfxEnabledForTest(true);

      final dummyBytes = const SfxSynthesizer().synthesize(SfxKind.tap);
      final tapFallbackPlayer = _FakeSfxAudioPlayer('fallback_tap_0');
      final exTapFallbackPlayer = _FakeSfxAudioPlayer('fallback_extap_0');
      engine.debugInstallTestSfxPool(
        SfxKind.tap,
        [tapFallbackPlayer],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        preloaded: true,
        initialVolume: engine.sfxVolume,
      );
      engine.debugInstallTestSfxPool(
        SfxKind.exTap,
        [exTapFallbackPlayer],
        source: BytesSource(dummyBytes, mimeType: 'audio/wav'),
        preloaded: true,
        initialVolume: engine.sfxVolume,
      );

      expect(await bridge.preload(SfxKind.tap, '/tmp/se_tap.wav'), isTrue);
      expect(await bridge.preload(SfxKind.exTap, '/tmp/se_extap.wav'), isFalse);

      // 1. ExTap failed native preload -> immediately falls back to audioplayers.
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      expect(exTapFallbackPlayer.resumeCalls, equals(1));

      // 2. Tap is preloaded natively, but native play() returns false -> falls back cleanly!
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      expect(tapFallbackPlayer.resumeCalls, equals(1));

      // 3. Native play() throws PlatformException -> caught & falls back cleanly!
      playShouldThrow = true;
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);
      expect(tapFallbackPlayer.resumeCalls, equals(2));

      engine.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    test('song transitions (clearBgm / loadBgm / stopBgm) keep iOS native preloaded buffers intact without calling dispose', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_song_switch_test');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        recordedCalls.add(call);
        if (call.method == 'initialize' ||
            call.method == 'preload' ||
            call.method == 'play') {
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      var fakeUs = 0;
      final bridge = IosLowLatencySfxBridge(
        channel: channel,
        isIosOverride: true,
      );
      final engine = ChuniAudioEngine(
        enableHardwareAudio: false,
        iosSfxBridge: bridge,
        monotonicMicros: () => fakeUs,
      );
      await engine.initialize();
      engine.debugSetIosNativeSfxEnabledForTest(true);
      expect(await bridge.preload(SfxKind.tap, '/tmp/se_tap.wav'), isTrue);
      expect(await bridge.preload(SfxKind.exTap, '/tmp/se_extap.wav'), isTrue);

      // Song 1 lifecycle -> exit -> Song 2 lifecycle.
      await engine.loadBgm('/tmp/song1.wav');
      await engine.playBgm();
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.tap, JudgeKind.justiceCritical);
      await engine.stopBgm();
      await engine.clearBgm();

      // Bridge must still be available with all buffers preloaded; dispose NOT called!
      expect(bridge.isAvailable, isTrue);
      expect(bridge.isKindPreloaded(SfxKind.tap), isTrue);
      expect(bridge.isKindPreloaded(SfxKind.exTap), isTrue);
      expect(recordedCalls.any((c) => c.method == 'dispose'), isFalse);
      expect(recordedCalls.where((c) => c.method == 'stopAll').length, greaterThanOrEqualTo(2));

      // Song 2 hits still fire through native iOS mixer cleanly.
      await engine.loadBgm('/tmp/song2.wav');
      await engine.playBgm();
      fakeUs += 20000;
      engine.triggerHitSfx(NoteType.exTap, JudgeKind.justiceCritical);
      await Future<void>.delayed(Duration.zero);

      final playKinds = recordedCalls
          .where((c) => c.method == 'play')
          .map((c) => (c.arguments as Map)['kind'])
          .toList();
      expect(playKinds, equals(['tap', 'exTap']));

      engine.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(recordedCalls.any((c) => c.method == 'dispose'), isTrue);
    });

    test('iOS OGG-to-WAV transcoding uses cue-versioned _c47 (ExTap Cue 46) and _c55 (Tap Cue 54) filenames and preloads native mixer', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('chuniport/ios_sfx_ogg_cue_version_test');
      final preloadedArgs = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'preload') {
          preloadedArgs.add(call.arguments as Map<Object?, Object?>);
          return true;
        }
        if (call.method == 'initialize' || call.method == 'play') {
          return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final tempRoot = await Directory.systemTemp.createTemp('chuni_ios_ogg_cue_ver_');
      try {
        final kitDir = await Directory(p.join(tempRoot.path, 'kit')).create(recursive: true);
        final oggDir = await Directory(p.join(kitDir.path, 'ogg')).create(recursive: true);
        final cacheDir = await Directory(p.join(tempRoot.path, 'cache')).create(recursive: true);

        // Minimal OGG ("OggS") placeholder files + schema-v2 manifest mapping se_tap=54 (-55) & se_extap=46 (-47).
        final fakeOgg = Uint8List(64)
          ..[0] = 0x4F
          ..[1] = 0x67
          ..[2] = 0x67
          ..[3] = 0x53;
        await File(p.join(oggDir.path, 'se_tap.ogg')).writeAsBytes(fakeOgg);
        await File(p.join(oggDir.path, 'se_extap.ogg')).writeAsBytes(fakeOgg);
        await File(p.join(kitDir.path, 'audio_kit_manifest.json')).writeAsString('''
{
  "schema_version": 2,
  "slots": [
    {"slot": "se_tap", "cue_id": 54, "neg_cue_id": -55, "ogg_rel_path": "ogg/se_tap.ogg"},
    {"slot": "se_extap", "cue_id": 46, "neg_cue_id": -47, "ogg_rel_path": "ogg/se_extap.ogg"}
  ]
}
''');

        final synth = const SfxSynthesizer();
        final fakeBridge = _FakeBridge(
          onTranscode: (int cueId, String outWavPath) async {
            final bytes = cueId == -47
                ? synth.synthesize(SfxKind.exTap)
                : synth.synthesize(SfxKind.tap);
            await File(outWavPath).writeAsBytes(bytes, flush: true);
            return outWavPath;
          },
        );

        final iosBridge = IosLowLatencySfxBridge(
          channel: channel,
          isIosOverride: true,
        );
        final engine = ChuniAudioEngine(
          enableHardwareAudio: false,
          iosSfxBridge: iosBridge,
        );
        await engine.initialize();
        engine.debugSetIosNativeSfxEnabledForTest(true);

        final report = await engine.discoverAudioKit(
          extractedAudioKitDir: kitDir.path,
          bridge: fakeBridge,
          cacheDir: cacheDir.path,
          transcodeOggToWav: true,
          loadUiSfx: false,
        );

        expect(report.loadedSfxKinds, containsAll([SfxKind.tap, SfxKind.exTap]));
        expect(fakeBridge.requestedCueIds, containsAll([-55, -47]));
        expect(iosBridge.isKindPreloaded(SfxKind.tap), isTrue);
        expect(iosBridge.isKindPreloaded(SfxKind.exTap), isTrue);

        final tapPreload = preloadedArgs.firstWhere((m) => m['kind'] == 'tap');
        final exTapPreload = preloadedArgs.firstWhere((m) => m['kind'] == 'exTap');
        expect(tapPreload['path'].toString(), endsWith('_se_tap_c55.wav'));
        expect(exTapPreload['path'].toString(), endsWith('_se_extap_c47.wav'));

        engine.dispose();
        await Future<void>.delayed(Duration.zero);
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });
}
