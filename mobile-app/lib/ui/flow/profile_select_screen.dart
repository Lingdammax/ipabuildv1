import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'flow_models.dart';

/// Multi-profile virtual Aime / FeliCa card manager screen.
///
/// Supports creating new virtual cards with compliant 20-digit Access Codes,
/// displaying & editing `felica.txt` 16-hex-digit IDm, toggling Free Play All Songs
/// vs Career Progression mode, and inspecting Total Rating, Best30/New20 summary,
/// and play count.
class ProfileSelectScreen extends StatefulWidget {
  const ProfileSelectScreen({
    super.key,
    required this.profiles,
    required this.activeProfileId,
    required this.onSelectProfile,
    this.onCreateProfile,
    this.onUpdateProfile,
    this.onDeleteProfile,
    this.onBack,
  });

  final List<PlayerProfile> profiles;
  final String activeProfileId;
  final ValueChanged<PlayerProfile> onSelectProfile;
  final ValueChanged<PlayerProfile>? onCreateProfile;
  final ValueChanged<PlayerProfile>? onUpdateProfile;
  final ValueChanged<String>? onDeleteProfile;
  final VoidCallback? onBack;

  @override
  State<ProfileSelectScreen> createState() => _ProfileSelectScreenState();
}

class _ProfileSelectScreenState extends State<ProfileSelectScreen> {
  final Set<String> _expandedBestIds = {};

  PlayerProfile? get _activeProfile {
    for (final p in widget.profiles) {
      if (p.id == widget.activeProfileId) return p;
    }
    return widget.profiles.isNotEmpty ? widget.profiles.first : null;
  }

  Future<void> _openCreateDialog() async {
    final created = await showDialog<PlayerProfile>(
      context: context,
      builder: (ctx) => _CreateProfileDialog(
        defaultIndex: widget.profiles.length + 1,
      ),
    );
    if (created != null) {
      widget.onCreateProfile?.call(created);
    }
  }

