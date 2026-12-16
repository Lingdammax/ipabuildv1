import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import 'local_storage_service.dart';

/// Codec and generator for virtual Aime 20-digit Access Codes and 16-hex FeliCa IDm.
class FelicaCardCodec {
  static final RegExp _hex16Regex = RegExp(r'^[0-9A-Fa-f]{16}$');
  static final RegExp _digits20Regex = RegExp(r'^\d{20}$');
  static const String _hexChars = '0123456789ABCDEF';

  static bool isValidFelicaIdm(String idm) {
    final cleaned = idm.trim().replaceAll(RegExp(r'[\s:-]'), '');
    return _hex16Regex.hasMatch(cleaned);
  }

  /// Validates a compliant 20-digit numeric Aime Access Code.
  /// Must be exactly 20 decimal digits, not starting with '3', and not all zeros.
  static bool isValidAccessCode20(String code) {
    final cleaned = code.trim().replaceAll(RegExp(r'[\s-]'), '');
    if (!_digits20Regex.hasMatch(cleaned)) return false;
    if (cleaned.startsWith('3')) return false;
    if (cleaned == '00000000000000000000') return false;
    return true;
  }

  static String normalizeFelicaIdm(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\s:-]'), '').toUpperCase();
    if (!_hex16Regex.hasMatch(cleaned)) {
      throw FormatException('Invalid 16-hex FeliCa IDm: "$raw"');
    }
    return cleaned;
  }

  static String normalizeAccessCode20(String raw) {
    final cleaned = raw.trim().replaceAll(RegExp(r'[\s-]'), '');
    if (!isValidAccessCode20(cleaned)) {
      throw FormatException('Invalid 20-digit Access Code: "$raw"');
    }
    return cleaned;
  }

  /// Formats a 20-digit access code into `XXXX-XXXX-XXXX-XXXX-XXXX`.
  static String formatAccessCode20(String code) {
    final cleaned = code.trim().replaceAll(RegExp(r'[\s-]'), '');
    if (cleaned.length != 20) return code;
    final parts = <String>[];
    for (int i = 0; i < 20; i += 4) {
      parts.add(cleaned.substring(i, i + 4));
    }
    return parts.join('-');
  }

  /// Generates a compliant 16-char uppercase HEX FeliCa IDm (`012E` manufacturer prefix + 12 hex digits).
  static String generateFelicaIdm({math.Random? random}) {
    final rng = random ?? math.Random.secure();
    final buf = StringBuffer('012E');
    for (int i = 0; i < 12; i++) {
      buf.write(_hexChars[rng.nextInt(16)]);
    }
    return buf.toString();
  }

  /// Generates a compliant 20-digit numeric Aime Access Code (never starting with '3' or all zeros).
  static String generateAccessCode20({math.Random? random}) {
    final rng = random ?? math.Random.secure();
    const validFirstDigits = ['0', '1', '2', '4', '5', '6', '7', '8', '9'];
    final buf = StringBuffer(validFirstDigits[rng.nextInt(validFirstDigits.length)]);
    for (int i = 1; i < 20; i++) {
      buf.write(rng.nextInt(10));
    }
    final result = buf.toString();
    if (result == '00000000000000000000') {
      return '00000000000000000001';
    }
    return result;
  }

  /// Parses plaintext `felica.txt` content and returns the normalized 16-hex IDm.
  static String parseFelicaText(String content) {
    final lines = content.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
      return normalizeFelicaIdm(line);
    }
    throw const FormatException('felica.txt does not contain a valid 16-hex IDm');
  }

  /// Exports a normalized 16-hex IDm into plaintext `felica.txt` format.
  static String exportFelicaText(String idm) {
    return '${normalizeFelicaIdm(idm)}\n';
  }
}

