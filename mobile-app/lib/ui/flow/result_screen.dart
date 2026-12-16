import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'dds_artwork_loader.dart';
import 'flow_models.dart';

/// Arcade-grade Result Screen shown after finishing a chart.
///
/// Includes:
/// - 7-digit final score + giant Rank badge (`SSS+` gold-rainbow down to `D`)
/// - `FULL COMBO` / `ALL JUSTICE` honor ribbons
/// - Detailed `JUSTICE CRITICAL` / `JUSTICE` / `ATTACK` / `MISS` breakdown & Max Combo
/// - Fast/Late `-100ms .. +100ms` timing distribution histogram (`CustomPainter`)
///   with Mean / StdDev & one-tap judge offset adjustment suggestion
/// - Best30 / New20 Rating panel (single-song Rating, NEW RECORD indicator,
///   collapsible full Best30 + New20 lists)
/// - Offline sync status label + Retry / Return to Song Select actions
class ResultScreen extends StatefulWidget {
  const ResultScreen({
    super.key,
    required this.result,
    this.profile,
    this.best30,
    this.new20,
    this.initiallyExpandedRatingList = false,
    this.previousBestScore,
    this.previousBestRating,
    this.currentJudgeOffsetMs = 0.0,
    this.networkSyncMode = NetworkSyncMode.offlineLocalOnly,
    this.bridge,
    this.stageBackdropRelPath = ChuniFlowArtPaths.defaultStageBackdrop,
    this.onApplyJudgeOffsetSuggestion,
    this.onSyncNow,
    this.onRetry,
    this.onReturnToSelect,
  });

  final PlayResult result;
  final PlayerProfile? profile;
  final List<RatingRecord>? best30;
  final List<RatingRecord>? new20;
  final bool initiallyExpandedRatingList;
  final int? previousBestScore;
  final double? previousBestRating;
  final double currentJudgeOffsetMs;
  final NetworkSyncMode networkSyncMode;
  final ChuniEngineBridge? bridge;
  final String stageBackdropRelPath;

  /// Invoked with the suggested new `judgeOffsetMs` when the user taps the
  /// one-tap latency adjustment recommendation button.
  final ValueChanged<double>? onApplyJudgeOffsetSuggestion;
  final VoidCallback? onSyncNow;
  final VoidCallback? onRetry;
  final VoidCallback? onReturnToSelect;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  late bool _ratingListExpanded;
  int _selectedRatingTab = 0; // 0 = Best30, 1 = New20
  bool _offsetApplied = false;