  Future<void> _openEditCardDialog(PlayerProfile profile) async {
    final updated = await showDialog<PlayerProfile>(
      context: context,
      builder: (ctx) => _EditProfileDialog(profile: profile),
    );
    if (updated != null) {
      widget.onUpdateProfile?.call(updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeProfile;
    return Scaffold(
      backgroundColor: ChuniColors.bgDeep,
      appBar: AppBar(
        backgroundColor: ChuniColors.bgPanel,
        leading: widget.onBack != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: widget.onBack,
              )
            : null,
        title: const Row(
          children: [
            Icon(Icons.credit_card_rounded, color: ChuniColors.goldAccent),
            SizedBox(width: 10),
            Text(
              '虚拟卡档案选择',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('btn_create_new_card'),
              onPressed: _openCreateDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('创建新卡'),
            ),
          ),
        ],
      ),
      body: widget.profiles.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.sim_card_alert_outlined,
                    size: 56,
                    color: ChuniColors.cyanAccent,
                  ),
                  const SizedBox(height: 12),
                  const Text('尚未创建虚拟卡档案', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _openCreateDialog,
                    icon: const Icon(Icons.add_card_rounded),
                    label: const Text('立即生成虚拟卡'),
                  ),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (active != null) ...[
                  _buildActiveSummaryBanner(active),
                  const SizedBox(height: 16),
                ],
                for (final profile in widget.profiles) ...[
                  _buildProfileCard(
                    profile,
                    isActive: profile.id == widget.activeProfileId,
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }

  Widget _buildActiveSummaryBanner(PlayerProfile profile) {
    final ratingColor = ChuniFlowUtils.colorForRating(profile.totalRating);
    final b30Avg = _averageRating(profile.best30, 30);
    final n20Avg = _averageRating(profile.new20, 20);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            ChuniColors.bgCard,
            ChuniColors.bgPanel.withValues(alpha: 0.95),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ratingColor.withValues(alpha: 0.7)),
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
              const Text(
                '当前启用档案',
                style: TextStyle(fontSize: 11, color: ChuniColors.cyanAccent),
              ),
              const SizedBox(height: 2),
              Text(
                profile.displayName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${profile.characterName} · ${profile.skillName}',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              _MetricChip(
                label: 'TOTAL RATING',
                value: profile.totalRating.toStringAsFixed(2),
                color: ratingColor,
              ),
              _MetricChip(
                label: 'BEST 30 (${profile.best30.length}/30)',
                value: b30Avg.toStringAsFixed(2),
                color: ChuniColors.cyanAccent,
              ),
              _MetricChip(
                label: 'NEW 20 (${profile.new20.length}/20)',
                value: n20Avg.toStringAsFixed(2),
                color: ChuniColors.magentaAccent,
              ),
              _MetricChip(
                label: '游玩次数',
                value: '${profile.playCount} PC',
                color: ChuniColors.goldAccent,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProfileCard(PlayerProfile profile, {required bool isActive}) {
    final ratingColor = ChuniFlowUtils.colorForRating(profile.totalRating);
    final isExpanded = _expandedBestIds.contains(profile.id);
    final isFreePlay = profile.playMode == PlayMode.freePlayAllSongs;

    return Container(
      key: Key('profile_card_${profile.id}'),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isActive
              ? ChuniColors.cyanAccent
              : ChuniColors.borderGlow.withValues(alpha: 0.7),
          width: isActive ? 2.0 : 1.0,
        ),
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: ChuniColors.cyanAccent.withValues(alpha: 0.18),
                  blurRadius: 16,
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Row: Avatar, Name, Active badge, Actions
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: ratingColor.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: ratingColor),
                  ),
                  child: Icon(
                    ChuniFlowCatalog.characterById(profile.characterId).icon,
                    color: ratingColor,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              profile.displayName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (isActive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: ChuniColors.cyanAccent
                                    .withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: ChuniColors.cyanAccent,
                                ),
                              ),
                              child: const Text(
                                'ACTIVE',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: ChuniColors.cyanAccent,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Rating ${profile.totalRating.toStringAsFixed(2)}  ·  '
                        '游玩 ${profile.playCount} 次  ·  '
                        'B30:${profile.best30.length} / N20:${profile.new20.length}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!isActive)
                  FilledButton.tonal(
                    key: Key('btn_activate_${profile.id}'),
                    onPressed: () => widget.onSelectProfile(profile),
                    child: const Text('使用此卡'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            // Access Code + felica.txt IDm section
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ChuniColors.bgPanel,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: ChuniColors.borderGlow),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.pin_rounded,
                        size: 15,
                        color: ChuniColors.cyanAccent,
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'Access Code:',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          ChuniFlowUtils.formatAccessCode20(
                            profile.accessCode20,
                          ),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(
                        Icons.nfc_rounded,
                        size: 15,
                        color: ChuniColors.goldAccent,
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'felica.txt IDm:',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          profile.felicaIdm.toUpperCase(),
                          key: Key('felica_idm_text_${profile.id}'),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                            color: ChuniColors.goldAccent,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: Key('btn_edit_card_${profile.id}'),
                        onPressed: () => _openEditCardDialog(profile),
                        icon: const Icon(Icons.edit_rounded, size: 15),
                        label: const Text('编辑卡号/IDm'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Play Mode Switcher (Free Play All Songs vs Career Progression)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<PlayMode>(
                  key: Key('play_mode_toggle_${profile.id}'),
                  segments: const [
                    ButtonSegment(
                      value: PlayMode.freePlayAllSongs,
                      label: Text('自由练习全曲目'),
                      icon: Icon(Icons.lock_open_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: PlayMode.careerProgression,
                      label: Text('生涯进度模式'),
                      icon: Icon(Icons.emoji_events_rounded, size: 16),
                    ),
                  ],
                  selected: {profile.playMode},
                  onSelectionChanged: (selected) {
                    final next = profile.copyWith(playMode: selected.first);
                    widget.onUpdateProfile?.call(next);
                  },
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      key: Key('btn_toggle_b30_${profile.id}'),
                      onPressed: () {
                        setState(() {
                          if (isExpanded) {
                            _expandedBestIds.remove(profile.id);
                          } else {
                            _expandedBestIds.add(profile.id);
                          }
                        });
                      },
                      icon: Icon(
                        isExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                      ),
                      label: const Text('B30 / N20 概览'),
                    ),
                    if (widget.onDeleteProfile != null &&
                        widget.profiles.length > 1)
                      IconButton(
                        key: Key('btn_delete_${profile.id}'),
                        tooltip: '删除档案',
                        color: ChuniColors.lateColor,
                        onPressed: () => widget.onDeleteProfile!(profile.id),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                isFreePlay
                    ? '当前模式：全曲库与 ULTIMA / WORLD\'S END 无锁畅玩，支持练习工具。'
                    : '当前模式：遵循 firstLock 与课题解锁流程，体验街机生涯推进。',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.6),
                ),
              ),
            ),
            if (isExpanded) ...[
              const Divider(height: 20),
              _buildRatingPreview(profile),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRatingPreview(PlayerProfile profile) {
    if (profile.best30.isEmpty && profile.new20.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          '暂无 Best30 / New20 成绩记录，游玩任意曲目后将自动计算单曲与综合 Rating。',
          style: TextStyle(
            fontSize: 12,
            color: Colors.white.withValues(alpha: 0.62),
          ),
        ),
      );
    }

    final topB30 = [...profile.best30]
      ..sort((a, b) => b.rating.compareTo(a.rating));
    final topN20 = [...profile.new20]
      ..sort((a, b) => b.rating.compareTo(a.rating));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (topB30.isNotEmpty) ...[
          Text(
            'Best 30 Top (${topB30.length}/30)',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: ChuniColors.cyanAccent,
            ),
          ),
          const SizedBox(height: 6),
          for (final rec in topB30.take(3)) _RatingMiniRow(record: rec),
        ],
        if (topN20.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'New 20 Top (${topN20.length}/20)',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: ChuniColors.magentaAccent,
            ),
          ),
          const SizedBox(height: 6),
          for (final rec in topN20.take(3)) _RatingMiniRow(record: rec),
        ],
      ],
    );
  }

  double _averageRating(List<RatingRecord> records, int maxCount) {
    if (records.isEmpty) return 0.0;
    final sorted = [...records]..sort((a, b) => b.rating.compareTo(a.rating));
    final slice = sorted.take(maxCount).toList();
    final sum = slice.fold<double>(0.0, (acc, r) => acc + r.rating);
    return sum / slice.length;
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ChuniColors.bgPanel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _RatingMiniRow extends StatelessWidget {
  const _RatingMiniRow({required this.record});

  final RatingRecord record;

  @override
  Widget build(BuildContext context) {
    final diff = Difficulty.fromIndex(record.diffIdx);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: ChuniColors.forDifficulty(diff),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              diff.shortLabel,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              record.songTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            ChuniFlowUtils.formatScore(record.bestScore),
            style: const TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: Colors.white70,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            record.rating.toStringAsFixed(2),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: ChuniColors.goldAccent,
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateProfileDialog extends StatefulWidget {
  const _CreateProfileDialog({required this.defaultIndex});

  final int defaultIndex;

  @override
  State<_CreateProfileDialog> createState() => _CreateProfileDialogState();
}

class _CreateProfileDialogState extends State<_CreateProfileDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _accessCtrl;
  late final TextEditingController _felicaCtrl;
  PlayMode _selectedMode = PlayMode.freePlayAllSongs;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: 'PLAYER ${widget.defaultIndex}');
    _accessCtrl = TextEditingController(
      text: ChuniFlowUtils.generateAccessCode20(),
    );
    _felicaCtrl = TextEditingController(
      text: ChuniFlowUtils.generateFelicaIdm(),
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _accessCtrl.dispose();
    _felicaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ChuniColors.bgPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: ChuniColors.cyanAccent),
      ),
      title: const Row(
        children: [
          Icon(Icons.add_card_rounded, color: ChuniColors.cyanAccent),
          SizedBox(width: 10),
          Text('创建新虚拟卡档案'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('create_profile_name_field'),
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '玩家昵称',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('create_profile_access_field'),
                    controller: _accessCtrl,
                    maxLength: 20,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '20位 Access Code',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: const Key('btn_random_access_code'),
                  tooltip: '随机生成 20 位合规卡号',
                  onPressed: () {
                    setState(() {
                      _accessCtrl.text = ChuniFlowUtils.generateAccessCode20();
                      _errorMsg = null;
                    });
                  },
                  icon: const Icon(Icons.casino_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('create_profile_felica_field'),
                    controller: _felicaCtrl,
                    maxLength: 16,
                    decoration: const InputDecoration(
                      labelText: 'felica.txt 16位 HEX IDm',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: const Key('btn_random_felica_idm'),
                  tooltip: '随机生成 16 位十六进制 IDm',
                  onPressed: () {
                    setState(() {
                      _felicaCtrl.text = ChuniFlowUtils.generateFelicaIdm();
                      _errorMsg = null;
                    });
                  },
                  icon: const Icon(Icons.nfc_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<PlayMode>(
              segments: const [
                ButtonSegment(
                  value: PlayMode.freePlayAllSongs,
                  label: Text('自由全曲'),
                  icon: Icon(Icons.lock_open_rounded, size: 16),
                ),
                ButtonSegment(
                  value: PlayMode.careerProgression,
                  label: Text('生涯进度'),
                  icon: Icon(Icons.emoji_events_rounded, size: 16),
                ),
              ],
              selected: {_selectedMode},
              onSelectionChanged: (set) {
                setState(() => _selectedMode = set.first);
              },
            ),
            if (_errorMsg != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMsg!,
                style: const TextStyle(
                  color: ChuniColors.lateColor,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('btn_confirm_create_profile'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            final access = _accessCtrl.text.replaceAll(RegExp(r'\s+'), '');
            final felica = _felicaCtrl.text.trim().toUpperCase();
            if (name.isEmpty) {
              setState(() => _errorMsg = '请输入玩家昵称');
              return;
            }
            if (!ChuniFlowUtils.isValidAccessCode20(access)) {
              setState(
                () => _errorMsg = 'Access Code 需为 20 位数字且不以 3 开头',
              );
              return;
            }
            if (!ChuniFlowUtils.isValidFelicaIdm(felica)) {
              setState(
                () => _errorMsg = 'felica.txt IDm 需为 16 位十六进制字符 (0-9, A-F)',
              );
              return;
            }
            final id = 'card-${DateTime.now().microsecondsSinceEpoch}';
            Navigator.of(context).pop(
              PlayerProfile(
                id: id,
                displayName: name,
                accessCode20: access,
                felicaIdm: felica,
                playMode: _selectedMode,
              ),
            );
          },
          child: const Text('创建并保存'),
        ),
      ],
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({required this.profile});

  final PlayerProfile profile;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _accessCtrl;
  late final TextEditingController _felicaCtrl;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.profile.displayName);
    _accessCtrl = TextEditingController(text: widget.profile.accessCode20);
    _felicaCtrl = TextEditingController(text: widget.profile.felicaIdm);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _accessCtrl.dispose();
    _felicaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ChuniColors.bgPanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: ChuniColors.goldAccent),
      ),
      title: const Row(
        children: [
          Icon(Icons.edit_note_rounded, color: ChuniColors.goldAccent),
          SizedBox(width: 8),
          Text('编辑虚拟卡与 felica.txt'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('edit_profile_name_field'),
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '玩家昵称',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('edit_profile_access_field'),
                    controller: _accessCtrl,
                    maxLength: 20,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '20位 Access Code',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: '随机生成 20 位合规卡号',
                  onPressed: () {
                    setState(() {
                      _accessCtrl.text = ChuniFlowUtils.generateAccessCode20();
                      _errorMsg = null;
                    });
                  },
                  icon: const Icon(Icons.casino_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('edit_felica_idm_field'),
                    controller: _felicaCtrl,
                    maxLength: 16,
                    decoration: const InputDecoration(
                      labelText: 'felica.txt (16位 HEX IDm)',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: '随机生成 IDm',
                  onPressed: () {
                    setState(() {
                      _felicaCtrl.text = ChuniFlowUtils.generateFelicaIdm();
                      _errorMsg = null;
                    });
                  },
                  icon: const Icon(Icons.nfc_rounded),
                ),
              ],
            ),
            if (_errorMsg != null) ...[
              const SizedBox(height: 10),
              Text(
                _errorMsg!,
                style: const TextStyle(
                  color: ChuniColors.lateColor,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('btn_save_edit_profile'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            final access = _accessCtrl.text.replaceAll(RegExp(r'\s+'), '');
            final felica = _felicaCtrl.text.trim().toUpperCase();
            if (name.isEmpty) {
              setState(() => _errorMsg = '玩家昵称不能为空');
              return;
            }
            if (!ChuniFlowUtils.isValidAccessCode20(access)) {
              setState(
                () => _errorMsg = 'Access Code 需为 20 位数字且不以 3 开头',
              );
              return;
            }
            if (!ChuniFlowUtils.isValidFelicaIdm(felica)) {
              setState(
                () => _errorMsg = 'felica.txt IDm 需为 16 位十六进制字符',
              );
              return;
            }
            Navigator.of(context).pop(
              widget.profile.copyWith(
                displayName: name,
                accessCode20: access,
                felicaIdm: felica,
              ),
            );
          },
          child: const Text('保存修改'),
        ),
      ],
    );
  }
}
