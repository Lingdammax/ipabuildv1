import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:chuniport_mobile/core_types/core_types.dart';
import 'dds_artwork_loader.dart';

/// Built-in clean-room character card definition for play preparation & profiles.
class ChuniCharacterCard {
  const ChuniCharacterCard({
    required this.id,
    required this.name,
    required this.title,
    required this.accentColor,
    required this.icon,
    required this.defaultSkillId,
    this.ddsPortraitRelPath,
  });

  final int id;
  final String name;
  final String title;
  final Color accentColor;
  final IconData icon;
  final int defaultSkillId;
  final String? ddsPortraitRelPath;

  String get effectivePortraitRelPath =>
      ddsPortraitRelPath ?? ChuniFlowArtPaths.characterPortraitPath(id);
}

/// Built-in clean-room gameplay skill definition.
class ChuniSkillPreset {
  const ChuniSkillPreset({
    required this.id,
    required this.name,
    required this.category,
    required this.description,
    required this.accentColor,
    required this.icon,
  });

  final int id;
  final String name;
  final String category;
  final String description;
  final Color accentColor;
  final IconData icon;
}

/// Clean-room character and skill catalog.
class ChuniFlowCatalog {
  static const List<ChuniCharacterCard> characters = [
    ChuniCharacterCard(
      id: 1,
      name: 'Penguin',
      title: 'Cyber Mascot',
      accentColor: ChuniColors.cyanAccent,
      icon: Icons.ac_unit_rounded,
      defaultSkillId: 1,
    ),
    ChuniCharacterCard(
      id: 2,
      name: 'Neon Valkyrie',
      title: 'Overdrive Striker',
      accentColor: ChuniColors.magentaAccent,
      icon: Icons.bolt_rounded,
      defaultSkillId: 3,
    ),
    ChuniCharacterCard(
      id: 3,
      name: 'Astral Kitsune',
      title: 'Shrine Sentinel',
      accentColor: ChuniColors.goldAccent,
      icon: Icons.auto_awesome_rounded,
      defaultSkillId: 2,
    ),
    ChuniCharacterCard(
      id: 4,
      name: 'Chrono DJ',
      title: '120FPS Sync Master',
      accentColor: ChuniColors.purpleAccent,
      icon: Icons.graphic_eq_rounded,
      defaultSkillId: 4,
    ),
    ChuniCharacterCard(
      id: 5,
      name: 'Aurora Synth',
      title: 'Air Wave Weaver',
      accentColor: ChuniColors.limeAccent,
      icon: Icons.waves_rounded,
      defaultSkillId: 5,
    ),
  ];

  static const List<ChuniSkillPreset> skills = [
    ChuniSkillPreset(
      id: 1,
      name: 'Gauge Boost +',
      category: 'BOOST',
      description: '提升通关节奏槽增长速率 +25%，适合日常刷曲与稳定过关。',
      accentColor: ChuniColors.cyanAccent,
      icon: Icons.trending_up_rounded,
    ),
    ChuniSkillPreset(
      id: 2,
      name: 'Aegis Guard',
      category: 'GUARD',
      description: '大幅降低 MISS 与 ATTACK 导致的节奏槽扣减，保护高难谱面生存。',
      accentColor: ChuniColors.limeAccent,
      icon: Icons.shield_rounded,
    ),
    ChuniSkillPreset(
      id: 3,
      name: 'Risk & Reward',
      category: 'RISK',
      description: 'JUSTICE CRITICAL 加速充能 +45%，但 MISS 惩罚加倍，追求极限爆发。',
      accentColor: ChuniColors.magentaAccent,
      icon: Icons.local_fire_department_rounded,
    ),
    ChuniSkillPreset(
      id: 4,
      name: 'Combo Surge',
      category: 'COMBO',
      description: '每累计 50 连击额外注入节奏槽能量，长段连打收益显著。',
      accentColor: ChuniColors.goldAccent,
      icon: Icons.flash_on_rounded,
    ),
    ChuniSkillPreset(
      id: 5,
      name: 'Limit Break',
      category: 'EXPERT',
      description: '禁用普通护盾，ALL JUSTICE 推进时触发全轨虹光增幅。',
      accentColor: ChuniColors.purpleAccent,
      icon: Icons.diamond_rounded,
    ),
  ];