  @override
  void initState() {
    super.initState();
    _ratingListExpanded = widget.initiallyExpandedRatingList;
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final diff = Difficulty.fromIndex(r.diffIdx);
    final stats = TimingStats.fromDeltas(r.deltaHistoryMs);
    final isNewRecord = !r.practiceMode &&
        (widget.previousBestScore == null ||
            r.score > widget.previousBestScore!);
    final scoreDiff = widget.previousBestScore != null
        ? r.score - widget.previousBestScore!
        : null;

    final b30List = widget.best30 ?? widget.profile?.best30 ?? const [];
    final n20List = widget.new20 ?? widget.profile?.new20 ?? const [];
    final totalRating = widget.profile?.totalRating ??
        ChuniRatingMath.calculateTotalRating(b30List, n20List);

    return Scaffold(
      backgroundColor: ChuniColors.bgDeep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          DdsStageBackdropOverlay(
            bridge: widget.bridge,
            stageBackdropRelPath: widget.stageBackdropRelPath,
            opacity: 0.22,
            imageKey: const Key('result_stage_dds_image'),
          ),
          SafeArea(
            child: Column(
              children: [
                // Top song & sync banner
                _buildHeaderBanner(r, diff),
                // Main scrollable result content
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 860;
                      return SingleChildScrollView(
                        padding: EdgeInsets.symmetric(
                          horizontal: isWide ? 28 : 14,
                          vertical: 14,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Hero Score + Rank + Honor Badges
                            _buildHeroScoreCard(r, isNewRecord, scoreDiff, isWide),
                            const SizedBox(height: 14),
                            if (isWide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: _buildJudgeBreakdownCard(r),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    flex: 6,
                                    child: _buildHistogramCard(stats),
                                  ),
                                ],
                              )
                            else ...[
                              _buildJudgeBreakdownCard(r),
                              const SizedBox(height: 14),
                              _buildHistogramCard(stats),
                            ],
                            const SizedBox(height: 14),
                            // Best30 / New20 Rating Panel
                            _buildRatingPanel(
                              result: r,
                              isNewRecord: isNewRecord,
                              totalRating: totalRating,
                              best30: b30List,
                              new20: n20List,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                // Sticky bottom action bar
                _buildBottomActionBar(r),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBanner(PlayResult r, Difficulty diff) {
    final diffColor = ChuniColors.forDifficulty(diff);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: ChuniColors.bgPanel,
        border: Border(bottom: BorderSide(color: ChuniColors.borderGlow)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: diffColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${diff.displayName} ${r.constant.toStringAsFixed(1)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  r.songTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          _buildSyncStatusChip(r),
        ],
      ),
    );
  }

  Widget _buildSyncStatusChip(PlayResult r) {
    if (r.practiceMode) {
      return _PillTag(
        key: const Key('result_sync_status'),
        icon: Icons.school_rounded,
        label: '练习模式 · 不计入上传',
        color: ChuniColors.magentaAccent,
      );
    }
    if (r.syncedOnline) {
      return _PillTag(
        key: const Key('result_sync_status'),
        icon: Icons.cloud_done_rounded,
        label: '成绩已同步至在线源',
        color: ChuniColors.limeAccent,
      );
    }
    final isOfflineMode =
        widget.networkSyncMode == NetworkSyncMode.offlineLocalOnly;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PillTag(
          key: const Key('result_sync_status'),
          icon: isOfflineMode
              ? Icons.offline_pin_rounded
              : Icons.cloud_upload_outlined,
          label: isOfflineMode ? '本地离线存档 · 待补传' : '等待上传至在线源',
          color: ChuniColors.goldAccent,
        ),
        if (!isOfflineMode && widget.onSyncNow != null) ...[
          const SizedBox(width: 6),
          TextButton(
            key: const Key('result_btn_sync_now'),
            onPressed: widget.onSyncNow,
            child: const Text('立即补传'),
          ),
        ],
      ],
    );
  }

  Widget _buildHeroScoreCard(
    PlayResult r,
    bool isNewRecord,
    int? scoreDiff,
    bool isWide,
  ) {
    final rankColors = ChuniFlowUtils.gradientForRank(r.rank);
    final characterId = widget.profile?.characterId ?? 1;
    final characterCard = ChuniFlowCatalog.characterById(characterId);
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF131D38), Color(0xFF0E1428), Color(0xFF1A1033)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: rankColors.first.withValues(alpha: 0.7),
          width: 1.6,
        ),
        boxShadow: [
          BoxShadow(
            color: rankColors.first.withValues(alpha: 0.16),
            blurRadius: 24,
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Optional subtle character `.dds` portrait accent on right edge
          if (widget.bridge != null)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: isWide ? 220 : 120,
              child: IgnorePointer(
                child: DdsArtworkImage(
                  bridge: widget.bridge,
                  vfsRelPath: characterCard.effectivePortraitRelPath,
                  fallbackPaths: const [
                    ChuniFlowArtPaths.defaultCharacterPortrait,
                  ],
                  opacity: 0.28,
                  imageKey: const Key('result_character_dds_image'),
                  fallbackBuilder: (_) => const SizedBox.shrink(),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(isWide ? 24 : 16),
            child: Wrap(
              spacing: 24,
              runSpacing: 16,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
          // Giant Rank Badge
          Container(
            key: const Key('result_rank_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: rankColors,
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: rankColors.first.withValues(alpha: 0.45),
                  blurRadius: 20,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'RANK',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.0,
                    color: Colors.black87,
                  ),
                ),
                Text(
                  r.rank,
                  style: TextStyle(
                    fontSize: isWide ? 48 : 38,
                    fontWeight: FontWeight.w900,
                    height: 1.05,
                    color: const Color(0xFF0B0E1A),
                  ),
                ),
              ],
            ),
          ),

          // 7-digit Score + Honor badges
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'FINAL SCORE',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.8,
                      fontWeight: FontWeight.w800,
                      color: ChuniColors.cyanAccent,
                    ),
                  ),
                  if (isNewRecord) ...[
                    const SizedBox(width: 10),
                    Container(
                      key: const Key('result_new_record_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            ChuniColors.goldAccent,
                            ChuniColors.magentaAccent,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'NEW RECORD!',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                ChuniFlowUtils.formatScore(r.score),
                key: const Key('result_final_score'),
                style: TextStyle(
                  fontSize: isWide ? 52 : 38,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                  letterSpacing: 1.5,
                  color: Colors.white,
                ),
              ),
              if (scoreDiff != null)
                Text(
                  scoreDiff >= 0
                      ? '+${ChuniFlowUtils.formatCount(scoreDiff)} vs PB'
                      : '${ChuniFlowUtils.formatCount(scoreDiff)} vs PB',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scoreDiff >= 0
                        ? ChuniColors.limeAccent
                        : ChuniColors.lateColor,
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (r.isAllJustice)
                    const _HonorRibbon(
                      key: Key('result_all_justice_badge'),
                      label: 'ALL JUSTICE',
                      colors: [
                        ChuniColors.goldAccent,
                        ChuniColors.magentaAccent,
                        ChuniColors.cyanAccent,
                      ],
                    ),
                  if (r.isFullCombo)
                    const _HonorRibbon(
                      key: Key('result_full_combo_badge'),
                      label: 'FULL COMBO',
                      colors: [ChuniColors.cyanAccent, ChuniColors.limeAccent],
                    ),
                  if (!r.isFullCombo && !r.isAllJustice)
                    _HonorRibbon(
                      label: r.score >= 800000 ? 'TRACK CLEAR' : 'TRY AGAIN',
                      colors: const [Color(0xFF455A64), Color(0xFF263238)],
                      darkText: false,
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
          ),
        ],
      ),
    );
  }

  Widget _buildJudgeBreakdownCard(PlayResult r) {
    final total = math.max(1, r.totalNotes);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.bar_chart_rounded,
                    size: 18,
                    color: ChuniColors.goldAccent,
                  ),
                  SizedBox(width: 8),
                  Text(
                    '判定详情 (JUDGEMENT)',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              Container(
                key: const Key('result_max_combo'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: ChuniColors.bgPanel,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: ChuniColors.cyanAccent.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  'MAX COMBO ${r.maxCombo} / ${r.totalNotes}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: ChuniColors.cyanAccent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _JudgeRow(
            rowKey: const Key('result_jcrit_count'),
            label: 'JUSTICE CRITICAL',
            count: r.justiceCritical,
            ratio: r.justiceCritical / total,
            color: ChuniColors.judgeJCrit,
          ),
          _JudgeRow(
            rowKey: const Key('result_justice_count'),
            label: 'JUSTICE',
            count: r.justice,
            ratio: r.justice / total,
            color: ChuniColors.judgeJustice,
          ),
          _JudgeRow(
            rowKey: const Key('result_attack_count'),
            label: 'ATTACK',
            count: r.attack,
            ratio: r.attack / total,
            color: ChuniColors.judgeAttack,
          ),
          _JudgeRow(
            rowKey: const Key('result_miss_count'),
            label: 'MISS',
            count: r.miss,
            ratio: r.miss / total,
            color: ChuniColors.judgeMiss,
          ),
          const Divider(height: 18),
          Row(
            children: [
              Expanded(
                child: _FastLateStatBox(
                  label: 'FAST',
                  count: r.fastCount,
                  color: ChuniColors.fastColor,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _FastLateStatBox(
                  label: 'LATE',
                  count: r.lateCount,
                  color: ChuniColors.lateColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistogramCard(TimingStats stats) {
    final suggestedNewOffset =
        (widget.currentJudgeOffsetMs + stats.suggestedOffsetDeltaMs)
            .clamp(-200.0, 200.0);
    final biasText = stats.sampleCount == 0
        ? '暂无打击偏差样本'
        : stats.meanMs.abs() < 2.0
            ? '判定居中极佳 (${stats.meanMs >= 0 ? '+' : ''}${stats.meanMs.toStringAsFixed(1)}ms)，无需微调'
            : '${stats.meanMs > 0 ? '整体偏慢 (LATE)' : '整体偏快 (FAST)'} '
                '${stats.meanMs >= 0 ? '+' : ''}${stats.meanMs.toStringAsFixed(1)}ms，'
                '建议判定延迟 ${stats.suggestedOffsetDeltaMs >= 0 ? '+' : ''}${stats.suggestedOffsetDeltaMs.toStringAsFixed(0)}ms';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.equalizer_rounded,
                size: 18,
                color: ChuniColors.cyanAccent,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Fast / Late 偏差分布直方图 (-100ms .. +100ms)',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 148,
            child: TimingDistributionHistogram(
              key: const Key('result_timing_histogram'),
              stats: stats,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _StatBadge(
                key: const Key('result_mean_ms'),
                label: '均值 Mean',
                value:
                    '${stats.meanMs >= 0 ? '+' : ''}${stats.meanMs.toStringAsFixed(1)} ms',
                color: stats.meanMs > 2.0
                    ? ChuniColors.lateColor
                    : (stats.meanMs < -2.0
                        ? ChuniColors.fastColor
                        : ChuniColors.limeAccent),
              ),
              _StatBadge(
                key: const Key('result_stddev_ms'),
                label: '标准差 StdDev',
                value: '±${stats.stdDevMs.toStringAsFixed(1)} ms',
                color: ChuniColors.cyanAccent,
              ),
              _StatBadge(
                label: '样本数',
                value: '${stats.sampleCount}',
                color: Colors.white70,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: ChuniColors.bgPanel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: stats.hasSuggestion
                    ? ChuniColors.goldAccent.withValues(alpha: 0.6)
                    : ChuniColors.borderGlow,
              ),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_fix_high_rounded,
                      size: 18,
                      color: stats.hasSuggestion
                          ? ChuniColors.goldAccent
                          : ChuniColors.limeAccent,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        biasText,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
                if (stats.hasSuggestion &&
                    widget.onApplyJudgeOffsetSuggestion != null)
                  FilledButton.tonal(
                    key: const Key('result_btn_apply_offset'),
                    onPressed: _offsetApplied
                        ? null
                        : () {
                            setState(() => _offsetApplied = true);
                            widget.onApplyJudgeOffsetSuggestion!(
                              suggestedNewOffset,
                            );
                          },
                    child: Text(
                      _offsetApplied
                          ? '已应用 (${suggestedNewOffset.toStringAsFixed(0)}ms)'
                          : '一键微调至 ${suggestedNewOffset.toStringAsFixed(0)}ms',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRatingPanel({
    required PlayResult result,
    required bool isNewRecord,
    required double totalRating,
    required List<RatingRecord> best30,
    required List<RatingRecord> new20,
  }) {
    final prevRating = widget.previousBestRating;
    final ratingDelta =
        prevRating != null ? result.singleRating - prevRating : null;
    final totalColor = ChuniFlowUtils.colorForRating(totalRating);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ChuniColors.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.workspace_premium_rounded,
                    color: ChuniColors.goldAccent,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'Best30 / New20 Rating 面板',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  _StatBadge(
                    key: const Key('result_single_rating'),
                    label: '本曲单曲 Rating',
                    value: result.singleRating.toStringAsFixed(2),
                    color: ChuniColors.goldAccent,
                  ),
                  if (ratingDelta != null && isNewRecord)
                    _StatBadge(
                      label: '单曲提升',
                      value:
                          '${ratingDelta >= 0 ? '+' : ''}${ratingDelta.toStringAsFixed(2)}',
                      color: ChuniColors.limeAccent,
                    ),
                  _StatBadge(
                    label: '综合 Rating',
                    value: totalRating.toStringAsFixed(2),
                    color: totalColor,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          InkWell(
            key: const Key('result_toggle_rating_list'),
            onTap: () =>
                setState(() => _ratingListExpanded = !_ratingListExpanded),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: ChuniColors.bgPanel,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ChuniColors.borderGlow),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.format_list_numbered_rounded,
                    size: 18,
                    color: ChuniColors.cyanAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '展开完整 Best30 (${best30.length}) + New20 (${new20.length}) 列表',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    _ratingListExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                ],
              ),
            ),
          ),
          if (_ratingListExpanded) ...[
            const SizedBox(height: 12),
            SegmentedButton<int>(
              key: const Key('result_rating_tab_switch'),
              segments: [
                ButtonSegment(
                  value: 0,
                  label: Text('Best 30 (${best30.length})'),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('New 20 (${new20.length})'),
                ),
              ],
              selected: {_selectedRatingTab},
              onSelectionChanged: (s) =>
                  setState(() => _selectedRatingTab = s.first),
            ),
            const SizedBox(height: 10),
            _buildRatingRecordTable(
              _selectedRatingTab == 0 ? best30 : new20,
              limit: _selectedRatingTab == 0 ? 30 : 20,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRatingRecordTable(List<RatingRecord> list, {required int limit}) {
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          '当前分榜暂无记录。',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
        ),
      );
    }
    final sorted = [...list]..sort((a, b) => b.rating.compareTo(a.rating));
    final items = sorted.take(limit).toList();
    return Column(
      children: [
        for (int i = 0; i < items.length; i++)
          _RatingTableRow(index: i + 1, record: items[i]),
      ],
    );
  }

  Widget _buildBottomActionBar(PlayResult r) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      decoration: const BoxDecoration(
        color: ChuniColors.bgPanel,
        border: Border(top: BorderSide(color: ChuniColors.borderGlow)),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('result_btn_retry'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                side: const BorderSide(color: ChuniColors.goldAccent),
                foregroundColor: ChuniColors.goldAccent,
              ),
              onPressed: widget.onRetry,
              icon: const Icon(Icons.replay_rounded),
              label: const Text(
                '重试本曲',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              key: const Key('result_btn_return_select'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                backgroundColor: ChuniColors.cyanAccent,
                foregroundColor: ChuniColors.bgDeep,
              ),
              onPressed: widget.onReturnToSelect,
              icon: const Icon(Icons.library_music_rounded),
              label: const Text(
                '返回选曲',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// CustomPainter widget drawing the `-100ms .. +100ms` Fast/Late histogram.
class TimingDistributionHistogram extends StatelessWidget {
  const TimingDistributionHistogram({
    super.key,
    required this.stats,
  });

  final TimingStats stats;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ChuniColors.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ChuniColors.borderGlow),
      ),
      child: CustomPaint(
        painter: _TimingHistogramPainter(stats: stats),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _TimingHistogramPainter extends CustomPainter {
  _TimingHistogramPainter({required this.stats});

  final TimingStats stats;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 14.0;
    const rightPad = 14.0;
    const topPad = 18.0;
    const bottomPad = 24.0;

    final chartRect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(10.0, size.width - leftPad - rightPad),
      math.max(10.0, size.height - topPad - bottomPad),
    );

    final span = stats.maxMs - stats.minMs;
    double xForMs(double ms) {
      final t = ((ms - stats.minMs) / span).clamp(0.0, 1.0);
      return chartRect.left + t * chartRect.width;
    }

    // Background judge window bands: Justice (±66ms) and J-Crit (±33ms)
    final jBand = Rect.fromLTRB(
      xForMs(-66.0),
      chartRect.top,
      xForMs(66.0),
      chartRect.bottom,
    );
    canvas.drawRect(
      jBand,
      Paint()..color = ChuniColors.judgeJustice.withValues(alpha: 0.08),
    );

    final jcBand = Rect.fromLTRB(
      xForMs(-33.0),
      chartRect.top,
      xForMs(33.0),
      chartRect.bottom,
    );
    canvas.drawRect(
      jcBand,
      Paint()..color = ChuniColors.judgeJCrit.withValues(alpha: 0.12),
    );

    // Horizontal baseline & mid gridline
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(chartRect.left, chartRect.bottom),
      Offset(chartRect.right, chartRect.bottom),
      gridPaint,
    );
    canvas.drawLine(
      Offset(chartRect.left, chartRect.top + chartRect.height * 0.5),
      Offset(chartRect.right, chartRect.top + chartRect.height * 0.5),
      gridPaint,
    );

    // Center 0ms vertical line
    final centerX = xForMs(0.0);
    canvas.drawLine(
      Offset(centerX, chartRect.top),
      Offset(centerX, chartRect.bottom),
      Paint()
        ..color = ChuniColors.goldAccent.withValues(alpha: 0.85)
        ..strokeWidth = 1.5,
    );

    // Draw histogram bars
    final bins = stats.bins;
    int maxCount = 0;
    for (final c in bins) {
      if (c > maxCount) maxCount = c;
    }

    if (maxCount > 0 && bins.isNotEmpty) {
      final barWidth = chartRect.width / bins.length;
      for (int i = 0; i < bins.length; i++) {
        final count = bins[i];
        if (count <= 0) continue;
        final ratio = count / maxCount;
        final barHeight = math.max(3.0, ratio * (chartRect.height - 6.0));
        final binCenterMs =
            stats.minMs + ((i + 0.5) / bins.length) * span;

        final Color barColor;
        if (binCenterMs.abs() <= 16.67) {
          barColor = ChuniColors.judgeJCrit;
        } else if (binCenterMs < 0) {
          barColor = ChuniColors.fastColor;
        } else {
          barColor = ChuniColors.lateColor;
        }

        final rect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            chartRect.left + i * barWidth + 0.8,
            chartRect.bottom - barHeight,
            math.max(1.5, barWidth - 1.6),
            barHeight,
          ),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        );
        canvas.drawRRect(rect, Paint()..color = barColor);
      }

      // Draw mean indicator marker line
      final meanX = xForMs(stats.meanMs);
      canvas.drawLine(
        Offset(meanX, chartRect.top),
        Offset(meanX, chartRect.bottom),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.85)
          ..strokeWidth = 1.6,
      );
    }

    // Axis ticks & labels
    final labels = <double, String>{
      -100: '-100ms',
      -50: '-50',
      0: '0ms',
      50: '+50',
      100: '+100ms',
    };
    for (final entry in labels.entries) {
      final tx = xForMs(entry.key);
      final tp = TextPainter(
        text: TextSpan(
          text: entry.value,
          style: TextStyle(
            fontSize: 9,
            color: entry.key == 0
                ? ChuniColors.goldAccent
                : Colors.white.withValues(alpha: 0.65),
            fontWeight: entry.key == 0 ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (tx - tp.width / 2).clamp(2.0, size.width - tp.width - 2.0);
      tp.paint(canvas, Offset(dx, chartRect.bottom + 5));
    }

    // FAST / LATE top corner legends
    _paintCornerLabel(
      canvas,
      '◀ FAST',
      Offset(chartRect.left + 2, 3),
      ChuniColors.fastColor,
    );
    _paintCornerLabel(
      canvas,
      'LATE ▶',
      Offset(chartRect.right - 42, 3),
      ChuniColors.lateColor,
    );
  }

  void _paintCornerLabel(
    Canvas canvas,
    String text,
    Offset offset,
    Color color,
  ) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _TimingHistogramPainter oldDelegate) {
    return oldDelegate.stats != stats;
  }
}

class _HonorRibbon extends StatelessWidget {
  const _HonorRibbon({
    super.key,
    required this.label,
    required this.colors,
    this.darkText = true,
  });

  final String label;
  final List<Color> colors;
  final bool darkText;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: colors),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.4,
          color: darkText ? const Color(0xFF0A0D18) : Colors.white,
        ),
      ),
    );
  }
}

class _PillTag extends StatelessWidget {
  const _PillTag({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.65)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _JudgeRow extends StatelessWidget {
  const _JudgeRow({
    required this.rowKey,
    required this.label,
    required this.count,
    required this.ratio,
    required this.color,
  });

  final Key rowKey;
  final String label;
  final int count;
  final double ratio;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              Text(
                '$count',
                key: rowKey,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 48,
                child: Text(
                  '${(ratio * 100).toStringAsFixed(1)}%',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: ChuniColors.bgPanel,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _FastLateStatBox extends StatelessWidget {
  const _FastLateStatBox({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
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
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _StatBadge extends StatelessWidget {
  const _StatBadge({
    super.key,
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: ChuniColors.bgPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: color,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _RatingTableRow extends StatelessWidget {
  const _RatingTableRow({
    required this.index,
    required this.record,
  });

  final int index;
  final RatingRecord record;

  @override
  Widget build(BuildContext context) {
    final diff = Difficulty.fromIndex(record.diffIdx);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: ChuniColors.bgPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ChuniColors.borderGlow.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '#$index',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: ChuniColors.cyanAccent,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: ChuniColors.forDifficulty(diff),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              '${diff.shortLabel} ${record.constant.toStringAsFixed(1)}',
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
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          if (record.isAllJustice)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Text(
                'AJ',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: ChuniColors.goldAccent,
                ),
              ),
            )
          else if (record.isFullCombo)
            const Padding(
              padding: EdgeInsets.only(right: 6),
              child: Text(
                'FC',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: ChuniColors.cyanAccent,
                ),
              ),
            ),
          Text(
            ChuniFlowUtils.formatScore(record.bestScore),
            style: const TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: Colors.white70,
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 44,
            child: Text(
              record.rating.toStringAsFixed(2),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: ChuniColors.goldAccent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