/// Plaintext `segatools.ini` parser and exporter.
class SegatoolsIniCodec {
  static SegatoolsConfig parse(
    String content, {
    String rawIniPath = '',
    SegatoolsConfig? base,
  }) {
    final defaults = base ?? const SegatoolsConfig();
    String amfs = defaults.amfsPath;
    String option = defaults.optionPath;
    String appdata = defaults.appdataPath;
    String dnsDefault = defaults.dnsDefault;
    int customPort = defaults.customServerPort;
    String aimeDb = defaults.aimeDbHost;
    String keychipId = defaults.keychipId;
    String subnet = defaults.subnet;
    bool netenvEnabled = defaults.netenvEnabled;
    bool monitor120fps = defaults.monitor120fps;

    String currentSection = '';
    final lines = content.split(RegExp(r'\r?\n'));

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        currentSection = line.substring(1, line.length - 1).trim().toLowerCase();
        continue;
      }
      final eqIdx = line.indexOf('=');
      if (eqIdx <= 0) continue;
      final key = line.substring(0, eqIdx).trim().toLowerCase();
      final value = line.substring(eqIdx + 1).trim();

      switch (currentSection) {
        case 'vfs':
          if (key == 'amfs') amfs = value;
          if (key == 'option') option = value;
          if (key == 'appdata') appdata = value;
          break;
        case 'dns':
          if (key == 'default') {
            final parsedHostPort = _splitHostAndPort(value, fallbackPort: customPort);
            dnsDefault = parsedHostPort.$1;
            customPort = parsedHostPort.$2;
          } else if (key == 'aimedb') {
            aimeDb = value;
          }
          break;
        case 'netenv':
          if (key == 'enable') {
            netenvEnabled = _parseIniBool(value, fallback: netenvEnabled);
          }
          break;
        case 'keychip':
          if (key == 'id') keychipId = value;
          if (key == 'subnet') subnet = value;
          break;
        case 'gpio':
          if (key == 'dipsw2') {
            // In standard segatools.ini: dipsw2=0 -> 120fps, dipsw2=1 -> 60fps
            monitor120fps = !_parseIniBool(value, fallback: false);
          }
          break;
      }
    }

    return defaults.copyWith(
      amfsPath: amfs,
      optionPath: option,
      appdataPath: appdata,
      dnsDefault: dnsDefault,
      customServerPort: customPort,
      aimeDbHost: aimeDb,
      keychipId: keychipId,
      subnet: subnet,
      netenvEnabled: netenvEnabled,
      monitor120fps: monitor120fps,
      rawIniPath: rawIniPath.isNotEmpty ? rawIniPath : defaults.rawIniPath,
    );
  }

  /// Exports a [SegatoolsConfig] back to clean plaintext `segatools.ini`.
  static String export(SegatoolsConfig config) {
    final dnsEndpoint = (config.dnsDefault.isNotEmpty &&
            config.customServerPort > 0 &&
            config.customServerPort != 80 &&
            !config.dnsDefault.contains(':'))
        ? '${config.dnsDefault}:${config.customServerPort}'
        : config.dnsDefault;

    final buf = StringBuffer()
      ..writeln('; Generated by ChuniMate Clean-Room Network Profile Center')
      ..writeln('[vfs]')
      ..writeln('amfs=${config.amfsPath}')
      ..writeln('option=${config.optionPath}')
      ..writeln('appdata=${config.appdataPath}')
      ..writeln()
      ..writeln('[dns]')
      ..writeln('default=$dnsEndpoint')
      ..writeln('AimeDB=${config.aimeDbHost}')
      ..writeln()
      ..writeln('[netenv]')
      ..writeln('enable=${config.netenvEnabled ? 1 : 0}')
      ..writeln()
      ..writeln('[keychip]')
      ..writeln('id=${config.keychipId}')
      ..writeln('subnet=${config.subnet}')
      ..writeln()
      ..writeln('[gpio]')
      ..writeln('dipsw1=1')
      ..writeln('dipsw2=${config.monitor120fps ? 0 : 1}')
      ..writeln('dipsw3=0')
      ..writeln()
      ..writeln('[aime]')
      ..writeln('enable=1');
    return buf.toString();
  }

  static (String, int) _splitHostAndPort(String raw, {required int fallbackPort}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return ('', fallbackPort);
    // Avoid splitting IPv6 without brackets; handle standard host:port
    final colonIdx = trimmed.lastIndexOf(':');
    if (colonIdx > 0 && !trimmed.contains(']')) {
      final portPart = trimmed.substring(colonIdx + 1);
      final parsedPort = int.tryParse(portPart);
      if (parsedPort != null && parsedPort > 0 && parsedPort <= 65535) {
        return (trimmed.substring(0, colonIdx), parsedPort);
      }
    }
    return (trimmed, fallbackPort);
  }

  static bool _parseIniBool(String value, {required bool fallback}) {
    final lower = value.trim().toLowerCase();
    if (lower == '1' || lower == 'true' || lower == 'yes' || lower == 'on') {
      return true;
    }
    if (lower == '0' || lower == 'false' || lower == 'no' || lower == 'off') {
      return false;
    }
    return fallback;
  }
}

