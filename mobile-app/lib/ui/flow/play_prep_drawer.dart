import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'dds_artwork_loader.dart';
import 'flow_models.dart';

/// Slide-out drawer / bottom sheet for pre-song play preparation settings.
///
/// Covers character & skill selection, note speed (`1.0 ~ 16.0`), track cover
/// (`0% ~ 65%`), mirror chart, slider height ratio (`20% ~ 48%`), Air input mode,
/// HUD display toggles (Fast/Late ms, decimal constant, SSS+ pace delta),
/// and practice controls (Auto-Play, `0.5x ~ 1.5x` speed rate, A-B loop).
class PlayPrepDrawer extends StatefulWidget {
  const PlayPrepDrawer({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.profile,
    this.onProfileChanged,
    this.song,
    this.selectedDifficulty,
    this.bridge,
    this.onStartPlay,
    this.onClose,
    this.characters = ChuniFlowCatalog.characters,
    this.skills = ChuniFlowCatalog.skills,
  });

  final GameplaySettings settings;
  final ValueChanged<GameplaySettings> onSettingsChanged;
  final PlayerProfile? profile;
  final ValueChanged<PlayerProfile>? onProfileChanged;
  final SongEntry? song;
  final Difficulty? selectedDifficulty;
  final ChuniEngineBridge? bridge;
  final VoidCallback? onStartPlay;
  final VoidCallback? onClose;
  final List<ChuniCharacterCard> characters;
  final List<ChuniSkillPreset> skills;

  /// Presents [PlayPrepDrawer] as a responsive bottom sheet (portrait) or
  /// side-aligned modal sheet (wide landscape / desktop).
  static Future<void> showModal(
    BuildContext context, {
    required GameplaySettings initialSettings,
    required ValueChanged<GameplaySettings> onSettingsChanged,
    PlayerProfile? initialProfile,
    ValueChanged<PlayerProfile>? onProfileChanged,
    SongEntry? song,
    Difficulty? selectedDifficulty,
    ChuniEngineBridge? bridge,
    VoidCallback? onStartPlay,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        GameplaySettings currentSettings = initialSettings;
        PlayerProfile? currentProfile = initialProfile;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return FractionallySizedBox(
              heightFactor: 0.88,
              child: PlayPrepDrawer(
                settings: currentSettings,
                profile: currentProfile,
                song: song,
                selectedDifficulty: selectedDifficulty,
                bridge: bridge,
                onSettingsChanged: (next) {
                  setModalState(() => currentSettings = next);
                  onSettingsChanged(next);
                },
                onProfileChanged: (nextProfile) {
                  setModalState(() => currentProfile = nextProfile);
                  onProfileChanged?.call(nextProfile);
                },
                onStartPlay: () {
                  Navigator.of(ctx).pop();
                  onStartPlay?.call();
                },
                onClose: () => Navigator.of(ctx).pop(),
              ),
            );
          },
        );
      },
    );
  }

  @override
  State<PlayPrepDrawer> createState() => _PlayPrepDrawerState();
}

class _PlayPrepDrawerState extends State<PlayPrepDrawer> {
  void _updateSettings(GameplaySettings next) {
    widget.onSettingsChanged(next);
  }

  void _selectCharacter(ChuniCharacterCard character) {
    final profile = widget.profile;
    if (profile == null) return;
    widget.onProfileChanged?.call(
      profile.copyWith(
        characterId: character.id,
        characterName: character.name,
      ),
    );
  }

