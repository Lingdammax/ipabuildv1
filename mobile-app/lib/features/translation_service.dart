import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core_types/interfaces.dart';

/// Dynamic multi-language localization loader implementing [ChuniTranslationService].
///
/// Loads plaintext `chusan_trans.txt` (`original|translated` per line) and merges
/// it with comprehensive built-in dictionaries for `zh_CN`, `ja_JP`, and `en_US`.
class ChuniTranslationLoader extends ChangeNotifier implements ChuniTranslationService {
  ChuniTranslationLoader({
    String initialLanguageCode = 'zh_CN',
  }) : _languageCode = _normalizeLanguageCode(initialLanguageCode);

  static const String defaultChusanTransPath = 'E:/Game/mate/bin/chusan_trans.txt';
  static const List<String> supportedLanguages = ['zh_CN', 'ja_JP', 'en_US'];

  String _languageCode;
  String? _loadedFilePath;
  final Map<String, String> _fileZhMap = <String, String>{};

  String? get loadedFilePath => _loadedFilePath;
  int get fileEntryCount => _fileZhMap.length;

  static String _normalizeLanguageCode(String code) {
    final trimmed = code.trim();
    if (supportedLanguages.contains(trimmed)) return trimmed;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('zh')) return 'zh_CN';
    if (lower.startsWith('ja') || lower.startsWith('jp')) return 'ja_JP';
    if (lower.startsWith('en')) return 'en_US';
    return 'zh_CN';
  }

  @override
  String get languageCode => _languageCode;

  @override
  set languageCode(String code) {
    final normalized = _normalizeLanguageCode(code);
    if (_languageCode == normalized) return;
    _languageCode = normalized;
    notifyListeners();
  }

  void setLanguage(String code) {
    languageCode = code;
  }

  /// Cycles through `zh_CN` -> `ja_JP` -> `en_US` -> `zh_CN`.
  String cycleLanguage() {
    final idx = supportedLanguages.indexOf(_languageCode);
    final next = supportedLanguages[(idx + 1) % supportedLanguages.length];
    languageCode = next;
    return next;
  }

  /// Automatically loads `E:/Game/mate/bin/chusan_trans.txt` if present on disk.
  Future<bool> autoLoadDefault({String defaultPath = defaultChusanTransPath}) async {
    final file = File(defaultPath);
    if (!file.existsSync()) return false;
    await loadFromFile(defaultPath);
    return true;
  }

  @override
  Future<void> loadFromFile(String filePath) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      return;
    }
    final content = await file.readAsString();
    _loadedFilePath = filePath;
    loadFromString(content);
  }

  /// Parses plaintext `chusan_trans.txt` content (`original|translated` per line).
  void loadFromString(String content) {
    _fileZhMap.clear();
    final lines = content.split(RegExp(r'\r?\n'));
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      final sepIdx = line.indexOf('|');
      if (sepIdx <= 0) continue;
      final original = line.substring(0, sepIdx).trim();
      final translated = line.substring(sepIdx + 1).trim();
      if (original.isNotEmpty && translated.isNotEmpty) {
        _fileZhMap[original] = translated;
      }
    }
    notifyListeners();
  }

  @override
  int get entryCount {
    switch (_languageCode) {
      case 'zh_CN':
        final mergedKeys = <String>{..._builtinZh.keys, ..._fileZhMap.keys};
        return mergedKeys.length;
      case 'ja_JP':
        return _builtinJa.length;
      case 'en_US':
        return _builtinEn.length;
      default:
        return _builtinZh.length;
    }
  }

  @override
  String translate(String original) {
    if (original.isEmpty) return original;
    final key = original.trim();
    switch (_languageCode) {
      case 'zh_CN':
        return _fileZhMap[key] ?? _builtinZh[key] ?? original;
      case 'en_US':
        return _builtinEn[key] ?? original;
      case 'ja_JP':
        return _builtinJa[key] ?? original;
      default:
        return original;
    }
  }

  /// Looks up a semantic UI key across `zh_CN` / `ja_JP` / `en_US`.
  String t(String key, {String? fallback}) {
    final translated = translate(key);
    if (translated != key) return translated;
    return fallback ?? key;
  }

  static const Map<String, String> _builtinZh = {
    // Genres
    'ALL': '全部',
    'POPS & ANIME': '流行 & 动漫',
    'niconico': 'niconico',
    '東方Project': '东方Project',
    'ORIGINAL': '原创',
    'VARIETY': '其他游戏',
    'イロドリミドリ': '彩绿',
    'ゲキマイ': '音击舞萌',
    'マイマイ': '舞萌',
    'オンゲキ': '音击',
    '東方・ゲキチュウマイ': '东方・击中萌',
    'WORLD\'S END': '世界尽头',
    // Common arcade terms
    'FREE PLAY': '免费游玩',
    '閉じる': '关闭',
    'はい': '是',
    'いいえ': '否',
    'ロード中': '读取中',
    'ロード完了': '已读取数据',
    '準備中': '准备中',
    'ネットワーク': '网络检测',
    'アップロード中': '上传中…',
    '完了': '完成',
    'エラー': '错误',
    'リトライ': '重试',
    // App UI labels
    'ui.network_center': '网络源与虚拟卡中心',
    'ui.pack_manager': '资源目录与大版本升级包',
    'ui.offline_mode': '100% 纯离线本地存档',
    'ui.online_mode': '在线自定义服务器源',
    'ui.free_play_mode': '自由练习全曲目模式',
    'ui.career_mode': '生涯进度模式',
    'ui.import_segatools': '导入 segatools.ini',
    'ui.detect_mate_ini': '一键探测 E:/Game/mate',
    'ui.export_segatools': '导出 segatools.ini',
    'ui.virtual_card': '虚拟 Aime / FeliCa 卡管理',
    'ui.generate_access_code': '生成 20 位 Access Code',
    'ui.generate_felica': '生成 16 位 FeliCa IDm',
    'ui.import_felica': '导入 felica.txt',
    'ui.export_felica': '导出 felica.txt',
    'ui.probe_server': '连通性探测',
    'ui.plaintext_http_compat': '明文 HTTP/zlib 私服兼容模式',
    'ui.network_codec_json': '自定义 network_codec.json',
    'ui.fallback_to_offline': '一键回退 100% 纯离线存档',
    'ui.sync_pending': '一键离线成绩补传',
    'ui.pending_queue': '待补传离线成绩队列',
    'ui.save_config': '保存配置',
    'ui.mounted_layers': '已挂载分层 VFS 列表',
    'ui.add_option_layer': '添加 option/Axxx 增量层',
    'ui.import_chupack': '导入 .chupack 增量升级包',
    'ui.hot_reload_vfs': '热重载 VFS 曲库',
    'ui.upgrade_diff': '升级前后版本与曲目对比',
    'ui.language': '界面语言',
    'ui.song_select': '进入选曲',
    'ui.profile_select': '虚拟卡档案',
    'ui.wireless_controller': 'Wi-Fi 无线触控手台',
    'ui.calibration': '音画延迟校准',
  };

  static const Map<String, String> _builtinJa = {
    // Genres
    'ALL': 'すべて',
    'POPS & ANIME': 'POPS & ANIME',
    'niconico': 'niconico',
    '東方Project': '東方Project',
    'ORIGINAL': 'ORIGINAL',
    'VARIETY': 'VARIETY',
    'イロドリミドリ': 'イロドリミドリ',
    'ゲキマイ': 'ゲキマイ',
    'マイマイ': 'マイマイ',
    'オンゲキ': 'オンゲキ',
    'WORLD\'S END': 'WORLD\'S END',
    // App UI labels
    'ui.network_center': 'ネットワーク設定・仮想カード',
    'ui.pack_manager': 'リソース・大型アップデート管理',
    'ui.offline_mode': '完全オフラインローカル保存',
    'ui.online_mode': 'オンラインカスタムサーバー',
    'ui.free_play_mode': 'フリープレイ全曲解放',
    'ui.career_mode': 'キャリア進行モード',
    'ui.import_segatools': 'segatools.ini を読み込む',
    'ui.detect_mate_ini': 'E:/Game/mate を自動検出',
    'ui.export_segatools': 'segatools.ini を書き出す',
    'ui.virtual_card': '仮想 Aime / FeliCa 管理',
    'ui.generate_access_code': '20桁 Access Code 生成',
    'ui.generate_felica': '16桁 FeliCa IDm 生成',
    'ui.import_felica': 'felica.txt を読み込む',
    'ui.export_felica': 'felica.txt を書き出す',
    'ui.probe_server': '接続テスト',
    'ui.plaintext_http_compat': '平文 HTTP/zlib 互換モード',
    'ui.network_codec_json': 'カスタム network_codec.json',
    'ui.fallback_to_offline': '完全オフラインモードへ切替',
    'ui.sync_pending': '未送信スコアを一括送信',
    'ui.pending_queue': 'オフライン未送信スコアキュー',
    'ui.save_config': '設定を保存',
    'ui.mounted_layers': 'マウント済み VFS レイヤー',
    'ui.add_option_layer': 'option/Axxx レイヤーを追加',
    'ui.import_chupack': '.chupack 増分パックを導入',
    'ui.hot_reload_vfs': 'VFS ホットリロード',
    'ui.upgrade_diff': 'アップデート差分レポート',
    'ui.language': '表示言語',
    'ui.song_select': '選曲へ',
    'ui.profile_select': 'プロフィール選択',
    'ui.wireless_controller': 'Wi-Fi ワイヤレススライダー',
    'ui.calibration': '判定・音声遅延調整',
  };

  static const Map<String, String> _builtinEn = {
    // Genres
    'ALL': 'ALL',
    'POPS & ANIME': 'POPS & ANIME',
    'niconico': 'niconico',
    '東方Project': 'Touhou Project',
    'ORIGINAL': 'ORIGINAL',
    'VARIETY': 'VARIETY',
    'イロドリミドリ': 'Irodorimidori',
    'ゲキマイ': 'GEKICHUMAI',
    'マイマイ': 'maimai',
    'オンゲキ': 'O.N.G.E.K.I.',
    '東方・ゲキチュウマイ': 'Touhou / GEKICHUMAI',
    'WORLD\'S END': 'WORLD\'S END',
    // Common arcade terms
    'FREE PLAY': 'FREE PLAY',
    '閉じる': 'Close',
    'はい': 'Yes',
    'いいえ': 'No',
    'ロード中': 'Loading',
    'ロード完了': 'Loaded',
    '準備中': 'Preparing',
    'ネットワーク': 'Network',
    'アップロード中': 'Uploading...',
    '完了': 'Complete',
    'エラー': 'Error',
    'リトライ': 'Retry',
    // App UI labels
    'ui.network_center': 'Network & Virtual Card Center',
    'ui.pack_manager': 'Resource & Pack Upgrade Manager',
    'ui.offline_mode': '100% Offline Local Save',
    'ui.online_mode': 'Online Custom Server',
    'ui.free_play_mode': 'Free Play (All Songs)',
    'ui.career_mode': 'Career Progression Mode',
    'ui.import_segatools': 'Import segatools.ini',
    'ui.detect_mate_ini': 'Auto-Detect E:/Game/mate',
    'ui.export_segatools': 'Export segatools.ini',
    'ui.virtual_card': 'Virtual Aime / FeliCa Manager',
    'ui.generate_access_code': 'Generate 20-Digit Access Code',
    'ui.generate_felica': 'Generate 16-Hex FeliCa IDm',
    'ui.import_felica': 'Import felica.txt',
    'ui.export_felica': 'Export felica.txt',
    'ui.probe_server': 'Probe Server',
    'ui.plaintext_http_compat': 'Plaintext HTTP/zlib Compat Mode',
    'ui.network_codec_json': 'Custom network_codec.json',
    'ui.fallback_to_offline': 'Fallback to 100% Offline Mode',
    'ui.sync_pending': 'Sync Pending Scores',
    'ui.pending_queue': 'Pending Offline Sync Queue',
    'ui.save_config': 'Save Config',
    'ui.mounted_layers': 'Mounted Layered VFS',
    'ui.add_option_layer': 'Add option/Axxx Layer',
    'ui.import_chupack': 'Import .chupack Upgrade',
    'ui.hot_reload_vfs': 'Hot-Reload VFS',
    'ui.upgrade_diff': 'Version & Catalog Diff',
    'ui.language': 'Language',
    'ui.song_select': 'Song Select',
    'ui.profile_select': 'Profiles',
    'ui.wireless_controller': 'Wi-Fi Touch Controller',
    'ui.calibration': 'Audio/Judge Calibration',
  };
}
