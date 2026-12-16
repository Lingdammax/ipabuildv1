import 'package:flutter/material.dart';

import '../core_types/core_types.dart';
import 'pack_upgrade_manager.dart';
import 'translation_service.dart';

/// Layered VFS Resource Directory & Major-Version `.chupack` Incremental Upgrade Screen.
class PackManagerScreen extends StatefulWidget {
  const PackManagerScreen({
    super.key,
    required this.manager,
    this.translation,
    this.onBack,
    this.onVfsReloaded,
  });

  final PackUpgradeManager manager;
  final ChuniTranslationService? translation;
  final VoidCallback? onBack;
  final ValueChanged<VfsVersionInfo>? onVfsReloaded;

  @override
  State<PackManagerScreen> createState() => _PackManagerScreenState();
}

class _PackManagerScreenState extends State<PackManagerScreen> {
  late final TextEditingController _baseRootCtrl;
  late final TextEditingController _extraLayerCtrl;
  late final TextEditingController _chupackPathCtrl;

  DataConfInfo? _previewDataConf;
  String? _bannerMsg;
  bool _bannerError = false;

  @override
  void initState() {
    super.initState();
    _baseRootCtrl = TextEditingController(text: widget.manager.mountConfig.mateRoot);
    _extraLayerCtrl = TextEditingController();
    _chupackPathCtrl = TextEditingController();
    widget.manager.addListener(_onManagerChanged);
  }

  @override
  void dispose() {
    widget.manager.removeListener(_onManagerChanged);
    _baseRootCtrl.dispose();
    _extraLayerCtrl.dispose();
    _chupackPathCtrl.dispose();
    super.dispose();
  }