  void _selectSkill(ChuniSkillPreset skill) {
    final profile = widget.profile;
    if (profile == null) return;
    widget.onProfileChanged?.call(
      profile.copyWith(
        skillId: skill.id,
        skillName: skill.name,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final activeCharId = widget.profile?.characterId ?? widget.characters.first.id;
    final activeSkillId = widget.profile?.skillId ?? widget.skills.first.id;
    final activeSkill = widget.skills.firstWhere(
      (sk) => sk.id == activeSkillId,
      orElse: () => widget.skills.first,
    );

    return Container(
      decoration: const BoxDecoration(
        color: ChuniColors.bgPanel,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(
          top: BorderSide(color: ChuniColors.cyanAccent, width: 1.5),
        ),
      ),
      child: Column(
        children: [
          // Drag handle + header
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 12, 10),
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.tune_rounded,
                      color: ChuniColors.cyanAccent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '出击准备设置',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (widget.song != null)
                            Text(
                              '${widget.song!.translatedTitle ?? widget.song!.title}'
                              '${widget.selectedDifficulty != null ? ' · ${widget.selectedDifficulty!.displayName}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: ChuniColors.goldAccent,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (widget.onClose != null)
                      IconButton(
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // Scrollable settings body
          Expanded(
            child: ListView(
              key: const Key('prep_drawer_list'),
              padding: const EdgeInsets.all(16),
              children: [
                // 1. Character & Skill section
                const _SectionHeader(
                  icon: Icons.auto_awesome_rounded,
                  title: '角色与技能配置',
                  accent: ChuniColors.goldAccent,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 92,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.characters.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (context, idx) {
                      final c = widget.characters[idx];
                      final selected = c.id == activeCharId;
                      return InkWell(
                        key: Key('prep_char_${c.id}'),
                        onTap: () => _selectCharacter(c),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 140,
                          decoration: BoxDecoration(
                            color: selected
                                ? c.accentColor.withValues(alpha: 0.22)
                                : ChuniColors.bgCard,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? c.accentColor
                                  : ChuniColors.borderGlow,
                              width: selected ? 1.8 : 1.0,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // Optional original character `.dds` portrait backdrop
                              if (widget.bridge != null)
                                Positioned.fill(
                                  child: DdsArtworkImage(
                                    bridge: widget.bridge,
                                    vfsRelPath: c.effectivePortraitRelPath,
                                    fallbackPaths: const [
                                      ChuniFlowArtPaths.defaultCharacterPortrait,
                                    ],
                                    opacity: 0.38,
                                    imageKey: Key('prep_char_dds_${c.id}'),
                                    fallbackBuilder: (_) =>
                                        const SizedBox.shrink(),
                                  ),
                                ),
                              Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          c.icon,
                                          color: c.accentColor,
                                          size: 20,
                                        ),
                                        const Spacer(),
                                        if (selected)
                                          Icon(
                                            Icons.check_circle_rounded,
                                            size: 16,
                                            color: c.accentColor,
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      c.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                      ),
                                    ),
                                    Text(
                                      c.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.white
                                            .withValues(alpha: 0.65),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final sk in widget.skills)
                      ChoiceChip(
                        key: Key('prep_skill_${sk.id}'),
                        selected: sk.id == activeSkillId,
                        avatar: Icon(sk.icon, size: 16, color: sk.accentColor),
                        label: Text(sk.name),
                        selectedColor: sk.accentColor.withValues(alpha: 0.24),
                        side: BorderSide(
                          color: sk.id == activeSkillId
                              ? sk.accentColor
                              : ChuniColors.borderGlow,
                        ),
                        onSelected: (_) => _selectSkill(sk),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: ChuniColors.bgCard,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: activeSkill.accentColor.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        activeSkill.icon,
                        size: 18,
                        color: activeSkill.accentColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${activeSkill.name} [${activeSkill.category}]：${activeSkill.description}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // 2. Lane & Controller settings
                const _SectionHeader(
                  icon: Icons.speed_rounded,
                  title: '轨道流速与手台比例',
                  accent: ChuniColors.cyanAccent,
                ),
                const SizedBox(height: 10),
                _SliderControlCard(
                  label: '音符流速 (Hi-Speed)',
                  valueText: s.noteSpeed.toStringAsFixed(1),
                  accent: ChuniColors.cyanAccent,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('prep_speed_dec'),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          final next = ((s.noteSpeed - 0.1) * 10).round() / 10.0;
                          _updateSettings(s.copyWith(noteSpeed: next));
                        },
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                      ),
                      IconButton(
                        key: const Key('prep_speed_inc'),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          final next = ((s.noteSpeed + 0.1) * 10).round() / 10.0;
                          _updateSettings(s.copyWith(noteSpeed: next));
                        },
                        icon: const Icon(Icons.add_circle_outline, size: 20),
                      ),
                    ],
                  ),
                  slider: Slider(
                    key: const Key('prep_speed_slider'),
                    value: s.noteSpeed.clamp(1.0, 16.0),
                    min: 1.0,
                    max: 16.0,
                    divisions: 150,
                    label: s.noteSpeed.toStringAsFixed(1),
                    onChanged: (val) {
                      final rounded = (val * 10).round() / 10.0;
                      _updateSettings(s.copyWith(noteSpeed: rounded));
                    },
                  ),
                ),
                const SizedBox(height: 10),
                _SliderControlCard(
                  label: 'Track Cover 挡板比例',
                  valueText: '${(s.trackCoverRatio * 100).round()}%',
                  accent: ChuniColors.purpleAccent,
                  slider: Slider(
                    key: const Key('prep_track_cover_slider'),
                    value: s.trackCoverRatio.clamp(0.0, 0.65),
                    min: 0.0,
                    max: 0.65,
                    divisions: 65,
                    label: '${(s.trackCoverRatio * 100).round()}%',
                    onChanged: (val) =>
                        _updateSettings(s.copyWith(trackCoverRatio: val)),
                  ),
                ),
                const SizedBox(height: 10),
                _SliderControlCard(
                  label: 'Slider 触控区高度比例',
                  valueText: '${(s.sliderHeightRatio * 100).round()}%',
                  accent: ChuniColors.goldAccent,
                  slider: Slider(
                    key: const Key('prep_slider_height_slider'),
                    value: s.sliderHeightRatio.clamp(0.20, 0.48),
                    min: 0.20,
                    max: 0.48,
                    divisions: 28,
                    label: '${(s.sliderHeightRatio * 100).round()}%',
                    onChanged: (val) =>
                        _updateSettings(s.copyWith(sliderHeightRatio: val)),
                  ),
                ),
                const SizedBox(height: 10),
                _SwitchTileCard(
                  tileKey: const Key('prep_mirror_switch'),
                  icon: Icons.flip_rounded,
                  title: '镜像谱面 (Mirror)',
                  subtitle: '将 16 轨道左右镜像翻转，适合攻克单手惯用难点',
                  value: s.mirrorChart,
                  onChanged: (v) => _updateSettings(s.copyWith(mirrorChart: v)),
                ),
                const SizedBox(height: 20),

                // 3. Air Mode Selector
                const _SectionHeader(
                  icon: Icons.air_rounded,
                  title: 'Air 感应输入模式',
                  accent: ChuniColors.limeAccent,
                ),
                const SizedBox(height: 10),
                SegmentedButton<AirInputMode>(
                  key: const Key('prep_air_mode_selector'),
                  segments: const [
                    ButtonSegment(
                      value: AirInputMode.topZone,
                      label: Text('上屏红外区'),
                      icon: Icon(Icons.sensors_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: AirInputMode.sliderSwipeUp,
                      label: Text('Slider 原位上划'),
                      icon: Icon(Icons.swipe_up_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: AirInputMode.usbHid,
                      label: Text('USB-HID 外设'),
                      icon: Icon(Icons.usb_rounded, size: 16),
                    ),
                  ],
                  selected: {s.airInputMode},
                  onSelectionChanged: (set) {
                    _updateSettings(s.copyWith(airInputMode: set.first));
                  },
                ),
                const SizedBox(height: 20),

                // 4. Display options
                const _SectionHeader(
                  icon: Icons.visibility_rounded,
                  title: 'HUD 显示选项',
                  accent: ChuniColors.cyanAccent,
                ),
                const SizedBox(height: 10),
                _SwitchTileCard(
                  tileKey: const Key('prep_fast_late_switch'),
                  icon: Icons.timer_outlined,
                  title: 'Fast / Late 实时毫秒',
                  subtitle: '在判定线上实时显示早/晚偏差毫秒值',
                  value: s.showFastLate,
                  onChanged: (v) =>
                      _updateSettings(s.copyWith(showFastLate: v)),
                ),
                const SizedBox(height: 8),
                _SwitchTileCard(
                  tileKey: const Key('prep_decimal_const_switch'),
                  icon: Icons.numbers_rounded,
                  title: '显示小数定数',
                  subtitle: '在曲目与 HUD 中展示精确难度定数 (如 14.8)',
                  value: s.showDecimalConstant,
                  onChanged: (v) =>
                      _updateSettings(s.copyWith(showDecimalConstant: v)),
                ),
                const SizedBox(height: 8),
                _SwitchTileCard(
                  tileKey: const Key('prep_sss_pace_switch'),
                  icon: Icons.trending_up_rounded,
                  title: 'SSS+ 实时分差',
                  subtitle: '实时追踪距离 1,009,000 分的剩余容错空间',
                  value: s.showSssPlusPace,
                  onChanged: (v) =>
                      _updateSettings(s.copyWith(showSssPlusPace: v)),
                ),
                const SizedBox(height: 20),

                // 5. Practice options
                const _SectionHeader(
                  icon: Icons.school_rounded,
                  title: '练习模式选项 (不计入在线榜单)',
                  accent: ChuniColors.magentaAccent,
                ),
                const SizedBox(height: 10),
                _SwitchTileCard(
                  tileKey: const Key('prep_autoplay_switch'),
                  icon: Icons.smart_toy_rounded,
                  title: 'Auto-Play 自动演示',
                  subtitle: '由引擎自动全良演奏谱面，便于读谱与拆解配置',
                  value: s.autoPlay,
                  activeColor: ChuniColors.magentaAccent,
                  onChanged: (v) => _updateSettings(s.copyWith(autoPlay: v)),
                ),
                const SizedBox(height: 10),
                _SliderControlCard(
                  label: '练习变速倍率 (Playback Rate)',
                  valueText: '${s.playbackRate.toStringAsFixed(2)}x',
                  accent: ChuniColors.magentaAccent,
                  slider: Column(
                    children: [
                      Slider(
                        key: const Key('prep_playback_rate_slider'),
                        value: s.playbackRate.clamp(0.5, 1.5),
                        min: 0.5,
                        max: 1.5,
                        divisions: 20,
                        label: '${s.playbackRate.toStringAsFixed(2)}x',
                        onChanged: (val) {
                          final snapped = (val * 20).round() / 20.0;
                          _updateSettings(s.copyWith(playbackRate: snapped));
                        },
                      ),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final preset in const [0.5, 0.75, 1.0, 1.25, 1.5])
                            ChoiceChip(
                              key: Key('prep_rate_preset_$preset'),
                              label: Text('${preset}x'),
                              selected: (s.playbackRate - preset).abs() < 0.01,
                              onSelected: (_) => _updateSettings(
                                s.copyWith(playbackRate: preset),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _SwitchTileCard(
                  tileKey: const Key('prep_ab_loop_switch'),
                  icon: Icons.repeat_rounded,
                  title: 'A-B 循环选段开关',
                  subtitle: s.abLoopEnabled
                      ? '已启用选段复读 (${ChuniFlowUtils.formatTimeMs(s.abStartMs)} ~ ${ChuniFlowUtils.formatTimeMs(s.abEndMs)})'
                      : '开启后可在打歌浮条中一键标记 A/B 点循环练习',
                  value: s.abLoopEnabled,
                  activeColor: ChuniColors.magentaAccent,
                  onChanged: (v) =>
                      _updateSettings(s.copyWith(abLoopEnabled: v)),
                ),
              ],
            ),
          ),
          // Bottom launch CTA bar
          if (widget.onStartPlay != null)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              decoration: const BoxDecoration(
                color: ChuniColors.bgDeep,
                border: Border(
                  top: BorderSide(color: ChuniColors.borderGlow),
                ),
              ),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const Key('prep_btn_start_play'),
                  style: FilledButton.styleFrom(
                    backgroundColor: ChuniColors.cyanAccent,
                    foregroundColor: ChuniColors.bgDeep,
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  onPressed: widget.onStartPlay,
                  icon: const Icon(Icons.play_arrow_rounded, size: 26),
                  label: Text(
                    s.autoPlay ? '启动 Auto-Play 演示' : '立即出击 PLAY',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.accent,
  });

  final IconData icon;
  final String title;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: accent,
          ),
        ),
      ],
    );
  }
}

class _SliderControlCard extends StatelessWidget {
  const _SliderControlCard({
    required this.label,
    required this.valueText,
    required this.accent,
    required this.slider,
    this.trailing,
  });

  final String label;
  final String valueText;
  final Color accent;
  final Widget slider;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                valueText,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: accent,
                  fontFamily: 'monospace',
                ),
              ),
              ?trailing,
            ],
          ),
          slider,
        ],
      ),
    );
  }
}

class _SwitchTileCard extends StatelessWidget {
  const _SwitchTileCard({
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.activeColor = ChuniColors.cyanAccent,
  });

  final Key tileKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ChuniColors.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: value
              ? activeColor.withValues(alpha: 0.65)
              : ChuniColors.borderGlow,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        key: tileKey,
        secondary: Icon(icon, color: value ? activeColor : Colors.white54),
        title: Text(
          title,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            fontSize: 11,
            color: Colors.white.withValues(alpha: 0.65),
          ),
        ),
        activeThumbColor: activeColor,
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}
