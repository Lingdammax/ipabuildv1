import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import 'network_profile_manager.dart';
import 'translation_service.dart';

/// Cyber-neon Network Source, `segatools.ini` Editor, Virtual Card & Offline Sync Screen.
class NetworkCenterScreen extends StatefulWidget {
  const NetworkCenterScreen({
    super.key,
    required this.manager,
    this.translation,
    this.onBack,
  });

  final NetworkProfileManager manager;
  final ChuniTranslationService? translation;
  final VoidCallback? onBack;

  @override
  State<NetworkCenterScreen> createState() => _NetworkCenterScreenState();
}

class _NetworkCenterScreenState extends State<NetworkCenterScreen> {
  late final TextEditingController _iniPathCtrl;
  late final TextEditingController _dnsHostCtrl;
  late final TextEditingController _dnsPortCtrl;
  late final TextEditingController _aimeDbCtrl;
  late final TextEditingController _keychipIdCtrl;
  late final TextEditingController _subnetCtrl;
  late final TextEditingController _amfsCtrl;
  late final TextEditingController _optionCtrl;
  late final TextEditingController _appdataCtrl;
  late final TextEditingController _accessCodeCtrl;
  late final TextEditingController _felicaIdmCtrl;
  late final TextEditingController _felicaPathCtrl;
  late final TextEditingController _codecPathCtrl;

  bool _netenvEnabled = true;
  bool _monitor120fps = true;
  bool _plaintextHttpCompat = false;
  bool _autoFallbackOffline = false;
  String? _statusBanner;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.manager.config;
    _iniPathCtrl = TextEditingController(
      text: cfg.rawIniPath.isNotEmpty
          ? cfg.rawIniPath
          : NetworkProfileManager.defaultMateSegatoolsPath,
    );
    _dnsHostCtrl = TextEditingController(text: cfg.dnsDefault);
    _dnsPortCtrl = TextEditingController(text: cfg.customServerPort.toString());
    _aimeDbCtrl = TextEditingController(text: cfg.aimeDbHost);
    _keychipIdCtrl = TextEditingController(text: cfg.keychipId);
    _subnetCtrl = TextEditingController(text: cfg.subnet);
    _amfsCtrl = TextEditingController(text: cfg.amfsPath);
    _optionCtrl = TextEditingController(text: cfg.optionPath);
    _appdataCtrl = TextEditingController(text: cfg.appdataPath);
    _accessCodeCtrl = TextEditingController(text: cfg.accessCode20);
    _felicaIdmCtrl = TextEditingController(text: cfg.felicaIdm);
    _felicaPathCtrl = TextEditingController(
      text: NetworkProfileManager.defaultMateFelicaPath,
    );
    _codecPathCtrl = TextEditingController(text: cfg.networkCodecJsonPath);
    _netenvEnabled = cfg.netenvEnabled;
    _monitor120fps = cfg.monitor120fps;
    _plaintextHttpCompat = cfg.plaintextHttpCompat;