  static ChuniCharacterCard characterById(int id) {
    return characters.firstWhere(
      (c) => c.id == id,
      orElse: () => characters.first,
    );
  }

  static ChuniSkillPreset skillById(int id) {
    return skills.firstWhere(
      (s) => s.id == id,
      orElse: () => skills.first,
    );
  }
}

/// Statistical summary of note timing deltas (negative = FAST, positive = LATE).
class TimingStats {
  const TimingStats({
    required this.sampleCount,
    required this.meanMs,
    required this.stdDevMs,
    required this.fastCount,
    required this.lateCount,
    required this.bins,
    required this.minMs,
    required this.maxMs,
    required this.suggestedOffsetDeltaMs,
  });

  final int sampleCount;
  final double meanMs;
  final double stdDevMs;
  final int fastCount;
  final int lateCount;

  /// Histogram bin counts spanning [minMs, maxMs] evenly.
  final List<int> bins;
  final double minMs;
  final double maxMs;

  /// Recommended delta to apply to GameplaySettings.judgeOffsetMs.
  /// If player hits late (mean > 0), subtracting mean moves hits toward 0ms.
  final double suggestedOffsetDeltaMs;

  bool get hasSuggestion => sampleCount >= 5 && meanMs.abs() >= 2.0;

  static TimingStats fromDeltas(
    List<double> deltas, {
    int binCount = 40,
    double minMs = -100.0,
    double maxMs = 100.0,
  }) {
    final bins = List<int>.filled(binCount, 0);
    if (deltas.isEmpty) {
      return TimingStats(
        sampleCount: 0,
        meanMs: 0.0,
        stdDevMs: 0.0,
        fastCount: 0,
        lateCount: 0,
        bins: bins,
        minMs: minMs,
        maxMs: maxMs,
        suggestedOffsetDeltaMs: 0.0,
      );
    }

    double sum = 0.0;
    int fast = 0;
    int late = 0;
    final span = maxMs - minMs;

    for (final d in deltas) {
      sum += d;
      if (d < -16.67) {
        fast++;
      } else if (d > 16.67) {
        late++;
      }
      final clamped = d.clamp(minMs, maxMs);
      final norm = (clamped - minMs) / span;
      final idx = (norm * binCount).floor().clamp(0, binCount - 1);
      bins[idx]++;
    }

    final mean = sum / deltas.length;
    double sqSum = 0.0;
    for (final d in deltas) {
      final diff = d - mean;
      sqSum += diff * diff;
    }
    final stdDev = math.sqrt(sqSum / deltas.length);
    final suggested = (-mean).roundToDouble().clamp(-50.0, 50.0);

    return TimingStats(
      sampleCount: deltas.length,
      meanMs: mean,
      stdDevMs: stdDev,
      fastCount: fast,
      lateCount: late,
      bins: bins,
      minMs: minMs,
      maxMs: maxMs,
      suggestedOffsetDeltaMs: suggested,
    );
  }
}

/// Shared clean-room formatting & validation helpers for UI flow screens.
class ChuniFlowUtils {
  static final RegExp _accessCodeRegex = RegExp(r'^\d{20}$');
  static final RegExp _felicaIdmRegex = RegExp(r'^[0-9A-Fa-f]{16}$');

  /// Generates a compliant 20-digit virtual Access Code (does not begin with '3').
  static String generateAccessCode20([math.Random? rng]) {
    final random = rng ?? math.Random.secure();
    final buf = StringBuffer();
    // Conventional Aime access codes avoid leading '3' (reserved for Banapass).
    final firstDigitOptions = [0, 1, 2, 4, 5, 6, 7, 8, 9];
    buf.write(firstDigitOptions[random.nextInt(firstDigitOptions.length)]);
    for (int i = 1; i < 20; i++) {
      buf.write(random.nextInt(10));
    }
    return buf.toString();
  }

