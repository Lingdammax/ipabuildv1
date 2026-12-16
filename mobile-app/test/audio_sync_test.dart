import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chuniport_mobile/audio/audio.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'package:flutter/material.dart';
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
      expect(defaults.cueIdFor(SfxKind.exTap), equals(54));
      expect(defaults.cueIdFor(SfxKind.flick), equals(98));
      expect(defaults.cueIdFor(SfxKind.air), equals(58));
      expect(defaults.cueIdFor(SfxKind.slide), equals(72));
      expect(defaults.cueIdFor(SfxKind.hold), equals(71));

      // Native M3 FFI cue IDs MUST be strictly negative -(id + 1) < 0!
      expect(defaults.nativeSfxCueIdFor(SfxKind.tap), equals(-45));
      expect(defaults.nativeSfxCueIdFor(SfxKind.exTap), equals(-55));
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
        #define CRI_CHU_SE_TOUCH_TAP_JCRITICAL_ACTION (  154) /* extap */
        #define CRI_CHU_SE_AIR_CUT_UP                 (  158) /* air */
        #define CRI_CHU_SE_TOUCH_FLICK_JUSTICE        (  198) /* flick */
      ''';
      final parsed = ChuSfxResolver.fromHeaderContent(mockHeader);
      expect(parsed.cueIdFor(SfxKind.tap), equals(144));
      expect(parsed.nativeSfxCueIdFor(SfxKind.tap), equals(-145));
      expect(parsed.cueIdFor(SfxKind.exTap), equals(154));
      expect(parsed.nativeSfxCueIdFor(SfxKind.exTap), equals(-155));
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
        expect(realResolver.cueIdFor(SfxKind.exTap), equals(54));
        expect(realResolver.nativeSfxCueIdFor(SfxKind.exTap), equals(-55));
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

            if (cueId == -55) {
              // Valid short native transcode for ExTAP (-(54+1)).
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

        // ExTAP transcoded via negative cueId -55.
        expect(fakeBridge.requestedCueIds, contains(-55));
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
        expect(real.cueIdFor(SfxKind.damage), equals(488));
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
      expect(report.extractedKitIndex.totalAudioFilesScanned, greaterThanOrEqualTo(76));
      expect(report.extractedKitIndex.slotPaths.length, equals(38));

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

      // Previously-unmapped 3 cues + calibration metronome mapped cleanly to real game files.
      expect(report.extractedKitIndex.sfxPaths[SfxKind.airDown], endsWith('se_air.wav'));
      expect(report.extractedKitIndex.sfxPaths[SfxKind.airAction], endsWith('se_extap.wav'));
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
}
