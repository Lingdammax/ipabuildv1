import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'dds_artwork_loader.dart';
import 'flow_models.dart';

/// Cyberpunk rhythm-game glowing Title Screen.
///
/// Displays live engine backend status (`Rust Native FFI` / `Pure Dart Clean-Room Engine`),
/// loaded `data.conf` version & total song count, network sync mode badge,
/// and prominent entry buttons for all main application workflows.
class TitleScreen extends StatefulWidget {
  const TitleScreen({
    super.key,
    this.versionInfo,
    this.networkSyncMode = NetworkSyncMode.offlineLocalOnly,
    this.serverEndpoint,
    this.pendingSyncCount = 0,
    this.activeProfile,
    this.translationService,
    this.bridge,
    this.stageBackdropRelPath = ChuniFlowArtPaths.defaultStageBackdrop,
    this.onEnterSongSelect,
    this.onOpenProfileSelect,
    this.onOpenWifiController,
    this.onOpenNetworkAndPackCenter,
    this.onOpenCalibrationWizard,
    this.enableBackgroundAnimation = true,
  });

  final VfsVersionInfo? versionInfo;
  final NetworkSyncMode networkSyncMode;
  final String? serverEndpoint;
  final int pendingSyncCount;
  final PlayerProfile? activeProfile;
  final ChuniTranslationService? translationService;
  final ChuniEngineBridge? bridge;
  final String stageBackdropRelPath;
  final VoidCallback? onEnterSongSelect;
  final VoidCallback? onOpenProfileSelect;
  final VoidCallback? onOpenWifiController;
  final VoidCallback? onOpenNetworkAndPackCenter;
  final VoidCallback? onOpenCalibrationWizard;
  final bool enableBackgroundAnimation;

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    if (widget.enableBackgroundAnimation) {
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant TitleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enableBackgroundAnimation && !_pulseController.isAnimating) {
      _pulseController.repeat();
    } else if (!widget.enableBackgroundAnimation &&
        _pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  String _tr(String text) {
    return widget.translationService?.translate(text) ?? text;
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.versionInfo;
    final isNative = info?.engineBackend == EngineBackendKind.nativeFfi;
    final backendLabel =
        isNative ? 'Rust Native FFI' : 'Pure Dart Clean-Room Engine';
    final versionLabel = info?.versionDisplay ?? 'CHUNITHM v2.50.0';
    final totalSongs = info?.totalSongs ?? 0;
    final isOnline =
        widget.networkSyncMode == NetworkSyncMode.onlineCustomServer;
    final syncLabel = isOnline
        ? (widget.serverEndpoint != null && widget.serverEndpoint!.isNotEmpty
            ? '在线自定义源 (${widget.serverEndpoint})'
            : '在线自定义源')
        : '100% 离线本地存档';

    return Scaffold(
      backgroundColor: ChuniColors.bgDeep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Dynamic cyberpunk perspective grid & neon aurora backdrop
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, _) {
              return CustomPaint(
                painter: _CyberTitleBackdropPainter(
                  phase: _pulseController.value,
                ),
              );
            },
          ),
          // Optional original stage `.dds` backdrop (gracefully absent when missing)
          DdsStageBackdropOverlay(
            bridge: widget.bridge,
            stageBackdropRelPath: widget.stageBackdropRelPath,
            opacity: 0.28,
            imageKey: const Key('title_stage_dds_image'),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 820;
                return SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 40 : 18,
                    vertical: 16,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, constraints.maxHeight - 32),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Top status badges bar
                        _buildTopStatusBar(
                          backendLabel: backendLabel,
                          isNative: isNative,
                          versionLabel: versionLabel,
                          totalSongs: totalSongs,
                          syncLabel: syncLabel,
                          isOnline: isOnline,
                        ),
                        const SizedBox(height: 24),
                        // Hero glowing emblem
                        _buildHeroEmblem(isWide),
                        const SizedBox(height: 28),
                        // Primary CTA & Menu Grid
                        _buildMenuSection(isWide),
                        const SizedBox(height: 18),
                        // Footer telemetry strip
                        _buildFooterStrip(info),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopStatusBar({
    required String backendLabel,
    required bool isNative,
    required String versionLabel,
    required int totalSongs,
    required String syncLabel,
    required bool isOnline,
  }) {
    final profile = widget.activeProfile;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _StatusBadge(
              key: const Key('title_backend_badge'),
              icon: isNative ? Icons.memory_rounded : Icons.code_rounded,
              label: backendLabel,
              accentColor:
                  isNative ? ChuniColors.limeAccent : ChuniColors.cyanAccent,
            ),
            _StatusBadge(
              key: const Key('title_version_badge'),
              icon: Icons.layers_rounded,
              label: '$versionLabel · ${ChuniFlowUtils.formatCount(totalSongs)} 首',
              accentColor: ChuniColors.goldAccent,
            ),
            _StatusBadge(
              key: const Key('title_sync_badge'),
              icon: isOnline
                  ? Icons.cloud_done_rounded
                  : Icons.offline_pin_rounded,
              label: widget.pendingSyncCount > 0 && !isOnline
                  ? '$syncLabel · 待同步 ${widget.pendingSyncCount}'
                  : syncLabel,
              accentColor: isOnline
                  ? ChuniColors.magentaAccent
                  : ChuniColors.purpleAccent,
            ),
          ],
        ),
        if (profile != null)
          InkWell(
            key: const Key('title_profile_pill'),
            onTap: widget.onOpenProfileSelect,
            borderRadius: BorderRadius.circular(24),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: ChuniColors.bgCard.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: ChuniFlowUtils.colorForRating(profile.totalRating)
                      .withValues(alpha: 0.7),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: ClipOval(
                      child: DdsArtworkImage(
                        bridge: widget.bridge,
                        vfsRelPath: ChuniFlowArtPaths.characterPortraitPath(
                          profile.characterId,
                        ),
                        fallbackPaths: const [
                          ChuniFlowArtPaths.defaultCharacterPortrait,
                        ],
                        imageKey: const Key('title_character_dds_image'),
                        fallbackBuilder: (_) => const Icon(
                          Icons.credit_card_rounded,
                          size: 16,
                          color: ChuniColors.goldAccent,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    profile.displayName,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'RT ${profile.totalRating.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      color: ChuniFlowUtils.colorForRating(profile.totalRating),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHeroEmblem(bool isWide) {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, child) {
        final glow = 0.55 + 0.45 * math.sin(_pulseController.value * math.pi * 2);
        return Center(
          child: Column(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: ChuniColors.cyanAccent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: ChuniColors.cyanAccent.withValues(alpha: 0.6),
                  ),
                ),
                child: const Text(
                  '16-TRACK GROUND SLIDER × 6-ZONE AIR ENGINE',
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 2.0,
                    fontWeight: FontWeight.w700,
                    color: ChuniColors.cyanAccent,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [
                    ChuniColors.cyanAccent,
                    Colors.white,
                    ChuniColors.goldAccent,
                    ChuniColors.magentaAccent,
                  ],
                  stops: [0.0, 0.38, 0.68, 1.0],
                ).createShader(bounds),
                child: Text(
                  'CHUNIMATE',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: isWide ? 68 : 44,
                    fontWeight: FontWeight.w900,
                    letterSpacing: isWide ? 10 : 5,
                    color: Colors.white,
                    shadows: [
                      Shadow(
                        color: ChuniColors.cyanAccent
                            .withValues(alpha: 0.45 + 0.35 * glow),
                        blurRadius: 28,
                      ),
                      Shadow(
                        color: ChuniColors.magentaAccent
                            .withValues(alpha: 0.35 + 0.25 * glow),
                        blurRadius: 42,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _tr('洁净室跨平台音游引擎 · 120FPS 极速同步'),
                style: TextStyle(
                  fontSize: isWide ? 15 : 13,
                  letterSpacing: 1.4,
                  color: Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMenuSection(bool isWide) {
    final secondaryButtons = [
      _SecondaryActionTile(
        key: const Key('btn_profile_select'),
        icon: Icons.badge_rounded,
        title: _tr('虚拟卡档案选择'),
        subtitle: widget.activeProfile != null
            ? '${widget.activeProfile!.displayName} · ${widget.activeProfile!.playMode == PlayMode.freePlayAllSongs ? '自由全曲' : '生涯模式'}'
            : _tr('管理 Aime 20位卡号 / felica.txt'),
        accentColor: ChuniColors.goldAccent,
        onTap: widget.onOpenProfileSelect,
      ),
      _SecondaryActionTile(
        key: const Key('btn_wifi_controller'),
        icon: Icons.wifi_tethering_rounded,
        title: _tr('Wi-Fi 无线触控手台模式'),
        subtitle: _tr('局域网低延迟 32 键 Slider + Air 外设'),
        accentColor: ChuniColors.magentaAccent,
        onTap: widget.onOpenWifiController,
      ),
      _SecondaryActionTile(
        key: const Key('btn_network_pack_center'),
        icon: Icons.dns_rounded,
        title: _tr('网络源与资源包中心'),
        subtitle: _tr('segatools.ini · VFS 分层升级 · .chupack'),
        accentColor: ChuniColors.purpleAccent,
        onTap: widget.onOpenNetworkAndPackCenter,
      ),
      _SecondaryActionTile(
        key: const Key('btn_calibration_wizard'),
        icon: Icons.tune_rounded,
        title: _tr('延迟校准向导'),
        subtitle: _tr('音频偏移与判定窗口毫秒级校准'),
        accentColor: ChuniColors.limeAccent,
        onTap: widget.onOpenCalibrationWizard,
      ),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Hero Start Button
            _PrimaryStartButton(
              key: const Key('btn_enter_song_select'),
              label: _tr('进入选曲'),
              sublabel: _tr('START GAME · 曲库检索 / 练习模式 / 120FPS 判定'),
              onTap: widget.onEnterSongSelect,
            ),
            const SizedBox(height: 16),
            // 2x2 or 1-column secondary action grid
            if (isWide)
              Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: secondaryButtons[0]),
                      const SizedBox(width: 14),
                      Expanded(child: secondaryButtons[1]),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(child: secondaryButtons[2]),
                      const SizedBox(width: 14),
                      Expanded(child: secondaryButtons[3]),
                    ],
                  ),
                ],
              )
            else
              Column(
                children: [
                  for (int i = 0; i < secondaryButtons.length; i++) ...[
                    secondaryButtons[i],
                    if (i < secondaryButtons.length - 1)
                      const SizedBox(height: 10),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterStrip(VfsVersionInfo? info) {
    final layerCount = info?.layers.length ?? 0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.verified_user_outlined,
          size: 14,
          color: Colors.white.withValues(alpha: 0.45),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'Clean-Room Runtime · VFS Layers: $layerCount · OpenGL/Impeller 120Hz Ready',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.48),
            ),
          ),
        ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.accentColor,
  });

  final IconData icon;
  final String label;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: ChuniColors.bgPanel.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accentColor.withValues(alpha: 0.65)),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: 0.16),
            blurRadius: 12,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: accentColor),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryStartButton extends StatelessWidget {
  const _PrimaryStartButton({
    super.key,
    required this.label,
    required this.sublabel,
    required this.onTap,
  });

  final String label;
  final String sublabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              colors: [
                Color(0xFF00B4D8),
                Color(0xFF3A0CA3),
                Color(0xFFB5179E),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(
              color: ChuniColors.cyanAccent.withValues(alpha: 0.9),
              width: 1.6,
            ),
            boxShadow: [
              BoxShadow(
                color: ChuniColors.cyanAccent.withValues(alpha: 0.28),
                blurRadius: 24,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 34,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      sublabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                color: ChuniColors.goldAccent,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SecondaryActionTile extends StatelessWidget {
  const _SecondaryActionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: ChuniColors.bgCard.withValues(alpha: 0.86),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: accentColor.withValues(alpha: 0.45),
              width: 1.2,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accentColor.withValues(alpha: 0.5)),
                ),
                child: Icon(icon, color: accentColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: accentColor.withValues(alpha: 0.8),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CyberTitleBackdropPainter extends CustomPainter {
  _CyberTitleBackdropPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF050814),
          Color(0xFF0D1430),
          Color(0xFF140D2B),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    // Neon horizon glow orbs
    final orb1Center = Offset(
      size.width * (0.22 + 0.06 * math.sin(phase * math.pi * 2)),
      size.height * 0.25,
    );
    final orb2Center = Offset(
      size.width * (0.78 - 0.06 * math.cos(phase * math.pi * 2)),
      size.height * 0.34,
    );

    canvas.drawCircle(
      orb1Center,
      size.shortestSide * 0.38,
      Paint()
        ..shader = RadialGradient(
          colors: [
            ChuniColors.cyanAccent.withValues(alpha: 0.20),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: orb1Center, radius: size.shortestSide * 0.38),
        ),
    );
    canvas.drawCircle(
      orb2Center,
      size.shortestSide * 0.35,
      Paint()
        ..shader = RadialGradient(
          colors: [
            ChuniColors.magentaAccent.withValues(alpha: 0.16),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: orb2Center, radius: size.shortestSide * 0.35),
        ),
    );

    // Perspective highway grid in lower 45%
    final horizonY = size.height * 0.56;
    final gridPaint = Paint()
      ..color = ChuniColors.cyanAccent.withValues(alpha: 0.16)
      ..strokeWidth = 1.0;

    // Horizontal horizon glow line
    canvas.drawLine(
      Offset(0, horizonY),
      Offset(size.width, horizonY),
      Paint()
        ..color = ChuniColors.cyanAccent.withValues(alpha: 0.35)
        ..strokeWidth = 1.6,
    );

    // Perspective vertical lanes
    final vanishX = size.width * 0.5;
    for (int i = -8; i <= 8; i++) {
      final bottomX = vanishX + (i / 8.0) * size.width * 1.15;
      canvas.drawLine(
        Offset(vanishX + i * 16.0, horizonY),
        Offset(bottomX, size.height),
        gridPaint,
      );
    }

    // Animated scrolling horizontal depth lines
    const lineCount = 10;
    for (int i = 0; i < lineCount; i++) {
      final t = ((i / lineCount) + phase) % 1.0;
      final curved = t * t;
      final y = horizonY + curved * (size.height - horizonY);
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = ChuniColors.purpleAccent.withValues(alpha: 0.08 + 0.24 * t)
          ..strokeWidth = 1.0 + 0.8 * t,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CyberTitleBackdropPainter oldDelegate) {
    return oldDelegate.phase != phase;
  }
}