/// Validation and preview result for a custom `network_codec.json` file.
class NetworkCodecPreview {
  const NetworkCodecPreview({
    required this.filePath,
    required this.isValid,
    required this.validationMessage,
    this.protocolName = 'custom',
    this.compression = 'zlib',
    this.encryption = 'none',
    this.endpointCount = 0,
    this.endpointKeys = const [],
    this.prettyPreview = '',
  });

  final String filePath;
  final bool isValid;
  final String validationMessage;
  final String protocolName;
  final String compression;
  final String encryption;
  final int endpointCount;
  final List<String> endpointKeys;
  final String prettyPreview;
}

/// Pure JSON parser & validator for custom `network_codec.json` definitions.
class NetworkCodecInspector {
  static NetworkCodecPreview parse(String rawJson, {String filePath = ''}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return NetworkCodecPreview(
          filePath: filePath,
          isValid: false,
          validationMessage: 'network_codec.json root must be a JSON object',
        );
      }
      final map = decoded.cast<String, dynamic>();
      final protocolName =
          (map['protocol'] ?? map['name'] ?? map['codec'] ?? 'plaintext-http-zlib').toString();
      final compression =
          (map['compression'] ?? map['compress'] ?? 'zlib').toString();
      final encryption =
          (map['encryption'] ?? map['cipher'] ?? (map['tls'] == true ? 'tls' : 'none')).toString();

      final rawEndpoints = map['endpoints'] ?? map['routes'] ?? map['actions'];
      final keys = <String>[];
      if (rawEndpoints is Map) {
        keys.addAll(rawEndpoints.keys.map((k) => k.toString()));
      } else if (rawEndpoints is List) {
        keys.addAll(rawEndpoints.map((e) => e.toString()));
      }

      final pretty = const JsonEncoder.withIndent('  ').convert(map);
      final clippedPreview =
          pretty.length > 600 ? '${pretty.substring(0, 600)}\n...' : pretty;

      return NetworkCodecPreview(
        filePath: filePath,
        isValid: true,
        validationMessage:
            'Valid codec ($protocolName · compression=$compression · encryption=$encryption)',
        protocolName: protocolName,
        compression: compression,
        encryption: encryption,
        endpointCount: keys.length,
        endpointKeys: keys,
        prettyPreview: clippedPreview,
      );
    } catch (e) {
      return NetworkCodecPreview(
        filePath: filePath,
        isValid: false,
        validationMessage: 'Invalid JSON: $e',
      );
    }
  }

  static Future<NetworkCodecPreview> inspectFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) {
      return const NetworkCodecPreview(
        filePath: '',
        isValid: false,
        validationMessage: 'network_codec.json path is empty',
      );
    }
    final file = File(trimmed);
    if (!file.existsSync()) {
      return NetworkCodecPreview(
        filePath: trimmed,
        isValid: false,
        validationMessage: 'File not found: $trimmed',
      );
    }
    final content = await file.readAsString();
    return parse(content, filePath: trimmed);
  }
}