    widget.manager.addListener(_onManagerChanged);
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    _iniPathCtrl.dispose();
    _dnsHostCtrl.dispose();
    _dnsPortCtrl.dispose();
    _aimeDbCtrl.dispose();
    _keychipIdCtrl.dispose();
    _subnetCtrl.dispose();
    _amfsCtrl.dispose();
    _optionCtrl.dispose();
    _appdataCtrl.dispose();
    _accessCodeCtrl.dispose();
    _felicaIdmCtrl.dispose();
    _felicaPathCtrl.dispose();
    _codecPathCtrl.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (mounted) setState(() {});
  }

  void _syncControllersFromConfig(SegatoolsConfig cfg) {
    _dnsHostCtrl.text = cfg.dnsDefault;
    _dnsPortCtrl.text = cfg.customServerPort.toString();
    _aimeDbCtrl.text = cfg.aimeDbHost;
    _keychipIdCtrl.text = cfg.keychipId;
    _subnetCtrl.text = cfg.subnet;
    _amfsCtrl.text = cfg.amfsPath;
    _optionCtrl.text = cfg.optionPath;
    _appdataCtrl.text = cfg.appdataPath;
    _accessCodeCtrl.text = cfg.accessCode20;
    _felicaIdmCtrl.text = cfg.felicaIdm;
    if (cfg.rawIniPath.isNotEmpty) {
      _iniPathCtrl.text = cfg.rawIniPath;
    }
    _netenvEnabled = cfg.netenvEnabled;
    _monitor120fps = cfg.monitor120fps;
    _plaintextHttpCompat = cfg.plaintextHttpCompat;
    _codecPathCtrl.text = cfg.networkCodecJsonPath;
  }

  String _tr(String key, String fallback) {
    final svc = widget.translation;
    if (svc is ChuniTranslationLoader) {
      return svc.t(key, fallback: fallback);
    }
    if (svc != null) {
      final res = svc.translate(key);
      return res == key ? fallback : res;
    }
    return fallback;
  }

  void _setBanner(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _statusBanner = message;
      _statusIsError = isError;
    });
  }

  Future<void> _saveFormToManager() async {
    final rawCode = _accessCodeCtrl.text.trim().replaceAll(RegExp(r'[\s-]'), '');
    if (!FelicaCardCodec.isValidAccessCode20(rawCode)) {
      _setBanner('Invalid 20-digit Access Code (20 digits, cannot start with 3)', isError: true);
      return;
    }
    final rawIdm = _felicaIdmCtrl.text.trim().replaceAll(RegExp(r'[\s:-]'), '');
    if (!FelicaCardCodec.isValidFelicaIdm(rawIdm)) {
      _setBanner('Invalid 16-hex FeliCa IDm', isError: true);
      return;
    }
    final port = int.tryParse(_dnsPortCtrl.text.trim()) ?? 80;

    final next = widget.manager.config.copyWith(
      dnsDefault: _dnsHostCtrl.text.trim(),
      customServerPort: port.clamp(1, 65535),
      aimeDbHost: _aimeDbCtrl.text.trim(),
      keychipId: _keychipIdCtrl.text.trim(),
      subnet: _subnetCtrl.text.trim(),
      amfsPath: _amfsCtrl.text.trim(),
      optionPath: _optionCtrl.text.trim(),
      appdataPath: _appdataCtrl.text.trim(),
      netenvEnabled: _netenvEnabled,
      monitor120fps: _monitor120fps,
      accessCode20: rawCode,
      felicaIdm: rawIdm.toUpperCase(),
      plaintextHttpCompat: _plaintextHttpCompat,
      networkCodecJsonPath: _codecPathCtrl.text.trim(),
    );
    await widget.manager.updateConfig(next);
    _setBanner('Configuration saved locally.');
  }

  Future<void> _importIni(String path) async {
    try {
      final cfg = await widget.manager.importSegatoolsFromFile(path.trim());
      _syncControllersFromConfig(cfg);
      _setBanner('Imported segatools.ini from $path');
    } catch (e) {
      _setBanner('Import failed: $e', isError: true);
    }
  }

  Future<void> _detectMateIni() async {
    final detected = widget.manager.detectDefaultSegatoolsPath();
    if (detected == null) {
      _setBanner(
        'E:/Game/mate/bin/segatools.ini not found on this device.',
        isError: true,
      );
      return;
    }
    _iniPathCtrl.text = detected;
    await _importIni(detected);
  }

  Future<void> _exportIni() async {
    await _saveFormToManager();
    try {
      final outPath = p.join(
        widget.manager.storage.defaultExportsDirectoryPath,
        'segatools.ini',
      );
      final file = await widget.manager.exportSegatoolsToFile(outPath);
      _setBanner('Exported segatools.ini -> ${file.path}');
    } catch (e) {
      _setBanner('Export failed: $e', isError: true);
    }
  }

  Future<void> _importFelica() async {
    try {
      final idm = await widget.manager.importFelicaFromFile(_felicaPathCtrl.text.trim());
      _felicaIdmCtrl.text = idm;
      _setBanner('Imported felica.txt IDm: $idm');
    } catch (e) {
      _setBanner('felica.txt import failed: $e', isError: true);
    }
  }

  Future<void> _exportFelica() async {
    try {
      final outPath = p.join(
        widget.manager.storage.defaultExportsDirectoryPath,
        'felica.txt',
      );
      final file = await widget.manager.exportFelicaToFile(
        outPath,
        overrideIdm: _felicaIdmCtrl.text.trim(),
      );
      _setBanner('Exported felica.txt -> ${file.path}');
    } catch (e) {
      _setBanner('felica.txt export failed: $e', isError: true);
    }
  }

  Future<void> _generateAccessCode() async {
    final code = await widget.manager.generateAndApplyAccessCode20();
    _accessCodeCtrl.text = code;
    _setBanner('Generated 20-digit Access Code: ${FelicaCardCodec.formatAccessCode20(code)}');
  }

  Future<void> _generateFelicaIdm() async {
    final idm = await widget.manager.generateAndApplyFelicaIdm();
    _felicaIdmCtrl.text = idm;
    _setBanner('Generated 16-hex FeliCa IDm: $idm');
  }

  Future<void> _importNetworkCodec() async {
    final preview = await widget.manager.importAndValidateNetworkCodec(_codecPathCtrl.text.trim());
    _setBanner(preview.validationMessage, isError: !preview.isValid);
  }

  Future<void> _clearNetworkCodec() async {
    await widget.manager.clearNetworkCodec();
    _codecPathCtrl.clear();
    _setBanner('Cleared custom network_codec.json');
  }

  Future<void> _probeServer() async {
    await _saveFormToManager();
    final res = await widget.manager.probeConnectivity(
      autoFallbackToOfflineOnFailure: _autoFallbackOffline,
    );
    if (res.offlineBlocked) {
      _setBanner('Offline mode active: zero network requests sent.');
    } else if (res.autoFellBackToOffline) {
      _setBanner(
        'Server unreachable/timeout (${res.message}) — automatically switched to 100% Offline Local Mode.',
        isError: true,
      );
    } else {
      final modeLabel = res.plaintextHttpCompat ? 'Plaintext HTTP/zlib' : 'Standard';
      _setBanner(
        '[$modeLabel] ${res.reachable ? 'Online' : 'Unreachable'} (${res.latencyMs}ms): ${res.message}',
        isError: !res.reachable,
      );
    }
  }

  Future<void> _syncPending() async {
    final report = await widget.manager.syncPendingScores();
    if (report.skippedOffline) {
      _setBanner('Offline mode active: sync skipped (zero network calls).');
    } else {
      _setBanner(
        'Sync finished: ${report.succeeded}/${report.attempted} uploaded, ${report.failed} failed.',
        isError: report.failed > 0,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mgr = widget.manager;
    final isOnline = mgr.isOnlineMode;

    return Scaffold(
      backgroundColor: ChuniColors.bgDeep,
      appBar: AppBar(
        backgroundColor: ChuniColors.bgPanel,
        leading: widget.onBack != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, color: ChuniColors.cyanAccent),
                onPressed: widget.onBack,
              )
            : null,
        title: Row(
          children: [
            const Icon(Icons.router_rounded, color: ChuniColors.cyanAccent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _tr('ui.network_center', '网络源与虚拟卡中心'),
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          if (widget.translation != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton.icon(
                key: const Key('network_lang_cycle_btn'),
                onPressed: () {
                  final svc = widget.translation!;
                  if (svc is ChuniTranslationLoader) {
                    svc.cycleLanguage();
                  } else {
                    final next = svc.languageCode == 'zh_CN'
                        ? 'ja_JP'
                        : (svc.languageCode == 'ja_JP' ? 'en_US' : 'zh_CN');
                    svc.languageCode = next;
                  }
                  setState(() {});
                },
                icon: const Icon(Icons.translate, size: 18, color: ChuniColors.goldAccent),
                label: Text(
                  widget.translation!.languageCode,
                  style: const TextStyle(color: ChuniColors.goldAccent),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('network_save_btn'),
              onPressed: _saveFormToManager,
              style: FilledButton.styleFrom(
                backgroundColor: ChuniColors.cyanAccent,
                foregroundColor: ChuniColors.bgDeep,
              ),
              icon: const Icon(Icons.save_rounded, size: 18),
              label: Text(_tr('ui.save_config', '保存配置')),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_statusBanner != null) _buildStatusBanner(),
                _buildModeToggleCard(isOnline),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 820;
                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: _buildSegatoolsCard()),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 5,
                            child: Column(
                              children: [
                                _buildVirtualCardPanel(),
                                const SizedBox(height: 16),
                                _buildSyncQueuePanel(isOnline),
                              ],
                            ),
                          ),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        _buildSegatoolsCard(),
                        const SizedBox(height: 16),
                        _buildVirtualCardPanel(),
                        const SizedBox(height: 16),
                        _buildSyncQueuePanel(isOnline),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBanner() {
    final accent = _statusIsError ? ChuniColors.lateColor : ChuniColors.limeAccent;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(
            _statusIsError ? Icons.error_outline : Icons.check_circle_outline,
            color: accent,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _statusBanner!,
              style: TextStyle(color: accent, fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 18, color: accent),
            onPressed: () => setState(() => _statusBanner = null),
          ),
        ],
      ),
    );
  }

  Widget _buildModeToggleCard(bool isOnline) {
    final playMode = widget.manager.storage.playMode;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOnline ? ChuniColors.cyanAccent : ChuniColors.limeAccent,
          width: 1.4,
        ),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isOnline ? Icons.cloud_done_rounded : Icons.offline_pin_rounded,
                    color: isOnline ? ChuniColors.cyanAccent : ChuniColors.limeAccent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isOnline
                        ? _tr('ui.online_mode', '在线自定义服务器源')
                        : _tr('ui.offline_mode', '100% 纯离线本地存档'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                isOnline
                    ? 'Online mode: scores upload via segatools.ini custom endpoint & pending queue can sync.'
                    : 'Offline mode: 100% zero network requests. Scores & Best30/New20 persist locally.',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const Key('mode_offline_chip'),
                label: Text(_tr('ui.offline_mode', '100% 纯离线本地存档')),
                selected: !isOnline,
                selectedColor: ChuniColors.limeAccent.withValues(alpha: 0.25),
                onSelected: (_) =>
                    widget.manager.setNetworkSyncMode(NetworkSyncMode.offlineLocalOnly),
              ),
              ChoiceChip(
                key: const Key('mode_online_chip'),
                label: Text(_tr('ui.online_mode', '在线自定义服务器源')),
                selected: isOnline,
                selectedColor: ChuniColors.cyanAccent.withValues(alpha: 0.25),
                onSelected: (_) =>
                    widget.manager.setNetworkSyncMode(NetworkSyncMode.onlineCustomServer),
              ),
              ActionChip(
                key: const Key('play_mode_toggle_chip'),
                avatar: Icon(
                  playMode == PlayMode.freePlayAllSongs
                      ? Icons.lock_open_rounded
                      : Icons.military_tech_rounded,
                  size: 16,
                  color: ChuniColors.goldAccent,
                ),
                label: Text(
                  playMode == PlayMode.freePlayAllSongs
                      ? _tr('ui.free_play_mode', '自由练习全曲目模式')
                      : _tr('ui.career_mode', '生涯进度模式'),
                ),
                onPressed: () => widget.manager.storage.togglePlayMode(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSegatoolsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.description_outlined, color: ChuniColors.cyanAccent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'segatools.ini 明文配置中心',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('segatools_path_field'),
                  controller: _iniPathCtrl,
                  decoration: const InputDecoration(
                    labelText: 'segatools.ini 路径',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('segatools_import_btn'),
                onPressed: () => _importIni(_iniPathCtrl.text),
                child: Text(_tr('ui.import_segatools', '导入')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('segatools_detect_btn'),
                onPressed: _detectMateIni,
                icon: const Icon(Icons.radar, size: 16),
                label: Text(_tr('ui.detect_mate_ini', '一键探测 E:/Game/mate')),
              ),
              OutlinedButton.icon(
                key: const Key('segatools_export_btn'),
                onPressed: _exportIni,
                icon: const Icon(Icons.file_download_outlined, size: 16),
                label: Text(_tr('ui.export_segatools', '导出 segatools.ini')),
              ),
            ],
          ),
          const Divider(height: 24, color: ChuniColors.borderGlow),
          const Text(
            '[dns] & [keychip]',
            style: TextStyle(color: ChuniColors.cyanAccent, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  key: const Key('dns_default_field'),
                  controller: _dnsHostCtrl,
                  decoration: const InputDecoration(
                    labelText: '[dns] default (服务器域名/IP)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 1,
                child: TextField(
                  key: const Key('dns_port_field'),
                  controller: _dnsPortCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '端口',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('aimedb_field'),
            controller: _aimeDbCtrl,
            decoration: const InputDecoration(
              labelText: '[dns] AimeDB 地址',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('keychip_id_field'),
                  controller: _keychipIdCtrl,
                  decoration: const InputDecoration(
                    labelText: '[keychip] id',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const Key('keychip_subnet_field'),
                  controller: _subnetCtrl,
                  decoration: const InputDecoration(
                    labelText: '[keychip] subnet',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    key: const Key('netenv_switch'),
                    value: _netenvEnabled,
                    onChanged: (v) => setState(() => _netenvEnabled = v),
                  ),
                  const Text('[netenv] enable'),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    key: const Key('monitor_120fps_switch'),
                    value: _monitor120fps,
                    onChanged: (v) => setState(() => _monitor120fps = v),
                  ),
                  const Text('120fps Monitor (dipsw2=0)'),
                ],
              ),
            ],
          ),
          const Divider(height: 20, color: ChuniColors.borderGlow),
          _buildPlaintextAndCodecSection(),
          const Divider(height: 20, color: ChuniColors.borderGlow),
          const Text(
            '[vfs] 路径映射',
            style: TextStyle(color: ChuniColors.goldAccent, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _optionCtrl,
                  decoration: const InputDecoration(
                    labelText: 'option',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _amfsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'amfs',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _appdataCtrl,
                  decoration: const InputDecoration(
                    labelText: 'appdata',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlaintextAndCodecSection() {
    final preview = widget.manager.lastCodecPreview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '私服明文兼容 & 自定义编解码器 (network_codec.json)',
          style: TextStyle(color: ChuniColors.magentaAccent, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Material(
          color: Colors.transparent,
          child: SwitchListTile(
            key: const Key('plaintext_http_compat_switch'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _plaintextHttpCompat,
            onChanged: (v) async {
              setState(() => _plaintextHttpCompat = v);
              await widget.manager.setPlaintextHttpCompat(v);
            },
            title: Text(_tr('ui.plaintext_http_compat', '明文 HTTP/zlib 私服兼容模式')),
            subtitle: const Text(
              '无 TLS / 无加密，适配开源私服明文端点 (Plaintext HTTP + zlib)',
              style: TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('network_codec_path_field'),
                controller: _codecPathCtrl,
                decoration: InputDecoration(
                  labelText: _tr('ui.network_codec_json', '自定义 network_codec.json 路径'),
                  hintText: 'network_codec.json',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              key: const Key('import_network_codec_btn'),
              onPressed: _importNetworkCodec,
              child: const Text('导入并校验'),
            ),
            if (_codecPathCtrl.text.isNotEmpty || preview != null) ...[
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Clear codec',
                icon: const Icon(Icons.clear, size: 18, color: Colors.white60),
                onPressed: _clearNetworkCodec,
              ),
            ],
          ],
        ),
        if (preview != null) ...[
          const SizedBox(height: 8),
          Container(
            key: const Key('network_codec_preview_card'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (preview.isValid ? ChuniColors.limeAccent : ChuniColors.lateColor)
                  .withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: (preview.isValid ? ChuniColors.limeAccent : ChuniColors.lateColor)
                    .withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preview.validationMessage,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: preview.isValid ? ChuniColors.limeAccent : ChuniColors.lateColor,
                  ),
                ),
                if (preview.isValid) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Endpoints: ${preview.endpointCount} (${preview.endpointKeys.take(4).join(', ')})',
                    style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                  ),
                  if (preview.prettyPreview.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      preview.prettyPreview,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildVirtualCardPanel() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.credit_card_rounded, color: ChuniColors.goldAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _tr('ui.virtual_card', '虚拟 Aime / FeliCa 卡管理'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('access_code_field'),
            controller: _accessCodeCtrl,
            decoration: InputDecoration(
              labelText: '20 位虚拟 Access Code',
              helperText: FelicaCardCodec.formatAccessCode20(_accessCodeCtrl.text),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('felica_idm_field'),
            controller: _felicaIdmCtrl,
            decoration: const InputDecoration(
              labelText: '16 位 HEX FeliCa IDm (felica.txt)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: const Key('gen_access_code_btn'),
                onPressed: _generateAccessCode,
                icon: const Icon(Icons.auto_fix_high, size: 16),
                label: Text(_tr('ui.generate_access_code', '生成 20 位 Access Code')),
              ),
              FilledButton.tonalIcon(
                key: const Key('gen_felica_btn'),
                onPressed: _generateFelicaIdm,
                icon: const Icon(Icons.nfc_rounded, size: 16),
                label: Text(_tr('ui.generate_felica', '生成 16 位 FeliCa IDm')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _felicaPathCtrl,
                  decoration: const InputDecoration(
                    labelText: 'felica.txt 路径',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                key: const Key('import_felica_btn'),
                onPressed: _importFelica,
                child: Text(_tr('ui.import_felica', '导入')),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                key: const Key('export_felica_btn'),
                onPressed: _exportFelica,
                child: Text(_tr('ui.export_felica', '导出')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSyncQueuePanel(bool isOnline) {
    final mgr = widget.manager;
    final pending = mgr.pendingQueue;
    final probe = mgr.lastProbeResult;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sync_rounded, color: ChuniColors.magentaAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_tr('ui.pending_queue', '待补传离线成绩队列')} (${pending.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('probe_server_btn'),
                onPressed: mgr.isProbing ? null : _probeServer,
                icon: mgr.isProbing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.network_check, size: 16),
                label: Text(_tr('ui.probe_server', '连通性探测')),
              ),
              FilledButton.icon(
                key: const Key('sync_pending_btn'),
                onPressed: (mgr.isSyncing || !isOnline || pending.isEmpty) ? null : _syncPending,
                style: FilledButton.styleFrom(
                  backgroundColor: ChuniColors.magentaAccent,
                ),
                icon: mgr.isSyncing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.cloud_upload_rounded, size: 16),
                label: Text(_tr('ui.sync_pending', '一键离线成绩补传')),
              ),
            ],
          ),
          if (probe != null) ...[
            const SizedBox(height: 10),
            Text(
              'Probe (${probe.plaintextHttpCompat ? 'HTTP/zlib' : 'Default'}): ${probe.reachable ? 'OK' : 'FAIL'} · ${probe.latencyMs}ms · ${probe.message}',
              style: TextStyle(
                fontSize: 12.5,
                color: probe.reachable ? ChuniColors.limeAccent : ChuniColors.lateColor,
              ),
            ),
            if (probe.suggestOfflineFallback && isOnline) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: ChuniColors.lateColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: ChuniColors.lateColor.withValues(alpha: 0.6)),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      probe.timedOut
                          ? '连接超时，建议立即回退 100% 纯离线本地存档模式以免丢失成绩。'
                          : '服务器不可达，建议回退 100% 纯离线本地存档模式畅玩。',
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('probe_fallback_offline_btn'),
                      onPressed: () {
                        widget.manager.setNetworkSyncMode(NetworkSyncMode.offlineLocalOnly);
                        _setBanner('Switched to 100% Offline Local Save mode.');
                      },
                      icon: const Icon(Icons.offline_pin_rounded, size: 16),
                      label: Text(_tr('ui.fallback_to_offline', '一键回退 100% 纯离线存档')),
                    ),
                  ],
                ),
              ),
            ],
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Switch(
                key: const Key('auto_offline_fallback_switch'),
                value: _autoFallbackOffline,
                onChanged: (v) => setState(() => _autoFallbackOffline = v),
              ),
              const Expanded(
                child: Text(
                  '断网 / 超时自动无缝回退至 100% 纯离线本地存档模式',
                  style: TextStyle(fontSize: 12.5, color: Colors.white70),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (pending.isEmpty)
            const Text(
              'No pending offline scores waiting for upload.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: pending.length > 6 ? 6 : pending.length,
              separatorBuilder: (context, index) =>
                  const Divider(height: 10, color: ChuniColors.borderGlow),
              itemBuilder: (context, index) {
                final item = pending[index];
                final r = item.result;
                return Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: ChuniColors.forDifficulty(Difficulty.fromIndex(r.diffIdx))
                            .withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        Difficulty.fromIndex(r.diffIdx).shortLabel,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        r.songTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(
                      '${r.score} (${r.rank})',
                      style: const TextStyle(
                        color: ChuniColors.goldAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}