  void _onManagerChanged() {
    if (mounted) setState(() {});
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

  void _showBanner(String msg, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _bannerMsg = msg;
      _bannerError = isError;
    });
  }

  Future<void> _previewConf(String path) async {
    final info = await DataConfParser.inspectDirectory(path);
    if (!mounted) return;
    setState(() => _previewDataConf = info);
    if (info == null) {
      _showBanner('No data.conf found under "$path".', isError: true);
    } else {
      _showBanner('Detected ${info.displayTitle} (${info.sourcePath})');
    }
  }

  Future<void> _applyBaseRoot() async {
    try {
      final diff = await widget.manager.setBaseA000Root(_baseRootCtrl.text);
      if (widget.manager.versionInfo != null) {
        widget.onVfsReloaded?.call(widget.manager.versionInfo!);
      }
      _showBanner(
        'Updated base A000 -> ${diff.afterVersion} (${diff.afterSongCount} songs)',
      );
    } catch (e) {
      _showBanner('Failed to update base A000: $e', isError: true);
    }
  }

  Future<void> _addExtraLayer() async {
    try {
      final diff = await widget.manager.addExtraLayer(_extraLayerCtrl.text);
      _extraLayerCtrl.clear();
      if (widget.manager.versionInfo != null) {
        widget.onVfsReloaded?.call(widget.manager.versionInfo!);
      }
      _showBanner(
        'Layer mounted -> ${diff.afterVersion} (delta ${diff.songDelta >= 0 ? '+${diff.songDelta}' : diff.songDelta} songs)',
      );
    } catch (e) {
      _showBanner('Failed to add layer: $e', isError: true);
    }
  }

  Future<void> _importChupack() async {
    try {
      final diff = await widget.manager.importOrUpgradePack(_chupackPathCtrl.text);
      if (diff.validationPassed) {
        _chupackPathCtrl.clear();
        if (widget.manager.versionInfo != null) {
          widget.onVfsReloaded?.call(widget.manager.versionInfo!);
        }
        _showBanner(
          'Upgrade complete: ${diff.beforeVersion} -> ${diff.afterVersion} (${diff.songDelta >= 0 ? '+${diff.songDelta}' : diff.songDelta} songs)',
        );
      } else {
        _showBanner('Pack validation failed: ${diff.validationMessage}', isError: true);
      }
    } catch (e) {
      _showBanner('Pack import failed: $e', isError: true);
    }
  }

  Future<void> _hotReload() async {
    try {
      final info = await widget.manager.mountCurrent();
      widget.onVfsReloaded?.call(info);
      _showBanner('VFS hot-reloaded: ${info.versionDisplay} (${info.totalSongs} songs)');
    } catch (e) {
      _showBanner('VFS reload failed: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mgr = widget.manager;
    final info = mgr.versionInfo;
    final layers = mgr.orderedLayers;
    final progress = mgr.progress;
    final lastDiff = mgr.lastUpgradeDiff;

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
            const Icon(Icons.layers_rounded, color: ChuniColors.goldAccent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _tr('ui.pack_manager', '资源目录与大版本升级包'),
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('pack_hot_reload_btn'),
              onPressed: mgr.isBusy ? null : _hotReload,
              style: FilledButton.styleFrom(
                backgroundColor: ChuniColors.cyanAccent,
                foregroundColor: ChuniColors.bgDeep,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(_tr('ui.hot_reload_vfs', '热重载 VFS 曲库')),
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
                if (_bannerMsg != null) _buildBanner(),
                _buildVersionOverviewCard(info, mgr.isUsingNativeFfi),
                if (mgr.isBusy || progress.stage != 'idle') ...[
                  const SizedBox(height: 12),
                  _buildProgressCard(progress),
                ],
                if (lastDiff != null) ...[
                  const SizedBox(height: 12),
                  _buildUpgradeDiffCard(lastDiff),
                ],
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 820;
                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: _buildLayersListCard(layers)),
                          const SizedBox(width: 16),
                          Expanded(flex: 5, child: _buildImportActionsCard(mgr.isBusy)),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        _buildLayersListCard(layers),
                        const SizedBox(height: 16),
                        _buildImportActionsCard(mgr.isBusy),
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

  Widget _buildBanner() {
    final color = _bannerError ? ChuniColors.lateColor : ChuniColors.limeAccent;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(
            _bannerError ? Icons.warning_amber_rounded : Icons.check_circle_outline,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _bannerMsg!,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 18, color: color),
            onPressed: () => setState(() => _bannerMsg = null),
          ),
        ],
      ),
    );
  }

  Widget _buildVersionOverviewCard(VfsVersionInfo? info, bool isNative) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            ChuniColors.bgCard,
            ChuniColors.purpleAccent.withValues(alpha: 0.16),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ChuniColors.cyanAccent.withValues(alpha: 0.7)),
      ),
      child: Wrap(
        spacing: 18,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'data.conf 当前识别版本',
                style: TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 4),
              Text(
                key: const Key('pack_version_display'),
                info?.versionDisplay ?? 'Unmounted (No VFS)',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: ChuniColors.goldAccent,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _statBadge(
                icon: isNative ? Icons.memory_rounded : Icons.code_rounded,
                label: isNative ? 'Rust Native FFI' : 'Pure Dart Fallback',
                color: isNative ? ChuniColors.limeAccent : ChuniColors.goldAccent,
                key: const Key('pack_engine_backend_badge'),
              ),
              _statBadge(
                icon: Icons.library_music_rounded,
                label: '${info?.totalSongs ?? 0} 首曲目',
                color: ChuniColors.cyanAccent,
                key: const Key('pack_total_songs_badge'),
              ),
              _statBadge(
                icon: Icons.layers_rounded,
                label: '${info?.layers.length ?? 0} VFS 层',
                color: ChuniColors.magentaAccent,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statBadge({
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressCard(PackImportProgress progress) {
    final isError = progress.stage == 'error';
    final color = isError ? ChuniColors.lateColor : ChuniColors.cyanAccent;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Stage: ${progress.stage.toUpperCase()}',
                style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12.5),
              ),
              const Spacer(),
              Text(
                '${(progress.percent * 100).round()}%',
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: progress.percent.clamp(0.0, 1.0),
            color: color,
            backgroundColor: Colors.white12,
          ),
          if (progress.message.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              progress.message,
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUpgradeDiffCard(PackUpgradeDiff diff) {
    final color = diff.validationPassed ? ChuniColors.limeAccent : ChuniColors.lateColor;
    final deltaLabel = diff.songDelta >= 0 ? '+${diff.songDelta}' : '${diff.songDelta}';
    return Container(
      key: const Key('pack_upgrade_diff_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                diff.validationPassed ? Icons.verified_rounded : Icons.gpp_bad_rounded,
                color: color,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(
                _tr('ui.upgrade_diff', '升级前后版本与曲目对比'),
                style: TextStyle(color: color, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              Text('Version: ${diff.beforeVersion}  ->  ${diff.afterVersion}'),
              Text('Songs: ${diff.beforeSongCount}  ->  ${diff.afterSongCount} ($deltaLabel)'),
              Text('Layers: ${diff.beforeLayerCount}  ->  ${diff.afterLayerCount}'),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            diff.validationMessage,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildLayersListCard(List<VfsLayerInfo> layers) {
    final extraSet = widget.manager.mountConfig.extraLayers.toSet();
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
              const Icon(Icons.view_agenda_rounded, color: ChuniColors.cyanAccent),
              const SizedBox(width: 8),
              Text(
                '${_tr('ui.mounted_layers', '已挂载分层 VFS 列表')} (${layers.length})',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (layers.isEmpty)
            const Text(
              'No VFS layers mounted yet. Set a base A000 directory or import a .chupack.',
              style: TextStyle(color: Colors.white54),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: layers.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final layer = layers[index];
                final removable = extraSet.contains(layer.path);
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ChuniColors.bgPanel,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: ChuniColors.borderGlow),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: ChuniColors.cyanAccent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'P${layer.priority}',
                          style: const TextStyle(
                            color: ChuniColors.cyanAccent,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  layer.id,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14.5,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: ChuniColors.purpleAccent.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    layer.kind,
                                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'v${layer.versionString}',
                                  style: const TextStyle(
                                    color: ChuniColors.goldAccent,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              layer.path,
                              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${layer.songCount} 项资源',
                        style: const TextStyle(
                          color: ChuniColors.limeAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (removable)
                        IconButton(
                          tooltip: 'Remove extra layer',
                          icon: const Icon(Icons.delete_outline, color: ChuniColors.lateColor),
                          onPressed: widget.manager.isBusy
                              ? null
                              : () => widget.manager.removeExtraLayer(layer.path),
                        ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildImportActionsCard(bool isBusy) {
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
          const Row(
            children: [
              Icon(Icons.system_update_alt_rounded, color: ChuniColors.goldAccent),
              SizedBox(width: 8),
              Text(
                '大版本目录与 .chupack 增量升级',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('pack_base_root_field'),
            controller: _baseRootCtrl,
            decoration: const InputDecoration(
              labelText: '基础版本目录 (A000 / Mate Root)',
              hintText: 'E:/Game/mate',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: isBusy ? null : () => _previewConf(_baseRootCtrl.text),
                icon: const Icon(Icons.search_rounded, size: 16),
                label: const Text('预览 data.conf'),
              ),
              FilledButton.tonal(
                key: const Key('pack_apply_base_btn'),
                onPressed: isBusy ? null : _applyBaseRoot,
                child: const Text('切换基础版本并热重载'),
              ),
            ],
          ),
          if (_previewDataConf != null) ...[
            const SizedBox(height: 6),
            Text(
              'Preview: ${_previewDataConf!.displayTitle}',
              style: const TextStyle(color: ChuniColors.goldAccent, fontSize: 12.5),
            ),
          ],
          const Divider(height: 24, color: ChuniColors.borderGlow),
          TextField(
            key: const Key('pack_extra_layer_field'),
            controller: _extraLayerCtrl,
            decoration: const InputDecoration(
              labelText: '添加新版 option/Axxx 增量目录',
              hintText: 'E:/Game/mate/bin/option/A002',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('pack_add_layer_btn'),
            onPressed: isBusy ? null : _addExtraLayer,
            icon: const Icon(Icons.add_box_outlined, size: 16),
            label: Text(_tr('ui.add_option_layer', '添加 option/Axxx 增量层')),
          ),
          const Divider(height: 24, color: ChuniColors.borderGlow),
          TextField(
            key: const Key('pack_chupack_field'),
            controller: _chupackPathCtrl,
            decoration: const InputDecoration(
              labelText: '.chupack 增量升级包路径',
              hintText: 'E:/Downloads/chuni_v2_60_upgrade.chupack',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('pack_import_chupack_btn'),
              onPressed: isBusy ? null : _importChupack,
              style: FilledButton.styleFrom(
                backgroundColor: ChuniColors.magentaAccent,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              icon: const Icon(Icons.upgrade_rounded),
              label: Text(_tr('ui.import_chupack', '一键导入 .chupack 增量升级包')),
            ),
          ),
        ],
      ),
    );
  }
}