/// Result of probing connectivity to a configured custom server.
class ServerProbeResult {
  const ServerProbeResult({
    required this.reachable,
    required this.latencyMs,
    required this.serverEndpoint,
    required this.message,
    required this.checkedAtIso,
    this.offlineBlocked = false,
    this.timedOut = false,
    this.plaintextHttpCompat = false,
    this.suggestOfflineFallback = false,
    this.autoFellBackToOffline = false,
    this.rawResponse = const {},
  });

  final bool reachable;
  final int latencyMs;
  final String serverEndpoint;
  final String message;
  final String checkedAtIso;
  final bool offlineBlocked;
  final bool timedOut;
  final bool plaintextHttpCompat;
  final bool suggestOfflineFallback;
  final bool autoFellBackToOffline;
  final Map<String, dynamic> rawResponse;
}

/// Summary report of a pending offline score batch upload.
class SyncBatchReport {
  const SyncBatchReport({
    required this.attempted,
    required this.succeeded,
    required this.failed,
    required this.skippedOffline,
    this.errors = const [],
    required this.completedAtIso,
  });

  final int attempted;
  final int succeeded;
  final int failed;
  final bool skippedOffline;
  final List<String> errors;
  final String completedAtIso;
}

/// Manages `segatools.ini` plaintext configuration, virtual Aime/FeliCa cards,
/// Online Custom Server vs 100% Pure Offline mode switching, connectivity probing,
/// and pending offline score synchronization via [ChuniEngineBridge.netRequest].
class NetworkProfileManager extends ChangeNotifier {
  NetworkProfileManager({
    required this.storage,
    this.bridge,
  }) {
    storage.addListener(_onStorageUpdated);
  }

  static const String defaultMateSegatoolsPath = 'E:/Game/mate/bin/segatools.ini';
  static const String defaultMateFelicaPath = 'E:/Game/mate/bin/DEVICE/felica.txt';

  final LocalStorageService storage;
  final ChuniEngineBridge? bridge;

  ServerProbeResult? _lastProbeResult;
  SyncBatchReport? _lastSyncReport;
  NetworkCodecPreview? _lastCodecPreview;
  bool _isProbing = false;
  bool _isSyncing = false;

  SegatoolsConfig get config => storage.segatoolsConfig;
  bool get isOnlineMode => config.networkSyncMode == NetworkSyncMode.onlineCustomServer;
  bool get isOfflineMode => config.networkSyncMode == NetworkSyncMode.offlineLocalOnly;
  bool get isPlaintextHttpCompat => config.plaintextHttpCompat;
  List<PendingSyncRecord> get pendingQueue => storage.pendingSyncQueue;
  ServerProbeResult? get lastProbeResult => _lastProbeResult;
  SyncBatchReport? get lastSyncReport => _lastSyncReport;
  NetworkCodecPreview? get lastCodecPreview => _lastCodecPreview;
  bool get isProbing => _isProbing;
  bool get isSyncing => _isSyncing;

  void _onStorageUpdated() {
    notifyListeners();
  }

  /// Detects if the default plaintext `E:/Game/mate/bin/segatools.ini` exists.
  String? detectDefaultSegatoolsPath({String candidatePath = defaultMateSegatoolsPath}) {
    final file = File(candidatePath);
    return file.existsSync() ? file.path : null;
  }

  /// Detects a plaintext `felica.txt` near an INI file or at the default DEVICE path.
  String? detectDefaultFelicaPath({String? nearIniPath}) {
    if (nearIniPath != null && nearIniPath.isNotEmpty) {
      final siblingDevice = File(p.join(p.dirname(nearIniPath), 'DEVICE', 'felica.txt'));
      if (siblingDevice.existsSync()) return siblingDevice.path;
      final siblingDirect = File(p.join(p.dirname(nearIniPath), 'felica.txt'));
      if (siblingDirect.existsSync()) return siblingDirect.path;
    }
    final defaultFile = File(defaultMateFelicaPath);
    return defaultFile.existsSync() ? defaultFile.path : null;
  }