  /// Generates a valid 16-character uppercase hexadecimal FeliCa IDm.
  static String generateFelicaIdm([math.Random? rng]) {
    final random = rng ?? math.Random.secure();
    const hexChars = '0123456789ABCDEF';
    final buf = StringBuffer('012E');
    for (int i = 4; i < 16; i++) {
      buf.write(hexChars[random.nextInt(16)]);
    }
    return buf.toString();
  }

  static bool isValidAccessCode20(String code) {
    final clean = code.replaceAll(RegExp(r'\s+'), '');
    return _accessCodeRegex.hasMatch(clean) && !clean.startsWith('3');
  }

  static bool isValidFelicaIdm(String idm) {
    final clean = idm.trim();
    return _felicaIdmRegex.hasMatch(clean);
  }

  static String formatAccessCode20(String raw) {
    final clean = raw.replaceAll(RegExp(r'\s+'), '');
    if (clean.length != 20) return raw;
    return '${clean.substring(0, 4)} ${clean.substring(4, 8)} '
        '${clean.substring(8, 12)} ${clean.substring(12, 16)} '
        '${clean.substring(16, 20)}';
  }

  /// Formats an integer score into 7-digit arcade grouping (e.g. `1,009,420`).
  static String formatScore(int score) {
    final clamped = score.clamp(0, 1010000);
    final padded = clamped.toString().padLeft(7, '0');
    return '${padded.substring(0, 1)},${padded.substring(1, 4)},${padded.substring(4, 7)}';
  }

  /// Formats large counts with comma grouping (e.g. `1,699`).
  static String formatCount(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final fromRight = s.length - i;
      if (i > 0 && fromRight % 3 == 0) {
        buf.write(',');
      }
      buf.write(s[i]);
    }
    return buf.toString();
  }

  /// Formats milliseconds into `mm:ss.t` for practice timeline display.
  static String formatTimeMs(double ms) {
    final safeMs = math.max(0.0, ms);
    final totalSeconds = safeMs ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    final tenths = ((safeMs % 1000) ~/ 100);
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.$tenths';
  }

  /// Returns an arcade rating tier color based on player Total Rating.
  static Color colorForRating(double rating) {
    if (rating >= 16.0) return ChuniColors.magentaAccent; // Rainbow
    if (rating >= 15.25) return const Color(0xFFFFD700); // Platinum/Gold
    if (rating >= 14.5) return ChuniColors.goldAccent;
    if (rating >= 13.25) return ChuniColors.cyanAccent;
    if (rating >= 12.0) return ChuniColors.purpleAccent;
    if (rating >= 10.0) return ChuniColors.limeAccent;
    return Colors.white70;
  }

  /// Returns gradient colors for a score Rank badge (`SSS+` down to `D`).
  static List<Color> gradientForRank(String rank) {
    switch (rank.toUpperCase()) {
      case 'SSS+':
        return const [
          Color(0xFFFFE57F),
          Color(0xFFFF4081),
          Color(0xFF00E5FF),
          Color(0xFFFFD700),
        ];
      case 'SSS':
        return const [Color(0xFFFFF59D), Color(0xFFFFD54F), Color(0xFFFF9100)];
      case 'SS+':
      case 'SS':
        return const [Color(0xFFFFD54F), Color(0xFFFFAB40)];
      case 'S+':
      case 'S':
        return const [Color(0xFF80D8FF), Color(0xFF00E5FF)];
      case 'AAA':
      case 'AA':
      case 'A':
        return const [Color(0xFFEA80FC), Color(0xFF9C4DFF)];
      case 'BBB':
      case 'BB':
      case 'B':
        return const [Color(0xFF69F0AE), Color(0xFF00BFA5)];
      default:
        return const [Color(0xFF90A4AE), Color(0xFF546E7A)];
    }
  }
}
