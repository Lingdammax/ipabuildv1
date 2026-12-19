import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../core_types/core_types.dart';
import 'chupack_zip_reader.dart';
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
    final hasUncachedPack = widget.manager.activeMountedChupackPaths.any(
      (path) => widget.manager.packMetaForPath(path) == null,
    );
    if (hasUncachedPack) {
      unawaited(
        widget.manager
            .refreshMountedPackMetadata()
            .catchError((_) => <String, ChupackPackMeta>{}),
      );
    }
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
      await widget.manager.refreshMountedPackMetadata();
      widget.onVfsReloaded?.call(info);
      _showBanner('VFS hot-reloaded: ${info.versionDisplay} (${info.totalSongs} songs)');
    } catch (e) {
      _showBanner('VFS reload failed: $e', isError: true);
    }
  }

  Future<void> _confirmUninstallDelta(
    VfsLayerInfo layer,
    ChupackPackMeta? meta,
  ) async {
    bool deleteFile = false;
    final fileName = meta?.fileName.isNotEmpty == true
        ? meta!.fileName
        : p.basename(layer.path);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: ChuniColors.bgPanel,
              title: const Row(
                children: [
                  Icon(Icons.layers_clear_rounded, color: ChuniColors.magentaAccent),
                  SizedBox(width: 8),
                  Expanded(child: Text('卸载增量更新层')),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '即将卸载增量包：$fileName (v${layer.versionString})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '卸载后将从多包挂载栈移除该增量层并热重载回退至基础版本，全程不会触碰 user_data/ 成绩存档与玩家配置。',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    key: const Key('pack_uninstall_delete_file_checkbox'),
                    value: deleteFile,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: ChuniColors.lateColor,
                    title: const Text(
                      '同时删除本地增量 .chupack 文件',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      layer.path,
                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                    onChanged: (v) {
                      setDialogState(() => deleteFile = v ?? false);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const Key('pack_uninstall_confirm_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: ChuniColors.magentaAccent,
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('确认卸载'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;
    try {
      final diff = await widget.manager.uninstallDeltaLayer(
        layer.path,
        deleteArchiveFile: deleteFile,
      );
      if (widget.manager.versionInfo != null) {
        widget.onVfsReloaded?.call(widget.manager.versionInfo!);
      }
      if (diff.validationPassed) {
        _showBanner(
          '已卸载增量层 $fileName -> ${diff.afterVersion} (${_fmtInt(diff.afterSongCount)} 首曲目，user_data/ 完好)',
        );
      } else {
        _showBanner('卸载失败: ${diff.validationMessage}', isError: true);
      }
    } catch (e) {
      _showBanner('卸载增量层失败: $e', isError: true);
    }
  }

  static String _fmtInt(int value) {
    final negative = value < 0;
    final digits = value.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      final rem = digits.length - i;
      if (i > 0 && rem % 3 == 0) {
        buf.write(',');
      }
      buf.write(digits[i]);
    }
    return negative ? '-$buf' : buf.toString();
  }

  static String? _fmtFileSize(int bytes) {
    if (bytes <= 0) return null;
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  ChupackRole? _resolveLayerRole(VfsLayerInfo layer, ChupackPackMeta? meta) {
    if (meta != null) return meta.role;
    final lowerPath = layer.path.toLowerCase();
    final lowerKind = layer.kind.toLowerCase();
    final lowerId = layer.id.toLowerCase();
    final isChupackLayer =
        lowerPath.endsWith('.chupack') || lowerKind.contains('chupack');
    if (!isChupackLayer) {
      return null;
    }
    if (lowerId.contains('starter') ||
        lowerPath.contains('starter') ||
        lowerKind.contains('starter')) {
      return ChupackRole.starter;
    }
    if (lowerId.contains('delta') ||
        lowerPath.contains('delta') ||
        lowerKind.contains('delta')) {
      return ChupackRole.delta;
    }
    return ChupackRole.base;
  }

  int _resolveLayerFileSize(VfsLayerInfo layer, ChupackPackMeta? meta) {
    if (meta != null && meta.fileSize > 0) return meta.fileSize;
    if (!layer.path.toLowerCase().endsWith('.chupack')) return 0;
    try {
      final f = File(layer.path);
      if (f.existsSync()) return f.lengthSync();
    } catch (_) {}
    return 0;
  }

  Widget _buildRoleBadge(ChupackRole role) {
    final Color color;
    final Color borderColor;
    switch (role) {
      case ChupackRole.base:
        color = ChuniColors.cyanAccent;
        borderColor = ChuniColors.cyanAccent;
        break;
      case ChupackRole.delta:
        color = ChuniColors.magentaAccent;
        borderColor = ChuniColors.goldAccent;
        break;
      case ChupackRole.starter:
        color = const Color(0xFF9AA3AD);
        borderColor = const Color(0xFF9AA3AD);
        break;
      case ChupackRole.custom:
        color = ChuniColors.goldAccent;
        borderColor = ChuniColors.goldAccent;
        break;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: borderColor.withValues(alpha: 0.85)),
      ),
      child: Text(
        role.badgeLabel,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
          color: role == ChupackRole.delta ? ChuniColors.goldAccent : color,
        ),
      ),
    );
  }

  Widget _buildMissingBaseWarningBanner() {
    return Container(
      key: const Key('pack_missing_base_warning_banner'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: ChuniColors.goldAccent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ChuniColors.goldAccent.withValues(alpha: 0.75)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: ChuniColors.goldAccent,
            size: 20,
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '仅检测到增量更新包，缺少基础全量包 FullLibrary.chupack，请将基础包放入同一目录以启用完整曲库与 UI/音效（仍可正常浏览与游玩当前增量曲目）。',
              style: TextStyle(
                color: ChuniColors.goldAccent,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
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
                if (mgr.hasMissingBaseWarning()) _buildMissingBaseWarningBanner(),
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
    final added = diff.addedSongCount > 0
        ? diff.addedSongCount
        : (diff.songDelta > 0 ? diff.songDelta : 0);
    final updated = diff.updatedSongCount;
    final removed = diff.removedSongCount;
    final detailParts = <String>[
      if (added > 0) '+${_fmtInt(added)} 新曲',
      if (updated > 0) '${_fmtInt(updated)} 曲更新',
      if (removed > 0) '-${_fmtInt(removed)} 曲移除',
    ];
    final detailSummary = detailParts.isNotEmpty
        ? detailParts.join(' / ')
        : (diff.songDelta >= 0
            ? '+${_fmtInt(diff.songDelta)}'
            : _fmtInt(diff.songDelta));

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
              Text(
                '版本 ${diff.beforeVersion} -> ${diff.afterVersion}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '总曲目 ${_fmtInt(diff.beforeSongCount)} -> ${_fmtInt(diff.afterSongCount)} ($detailSummary)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '分层 ${diff.beforeLayerCount} -> ${diff.afterLayerCount}',
              ),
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
                final meta = widget.manager.packMetaForPath(layer.path);
                final role = _resolveLayerRole(layer, meta);
                final sizeLabel = _fmtFileSize(_resolveLayerFileSize(layer, meta));
                final versionLabel = (meta != null && meta.effectiveVersion.isNonZero)
                    ? meta.effectiveVersion.versionString
                    : layer.versionString;
                final isDeltaArchive = role == ChupackRole.delta &&
                    layer.path.toLowerCase().endsWith('.chupack');

                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ChuniColors.bgPanel,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: role == ChupackRole.delta
                          ? ChuniColors.magentaAccent.withValues(alpha: 0.65)
                          : ChuniColors.borderGlow,
                    ),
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
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  layer.id,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14.5,
                                  ),
                                ),
                                if (role != null) _buildRoleBadge(role),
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
                                Text(
                                  'v$versionLabel',
                                  style: const TextStyle(
                                    color: ChuniColors.goldAccent,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (sizeLabel != null)
                                  Text(
                                    sizeLabel,
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 12,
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
                      if (isDeltaArchive) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          key: Key('pack_uninstall_delta_btn_${layer.id}'),
                          onPressed: widget.manager.isBusy
                              ? null
                              : () => _confirmUninstallDelta(layer, meta),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: ChuniColors.magentaAccent,
                            side: BorderSide(
                              color: ChuniColors.magentaAccent.withValues(alpha: 0.75),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(Icons.layers_clear_rounded, size: 15),
                          label: const Text(
                            '卸载该增量层',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ] else if (removable)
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