  /// Imports a plaintext `segatools.ini` file (read-only), persists it locally,
  /// and optionally imports a sibling `DEVICE/felica.txt` if found.
  Future<SegatoolsConfig> importSegatoolsFromFile(
    String iniPath, {
    bool alsoImportSiblingFelica = true,
  }) async {
    final file = File(iniPath);
    if (!file.existsSync()) {
      throw FileSystemException('segatools.ini not found', iniPath);
    }
    final content = await file.readAsString();
    var parsed = SegatoolsIniCodec.parse(
      content,
      rawIniPath: iniPath,
      base: config,
    );

    if (alsoImportSiblingFelica) {
      final felicaPath = detectDefaultFelicaPath(nearIniPath: iniPath);
      if (felicaPath != null) {
        try {
          final felicaContent = await File(felicaPath).readAsString();
          final idm = FelicaCardCodec.parseFelicaText(felicaContent);
          parsed = parsed.copyWith(felicaIdm: idm);
        } catch (_) {
          // Ignore malformed optional sibling felica.txt
        }
      }
    }

    await updateConfig(parsed);
    return parsed;
  }

  /// Exports current configuration to a plaintext `segatools.ini` at [targetPath].
  /// Never writes inside read-only `E:/Game/mate`.
  Future<File> exportSegatoolsToFile(String targetPath) async {
    assertSafeWritablePath(targetPath);
    final file = File(targetPath);
    if (!file.parent.existsSync()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(SegatoolsIniCodec.export(config), flush: true);
    return file;
  }

  /// Imports a plaintext `felica.txt` (16-hex IDm) and updates both config and active profile.
  Future<String> importFelicaFromFile(String felicaPath) async {
    final file = File(felicaPath);
    if (!file.existsSync()) {
      throw FileSystemException('felica.txt not found', felicaPath);
    }
    final content = await file.readAsString();
    final idm = FelicaCardCodec.parseFelicaText(content);
    await updateConfig(config.copyWith(felicaIdm: idm));
    return idm;
  }

  /// Exports the active FeliCa IDm to plaintext `felica.txt` at [targetPath].
  /// Never writes inside read-only `E:/Game/mate`.
  Future<File> exportFelicaToFile(String targetPath, {String? overrideIdm}) async {
    assertSafeWritablePath(targetPath);
    final idm = FelicaCardCodec.normalizeFelicaIdm(overrideIdm ?? config.felicaIdm);
    final file = File(targetPath);
    if (!file.parent.existsSync()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString(FelicaCardCodec.exportFelicaText(idm), flush: true);
    return file;
  }

  /// Generates a compliant 20-digit Access Code and saves it to config & active profile.
  Future<String> generateAndApplyAccessCode20({math.Random? random}) async {
    final code = FelicaCardCodec.generateAccessCode20(random: random);
    await updateConfig(config.copyWith(accessCode20: code));
    return code;
  }

  /// Generates a compliant 16-hex FeliCa IDm and saves it to config & active profile.
  Future<String> generateAndApplyFelicaIdm({math.Random? random}) async {
    final idm = FelicaCardCodec.generateFelicaIdm(random: random);
    await updateConfig(config.copyWith(felicaIdm: idm));
    return idm;
  }

  /// Persists updated [SegatoolsConfig] and keeps active profile's virtual card fields aligned.
  Future<void> updateConfig(SegatoolsConfig next) async {
    await storage.updateSegatoolsConfig(next);
    final profile = storage.activeProfile;
    if (profile.accessCode20 != next.accessCode20 ||
        profile.felicaIdm != next.felicaIdm) {
      await storage.updateProfile(
        profile.copyWith(
          accessCode20: next.accessCode20,
          felicaIdm: next.felicaIdm,
        ),
      );
    }
  }

  /// One-click switch between Online Custom Server and 100% Pure Offline Local Mode.
  Future<void> setNetworkSyncMode(NetworkSyncMode mode) async {
    if (config.networkSyncMode == mode) return;
    await storage.updateSegatoolsConfig(config.copyWith(networkSyncMode: mode));
    if (mode == NetworkSyncMode.offlineLocalOnly) {
      _lastProbeResult = null;
    }
    notifyListeners();
  }

  /// Toggles Plaintext HTTP/zlib private server compatibility mode (no TLS / no encryption).
  Future<void> setPlaintextHttpCompat(bool enabled) async {
    if (config.plaintextHttpCompat == enabled) return;
    await storage.updateSegatoolsConfig(config.copyWith(plaintextHttpCompat: enabled));
    notifyListeners();
  }

  /// Imports, validates, and previews a custom `network_codec.json` file.
  /// If valid, persists `networkCodecJsonPath` in [SegatoolsConfig].
  Future<NetworkCodecPreview> importAndValidateNetworkCodec(String filePath) async {
    final preview = await NetworkCodecInspector.inspectFile(filePath);
    _lastCodecPreview = preview;
    if (preview.isValid) {
      await storage.updateSegatoolsConfig(
        config.copyWith(networkCodecJsonPath: preview.filePath),
      );
    }
    notifyListeners();
    return preview;
  }

  /// Clears custom `network_codec.json` path & preview.
  Future<void> clearNetworkCodec() async {
    _lastCodecPreview = null;
    await storage.updateSegatoolsConfig(config.copyWith(networkCodecJsonPath: ''));
    notifyListeners();
  }

  /// Probes connectivity to the configured server via [ChuniEngineBridge.netRequest].
  /// Supports Plaintext HTTP/zlib mode metadata, timeout handling, and optional
  /// automatic fallback to 100% pure offline local mode on timeout/failure.
  /// In offline mode, guarantees ZERO network requests.
  Future<ServerProbeResult> probeConnectivity({
    Duration timeout = const Duration(seconds: 5),
    bool autoFallbackToOfflineOnFailure = false,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    if (isOfflineMode) {
      _lastProbeResult = ServerProbeResult(
        reachable: false,
        latencyMs: 0,
        serverEndpoint: 'OFFLINE',
        message: 'Offline local-only mode active (zero network requests)',
        checkedAtIso: nowIso,
        offlineBlocked: true,
        plaintextHttpCompat: config.plaintextHttpCompat,
      );
      notifyListeners();
      return _lastProbeResult!;
    }

    final endpoint = config.dnsDefault.trim();
    if (endpoint.isEmpty) {
      var fellBack = false;
      if (autoFallbackToOfflineOnFailure) {
        await storage.updateSegatoolsConfig(
          config.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly),
        );
        fellBack = true;
      }
      _lastProbeResult = ServerProbeResult(
        reachable: false,
        latencyMs: 0,
        serverEndpoint: '',
        message: 'Server host ([dns] default) is empty',
        checkedAtIso: nowIso,
        plaintextHttpCompat: config.plaintextHttpCompat,
        suggestOfflineFallback: true,
        autoFellBackToOffline: fellBack,
      );
      notifyListeners();
      return _lastProbeResult!;
    }

    final activeBridge = bridge;
    if (activeBridge == null) {
      var fellBack = false;
      if (autoFallbackToOfflineOnFailure) {
        await storage.updateSegatoolsConfig(
          config.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly),
        );
        fellBack = true;
      }
      _lastProbeResult = ServerProbeResult(
        reachable: false,
        latencyMs: 0,
        serverEndpoint: endpoint,
        message: 'Engine bridge is not attached',
        checkedAtIso: nowIso,
        plaintextHttpCompat: config.plaintextHttpCompat,
        suggestOfflineFallback: true,
        autoFellBackToOffline: fellBack,
      );
      notifyListeners();
      return _lastProbeResult!;
    }

    _isProbing = true;
    notifyListeners();
    final sw = Stopwatch()..start();
    try {
      final resp = await activeBridge
          .netRequest(
            config,
            config.plaintextHttpCompat ? 'ping_plaintext_zlib' : 'ping',
            <String, dynamic>{
              'keychipId': config.keychipId,
              'accessCode20': config.accessCode20,
              'felicaIdm': config.felicaIdm,
              'port': config.customServerPort,
              'plaintextHttpCompat': config.plaintextHttpCompat,
              'transport': config.plaintextHttpCompat ? 'plaintext_http_zlib' : 'default',
              'networkCodecJsonPath': config.networkCodecJsonPath,
            },
          )
          .timeout(timeout);
      sw.stop();
      final ok = _isSuccessResponse(resp);
      var fellBack = false;
      if (!ok && autoFallbackToOfflineOnFailure) {
        await storage.updateSegatoolsConfig(
          config.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly),
        );
        fellBack = true;
      }
      _lastProbeResult = ServerProbeResult(
        reachable: ok,
        latencyMs: sw.elapsedMilliseconds,
        serverEndpoint: '$endpoint:${config.customServerPort}',
        message: (resp['message'] ?? (ok ? 'Connected' : 'Server rejected ping')).toString(),
        checkedAtIso: DateTime.now().toIso8601String(),
        plaintextHttpCompat: config.plaintextHttpCompat,
        suggestOfflineFallback: !ok,
        autoFellBackToOffline: fellBack,
        rawResponse: resp,
      );
    } on TimeoutException {
      sw.stop();
      var fellBack = false;
      if (autoFallbackToOfflineOnFailure) {
        await storage.updateSegatoolsConfig(
          config.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly),
        );
        fellBack = true;
      }
      _lastProbeResult = ServerProbeResult(
        reachable: false,
        latencyMs: sw.elapsedMilliseconds,
        serverEndpoint: '$endpoint:${config.customServerPort}',
        message: 'Connection timed out after ${timeout.inMilliseconds}ms',
        checkedAtIso: DateTime.now().toIso8601String(),
        timedOut: true,
        plaintextHttpCompat: config.plaintextHttpCompat,
        suggestOfflineFallback: true,
        autoFellBackToOffline: fellBack,
      );
    } catch (e) {
      sw.stop();
      var fellBack = false;
      if (autoFallbackToOfflineOnFailure) {
        await storage.updateSegatoolsConfig(
          config.copyWith(networkSyncMode: NetworkSyncMode.offlineLocalOnly),
        );
        fellBack = true;
      }
      _lastProbeResult = ServerProbeResult(
        reachable: false,
        latencyMs: sw.elapsedMilliseconds,
        serverEndpoint: '$endpoint:${config.customServerPort}',
        message: 'Probe failed: $e',
        checkedAtIso: DateTime.now().toIso8601String(),
        plaintextHttpCompat: config.plaintextHttpCompat,
        suggestOfflineFallback: true,
        autoFellBackToOffline: fellBack,
      );
    } finally {
      _isProbing = false;
      notifyListeners();
    }
    return _lastProbeResult!;
  }

  /// Submits a newly finished [PlayResult].
  /// - Offline mode: saves locally & queues for later upload with ZERO network calls.
  /// - Online mode: attempts immediate upload via [ChuniEngineBridge.netRequest];
  ///   on failure automatically queues locally so scores are never lost.
  Future<PlayResult> submitPlayResult(
    PlayResult result, {
    bool isNewVersion = false,
  }) async {
    final activeBridge = bridge;
    if (result.practiceMode || isOfflineMode || activeBridge == null) {
      return storage.recordPlayResult(
        result,
        isNewVersion: isNewVersion,
        enqueueIfUnsynced: !result.practiceMode,
      );
    }

    try {
      final resp = await activeBridge.netRequest(
        config,
        'upsert_score',
        <String, dynamic>{
          'profileId': storage.activeProfileId,
          'accessCode20': config.accessCode20,
          'felicaIdm': config.felicaIdm,
          'keychipId': config.keychipId,
          'result': result.toJson(),
        },
      );
      if (_isSuccessResponse(resp)) {
        final synced = PlayResult(
          musicId: result.musicId,
          diffIdx: result.diffIdx,
          songTitle: result.songTitle,
          constant: result.constant,
          score: result.score,
          rank: result.rank,
          singleRating: result.singleRating,
          maxCombo: result.maxCombo,
          totalNotes: result.totalNotes,
          justiceCritical: result.justiceCritical,
          justice: result.justice,
          attack: result.attack,
          miss: result.miss,
          fastCount: result.fastCount,
          lateCount: result.lateCount,
          isFullCombo: result.isFullCombo,
          isAllJustice: result.isAllJustice,
          deltaHistoryMs: result.deltaHistoryMs,
          playedAtIso: result.playedAtIso,
          syncedOnline: true,
          practiceMode: result.practiceMode,
        );
        return storage.recordPlayResult(
          synced,
          isNewVersion: isNewVersion,
          enqueueIfUnsynced: false,
        );
      }
    } catch (_) {
      // Fall through to queue locally
    }

    return storage.recordPlayResult(
      result,
      isNewVersion: isNewVersion,
      enqueueIfUnsynced: true,
    );
  }

  /// Uploads all pending offline scores via [ChuniEngineBridge.netRequest].
  /// In offline mode, guarantees ZERO network requests.
  Future<SyncBatchReport> syncPendingScores() async {
    final nowIso = DateTime.now().toIso8601String();
    if (isOfflineMode) {
      _lastSyncReport = SyncBatchReport(
        attempted: 0,
        succeeded: 0,
        failed: 0,
        skippedOffline: true,
        errors: const ['Offline mode active — sync skipped (zero network calls)'],
        completedAtIso: nowIso,
      );
      notifyListeners();
      return _lastSyncReport!;
    }

    final activeBridge = bridge;
    if (activeBridge == null) {
      _lastSyncReport = SyncBatchReport(
        attempted: 0,
        succeeded: 0,
        failed: storage.pendingSyncQueue.length,
        skippedOffline: false,
        errors: const ['Engine bridge is not attached'],
        completedAtIso: nowIso,
      );
      notifyListeners();
      return _lastSyncReport!;
    }

    final snapshot = [...storage.pendingSyncQueue];
    if (snapshot.isEmpty) {
      _lastSyncReport = SyncBatchReport(
        attempted: 0,
        succeeded: 0,
        failed: 0,
        skippedOffline: false,
        completedAtIso: nowIso,
      );
      notifyListeners();
      return _lastSyncReport!;
    }

    _isSyncing = true;
    notifyListeners();
    int succeeded = 0;
    int failed = 0;
    final errors = <String>[];

    try {
      for (final item in snapshot) {
        try {
          final resp = await activeBridge.netRequest(
            config,
            'upsert_score',
            <String, dynamic>{
              'pendingId': item.id,
              'profileId': item.profileId,
              'accessCode20': config.accessCode20,
              'felicaIdm': config.felicaIdm,
              'keychipId': config.keychipId,
              'result': item.result.toJson(),
            },
          );
          if (_isSuccessResponse(resp)) {
            await storage.markPendingSyncSucceeded(item.id);
            succeeded++;
          } else {
            final msg = (resp['error'] ?? resp['message'] ?? 'Upload rejected').toString();
            await storage.markPendingSyncFailed(item.id, msg);
            errors.add('${item.result.songTitle}: $msg');
            failed++;
          }
        } catch (e) {
          final msg = e.toString();
          await storage.markPendingSyncFailed(item.id, msg);
          errors.add('${item.result.songTitle}: $msg');
          failed++;
        }
      }
    } finally {
      _isSyncing = false;
      _lastSyncReport = SyncBatchReport(
        attempted: snapshot.length,
        succeeded: succeeded,
        failed: failed,
        skippedOffline: false,
        errors: errors,
        completedAtIso: DateTime.now().toIso8601String(),
      );
      notifyListeners();
    }

    return _lastSyncReport!;
  }

  static bool _isSuccessResponse(Map<String, dynamic> resp) {
    if (resp['ok'] == true || resp['success'] == true || resp['reachable'] == true) {
      return true;
    }
    final status = resp['status']?.toString().toLowerCase();
    if (status == 'ok' || status == 'success' || status == '200') {
      return true;
    }
    final code = resp['statusCode'] ?? resp['code'];
    if (code is int && code >= 200 && code < 300) {
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    storage.removeListener(_onStorageUpdated);
    super.dispose();
  }
}
