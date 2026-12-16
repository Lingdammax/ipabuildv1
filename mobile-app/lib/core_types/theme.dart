import 'package:flutter/material.dart';
import 'models.dart';

/// CHUNITHM X-VERSE (v2.50 / Mate) Daylight Arcade Palette.
///
/// Replaces all legacy cyber-dark defaults with the authentic sunlit
/// arcade daylight theme (`#FFFDF2` cream sky, `#FFE100` X-VERSE yellow,
/// `#00C8FF` electric cyan, `#1A2233` crisp navy ink).
class ChuniColors {
  // Daylight X-VERSE surface tokens (zero cyber-dark backgrounds)
  static const bgDeep = Color(0xFFFFFDF2);
  static const bgPanel = Color(0xFFF3F8FF);
  static const bgCard = Color(0xFFFFFFFF);
  static const borderGlow = Color(0xFF00C8FF);

  // Explicit X-VERSE semantic palette aliases
  static const xverseCream = Color(0xFFFFFDF2);
  static const xverseSky = Color(0xFFE6F4FF);
  static const xverseYellow = Color(0xFFFFE100);
  static const xverseCyan = Color(0xFF00C8FF);
  static const xverseInk = Color(0xFF1A2233);
  static const xverseInkMuted = Color(0xFF475569);

  static const cyanAccent = Color(0xFF00C8FF);
  static const goldAccent = Color(0xFFFFE100);
  static const magentaAccent = Color(0xFFFF2E93);
  static const purpleAccent = Color(0xFF8B5CF6);
  static const limeAccent = Color(0xFF22C55E);

  static const noteTap = Color(0xFFFF4D6D);
  static const noteExTap = Color(0xFFFFD700);
  static const noteHold = Color(0xFFFF9F1C);
  static const noteSlide = Color(0xFF00B4D8);
  static const noteFlick = Color(0xFF80ED99);
  static const noteAirUp = Color(0xFF39FF14);
  static const noteAirDown = Color(0xFFFF2A85);
  static const noteAirAction = Color(0xFFB5179E);
  static const noteDamage = Color(0xFF3A445C);

  static const judgeJCrit = Color(0xFFFFE57F);
  static const judgeJustice = Color(0xFFFF9100);
  static const judgeAttack = Color(0xFF40C4FF);
  static const judgeMiss = Color(0xFF9E9E9E);

  static const fastColor = Color(0xFF00B8FF);
  static const lateColor = Color(0xFFFF4081);

  static Color forDifficulty(Difficulty diff) => Color(diff.colorValue);

  static Color forJudge(JudgeKind kind) {
    switch (kind) {
      case JudgeKind.justiceCritical:
        return judgeJCrit;
      case JudgeKind.justice:
        return judgeJustice;
      case JudgeKind.attack:
        return judgeAttack;
      case JudgeKind.miss:
        return judgeMiss;
    }
  }
}

/// Localization delegates (including Material delegate for legacy Practice HUD
/// tooltips/chips) so `WidgetsApp` in `lib/main.dart` needs zero Material import.
List<LocalizationsDelegate<dynamic>> chuniLocalizationsDelegates() {
  return const <LocalizationsDelegate<dynamic>>[
    DefaultMaterialLocalizations.delegate,
    DefaultWidgetsLocalizations.delegate,
  ];
}

/// Builds the bright CHUNITHM X-VERSE daylight theme for legacy Material test
/// harnesses (Screens 1–7 themselves run on pure `package:flutter/widgets.dart`).
ThemeData buildChuniTheme() {
  return ThemeData(
    brightness: Brightness.light,
    scaffoldBackgroundColor: ChuniColors.bgDeep,
    colorScheme: const ColorScheme.light(
      primary: ChuniColors.xverseCyan,
      secondary: ChuniColors.xverseYellow,
      tertiary: ChuniColors.magentaAccent,
      surface: ChuniColors.bgPanel,
      onPrimary: ChuniColors.xverseInk,
      onSecondary: ChuniColors.xverseInk,
      onSurface: ChuniColors.xverseInk,
    ),
    cardColor: ChuniColors.bgCard,
    dividerColor: ChuniColors.borderGlow,
    fontFamilyFallback: const [
      'Microsoft YaHei',
      'PingFang SC',
      'Noto Sans CJK SC',
      'sans-serif',
    ],
    useMaterial3: true,
  );
}
