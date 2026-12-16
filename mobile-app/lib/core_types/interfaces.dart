import 'dart:typed_data';
import 'models.dart';

class DecodedRgbaImage {
  const DecodedRgbaImage({
    required this.pixels,
    required this.width,
    required this.height,
  });

  final Uint8List pixels;
  final int width;
  final int height;
}

class InputFrameState {
  const InputFrameState({
    required this.sliderMask32,
    required this.airMask6,
    required this.airMotion,
    required this.cellIntensities,
    required this.activePointerCount,
  });

  final int sliderMask32; // bit 0..31 for 16 lanes x 2 rows
  final int airMask6; // bit 0..5 for 6 infrared air sensors
  final int airMotion; // -1 down, 0 idle, +1 up
  final List<int> cellIntensities; // length 32, 0..255
  final int activePointerCount;

  static final empty = InputFrameState(
    sliderMask32: 0,
    airMask6: 0,
    airMotion: 0,
    cellIntensities: List<int>.filled(32, 0),
    activePointerCount: 0,
  );
}

abstract class ChuniJudgeSession {
  SessionSnapshot step({
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  });

  PlayResult finish({
    required SongEntry? song,
    required CompiledChart chart,
    bool practiceMode = false,
  });

  void dispose();
}

abstract class ChuniEngineBridge {
  VfsVersionInfo? get versionInfo;
  bool get isUsingNativeFfi;

  Future<VfsVersionInfo> mount({
    String? mateRoot,
    String? packDir,
    List<String>? extraLayers,
  });

  Future<List<SongEntry>> queryCatalog({
    String? search,
    String? genre,
    String? versionTag,
    double? minConst,
    double? maxConst,
    bool includeLocked = true,
  });

  Future<CompiledChart> loadChart(
    int musicId,
    int diffIdx, {
    bool mirror = false,
  });

  Future<ChuniJudgeSession> createSession(
    CompiledChart chart, {
    Map<String, dynamic>? judgeConfig,
  });

  Future<DecodedRgbaImage?> decodeImage(String vfsRelPath);

  Future<String?> transcodeAudioToWav(int cueId, String outWavPath);

  Future<SegatoolsConfig> loadSegatools(String iniPath);

  Future<Map<String, dynamic>> netRequest(
    SegatoolsConfig profile,
    String action,
    Map<String, dynamic> payload,
  );

  Future<Map<String, dynamic>> importOrUpgradePack(
    String srcPath,
    String dstPackDir, {
    String? progressJsonPath,
  });

  void dispose();
}

abstract class ChuniAudioController {
  Future<void> initialize();
  Future<void> loadBgm(String filePath);
  Future<void> playBgm({double startMs = 0, double playbackRate = 1.0});
  Future<void> pauseBgm();
  Future<void> resumeBgm();
  Future<void> stopBgm();
  Future<void> seekBgm(double ms);
  Future<void> setPlaybackRate(double rate);
  void setVolumes({double? bgm, double? sfx});
  double getSynchronizedClockMs();
  void triggerHitSfx(NoteType noteType, JudgeKind judge);
  void dispose();
}

abstract class ChuniTranslationService {
  Future<void> loadFromFile(String filePath);
  String translate(String original);
  String get languageCode;
  set languageCode(String code);
  int get entryCount;
}
