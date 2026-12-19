import 'dart:collection';
import 'dart:math' as math;

import '../core_types/interfaces.dart';
import '../core_types/models.dart';

/// Milliseconds to 60Hz float frames (`chusanApp.exe` `0x018a22f8 = 0.06f`).
const double kMsToFrame60 = 0.06;

/// 60Hz float frames to milliseconds (`chusanApp.exe` `0x0190f224 = 16.666667ms`).
const double kFrame60ToMs = 1000.0 / 60.0;

/// Authentic `chusanApp.exe` (`0x00bb0fa5`) combo cap (`99,999`).
const int kMaxComboCap = 99999;

/// Bounded catch-up substep limit per `step()` call to prevent runaway loops on large seeks.
const int kMaxCatchupSubsteps = 600;

/// 14-field ground tap / ex-tap / flick / mine-cut timing table in 60Hz float frames
/// (`chusanApp.exe` `JudgeTimingManager +0x580..+0x707`, stride `0x38`).
class TapWindowParam {
  const TapWindowParam({
    required this.cut,
    required this.minimalize,
    required this.fastMis,
    required this.fastAtk,
    required this.fastJus,
    required this.fastJcr,
    required this.fastJhv,
    required this.fastFix,
    required this.lateFix,
    required this.lateJhv,
    required this.lateJcr,
    required this.lateJus,
    required this.lateAtk,
    required this.lateMis,
  });

  final bool cut;
  final bool minimalize;
  final double fastMis;
  final double fastAtk;
  final double fastJus;
  final double fastJcr;
  final double fastJhv;
  final double fastFix;
  final double lateFix;
  final double lateJhv;
  final double lateJcr;
  final double lateJus;
  final double lateAtk;
  final double lateMis;

  TapWindowParam applySection(Map<String, double> sec) {
    return TapWindowParam(
      cut: sec.containsKey('CUT') ? sec['CUT']! != 0.0 : cut,
      minimalize: sec.containsKey('MINIMALIZE')
          ? sec['MINIMALIZE']! != 0.0
          : minimalize,
      fastMis: sec['FAST_MIS'] ?? fastMis,
      fastAtk: sec['FAST_ATK'] ?? fastAtk,
      fastJus: sec['FAST_JUS'] ?? fastJus,
      fastJcr: sec['FAST_JCR'] ?? fastJcr,
      fastJhv: sec['FAST_JHV'] ?? fastJhv,
      fastFix: sec['FAST_FIX'] ?? fastFix,
      lateFix: sec['LATE_FIX'] ?? lateFix,
      lateJhv: sec['LATE_JHV'] ?? lateJhv,
      lateJcr: sec['LATE_JCR'] ?? lateJcr,
      lateJus: sec['LATE_JUS'] ?? lateJus,
      lateAtk: sec['LATE_ATK'] ?? lateAtk,
      lateMis: sec['LATE_MIS'] ?? lateMis,
    );
  }

  TapWindowParam copyWith({
    bool? cut,
    bool? minimalize,
    double? fastMis,
    double? fastAtk,
    double? fastJus,
    double? fastJcr,
    double? fastJhv,
    double? fastFix,
    double? lateFix,
    double? lateJhv,
    double? lateJcr,
    double? lateJus,
    double? lateAtk,
    double? lateMis,
  }) =>
      TapWindowParam(
        cut: cut ?? this.cut,
        minimalize: minimalize ?? this.minimalize,
        fastMis: fastMis ?? this.fastMis,
        fastAtk: fastAtk ?? this.fastAtk,
        fastJus: fastJus ?? this.fastJus,
        fastJcr: fastJcr ?? this.fastJcr,
        fastJhv: fastJhv ?? this.fastJhv,
        fastFix: fastFix ?? this.fastFix,
        lateFix: lateFix ?? this.lateFix,
        lateJhv: lateJhv ?? this.lateJhv,
        lateJcr: lateJcr ?? this.lateJcr,
        lateJus: lateJus ?? this.lateJus,
        lateAtk: lateAtk ?? this.lateAtk,
        lateMis: lateMis ?? this.lateMis,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cut': cut,
        'minimalize': minimalize,
        'fast_mis': fastMis,
        'fast_atk': fastAtk,
        'fast_jus': fastJus,
        'fast_jcr': fastJcr,
        'fast_jhv': fastJhv,
        'fast_fix': fastFix,
        'late_fix': lateFix,
        'late_jhv': lateJhv,
        'late_jcr': lateJcr,
        'late_jus': lateJus,
        'late_atk': lateAtk,
        'late_mis': lateMis,
      };
}

/// `[KEEP]` ground sustain timing parameters in 60Hz float frames (`JTM +0x708..+0x71c`).
class KeepTimingParam {
  const KeepTimingParam({
    required this.offset,
    required this.seOffset,
    required this.keepJhv,
    required this.keepJcr,
    required this.keepJus,
    required this.keepAtk,
  });

  final double offset;
  final double seOffset;
  final double keepJhv;
  final double keepJcr;
  final double keepJus;
  final double keepAtk;

  KeepTimingParam applySection(Map<String, double> sec) {
    return KeepTimingParam(
      offset: sec['OFFSET'] ?? offset,
      seOffset: sec['SEOFFSET'] ?? seOffset,
      keepJhv: sec['KEEP_JHV'] ?? keepJhv,
      keepJcr: sec['KEEP_JCR'] ?? keepJcr,
      keepJus: sec['KEEP_JUS'] ?? keepJus,
      keepAtk: sec['KEEP_ATK'] ?? keepAtk,
    );
  }

  KeepTimingParam copyWith({
    double? offset,
    double? seOffset,
    double? keepJhv,
    double? keepJcr,
    double? keepJus,
    double? keepAtk,
  }) =>
      KeepTimingParam(
        offset: offset ?? this.offset,
        seOffset: seOffset ?? this.seOffset,
        keepJhv: keepJhv ?? this.keepJhv,
        keepJcr: keepJcr ?? this.keepJcr,
        keepJus: keepJus ?? this.keepJus,
        keepAtk: keepAtk ?? this.keepAtk,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'offset': offset,
        'se_offset': seOffset,
        'keep_jhv': keepJhv,
        'keep_jcr': keepJcr,
        'keep_jus': keepJus,
        'keep_atk': keepAtk,
      };
}

/// `[MINE]` (1st INI block) damage note integrator parameters in 60Hz float frames (`JTM +0x720..+0x72c`).
class MineTimingParam {
  const MineTimingParam({
    required this.offset,
    required this.inFrame,
    required this.outFrame,
    required this.ngFrame,
  });

  final double offset;
  final double inFrame;
  final double outFrame;
  final double ngFrame;

  MineTimingParam applySection(Map<String, double> sec) {
    return MineTimingParam(
      offset: sec['OFFSET'] ?? offset,
      inFrame: sec['IN'] ?? inFrame,
      outFrame: sec['OUT'] ?? outFrame,
      ngFrame: sec['NG'] ?? ngFrame,
    );
  }

  MineTimingParam copyWith({
    double? offset,
    double? inFrame,
    double? outFrame,
    double? ngFrame,
  }) =>
      MineTimingParam(
        offset: offset ?? this.offset,
        inFrame: inFrame ?? this.inFrame,
        outFrame: outFrame ?? this.outFrame,
        ngFrame: ngFrame ?? this.ngFrame,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'offset': offset,
        'in_frame': inFrame,
        'out_frame': outFrame,
        'ng_frame': ngFrame,
      };
}

/// `[SLIDE.01..16]` per-width slide pre-calc parameters in 60Hz float frames (`JTM +0x730..+0x86f`).
class SlideWidthParam {
  const SlideWidthParam({
    required this.width,
    required this.trigFast,
    required this.areaFast,
    required this.areaLate,
    required this.trigLate,
  });

  final double width;
  final double trigFast;
  final double areaFast;
  final double areaLate;
  final double trigLate;

  SlideWidthParam applySection(Map<String, double> sec) {
    return SlideWidthParam(
      width: sec['WIDTH'] ?? width,
      trigFast: sec['TRIG_FAST'] ?? trigFast,
      areaFast: sec['AREA_FAST'] ?? areaFast,
      areaLate: sec['AREA_LATE'] ?? areaLate,
      trigLate: sec['TRIG_LATE'] ?? trigLate,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'width': width,
        'trig_fast': trigFast,
        'area_fast': areaFast,
        'area_late': areaLate,
        'trig_late': trigLate,
      };
}

/// `[FLICK.01..16]` per-width flick scan width and minimum centroid travel (`JTM +0xa78..+0xaf7`).
class FlickWidthParam {
  const FlickWidthParam({
    required this.width,
    required this.widthMove,
  });

  final int width;
  final double widthMove;

  FlickWidthParam applySection(Map<String, double> sec) {
    return FlickWidthParam(
      width: sec.containsKey('WIDTH') ? sec['WIDTH']!.round() : width,
      widthMove: sec['WIDTH_MOVE'] ?? widthMove,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'width': width,
        'width_move': widthMove,
      };
}

/// `[AIR]` global IR sensor parameters (`JTM +0x870..+0x878`).
class AirSensorParam {
  const AirSensorParam({
    required this.offset,
    required this.disLog,
    required this.disLimit,
  });

  final double offset;
  final int disLog;
  final int disLimit;

  AirSensorParam applySection(Map<String, double> sec) {
    return AirSensorParam(
      offset: sec['OFFSET'] ?? offset,
      disLog: sec.containsKey('DIS_LOG')
          ? math.max(0.0, sec['DIS_LOG']!).round()
          : disLog,
      disLimit: sec.containsKey('DIS_LIMIT')
          ? math.max(0.0, sec['DIS_LIMIT']!).round()
          : disLimit,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'offset': offset,
        'dis_log': disLog,
        'dis_limit': disLimit,
      };
}

/// `[AIRHOLD]` air sustain timing & height range parameters (`JTM +0x87c..+0x894`).
class AirHoldTimingParam {
  const AirHoldTimingParam({
    required this.offset,
    required this.heightUp,
    required this.heightDown,
    required this.keepJhv,
    required this.keepJcr,
    required this.keepJus,
    required this.keepAtk,
  });

  final double offset;
  final int heightUp;
  final int heightDown;
  final double keepJhv;
  final double keepJcr;
  final double keepJus;
  final double keepAtk;

  AirHoldTimingParam applySection(Map<String, double> sec) {
    return AirHoldTimingParam(
      offset: sec['OFFSET'] ?? offset,
      heightUp:
          sec.containsKey('HEIGHT_UP') ? sec['HEIGHT_UP']!.round() : heightUp,
      heightDown: sec.containsKey('HEIGHT_DOWN')
          ? sec['HEIGHT_DOWN']!.round()
          : heightDown,
      keepJhv: sec['KEEP_JHV'] ?? keepJhv,
      keepJcr: sec['KEEP_JCR'] ?? keepJcr,
      keepJus: sec['KEEP_JUS'] ?? keepJus,
      keepAtk: sec['KEEP_ATK'] ?? keepAtk,
    );
  }

  AirHoldTimingParam copyWith({
    double? offset,
    int? heightUp,
    int? heightDown,
    double? keepJhv,
    double? keepJcr,
    double? keepJus,
    double? keepAtk,
  }) =>
      AirHoldTimingParam(
        offset: offset ?? this.offset,
        heightUp: heightUp ?? this.heightUp,
        heightDown: heightDown ?? this.heightDown,
        keepJhv: keepJhv ?? this.keepJhv,
        keepJcr: keepJcr ?? this.keepJcr,
        keepJus: keepJus ?? this.keepJus,
        keepAtk: keepAtk ?? this.keepAtk,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'offset': offset,
        'height_up': heightUp,
        'height_down': heightDown,
        'keep_jhv': keepJhv,
        'keep_jcr': keepJcr,
        'keep_jus': keepJus,
        'keep_atk': keepAtk,
      };
}

/// `[AIR.*]` (`KEEPUP/DOWN`, `TAPUP/DOWN`, `FLICKUP/DOWN`, `ACTION`, `LADDER`) parameters (`JTM +0x898..+0xa77`).
class AirCategoryParam {
  const AirCategoryParam({
    required this.offset,
    required this.log,
    required this.heightAbs,
    required this.heightUp,
    required this.heightDown,
    required this.fastMis,
    required this.fastAtk,
    required this.fastJus,
    required this.fastJcr,
    required this.fastJhv,
    required this.lateJhv,
    required this.lateJcr,
    required this.lateJus,
    required this.lateAtk,
    required this.lateMis,
  });

  final double offset;

  /// Input motion history frame count in 60Hz frames (`6`; doubled to `12` at 120Hz). NOT a timing window!
  final int log;
  final int heightAbs;
  final int heightUp;
  final int heightDown;
  final double fastMis;
  final double fastAtk;
  final double fastJus;
  final double fastJcr;
  final double fastJhv;
  final double lateJhv;
  final double lateJcr;
  final double lateJus;
  final double lateAtk;
  final double lateMis;

  AirCategoryParam applySection(Map<String, double> sec) {
    return AirCategoryParam(
      offset: sec['OFFSET'] ?? offset,
      log: sec.containsKey('LOG') ? math.max(1.0, sec['LOG']!).round() : log,
      heightAbs: sec.containsKey('HEIGHT_ABS')
          ? sec['HEIGHT_ABS']!.round()
          : heightAbs,
      heightUp:
          sec.containsKey('HEIGHT_UP') ? sec['HEIGHT_UP']!.round() : heightUp,
      heightDown: sec.containsKey('HEIGHT_DOWN')
          ? sec['HEIGHT_DOWN']!.round()
          : heightDown,
      fastMis: sec['FAST_MIS'] ?? fastMis,
      fastAtk: sec['FAST_ATK'] ?? fastAtk,
      fastJus: sec['FAST_JUS'] ?? fastJus,
      fastJcr: sec['FAST_JCR'] ?? fastJcr,
      fastJhv: sec['FAST_JHV'] ?? fastJhv,
      lateJhv: sec['LATE_JHV'] ?? lateJhv,
      lateJcr: sec['LATE_JCR'] ?? lateJcr,
      lateJus: sec['LATE_JUS'] ?? lateJus,
      lateAtk: sec['LATE_ATK'] ?? lateAtk,
      lateMis: sec['LATE_MIS'] ?? lateMis,
    );
  }

  AirCategoryParam copyWith({
    double? offset,
    int? log,
    int? heightAbs,
    int? heightUp,
    int? heightDown,
    double? fastMis,
    double? fastAtk,
    double? fastJus,
    double? fastJcr,
    double? fastJhv,
    double? lateJhv,
    double? lateJcr,
    double? lateJus,
    double? lateAtk,
    double? lateMis,
  }) =>
      AirCategoryParam(
        offset: offset ?? this.offset,
        log: log ?? this.log,
        heightAbs: heightAbs ?? this.heightAbs,
        heightUp: heightUp ?? this.heightUp,
        heightDown: heightDown ?? this.heightDown,
        fastMis: fastMis ?? this.fastMis,
        fastAtk: fastAtk ?? this.fastAtk,
        fastJus: fastJus ?? this.fastJus,
        fastJcr: fastJcr ?? this.fastJcr,
        fastJhv: fastJhv ?? this.fastJhv,
        lateJhv: lateJhv ?? this.lateJhv,
        lateJcr: lateJcr ?? this.lateJcr,
        lateJus: lateJus ?? this.lateJus,
        lateAtk: lateAtk ?? this.lateAtk,
        lateMis: lateMis ?? this.lateMis,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'offset': offset,
        'log': log,
        'height_abs': heightAbs,
        'height_up': heightUp,
        'height_down': heightDown,
        'fast_mis': fastMis,
        'fast_atk': fastAtk,
        'fast_jus': fastJus,
        'fast_jcr': fastJcr,
        'fast_jhv': fastJhv,
        'late_jhv': lateJhv,
        'late_jcr': lateJcr,
        'late_jus': lateJus,
        'late_atk': lateAtk,
        'late_mis': lateMis,
      };
}

/// `[OFFSET]` active offset fields in 60Hz float frames (`JTM +0xaf8..+0xb04`).
///
/// NOTE: `[OFFSET].JUDGE (+0xb08)` is a 100% dead field in `chusanApp.exe` and is NEVER read.
class OffsetTimingParam {
  const OffsetTimingParam({
    required this.music,
    required this.draw,
    required this.answer,
    required this.autoplay,
  });

  final double music;
  final double draw;
  final double answer;
  final double autoplay;

  OffsetTimingParam applySection(Map<String, double> sec) {
    // Deliberately ignore dead key `[OFFSET].JUDGE` (`JTM +0xb08`, 0 reads in `chusanApp.exe`).
    return OffsetTimingParam(
      music: sec['MUSIC'] ?? music,
      draw: sec['DRAW'] ?? draw,
      answer: sec['ANSWER'] ?? answer,
      autoplay: sec['AUTOPLAY'] ?? autoplay,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'music': music,
        'draw': draw,
        'answer': answer,
        'autoplay': autoplay,
      };
}

/// Complete 351-field authentic `JudgeTiming.ini` table stored natively in 60Hz float frames,
/// 1:1 isomorphic to Rust `chuni_types::NativeJudgeTiming` and `chusanApp.exe` `JudgeTimingManager`.
class NativeJudgeTiming {
  const NativeJudgeTiming({
    required this.tapEasy,
    required this.tapHard,
    required this.extEasy,
    required this.extHard,
    required this.flickTap,
    required this.flickSlash,
    required this.mineTap,
    required this.keep,
    required this.mine,
    required this.slideWidths,
    required this.air,
    required this.airHold,
    required this.airCategories,
    required this.flickWidths,
    required this.offset,
  });

  final TapWindowParam tapEasy;
  final TapWindowParam tapHard;
  final TapWindowParam extEasy;
  final TapWindowParam extHard;
  final TapWindowParam flickTap;
  final TapWindowParam flickSlash;
  final TapWindowParam mineTap;
  final KeepTimingParam keep;
  final MineTimingParam mine;

  /// Length 16, indexed by `width - 1` (`0` = `SLIDE.01`, `15` = `SLIDE.16`).
  final List<SlideWidthParam> slideWidths;
  final AirSensorParam air;
  final AirHoldTimingParam airHold;

  /// Length 8: `0=KEEPUP, 1=KEEPDOWN, 2=TAPUP, 3=TAPDOWN, 4=FLICKUP, 5=FLICKDOWN, 6=ACTION, 7=LADDER`.
  final List<AirCategoryParam> airCategories;

  /// Length 16, indexed by `width - 1` (`0` = `FLICK.01`, `15` = `FLICK.16`).
  final List<FlickWidthParam> flickWidths;
  final OffsetTimingParam offset;

  /// Authentic `chusanApp.exe` (`0x00b703f0`, `0x00b43596`, `0x00c3ca6a`) difficulty split:
  /// `diffIdx < 2 || isCustom` -> `EASY (±6F)`; `EXP(2)/MAS(3)/ULT(4)/WE(5)` -> `HARD (±5F)`.
  static bool isHardDifficulty(int diffIdx, bool isCustom) =>
      diffIdx >= 2 && !isCustom;

  TapWindowParam tapWindow(int diffIdx, bool isCustom) =>
      isHardDifficulty(diffIdx, isCustom) ? tapHard : tapEasy;

  TapWindowParam extWindow(int diffIdx, bool isCustom) =>
      isHardDifficulty(diffIdx, isCustom) ? extHard : extEasy;

  SlideWidthParam slideForWidth(int width) =>
      slideWidths[width.clamp(1, 16) - 1];

  FlickWidthParam flickForWidth(int width) =>
      flickWidths[width.clamp(1, 16) - 1];

  AirCategoryParam airCategory(int cat) => airCategories[cat.clamp(0, 7)];

  /// Exact stock `E:/Game/mate/bin/JudgeTiming.ini` 351-field truth table.
  static const NativeJudgeTiming stock = NativeJudgeTiming(
    tapEasy: TapWindowParam(
      cut: true,
      minimalize: true,
      fastMis: -6.0,
      fastAtk: -6.0,
      fastJus: -4.0,
      fastJcr: -2.0,
      fastJhv: -1.0,
      fastFix: -2.0,
      lateFix: 2.0,
      lateJhv: 1.0,
      lateJcr: 2.0,
      lateJus: 4.0,
      lateAtk: 6.0,
      lateMis: 6.0,
    ),
    tapHard: TapWindowParam(
      cut: true,
      minimalize: true,
      fastMis: -5.0,
      fastAtk: -5.0,
      fastJus: -4.0,
      fastJcr: -2.0,
      fastJhv: -1.0,
      fastFix: -2.0,
      lateFix: 2.0,
      lateJhv: 1.0,
      lateJcr: 2.0,
      lateJus: 4.0,
      lateAtk: 5.0,
      lateMis: 5.0,
    ),
    extEasy: TapWindowParam(
      cut: true,
      minimalize: false,
      fastMis: -6.0,
      fastAtk: -6.0,
      fastJus: -6.0,
      fastJcr: -6.0,
      fastJhv: -6.0,
      fastFix: -2.0,
      lateFix: 2.0,
      lateJhv: 6.0,
      lateJcr: 6.0,
      lateJus: 6.0,
      lateAtk: 6.0,
      lateMis: 6.0,
    ),
    extHard: TapWindowParam(
      cut: true,
      minimalize: false,
      fastMis: -5.0,
      fastAtk: -5.0,
      fastJus: -5.0,
      fastJcr: -5.0,
      fastJhv: -5.0,
      fastFix: -2.0,
      lateFix: 2.0,
      lateJhv: 5.0,
      lateJcr: 5.0,
      lateJus: 5.0,
      lateAtk: 5.0,
      lateMis: 5.0,
    ),
    flickTap: TapWindowParam(
      cut: true,
      minimalize: true,
      fastMis: -5.0,
      fastAtk: -5.0,
      fastJus: -5.0,
      fastJcr: -2.0,
      fastJhv: -2.0,
      fastFix: -2.0,
      lateFix: 2.0,
      lateJhv: 2.0,
      lateJcr: 2.0,
      lateJus: 5.0,
      lateAtk: 5.0,
      lateMis: 5.0,
    ),
    flickSlash: TapWindowParam(
      cut: false,
      minimalize: false,
      fastMis: -10.0,
      fastAtk: -10.0,
      fastJus: -10.0,
      fastJcr: -5.0,
      fastJhv: -5.0,
      fastFix: -999.0,
      lateFix: 999.0,
      lateJhv: 5.0,
      lateJcr: 5.0,
      lateJus: 10.0,
      lateAtk: 10.0,
      lateMis: 10.0,
    ),
    mineTap: TapWindowParam(
      cut: false,
      minimalize: false,
      fastMis: 0.0,
      fastAtk: 0.0,
      fastJus: 0.0,
      fastJcr: 0.0,
      fastJhv: 0.0,
      fastFix: 0.0,
      lateFix: 0.0,
      lateJhv: 0.0,
      lateJcr: 0.0,
      lateJus: 0.0,
      lateAtk: 0.0,
      lateMis: 0.0,
    ),
    keep: KeepTimingParam(
      offset: -0.5,
      seOffset: -2.0,
      keepJhv: 3.0,
      keepJcr: 3.0,
      keepJus: 6.0,
      keepAtk: 9.0,
    ),
    mine: MineTimingParam(
      offset: 0.00001,
      inFrame: -2.1,
      outFrame: 1.0,
      ngFrame: 2.1,
    ),
    slideWidths: <SlideWidthParam>[
      SlideWidthParam(width: 1.9, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 2.9, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 3.9, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 4.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 5.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 6.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 7.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 8.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 9.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 10.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 11.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 12.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 13.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 14.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 15.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
      SlideWidthParam(width: 16.0, trigFast: -9.0, areaFast: -3.0, areaLate: 3.0, trigLate: 9.0),
    ],
    air: AirSensorParam(
      offset: 0.0,
      disLog: 15,
      disLimit: 14,
    ),
    airHold: AirHoldTimingParam(
      offset: -0.5,
      heightUp: 205,
      heightDown: 75,
      keepJhv: 12.0,
      keepJcr: 12.0,
      keepJus: 24.0,
      keepAtk: 36.0,
    ),
    airCategories: <AirCategoryParam>[
      // 0: [AIR.KEEPUP]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -10.0, fastAtk: -10.0, fastJus: -5.0, fastJcr: 0.0, fastJhv: 0.0,
        lateJhv: 9.0, lateJcr: 9.0, lateJus: 14.0, lateAtk: 19.0, lateMis: 19.0,
      ),
      // 1: [AIR.KEEPDOWN]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -16.0, fastAtk: -16.0, fastJus: -11.0, fastJcr: -6.0, fastJhv: -6.0,
        lateJhv: 6.0, lateJcr: 6.0, lateJus: 11.0, lateAtk: 16.0, lateMis: 16.0,
      ),
      // 2: [AIR.TAPUP]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -10.0, fastAtk: -10.0, fastJus: -5.0, fastJcr: 0.0, fastJhv: 0.0,
        lateJhv: 9.0, lateJcr: 9.0, lateJus: 14.0, lateAtk: 19.0, lateMis: 19.0,
      ),
      // 3: [AIR.TAPDOWN]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -16.0, fastAtk: -16.0, fastJus: -11.0, fastJcr: -6.0, fastJhv: -6.0,
        lateJhv: 6.0, lateJcr: 6.0, lateJus: 11.0, lateAtk: 16.0, lateMis: 16.0,
      ),
      // 4: [AIR.FLICKUP]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -10.0, fastAtk: -10.0, fastJus: -5.0, fastJcr: 0.0, fastJhv: 0.0,
        lateJhv: 12.0, lateJcr: 12.0, lateJus: 17.0, lateAtk: 22.0, lateMis: 22.0,
      ),
      // 5: [AIR.FLICKDOWN]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -16.0, fastAtk: -16.0, fastJus: -11.0, fastJcr: -6.0, fastJhv: -6.0,
        lateJhv: 9.0, lateJcr: 9.0, lateJus: 14.0, lateAtk: 19.0, lateMis: 19.0,
      ),
      // 6: [AIR.ACTION]
      AirCategoryParam(
        offset: 0.0, log: 6, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -16.0, fastAtk: -16.0, fastJus: -11.0, fastJcr: -6.0, fastJhv: -6.0,
        lateJhv: 6.0, lateJcr: 6.0, lateJus: 11.0, lateAtk: 16.0, lateMis: 16.0,
      ),
      // 7: [AIR.LADDER]
      AirCategoryParam(
        offset: 0.0, log: 1, heightAbs: 25, heightUp: 999, heightDown: 999,
        fastMis: -16.0, fastAtk: -16.0, fastJus: -16.0, fastJcr: -16.0, fastJhv: -16.0,
        lateJhv: 16.0, lateJcr: 16.0, lateJus: 16.0, lateAtk: 16.0, lateMis: 16.0,
      ),
    ],
    flickWidths: <FlickWidthParam>[
      FlickWidthParam(width: 3, widthMove: 0.5),
      FlickWidthParam(width: 4, widthMove: 0.625),
      FlickWidthParam(width: 5, widthMove: 0.7),
      FlickWidthParam(width: 6, widthMove: 1.0),
      FlickWidthParam(width: 7, widthMove: 1.0),
      FlickWidthParam(width: 8, widthMove: 1.0),
      FlickWidthParam(width: 9, widthMove: 1.0),
      FlickWidthParam(width: 10, widthMove: 1.5),
      FlickWidthParam(width: 11, widthMove: 1.5),
      FlickWidthParam(width: 12, widthMove: 1.5),
      FlickWidthParam(width: 13, widthMove: 1.5),
      FlickWidthParam(width: 14, widthMove: 1.5),
      FlickWidthParam(width: 15, widthMove: 1.5),
      FlickWidthParam(width: 16, widthMove: 1.5),
      FlickWidthParam(width: 17, widthMove: 1.5),
      FlickWidthParam(width: 16, widthMove: 1.5),
    ],
    offset: OffsetTimingParam(
      music: 0.0,
      draw: 0.0,
      answer: -1.0,
      autoplay: -0.5,
    ),
  );

  static Map<String, Map<String, double>> parseIniSections(String raw) {
    final content = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
    final sections = <String, Map<String, double>>{};
    String currentSection = '';
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      var line = rawLine;
      final semiIdx = line.indexOf(';');
      final hashIdx = line.indexOf('#');
      int commentIdx = -1;
      if (semiIdx >= 0 && hashIdx >= 0) {
        commentIdx = math.min(semiIdx, hashIdx);
      } else if (semiIdx >= 0) {
        commentIdx = semiIdx;
      } else if (hashIdx >= 0) {
        commentIdx = hashIdx;
      }
      if (commentIdx >= 0) {
        line = line.substring(0, commentIdx);
      }
      line = line.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('[') && line.endsWith(']')) {
        currentSection =
            line.substring(1, line.length - 1).trim().toUpperCase();
        if (currentSection.isNotEmpty) {
          // Merge duplicate sections (e.g. dual `[MINE]` blocks).
          sections.putIfAbsent(currentSection, () => <String, double>{});
        }
        continue;
      }
      final eq = line.indexOf('=');
      if (eq > 0 && currentSection.isNotEmpty) {
        final key = line.substring(0, eq).trim().toUpperCase();
        final val = double.tryParse(line.substring(eq + 1).trim());
        if (key.isNotEmpty && val != null && val.isFinite) {
          sections[currentSection]![key] = val;
        }
      }
    }
    return sections;
  }

  /// Parses plaintext `JudgeTiming.ini` overlaid onto stock arcade defaults.
  factory NativeJudgeTiming.fromIni(String iniContent) =>
      stock.applyIniOverride(iniContent);

  /// Applies a full or partial course INI hot-override onto this timing table.
  NativeJudgeTiming applyIniOverride(String iniContent) {
    final sections = parseIniSections(iniContent);
    if (sections.isEmpty) return this;

    var nextTapEasy = tapEasy;
    var nextTapHard = tapHard;
    var nextExtEasy = extEasy;
    var nextExtHard = extHard;
    var nextFlickTap = flickTap;
    var nextFlickSlash = flickSlash;
    var nextMineTap = mineTap;
    var nextKeep = keep;
    var nextMine = mine;
    final nextSlideWidths = List<SlideWidthParam>.from(slideWidths);
    var nextAir = air;
    var nextAirHold = airHold;
    final nextAirCategories = List<AirCategoryParam>.from(airCategories);
    final nextFlickWidths = List<FlickWidthParam>.from(flickWidths);
    var nextOffset = offset;

    if (sections.containsKey('TAP')) {
      final s = sections['TAP']!;
      nextTapEasy = nextTapEasy.applySection(s);
      nextTapHard = nextTapHard.applySection(s);
    }
    if (sections.containsKey('TAP.EASY')) {
      nextTapEasy = nextTapEasy.applySection(sections['TAP.EASY']!);
    }
    if (sections.containsKey('TAP.HARD')) {
      nextTapHard = nextTapHard.applySection(sections['TAP.HARD']!);
    }

    if (sections.containsKey('EXT')) {
      final s = sections['EXT']!;
      nextExtEasy = nextExtEasy.applySection(s);
      nextExtHard = nextExtHard.applySection(s);
    }
    if (sections.containsKey('EXT.EASY')) {
      nextExtEasy = nextExtEasy.applySection(sections['EXT.EASY']!);
    }
    if (sections.containsKey('EXT.HARD')) {
      nextExtHard = nextExtHard.applySection(sections['EXT.HARD']!);
    }

    if (sections.containsKey('FLICK')) {
      nextFlickSlash = nextFlickSlash.applySection(sections['FLICK']!);
    }
    if (sections.containsKey('FLICK.TAP')) {
      nextFlickTap = nextFlickTap.applySection(sections['FLICK.TAP']!);
    }
    if (sections.containsKey('FLICK.SLASH')) {
      nextFlickSlash = nextFlickSlash.applySection(sections['FLICK.SLASH']!);
    }

    if (sections.containsKey('KEEP')) {
      nextKeep = nextKeep.applySection(sections['KEEP']!);
    }

    if (sections.containsKey('MINE')) {
      final s = sections['MINE']!;
      nextMine = nextMine.applySection(s);
      nextMineTap = nextMineTap.applySection(s);
    }

    for (int w = 1; w <= 16; w++) {
      final name = 'SLIDE.${w.toString().padLeft(2, '0')}';
      if (sections.containsKey(name)) {
        nextSlideWidths[w - 1] =
            nextSlideWidths[w - 1].applySection(sections[name]!);
      }
    }

    if (sections.containsKey('AIR')) {
      nextAir = nextAir.applySection(sections['AIR']!);
    }
    if (sections.containsKey('AIRHOLD')) {
      nextAirHold = nextAirHold.applySection(sections['AIRHOLD']!);
    }

    const airSectionNames = <String>[
      'AIR.KEEPUP',
      'AIR.KEEPDOWN',
      'AIR.TAPUP',
      'AIR.TAPDOWN',
      'AIR.FLICKUP',
      'AIR.FLICKDOWN',
      'AIR.ACTION',
      'AIR.LADDER',
    ];
    for (int i = 0; i < airSectionNames.length; i++) {
      final sec = sections[airSectionNames[i]];
      if (sec != null) {
        nextAirCategories[i] = nextAirCategories[i].applySection(sec);
      }
    }

    for (int w = 1; w <= 16; w++) {
      final name = 'FLICK.${w.toString().padLeft(2, '0')}';
      if (sections.containsKey(name)) {
        nextFlickWidths[w - 1] =
            nextFlickWidths[w - 1].applySection(sections[name]!);
      }
    }

    if (sections.containsKey('OFFSET')) {
      nextOffset = nextOffset.applySection(sections['OFFSET']!);
    }

    return NativeJudgeTiming(
      tapEasy: nextTapEasy,
      tapHard: nextTapHard,
      extEasy: nextExtEasy,
      extHard: nextExtHard,
      flickTap: nextFlickTap,
      flickSlash: nextFlickSlash,
      mineTap: nextMineTap,
      keep: nextKeep,
      mine: nextMine,
      slideWidths: List<SlideWidthParam>.unmodifiable(nextSlideWidths),
      air: nextAir,
      airHold: nextAirHold,
      airCategories: List<AirCategoryParam>.unmodifiable(nextAirCategories),
      flickWidths: List<FlickWidthParam>.unmodifiable(nextFlickWidths),
      offset: nextOffset,
    );
  }

  NativeJudgeTiming copyWith({
    TapWindowParam? tapEasy,
    TapWindowParam? tapHard,
    TapWindowParam? extEasy,
    TapWindowParam? extHard,
    TapWindowParam? flickTap,
    TapWindowParam? flickSlash,
    TapWindowParam? mineTap,
    KeepTimingParam? keep,
    MineTimingParam? mine,
    List<SlideWidthParam>? slideWidths,
    AirSensorParam? air,
    AirHoldTimingParam? airHold,
    List<AirCategoryParam>? airCategories,
    List<FlickWidthParam>? flickWidths,
    OffsetTimingParam? offset,
  }) =>
      NativeJudgeTiming(
        tapEasy: tapEasy ?? this.tapEasy,
        tapHard: tapHard ?? this.tapHard,
        extEasy: extEasy ?? this.extEasy,
        extHard: extHard ?? this.extHard,
        flickTap: flickTap ?? this.flickTap,
        flickSlash: flickSlash ?? this.flickSlash,
        mineTap: mineTap ?? this.mineTap,
        keep: keep ?? this.keep,
        mine: mine ?? this.mine,
        slideWidths: slideWidths ?? this.slideWidths,
        air: air ?? this.air,
        airHold: airHold ?? this.airHold,
        airCategories: airCategories ?? this.airCategories,
        flickWidths: flickWidths ?? this.flickWidths,
        offset: offset ?? this.offset,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tap_easy': tapEasy.toJson(),
        'tap_hard': tapHard.toJson(),
        'ext_easy': extEasy.toJson(),
        'ext_hard': extHard.toJson(),
        'flick_tap': flickTap.toJson(),
        'flick_slash': flickSlash.toJson(),
        'mine_tap': mineTap.toJson(),
        'keep': keep.toJson(),
        'mine': mine.toJson(),
        'slide_widths': slideWidths.map((e) => e.toJson()).toList(),
        'air': air.toJson(),
        'air_hold': airHold.toJson(),
        'air_categories': airCategories.map((e) => e.toJson()).toList(),
        'flick_widths': flickWidths.map((e) => e.toJson()).toList(),
        'offset': offset.toJson(),
      };
}

/// Authentic CHUNITHM SUN (`chusanApp.exe`) timing configuration carrying the complete
/// 351-field 60Hz-frame `NativeJudgeTiming` table plus backward-compatible ms convenience fields.
///
/// Key arcade truths enforced:
/// - Difficulty split: `diffIdx < 2 || isCustom` -> `EASY (±6.0F)`, `EXP/MAS/ULT/WE` -> `HARD (±5.0F)`.
/// - `[OFFSET].JUDGE (+0xb08)` is a 100% dead field and is NEVER read.
/// - `AIR.TAPUP.FAST_JCR = 0.0F` (`0.0 ms`); `LOG = 6` is the IR motion frame window (NOT a 100ms timing window).
/// - Timing A (`playTimingOffsetMs`, fallback `audioOffsetMs`) shifts `curFrame = raw + OFFSET.MUSIC - TimingA`.
/// - Timing B (`judgeTimingOffsetMs`, fallback `judgeOffsetMs`) shifts checker windows, ticks, Mine, and AutoPlay only.
class JudgeTimingConfig {
  static const double msPerFrame = kFrame60ToMs;
  static const double jhvTapMs = kFrame60ToMs; // ±1.0 F@60 = ±16.666667 ms

  static const double _defaultJcMs = 1000.0 / 30.0;
  static const double _defaultJMs = 2000.0 / 30.0;
  static const double _defaultAMs = 100.0;
  static const double _defaultMMs = 100.0;
  static const double _defaultExTapMs = 100.0;
  static const double _defaultFlickEarlyMs = 1000.0 / 6.0;
  static const double _defaultFlickJcMs = 500.0 / 6.0;
  static const double _defaultFlickJMs = 1000.0 / 6.0;
  static const double _defaultFlickAMs = 1000.0 / 6.0;
  static const double _defaultKeepOffsetMs = -1000.0 / 120.0;
  static const double _defaultKeepJcMs = 50.0;
  static const double _defaultKeepJMs = 100.0;
  static const double _defaultKeepAMs = 150.0;
  static const double _defaultAirHoldOffsetMs = -1000.0 / 120.0;
  static const double _defaultAirHoldJcMs = 200.0;
  static const double _defaultAirHoldJMs = 400.0;
  static const double _defaultAirHoldAMs = 600.0;
  static const double _defaultAirJcMs = 100.0;
  static const double _defaultAirJMs = 1100.0 / 6.0;
  static const double _defaultAirAMs = 1600.0 / 6.0;
  static const double _defaultAirUpFastJcMs = 0.0;
  static const double _defaultAirUpFastJMs = 500.0 / 6.0;
  static const double _defaultAirUpFastAMs = 1000.0 / 6.0;
  static const double _defaultAirUpLateJcMs = 150.0;
  static const double _defaultAirUpLateJMs = 1400.0 / 6.0;
  static const double _defaultAirUpLateAMs = 1900.0 / 6.0;
  static const double _defaultAirFlickUpLateJcMs = 200.0;
  static const double _defaultAirFlickUpLateJMs = 1700.0 / 6.0;
  static const double _defaultAirFlickUpLateAMs = 2200.0 / 6.0;
  static const double _defaultAirFlickDownLateJcMs = 150.0;
  static const double _defaultAirFlickDownLateJMs = 1400.0 / 6.0;
  static const double _defaultAirFlickDownLateAMs = 1900.0 / 6.0;
  static const double _defaultAirLadderMs = 1600.0 / 6.0;
  static const double _defaultMineBeforeMs = 35.0;
  static const double _defaultMineAfterMs = 100.0 / 6.0;

  const JudgeTimingConfig({
    this.jcMs = _defaultJcMs,
    this.jMs = _defaultJMs,
    this.aMs = _defaultAMs,
    this.mMs = _defaultMMs,
    this.exTapMs = _defaultExTapMs,
    this.flickEarlyMs = _defaultFlickEarlyMs,
    this.flickJcMs = _defaultFlickJcMs,
    this.flickJMs = _defaultFlickJMs,
    this.flickAMs = _defaultFlickAMs,
    this.keepOffsetMs = _defaultKeepOffsetMs,
    this.keepJcMs = _defaultKeepJcMs,
    this.keepJMs = _defaultKeepJMs,
    this.keepAMs = _defaultKeepAMs,
    this.airHoldOffsetMs = _defaultAirHoldOffsetMs,
    this.airHoldJcMs = _defaultAirHoldJcMs,
    this.airHoldJMs = _defaultAirHoldJMs,
    this.airHoldAMs = _defaultAirHoldAMs,
    this.airJcMs = _defaultAirJcMs,
    this.airJMs = _defaultAirJMs,
    this.airAMs = _defaultAirAMs,
    this.airUpFastJcMs = _defaultAirUpFastJcMs,
    this.airUpFastJMs = _defaultAirUpFastJMs,
    this.airUpFastAMs = _defaultAirUpFastAMs,
    this.airUpLateJcMs = _defaultAirUpLateJcMs,
    this.airUpLateJMs = _defaultAirUpLateJMs,
    this.airUpLateAMs = _defaultAirUpLateAMs,
    this.airFlickUpLateJcMs = _defaultAirFlickUpLateJcMs,
    this.airFlickUpLateJMs = _defaultAirFlickUpLateJMs,
    this.airFlickUpLateAMs = _defaultAirFlickUpLateAMs,
    this.airFlickDownLateJcMs = _defaultAirFlickDownLateJcMs,
    this.airFlickDownLateJMs = _defaultAirFlickDownLateJMs,
    this.airFlickDownLateAMs = _defaultAirFlickDownLateAMs,
    this.airLadderMs = _defaultAirLadderMs,
    this.mineBeforeMs = _defaultMineBeforeMs,
    this.mineAfterMs = _defaultMineAfterMs,
    this.holdGraceMs = _defaultKeepAMs,
    this.judgeOffsetMs = 0.0,
    this.autoPlay = false,
    this.playTimingOffsetMs = 0.0,
    this.audioOffsetMs = 0.0,
    this.judgeTimingOffsetMs = 0.0,
    this.diffIdx,
    this.isCustom = false,
    this.is120Hz = true,
    this.iniOverrideText,
    this.skillGaugeMode = 'normal',
    this.laneToleranceHalfUnits = 0,
    this.nativeTiming = NativeJudgeTiming.stock,
    bool hasCustomNativeTiming = false,
  // ignore: prefer_initializing_formals
  }) : _hasCustomNativeTiming = hasCustomNativeTiming;

  final double jcMs;
  final double jMs;
  final double aMs;
  final double mMs;
  final double exTapMs;
  final double flickEarlyMs;
  final double flickJcMs;
  final double flickJMs;
  final double flickAMs;
  final double keepOffsetMs;
  final double keepJcMs;
  final double keepJMs;
  final double keepAMs;
  final double airHoldOffsetMs;
  final double airHoldJcMs;
  final double airHoldJMs;
  final double airHoldAMs;
  final double airJcMs;
  final double airJMs;
  final double airAMs;
  final double airUpFastJcMs;
  final double airUpFastJMs;
  final double airUpFastAMs;
  final double airUpLateJcMs;
  final double airUpLateJMs;
  final double airUpLateAMs;
  final double airFlickUpLateJcMs;
  final double airFlickUpLateJMs;
  final double airFlickUpLateAMs;
  final double airFlickDownLateJcMs;
  final double airFlickDownLateJMs;
  final double airFlickDownLateAMs;
  final double airLadderMs;
  final double mineBeforeMs;
  final double mineAfterMs;
  final double holdGraceMs;
  final double judgeOffsetMs;
  final bool autoPlay;

  /// Authentic Timing A (`PlayTimingOffset`, ms): shifts `curFrame = raw + OFFSET.MUSIC - TimingA`.
  final double playTimingOffsetMs;

  /// Legacy audio offset (ms); fallback for Timing A when `playTimingOffsetMs == 0.0`.
  final double audioOffsetMs;

  /// Authentic Timing B (`JudgeTimingOffset`, ms): shifts judgement windows & AutoPlay only.
  final double judgeTimingOffsetMs;

  /// Optional explicit difficulty override (`0..5`). When `null`, `DartJudgeSession` resolves from `chart.diffIdx`.
  final int? diffIdx;

  /// `MusicCustom != 0` forces `EASY (±6F)` profile regardless of `diffIdx`.
  final bool isCustom;

  /// 120Hz cadence flag (`true` = `0.5F` step & 2x Air `DIS_LOG/DIS_LIMIT/LOG`; `false` = 60Hz `1.0F`).
  final bool is120Hz;

  /// Optional course INI hot-override text (`JudgeTimingLv1..3.ini` / `JudgeTimingAir.ini`).
  final String? iniOverrideText;

  /// Skill gauge mode (`normal`, `guard`, `hard`, `absolute`).
  final String skillGaugeMode;

  /// Optional legacy tolerance in half-units (`0` = strict arcade exact lane).
  final int laneToleranceHalfUnits;

  /// Complete 351-field native 60Hz-frame timing table.
  final NativeJudgeTiming nativeTiming;

  final bool _hasCustomNativeTiming;

  /// Effective Timing A offset in ms (prefers explicit `playTimingOffsetMs`, falls back to `audioOffsetMs`).
  double get effectivePlayTimingOffsetMs =>
      playTimingOffsetMs != 0.0 ? playTimingOffsetMs : audioOffsetMs;

  /// Effective Timing B offset in ms (prefers explicit `judgeTimingOffsetMs`, falls back to `judgeOffsetMs`).
  double get effectiveJudgeTimingOffsetMs =>
      judgeTimingOffsetMs != 0.0 ? judgeTimingOffsetMs : judgeOffsetMs;

  /// Whether `(diffIdx ?? chartDiffIdx ?? 0, isCustom)` uses `[TAP.HARD]` / `[EXT.HARD]` (`±5.0F`).
  bool usesHardProfile({int? chartDiffIdx}) =>
      NativeJudgeTiming.isHardDifficulty(
        (diffIdx ?? chartDiffIdx ?? 0).clamp(0, 5),
        isCustom,
      );

  /// `[AIR.TAPUP].LOG` frame count in 60Hz frames (`6`; scaled to `12` at 120Hz).
  int get airUpLogFrames => nativeTiming.airCategories[2].log;

  /// `[MINE].NG` sustained contact threshold in ms (`2.1F = 35.0ms`).
  double get mineNgMs => nativeTiming.mine.ngFrame.abs() * msPerFrame;

  /// Resolves the active `NativeJudgeTiming`, applying any `iniOverrideText` and
  /// reconciling explicit legacy ms constructor overrides when present.
  NativeJudgeTiming resolveNativeTiming() {
    var timing = nativeTiming;
    if (!_hasCustomNativeTiming) {
      timing = _reconcileLegacyMsOverrides(timing);
    }
    final override = iniOverrideText;
    if (override != null && override.trim().isNotEmpty) {
      timing = timing.applyIniOverride(override);
    }
    return timing;
  }

  NativeJudgeTiming _reconcileLegacyMsOverrides(NativeJudgeTiming base) {
    bool diff(double a, double b) => (a - b).abs() > 1e-6;
    var tapEasy = base.tapEasy;
    var tapHard = base.tapHard;
    var extEasy = base.extEasy;
    var extHard = base.extHard;
    var flickSlash = base.flickSlash;
    var keep = base.keep;
    var airHold = base.airHold;
    var mine = base.mine;
    final airCats = List<AirCategoryParam>.from(base.airCategories);
    bool changed = false;

    if (diff(jcMs, _defaultJcMs) ||
        diff(jMs, _defaultJMs) ||
        diff(aMs, _defaultAMs) ||
        diff(mMs, _defaultMMs)) {
      final jcrF = jcMs * kMsToFrame60;
      final jusF = math.max(jMs * kMsToFrame60, jcrF);
      final atkF = math.max(aMs * kMsToFrame60, jusF);
      final misF = math.max(mMs * kMsToFrame60, atkF);
      tapEasy = tapEasy.copyWith(
        fastMis: -misF,
        fastAtk: -atkF,
        fastJus: -jusF,
        fastJcr: -jcrF,
        fastFix: -jcrF,
        lateFix: jcrF,
        lateJcr: jcrF,
        lateJus: jusF,
        lateAtk: atkF,
        lateMis: misF,
      );
      tapHard = tapHard.copyWith(
        fastMis: -misF,
        fastAtk: -atkF,
        fastJus: -jusF,
        fastJcr: -jcrF,
        fastFix: -jcrF,
        lateFix: jcrF,
        lateJcr: jcrF,
        lateJus: jusF,
        lateAtk: atkF,
        lateMis: misF,
      );
      changed = true;
    }

    if (diff(exTapMs, _defaultExTapMs)) {
      final exF = exTapMs * kMsToFrame60;
      extEasy = extEasy.copyWith(
        fastMis: -exF,
        fastAtk: -exF,
        fastJus: -exF,
        fastJcr: -exF,
        fastJhv: -exF,
        lateJhv: exF,
        lateJcr: exF,
        lateJus: exF,
        lateAtk: exF,
        lateMis: exF,
      );
      extHard = extHard.copyWith(
        fastMis: -exF,
        fastAtk: -exF,
        fastJus: -exF,
        fastJcr: -exF,
        fastJhv: -exF,
        lateJhv: exF,
        lateJcr: exF,
        lateJus: exF,
        lateAtk: exF,
        lateMis: exF,
      );
      changed = true;
    }

    if (diff(flickEarlyMs, _defaultFlickEarlyMs) ||
        diff(flickJcMs, _defaultFlickJcMs) ||
        diff(flickJMs, _defaultFlickJMs) ||
        diff(flickAMs, _defaultFlickAMs)) {
      final earlyF = flickEarlyMs * kMsToFrame60;
      final jcrF = flickJcMs * kMsToFrame60;
      final jusF = math.max(flickJMs * kMsToFrame60, jcrF);
      final atkF = math.max(flickAMs * kMsToFrame60, jusF);
      flickSlash = flickSlash.copyWith(
        fastMis: -earlyF,
        fastAtk: -earlyF,
        fastJus: -earlyF,
        fastJcr: -jcrF,
        fastJhv: -jcrF,
        lateJhv: jcrF,
        lateJcr: jcrF,
        lateJus: jusF,
        lateAtk: atkF,
        lateMis: atkF,
      );
      changed = true;
    }

    if (diff(keepOffsetMs, _defaultKeepOffsetMs) ||
        diff(keepJcMs, _defaultKeepJcMs) ||
        diff(keepJMs, _defaultKeepJMs) ||
        diff(keepAMs, _defaultKeepAMs)) {
      final jcF = keepJcMs * kMsToFrame60;
      final jF = math.max(keepJMs * kMsToFrame60, jcF);
      final aF = math.max(keepAMs * kMsToFrame60, jF);
      keep = keep.copyWith(
        offset: keepOffsetMs * kMsToFrame60,
        keepJhv: jcF,
        keepJcr: jcF,
        keepJus: jF,
        keepAtk: aF,
      );
      changed = true;
    }

    if (diff(airHoldOffsetMs, _defaultAirHoldOffsetMs) ||
        diff(airHoldJcMs, _defaultAirHoldJcMs) ||
        diff(airHoldJMs, _defaultAirHoldJMs) ||
        diff(airHoldAMs, _defaultAirHoldAMs)) {
      final jcF = airHoldJcMs * kMsToFrame60;
      final jF = math.max(airHoldJMs * kMsToFrame60, jcF);
      final aF = math.max(airHoldAMs * kMsToFrame60, jF);
      airHold = airHold.copyWith(
        offset: airHoldOffsetMs * kMsToFrame60,
        keepJhv: jcF,
        keepJcr: jcF,
        keepJus: jF,
        keepAtk: aF,
      );
      changed = true;
    }

    if (diff(mineBeforeMs, _defaultMineBeforeMs) ||
        diff(mineAfterMs, _defaultMineAfterMs)) {
      mine = mine.copyWith(
        inFrame: -(mineBeforeMs.abs() * kMsToFrame60),
        outFrame: mineAfterMs.abs() * kMsToFrame60,
      );
      changed = true;
    }

    if (diff(airLadderMs, _defaultAirLadderMs)) {
      final ladF = airLadderMs * kMsToFrame60;
      airCats[7] = airCats[7].copyWith(
        fastMis: -ladF,
        fastAtk: -ladF,
        fastJus: -ladF,
        fastJcr: -ladF,
        fastJhv: -ladF,
        lateJhv: ladF,
        lateJcr: ladF,
        lateJus: ladF,
        lateAtk: ladF,
        lateMis: ladF,
      );
      changed = true;
    }

    if (!changed) return base;
    return base.copyWith(
      tapEasy: tapEasy,
      tapHard: tapHard,
      extEasy: extEasy,
      extHard: extHard,
      flickSlash: flickSlash,
      keep: keep,
      airHold: airHold,
      mine: mine,
      airCategories: List<AirCategoryParam>.unmodifiable(airCats),
    );
  }

  /// Serializes this timing configuration into the exact JSON schema accepted
  /// by native Rust `chuni_session_create` (`chuni_types::JudgeConfig`).
  Map<String, dynamic> toNativeJudgeConfigJson({
    String skillGaugeMode = 'normal',
    double audioOffsetMs = 0.0,
    int laneToleranceHalfUnits = 0,
    int? diffIdx,
    bool? isCustom,
    bool? is120Hz,
    bool? autoPlay,
    double? playTimingOffsetMs,
    double? judgeTimingOffsetMs,
    String? iniOverrideText,
  }) {
    final resolvedTiming = resolveNativeTiming();
    final effDiffIdx = (diffIdx ?? this.diffIdx ?? 0).clamp(0, 5);
    final effIsCustom = isCustom ?? this.isCustom;
    final effIs120Hz = is120Hz ?? this.is120Hz;
    final effAutoPlay = autoPlay ?? this.autoPlay;
    final effPlayTiming = playTimingOffsetMs ??
        (this.playTimingOffsetMs != 0.0
            ? this.playTimingOffsetMs
            : (audioOffsetMs != 0.0 ? audioOffsetMs : this.audioOffsetMs));
    final effJudgeTiming = judgeTimingOffsetMs ?? effectiveJudgeTimingOffsetMs;
    final effSkillMode =
        skillGaugeMode != 'normal' ? skillGaugeMode : this.skillGaugeMode;
    final effLaneTol = laneToleranceHalfUnits != 0
        ? laneToleranceHalfUnits
        : this.laneToleranceHalfUnits;
    final effIniOverride = iniOverrideText ?? this.iniOverrideText;

    final tapP = resolvedTiming.tapWindow(effDiffIdx, effIsCustom);
    final extP = resolvedTiming.extWindow(effDiffIdx, effIsCustom);
    Map<String, double> tapLegacy(TapWindowParam p) {
      final jcr = math.max(p.fastJcr.abs(), p.lateJcr.abs()) * msPerFrame;
      final jus =
          math.max(math.max(p.fastJus.abs(), p.lateJus.abs()) * msPerFrame, jcr);
      final atk =
          math.max(math.max(p.fastAtk.abs(), p.lateAtk.abs()) * msPerFrame, jus);
      final mis =
          math.max(math.max(p.fastMis.abs(), p.lateMis.abs()) * msPerFrame, atk);
      return <String, double>{
        'justice_critical': jcr,
        'justice': jus,
        'attack': atk,
        'miss': mis,
      };
    }

    Map<String, double> airLegacy(AirCategoryParam p) {
      final jcr = math.max(p.fastJcr.abs(), p.lateJcr.abs()) * msPerFrame;
      final jus =
          math.max(math.max(p.fastJus.abs(), p.lateJus.abs()) * msPerFrame, jcr);
      final atk =
          math.max(math.max(p.fastAtk.abs(), p.lateAtk.abs()) * msPerFrame, jus);
      final mis =
          math.max(math.max(p.fastMis.abs(), p.lateMis.abs()) * msPerFrame, atk);
      return <String, double>{
        'justice_critical': jcr,
        'justice': jus,
        'attack': atk,
        'miss': mis,
      };
    }

    final keepLegacy = <String, double>{
      'justice_critical': resolvedTiming.keep.keepJcr.abs() * msPerFrame,
      'justice': resolvedTiming.keep.keepJus.abs() * msPerFrame,
      'attack': resolvedTiming.keep.keepAtk.abs() * msPerFrame,
      'miss': resolvedTiming.keep.keepAtk.abs() * msPerFrame,
    };

    return <String, dynamic>{
      'tap': tapLegacy(tapP),
      'ex_tap': tapLegacy(extP),
      'flick': tapLegacy(resolvedTiming.flickSlash),
      'hold': keepLegacy,
      'slide': keepLegacy,
      'air': airLegacy(resolvedTiming.airCategories[3]),
      'air_action': airLegacy(resolvedTiming.airCategories[6]),
      'air_hold': <String, double>{
        'justice_critical': resolvedTiming.airHold.keepJcr.abs() * msPerFrame,
        'justice': resolvedTiming.airHold.keepJus.abs() * msPerFrame,
        'attack': resolvedTiming.airHold.keepAtk.abs() * msPerFrame,
        'miss': resolvedTiming.airHold.keepAtk.abs() * msPerFrame,
      },
      'air_crush': airLegacy(resolvedTiming.airCategories[7]),
      'mine': <String, double>{
        'justice_critical': resolvedTiming.mine.inFrame.abs() * msPerFrame,
        'justice': resolvedTiming.mine.inFrame.abs() * msPerFrame,
        'attack': resolvedTiming.mine.inFrame.abs() * msPerFrame,
        'miss': resolvedTiming.mine.outFrame.abs() * msPerFrame,
      },
      'audio_offset_ms': effPlayTiming,
      'judge_offset_ms': effJudgeTiming,
      'lane_tolerance_half_units': effLaneTol,
      'skill_gauge_mode': effSkillMode,
      'diff_idx': effDiffIdx,
      'is_custom': effIsCustom,
      'ini_override_text': effIniOverride,
      'play_timing_offset_ms': effPlayTiming,
      'judge_timing_offset_ms': effJudgeTiming,
      'auto_play': effAutoPlay,
      'is_120hz': effIs120Hz,
      'native_timing': resolvedTiming.toJson(),
    };
  }

  static JudgeTimingConfig _fromNativeTiming(
    NativeJudgeTiming nativeTiming, {
    int? diffIdx,
    bool isCustom = false,
    double playTimingOffsetMs = 0.0,
    double audioOffsetMs = 0.0,
    double judgeOffsetMs = 0.0,
    double judgeTimingOffsetMs = 0.0,
    bool autoPlay = false,
    bool is120Hz = true,
    String? iniOverrideText,
    String skillGaugeMode = 'normal',
    int laneToleranceHalfUnits = 0,
  }) {
    final previewDiff = (diffIdx ?? 0).clamp(0, 5);
    final tapP = nativeTiming.tapWindow(previewDiff, isCustom);
    final extP = nativeTiming.extWindow(previewDiff, isCustom);
    final flickS = nativeTiming.flickSlash;
    final keepP = nativeTiming.keep;
    final airHoldP = nativeTiming.airHold;
    final airTapUp = nativeTiming.airCategories[2];
    final airTapDown = nativeTiming.airCategories[3];
    final airFlickUp = nativeTiming.airCategories[4];
    final airFlickDown = nativeTiming.airCategories[5];
    final airLadder = nativeTiming.airCategories[7];
    final mineP = nativeTiming.mine;

    final jc = math.max(tapP.fastJcr.abs(), tapP.lateJcr.abs()) * msPerFrame;
    final j = math.max(
        math.max(tapP.fastJus.abs(), tapP.lateJus.abs()) * msPerFrame, jc);
    final a = math.max(
        math.max(tapP.fastAtk.abs(), tapP.lateAtk.abs()) * msPerFrame, j);
    final m = math.max(
        math.max(tapP.fastMis.abs(), tapP.lateMis.abs()) * msPerFrame, a);

    final ex = math.max(extP.fastJcr.abs(), extP.lateJcr.abs()) * msPerFrame;
    final flickEarly = flickS.fastAtk.abs() * msPerFrame;
    final flickJc = flickS.lateJcr.abs() * msPerFrame;
    final flickJ = math.max(flickS.lateJus.abs() * msPerFrame, flickJc);
    final flickA = math.max(flickS.lateAtk.abs() * msPerFrame, flickJ);

    final keepJc = keepP.keepJcr.abs() * msPerFrame;
    final keepJ = math.max(keepP.keepJus.abs() * msPerFrame, keepJc);
    final keepA = math.max(keepP.keepAtk.abs() * msPerFrame, keepJ);

    final airHoldJc = airHoldP.keepJcr.abs() * msPerFrame;
    final airHoldJ = math.max(airHoldP.keepJus.abs() * msPerFrame, airHoldJc);
    final airHoldA = math.max(airHoldP.keepAtk.abs() * msPerFrame, airHoldJ);

    final airJc = airTapDown.lateJcr.abs() * msPerFrame;
    final airJ = math.max(airTapDown.lateJus.abs() * msPerFrame, airJc);
    final airA = math.max(airTapDown.lateAtk.abs() * msPerFrame, airJ);

    // Authentic `AIR.TAPUP.FAST_JCR = 0.0F` — NEVER map `LOG = 6` frames here!
    final airUpFastJc = airTapUp.fastJcr.abs() * msPerFrame;
    final airUpFastJ = airTapUp.fastJus.abs() * msPerFrame;
    final airUpFastA = airTapUp.fastAtk.abs() * msPerFrame;
    final airUpLateJc = airTapUp.lateJcr.abs() * msPerFrame;
    final airUpLateJ = math.max(airTapUp.lateJus.abs() * msPerFrame, airUpLateJc);
    final airUpLateA = math.max(airTapUp.lateAtk.abs() * msPerFrame, airUpLateJ);

    final airFlickUpLateJc = airFlickUp.lateJcr.abs() * msPerFrame;
    final airFlickUpLateJ =
        math.max(airFlickUp.lateJus.abs() * msPerFrame, airFlickUpLateJc);
    final airFlickUpLateA =
        math.max(airFlickUp.lateAtk.abs() * msPerFrame, airFlickUpLateJ);

    final airFlickDownLateJc = airFlickDown.lateJcr.abs() * msPerFrame;
    final airFlickDownLateJ =
        math.max(airFlickDown.lateJus.abs() * msPerFrame, airFlickDownLateJc);
    final airFlickDownLateA =
        math.max(airFlickDown.lateAtk.abs() * msPerFrame, airFlickDownLateJ);

    final airLadderMs =
        math.max(airLadder.fastJcr.abs(), airLadder.lateJcr.abs()) * msPerFrame;

    return JudgeTimingConfig(
      jcMs: jc,
      jMs: j,
      aMs: a,
      mMs: m,
      exTapMs: ex,
      flickEarlyMs: flickEarly,
      flickJcMs: flickJc,
      flickJMs: flickJ,
      flickAMs: flickA,
      keepOffsetMs: keepP.offset * msPerFrame,
      keepJcMs: keepJc,
      keepJMs: keepJ,
      keepAMs: keepA,
      airHoldOffsetMs: airHoldP.offset * msPerFrame,
      airHoldJcMs: airHoldJc,
      airHoldJMs: airHoldJ,
      airHoldAMs: airHoldA,
      airJcMs: airJc,
      airJMs: airJ,
      airAMs: airA,
      airUpFastJcMs: airUpFastJc,
      airUpFastJMs: airUpFastJ,
      airUpFastAMs: airUpFastA,
      airUpLateJcMs: airUpLateJc,
      airUpLateJMs: airUpLateJ,
      airUpLateAMs: airUpLateA,
      airFlickUpLateJcMs: airFlickUpLateJc,
      airFlickUpLateJMs: airFlickUpLateJ,
      airFlickUpLateAMs: airFlickUpLateA,
      airFlickDownLateJcMs: airFlickDownLateJc,
      airFlickDownLateJMs: airFlickDownLateJ,
      airFlickDownLateAMs: airFlickDownLateA,
      airLadderMs: airLadderMs,
      mineBeforeMs: mineP.inFrame.abs() * msPerFrame,
      mineAfterMs: mineP.outFrame.abs() * msPerFrame,
      holdGraceMs: keepA,
      judgeOffsetMs: judgeTimingOffsetMs != 0.0
          ? judgeTimingOffsetMs
          : judgeOffsetMs,
      autoPlay: autoPlay,
      playTimingOffsetMs: playTimingOffsetMs,
      audioOffsetMs: audioOffsetMs,
      judgeTimingOffsetMs: judgeTimingOffsetMs,
      diffIdx: diffIdx,
      isCustom: isCustom,
      is120Hz: is120Hz,
      iniOverrideText: iniOverrideText,
      skillGaugeMode: skillGaugeMode,
      laneToleranceHalfUnits: laneToleranceHalfUnits,
      nativeTiming: nativeTiming,
      hasCustomNativeTiming: true,
    );
  }

  /// Parses all 351 timing fields from a plaintext `JudgeTiming.ini` file (60Hz frame units).
  ///
  /// Strictly ignores dead field `[OFFSET].JUDGE (+0xb08)` and distinguishes
  /// `AIR.TAPUP.FAST_JCR = 0.0F` from `LOG = 6` IR frames.
  factory JudgeTimingConfig.fromIni(
    String iniContent, {
    bool hardMode = false,
    int? diffIdx,
    bool isCustom = false,
    double playTimingOffsetMs = 0.0,
    double judgeOffsetMs = 0.0,
    double judgeTimingOffsetMs = 0.0,
    bool autoPlay = false,
    bool is120Hz = true,
    String skillGaugeMode = 'normal',
  }) {
    final native = NativeJudgeTiming.fromIni(iniContent);
    final int? resolvedDiffIdx =
        diffIdx != null ? diffIdx.clamp(0, 5) : (hardMode ? 2 : null);
    return _fromNativeTiming(
      native,
      diffIdx: resolvedDiffIdx,
      isCustom: isCustom,
      playTimingOffsetMs: playTimingOffsetMs,
      judgeOffsetMs: judgeOffsetMs,
      judgeTimingOffsetMs: judgeTimingOffsetMs,
      autoPlay: autoPlay,
      is120Hz: is120Hz,
      skillGaugeMode: skillGaugeMode,
    );
  }

  factory JudgeTimingConfig.fromMap(
    Map<String, dynamic>? cfg, {
    JudgeTimingConfig base = const JudgeTimingConfig(),
  }) {
    if (cfg == null) return base;

    double readNum(String k1, String k2, double fallback) {
      final v = cfg[k1] ?? cfg[k2];
      return v is num ? v.toDouble() : fallback;
    }

    int? readNullableInt(String k1, String k2, int? fallback) {
      final v = cfg[k1] ?? cfg[k2];
      if (v is num) return v.toInt().clamp(0, 5);
      return fallback;
    }

    bool readBool(String k1, String k2, bool fallback) {
      final v = cfg[k1] ?? cfg[k2];
      return v is bool ? v : fallback;
    }

    var native = base.resolveNativeTiming();
    final iniOverride =
        (cfg['iniOverrideText'] ?? cfg['ini_override_text']) as String?;
    if (iniOverride != null && iniOverride.trim().isNotEmpty) {
      native = native.applyIniOverride(iniOverride);
    }

    final resolvedDiffIdx = readNullableInt('diffIdx', 'diff_idx', base.diffIdx);
    final resolvedIsCustom = readBool('isCustom', 'is_custom', base.isCustom);
    final resolvedIs120Hz = readBool('is120Hz', 'is_120hz', base.is120Hz);
    final resolvedPlayTiming = readNum(
      'playTimingOffsetMs',
      'play_timing_offset_ms',
      base.playTimingOffsetMs,
    );
    final resolvedAudioOffset = readNum(
      'audioOffsetMs',
      'audio_offset_ms',
      base.audioOffsetMs,
    );
    final resolvedJudgeTiming = readNum(
      'judgeTimingOffsetMs',
      'judge_timing_offset_ms',
      base.judgeTimingOffsetMs,
    );
    final resolvedJudgeOffset = readNum(
      'judgeOffsetMs',
      'judge_offset_ms',
      base.judgeOffsetMs,
    );
    final resolvedAutoPlay = readBool('autoPlay', 'auto_play', base.autoPlay);
    final resolvedSkillMode = (cfg['skillGaugeMode'] ??
            cfg['skill_gauge_mode'] ??
            base.skillGaugeMode)
        .toString();
    final resolvedLaneTol = ((cfg['laneToleranceHalfUnits'] ??
                cfg['lane_tolerance_half_units'] ??
                base.laneToleranceHalfUnits) as num)
            .toInt();

    final hasExplicitTap = cfg.containsKey('jcMs') ||
        cfg.containsKey('jc_ms') ||
        cfg.containsKey('jMs') ||
        cfg.containsKey('j_ms') ||
        cfg.containsKey('aMs') ||
        cfg.containsKey('a_ms') ||
        cfg.containsKey('mMs') ||
        cfg.containsKey('m_ms');
    final hasExplicitEx =
        cfg.containsKey('exTapMs') || cfg.containsKey('ex_tap_ms');
    final hasExplicitFlick = cfg.containsKey('flickEarlyMs') ||
        cfg.containsKey('flick_early_ms') ||
        cfg.containsKey('flickJcMs') ||
        cfg.containsKey('flick_jc_ms') ||
        cfg.containsKey('flickJMs') ||
        cfg.containsKey('flick_j_ms') ||
        cfg.containsKey('flickAMs') ||
        cfg.containsKey('flick_a_ms');
    final hasExplicitKeep = cfg.containsKey('keepOffsetMs') ||
        cfg.containsKey('keep_offset_ms') ||
        cfg.containsKey('keepJcMs') ||
        cfg.containsKey('keep_jc_ms') ||
        cfg.containsKey('keepJMs') ||
        cfg.containsKey('keep_j_ms') ||
        cfg.containsKey('keepAMs') ||
        cfg.containsKey('keep_a_ms') ||
        cfg.containsKey('holdGraceMs') ||
        cfg.containsKey('hold_grace_ms');
    final hasExplicitAirHold = cfg.containsKey('airHoldOffsetMs') ||
        cfg.containsKey('air_hold_offset_ms') ||
        cfg.containsKey('airHoldJcMs') ||
        cfg.containsKey('air_hold_jc_ms') ||
        cfg.containsKey('airHoldJMs') ||
        cfg.containsKey('air_hold_j_ms') ||
        cfg.containsKey('airHoldAMs') ||
        cfg.containsKey('air_hold_a_ms');
    final hasExplicitMine = cfg.containsKey('mineBeforeMs') ||
        cfg.containsKey('mine_before_ms') ||
        cfg.containsKey('mineAfterMs') ||
        cfg.containsKey('mine_after_ms');
    final hasExplicitLadder =
        cfg.containsKey('airLadderMs') || cfg.containsKey('air_ladder_ms');

    if (hasExplicitTap ||
        hasExplicitEx ||
        hasExplicitFlick ||
        hasExplicitKeep ||
        hasExplicitAirHold ||
        hasExplicitMine ||
        hasExplicitLadder) {
      var tapEasy = native.tapEasy;
      var tapHard = native.tapHard;
      var extEasy = native.extEasy;
      var extHard = native.extHard;
      var flickSlash = native.flickSlash;
      var keep = native.keep;
      var airHold = native.airHold;
      var mine = native.mine;
      final airCats = List<AirCategoryParam>.from(native.airCategories);

      if (hasExplicitTap) {
        final jcF = readNum('jcMs', 'jc_ms', base.jcMs) * kMsToFrame60;
        final jF = math.max(
            readNum('jMs', 'j_ms', base.jMs) * kMsToFrame60, jcF);
        final aF = math.max(
            readNum('aMs', 'a_ms', base.aMs) * kMsToFrame60, jF);
        final mF = math.max(
            readNum('mMs', 'm_ms', aF * msPerFrame) * kMsToFrame60, aF);
        tapEasy = tapEasy.copyWith(
          fastMis: -mF, fastAtk: -aF, fastJus: -jF, fastJcr: -jcF, fastFix: -jcF,
          lateFix: jcF, lateJcr: jcF, lateJus: jF, lateAtk: aF, lateMis: mF,
        );
        tapHard = tapHard.copyWith(
          fastMis: -mF, fastAtk: -aF, fastJus: -jF, fastJcr: -jcF, fastFix: -jcF,
          lateFix: jcF, lateJcr: jcF, lateJus: jF, lateAtk: aF, lateMis: mF,
        );
      }
      if (hasExplicitEx) {
        final exF = readNum('exTapMs', 'ex_tap_ms', base.exTapMs) * kMsToFrame60;
        extEasy = extEasy.copyWith(
          fastMis: -exF, fastAtk: -exF, fastJus: -exF, fastJcr: -exF, fastJhv: -exF,
          lateJhv: exF, lateJcr: exF, lateJus: exF, lateAtk: exF, lateMis: exF,
        );
        extHard = extHard.copyWith(
          fastMis: -exF, fastAtk: -exF, fastJus: -exF, fastJcr: -exF, fastJhv: -exF,
          lateJhv: exF, lateJcr: exF, lateJus: exF, lateAtk: exF, lateMis: exF,
        );
      }
      if (hasExplicitFlick) {
        final earlyF =
            readNum('flickEarlyMs', 'flick_early_ms', base.flickEarlyMs) *
                kMsToFrame60;
        final jcF =
            readNum('flickJcMs', 'flick_jc_ms', base.flickJcMs) * kMsToFrame60;
        final jF = math.max(
            readNum('flickJMs', 'flick_j_ms', base.flickJMs) * kMsToFrame60,
            jcF);
        final aF = math.max(
            readNum('flickAMs', 'flick_a_ms', base.flickAMs) * kMsToFrame60,
            jF);
        flickSlash = flickSlash.copyWith(
          fastMis: -earlyF, fastAtk: -earlyF, fastJus: -earlyF, fastJcr: -jcF, fastJhv: -jcF,
          lateJhv: jcF, lateJcr: jcF, lateJus: jF, lateAtk: aF, lateMis: aF,
        );
      }
      if (hasExplicitKeep) {
        final offF =
            readNum('keepOffsetMs', 'keep_offset_ms', base.keepOffsetMs) *
                kMsToFrame60;
        final jcF =
            readNum('keepJcMs', 'keep_jc_ms', base.keepJcMs) * kMsToFrame60;
        final jF = math.max(
            readNum('keepJMs', 'keep_j_ms', base.keepJMs) * kMsToFrame60, jcF);
        final aMsVal = readNum(
          'keepAMs',
          'keep_a_ms',
          readNum('holdGraceMs', 'hold_grace_ms', base.keepAMs),
        );
        final aF = math.max(aMsVal * kMsToFrame60, jF);
        keep = keep.copyWith(
          offset: offF, keepJhv: jcF, keepJcr: jcF, keepJus: jF, keepAtk: aF,
        );
      }
      if (hasExplicitAirHold) {
        final offF = readNum(
              'airHoldOffsetMs',
              'air_hold_offset_ms',
              base.airHoldOffsetMs,
            ) *
            kMsToFrame60;
        final jcF =
            readNum('airHoldJcMs', 'air_hold_jc_ms', base.airHoldJcMs) *
                kMsToFrame60;
        final jF = math.max(
            readNum('airHoldJMs', 'air_hold_j_ms', base.airHoldJMs) *
                kMsToFrame60,
            jcF);
        final aF = math.max(
            readNum('airHoldAMs', 'air_hold_a_ms', base.airHoldAMs) *
                kMsToFrame60,
            jF);
        airHold = airHold.copyWith(
          offset: offF, keepJhv: jcF, keepJcr: jcF, keepJus: jF, keepAtk: aF,
        );
      }
      if (hasExplicitMine) {
        mine = mine.copyWith(
          inFrame: -(readNum('mineBeforeMs', 'mine_before_ms', base.mineBeforeMs)
                  .abs() *
              kMsToFrame60),
          outFrame:
              readNum('mineAfterMs', 'mine_after_ms', base.mineAfterMs).abs() *
                  kMsToFrame60,
        );
      }
      if (hasExplicitLadder) {
        final ladF =
            readNum('airLadderMs', 'air_ladder_ms', base.airLadderMs) *
                kMsToFrame60;
        airCats[7] = airCats[7].copyWith(
          fastMis: -ladF, fastAtk: -ladF, fastJus: -ladF, fastJcr: -ladF, fastJhv: -ladF,
          lateJhv: ladF, lateJcr: ladF, lateJus: ladF, lateAtk: ladF, lateMis: ladF,
        );
      }
      native = native.copyWith(
        tapEasy: tapEasy,
        tapHard: tapHard,
        extEasy: extEasy,
        extHard: extHard,
        flickSlash: flickSlash,
        keep: keep,
        airHold: airHold,
        mine: mine,
        airCategories: List<AirCategoryParam>.unmodifiable(airCats),
      );
    }

    return _fromNativeTiming(
      native,
      diffIdx: resolvedDiffIdx,
      isCustom: resolvedIsCustom,
      playTimingOffsetMs: resolvedPlayTiming,
      audioOffsetMs: resolvedAudioOffset,
      judgeOffsetMs: resolvedJudgeOffset,
      judgeTimingOffsetMs: resolvedJudgeTiming,
      autoPlay: resolvedAutoPlay,
      is120Hz: resolvedIs120Hz,
      iniOverrideText: iniOverride ?? base.iniOverrideText,
      skillGaugeMode: resolvedSkillMode,
      laneToleranceHalfUnits: resolvedLaneTol,
    );
  }
}

/// Precomputed authentic `chusanApp.exe` (`0x011f0cd0` + `0x00c3cc69`) per-lane
/// timing bounds for a `CUT = 1` ground head-judged note (`Tap`, `ExTap`,
/// `HoldHead`, `HeavenHoldHead`, `SlideHead`, `Flick` via `[FLICK.TAP]`).
class NoteLaneWindows {
  const NoteLaneWindows({
    required this.laneFastMis,
    required this.laneLateMis,
    required this.maxLateMis,
  });

  /// Per-lane (`0..15`) clamped earliest hittable delta in ms (`<= 0.0`).
  final List<double> laneFastMis;

  /// Per-lane (`0..15`) clamped latest hittable delta in ms (`>= 0.0`).
  final List<double> laneLateMis;

  /// Latest hittable delta across all exact covered lanes of this note.
  final double maxLateMis;
}

// ============================================================================
// Internal 1:1 Isomorphic Core Types (mirrors Rust `chuni-session`)
// ============================================================================

enum _JudgeTier {
  miss, // 0
  attack, // 1
  justice, // 2
  justiceCritical, // 3 (outer JCR)
  justiceHeaven, // 4 (JHV)
}

enum _FastLateDir {
  none, // 0
  fast, // 1
  late, // 2
}

enum _ScoreCategory {
  tap, // 0: Tap, ExTap, Mine, HoldHead, SlideHead, HeavenHoldHead
  hold, // 1: Hold / HeavenHold body & end ticks
  slide, // 2: Slide body / joint / end ticks
  air, // 3: All Air* (AirNote, AirHold, AirSlide, AirAction, AirLadder)
  flick, // 4: Flick
}

class _RawJudgeOutcome {
  const _RawJudgeOutcome({
    required this.noteId,
    required this.noteType,
    required this.isAir,
    required this.tier,
    required this.flDir,
    required this.deltaMs,
    required this.lane,
    required this.width,
    required this.scoreCategory,
    required this.sfxStage,
    required this.tickSeq,
    required this.countsForScore,
    required this.recordTimingHistory,
  });

  final int noteId;
  final NoteType noteType;
  final bool isAir;
  final _JudgeTier tier;
  final _FastLateDir flDir;
  final double deltaMs;
  final int lane;
  final int width;
  final _ScoreCategory scoreCategory;
  final int sfxStage;
  final int tickSeq;
  final bool countsForScore;
  final bool recordTimingHistory;
}

/// Unified per-substep input context (`bit = 2 * lane + row`).
class _SubstepInputCtx {
  _SubstepInputCtx({
    required this.is120Hz,
    required this.stepFrame,
    required this.curFrame,
    required this.prevFrame,
    required this.timingBFrame,
    required this.cellOn32,
    required this.cellTrig32,
    required this.laneOn16,
    required this.laneTrig16,
    required this.keepClaimedPrev32,
    required this.rawAirMask6,
    required this.airMotion,
    required this.airTrig,
    required this.airHandHeight,
    required this.autoPlay,
  });

  final bool is120Hz;
  final double stepFrame;
  final double curFrame;
  final double prevFrame;
  final double timingBFrame;
  final int cellOn32;
  final int cellTrig32;
  final int laneOn16;
  final int laneTrig16;
  final int keepClaimedPrev32;
  int keepClaimedNext32 = 0;
  final int rawAirMask6;
  final int airMotion;
  final List<bool> airTrig;
  final int airHandHeight;
  final bool autoPlay;

  bool isCellOn(int lane, int row) =>
      lane >= 0 &&
      lane < 16 &&
      row >= 0 &&
      row < 2 &&
      (cellOn32 & (1 << (lane * 2 + row))) != 0;

  bool isCellTrig(int lane, int row) =>
      lane >= 0 &&
      lane < 16 &&
      row >= 0 &&
      row < 2 &&
      (cellTrig32 & (1 << (lane * 2 + row))) != 0;

  bool isLaneOn(int lane) =>
      lane >= 0 && lane < 16 && (laneOn16 & (1 << lane)) != 0;

  bool isLaneTrig(int lane) =>
      lane >= 0 && lane < 16 && (laneTrig16 & (1 << lane)) != 0;

  bool wasKeepClaimed(int lane, int row) =>
      lane >= 0 &&
      lane < 16 &&
      row >= 0 &&
      row < 2 &&
      (keepClaimedPrev32 & (1 << (lane * 2 + row))) != 0;

  void markKeepClaimed(int lane, int row) {
    if (lane >= 0 && lane < 16 && row >= 0 && row < 2) {
      keepClaimedNext32 |= 1 << (lane * 2 + row);
    }
  }
}

// ============================================================================
// Tap / ExTap / Mine / Flick + CUT / MINIMALIZE (`0x011f0cd0`, `0x00c3c510`, ...)
// ============================================================================

class _TapWindow {
  _TapWindow({
    required this.fastMis,
    required this.fastAtk,
    required this.fastJus,
    required this.fastJcr,
    required this.fastJhv,
    required this.fastFix,
    required this.lateFix,
    required this.lateJhv,
    required this.lateJcr,
    required this.lateJus,
    required this.lateAtk,
    required this.lateMis,
  });

  double fastMis;
  double fastAtk;
  double fastJus;
  double fastJcr;
  double fastJhv;
  double fastFix;
  double lateFix;
  double lateJhv;
  double lateJcr;
  double lateJus;
  double lateAtk;
  double lateMis;
}

class _TapJudgeDetail {
  const _TapJudgeDetail({
    required this.code,
    required this.isHit,
    required this.tier,
    required this.flDir,
  });

  final int code;
  final bool isHit;
  final _JudgeTier tier;
  final _FastLateDir flDir;

  static const _TapJudgeDetail notYet = _TapJudgeDetail(
    code: 0,
    isHit: false,
    tier: _JudgeTier.miss,
    flDir: _FastLateDir.none,
  );

  static const _TapJudgeDetail timeoutMiss = _TapJudgeDetail(
    code: 11,
    isHit: true,
    tier: _JudgeTier.miss,
    flDir: _FastLateDir.late,
  );

  static const _TapJudgeDetail jhvHit = _TapJudgeDetail(
    code: 6,
    isHit: true,
    tier: _JudgeTier.justiceHeaven,
    flDir: _FastLateDir.none,
  );
}

class _OverlapNoteInput {
  const _OverlapNoteInput({
    required this.noteIdx,
    required this.absTick,
    required this.targetFrame,
    required this.lane,
    required this.width,
    required this.param,
  });

  final int noteIdx;
  final double absTick;
  final double targetFrame;
  final int lane;
  final int width;
  final TapWindowParam param;
}

class _OverlapCut {
  _OverlapCut()
      : hasPrev = List<bool>.filled(16, false),
        prevCut = List<double>.filled(16, double.infinity),
        hasNext = List<bool>.filled(16, false),
        nextCut = List<double>.filled(16, double.infinity);

  final List<bool> hasPrev;
  final List<double> prevCut;
  final List<bool> hasNext;
  final List<double> nextCut;
}

/// Authentic `FumenData::calcNoteOverlaps` (`0x011f0cd0..0x011f11eb`):
/// Pass A exact-lane midpoint cut + Pass B `MINIMALIZE=1` full-16-lane broadcast.
List<_OverlapCut> _calcNoteOverlaps(List<_OverlapNoteInput> notes) {
  final n = notes.length;
  final cuts = List<_OverlapCut>.generate(n, (_) => _OverlapCut());
  if (n < 2) return cuts;

  // Sort indices by targetFrame ascending so Pass A runs in O(N * overlapWindow).
  final order = List<int>.generate(n, (i) => i)
    ..sort((a, b) => notes[a].targetFrame.compareTo(notes[b].targetFrame));

  double maxLate = 0.0;
  double maxFast = 0.0;
  for (final item in notes) {
    if (!item.param.cut) continue;
    if (item.param.lateMis > maxLate) maxLate = item.param.lateMis;
    if (item.param.fastMis.abs() > maxFast) maxFast = item.param.fastMis.abs();
  }
  final maxPairGap = maxLate + maxFast;

  // Pass A: pairwise exact-lane (`tol = 0`) midpoint bisection (`CUT == true`).
  for (int oa = 0; oa < n; oa++) {
    final i = order[oa];
    final ni = notes[i];
    if (!ni.param.cut) continue;
    final li = ni.lane.clamp(0, 15);
    final ri = (ni.lane + math.max(1, ni.width)).clamp(0, 16);

    for (int ob = oa + 1; ob < n; ob++) {
      final j = order[ob];
      final nj = notes[j];
      if (!nj.param.cut) continue;
      final gap = nj.targetFrame - ni.targetFrame;
      if (gap >= maxPairGap) break;
      // Simultaneous chord check: `|dt_tick| <= 0.5` or sub-0.5ms timing equality never cut.
      if ((nj.absTick - ni.absTick).abs() <= 0.5 ||
          gap * kFrame60ToMs <= 0.5) {
        continue;
      }
      if (gap <= 0.0 || gap >= ni.param.lateMis + nj.param.fastMis.abs()) {
        continue;
      }
      final lj = nj.lane.clamp(0, 15);
      final rj = (nj.lane + math.max(1, nj.width)).clamp(0, 16);
      final ovL = math.max(li, lj);
      final ovR = math.min(ri, rj);
      if (ovL >= ovR) continue;

      final half = 0.5 * gap;
      final eCut = math.max(half, ni.param.lateFix.abs());
      final lCut = math.max(half, nj.param.fastFix.abs());
      for (int l = ovL; l < ovR; l++) {
        cuts[i].hasNext[l] = true;
        if (eCut < cuts[i].nextCut[l]) cuts[i].nextCut[l] = eCut;
        cuts[j].hasPrev[l] = true;
        if (lCut < cuts[j].prevCut[l]) cuts[j].prevCut[l] = lCut;
      }
    }
  }

  // Pass B: `MINIMALIZE == true` full-16-lane broadcast (`TAP.*`, `FLICK.TAP`; skipped for `EXT.*`).
  for (int i = 0; i < n; i++) {
    final ni = notes[i];
    if (!ni.param.cut || !ni.param.minimalize) continue;
    final l0 = ni.lane.clamp(0, 15);
    final r0 = (ni.lane + math.max(1, ni.width)).clamp(0, 16);

    bool anyPrev = false;
    double minPrev = double.infinity;
    bool anyNext = false;
    double minNext = double.infinity;
    for (int l = l0; l < r0; l++) {
      if (cuts[i].hasPrev[l]) {
        anyPrev = true;
        if (cuts[i].prevCut[l] < minPrev) minPrev = cuts[i].prevCut[l];
      }
      if (cuts[i].hasNext[l]) {
        anyNext = true;
        if (cuts[i].nextCut[l] < minNext) minNext = cuts[i].nextCut[l];
      }
    }
    if (anyPrev) {
      final clamped = math.max(minPrev, ni.param.fastFix.abs());
      for (int l = 0; l < 16; l++) {
        cuts[i].hasPrev[l] = true;
        cuts[i].prevCut[l] = clamped;
      }
    }
    if (anyNext) {
      final clamped = math.max(minNext, ni.param.lateFix.abs());
      for (int l = 0; l < 16; l++) {
        cuts[i].hasNext[l] = true;
        cuts[i].nextCut[l] = clamped;
      }
    }
  }

  return cuts;
}

/// Authentic `JudgeTapChecker` (`0x00c3c970`, `0x00c3c2a0`, `0x00c3c510`, `0x00c3ec00`, `0x00c3f0a0`).
class _JudgeTapChecker {
  _JudgeTapChecker({
    required this.lanes,
    required this.rawLane,
    required this.rawWidth,
    required this.targetFrame,
    required this.timingBFrame,
    required this.minFastMis,
    required this.maxLateMis,
  }) : laneTargetCand = List<int>.filled(16, -1);

  factory _JudgeTapChecker.init({
    required TapWindowParam param,
    required int rawLane,
    required int rawWidth,
    required double targetFrame,
    required double timingBFrame,
    _OverlapCut? cut,
  }) {
    final l0 = rawLane.clamp(0, 15);
    final r0 = (rawLane + math.max(1, rawWidth)).clamp(0, 16);
    double minFastMis = double.infinity;
    double maxLateMis = double.negativeInfinity;

    final lanes = List<_TapWindow>.generate(16, (l) {
      final w = _TapWindow(
        fastMis: param.fastMis + timingBFrame,
        fastAtk: param.fastAtk + timingBFrame,
        fastJus: param.fastJus + timingBFrame,
        fastJcr: param.fastJcr + timingBFrame,
        fastJhv: param.fastJhv + timingBFrame,
        fastFix: param.fastFix + timingBFrame,
        lateFix: param.lateFix + timingBFrame,
        lateJhv: param.lateJhv + timingBFrame,
        lateJcr: param.lateJcr + timingBFrame,
        lateJus: param.lateJus + timingBFrame,
        lateAtk: param.lateAtk + timingBFrame,
        lateMis: param.lateMis + timingBFrame,
      );
      if (cut != null) {
        if (cut.hasPrev[l]) {
          final cutF = math.min(
            math.min(timingBFrame - cut.prevCut[l], w.fastFix),
            timingBFrame,
          );
          if (cutF > w.fastJhv) w.fastJhv = cutF;
          if (cutF > w.fastJcr) w.fastJcr = cutF;
          if (cutF > w.fastJus) w.fastJus = cutF;
          if (cutF > w.fastAtk) w.fastAtk = cutF;
          if (cutF > w.fastMis) w.fastMis = cutF;
        }
        if (cut.hasNext[l]) {
          final cutL = math.max(
            math.max(timingBFrame + cut.nextCut[l], w.lateFix),
            timingBFrame,
          );
          if (cutL < w.lateJhv) w.lateJhv = cutL;
          if (cutL < w.lateJcr) w.lateJcr = cutL;
          if (cutL < w.lateJus) w.lateJus = cutL;
          if (cutL < w.lateAtk) w.lateAtk = cutL;
          if (cutL < w.lateMis) w.lateMis = cutL;
        }
      }
      if (l >= l0 && l < r0) {
        if (w.fastMis < minFastMis) minFastMis = w.fastMis;
        if (w.lateMis > maxLateMis) maxLateMis = w.lateMis;
      }
      return w;
    }, growable: false);

    if (!minFastMis.isFinite) minFastMis = param.fastMis + timingBFrame;
    if (!maxLateMis.isFinite) maxLateMis = param.lateMis + timingBFrame;

    return _JudgeTapChecker(
      lanes: lanes,
      rawLane: rawLane,
      rawWidth: rawWidth,
      targetFrame: targetFrame,
      timingBFrame: timingBFrame,
      minFastMis: minFastMis,
      maxLateMis: maxLateMis,
    );
  }

  final List<_TapWindow> lanes;
  final int rawLane;
  final int rawWidth;
  final double targetFrame;
  final double timingBFrame;
  final double minFastMis;
  final double maxLateMis;
  final List<int> laneTargetCand;

  /// Half-open `[fast, late)` window classifier (`0x00c3c510`).
  _TapJudgeDetail judgeLane(int lane, double dtFrame) {
    final w = lanes[lane.clamp(0, 15)];
    if (dtFrame < w.fastMis) return _TapJudgeDetail.notYet;
    if (dtFrame >= w.lateMis) return _TapJudgeDetail.timeoutMiss;
    final isFast = dtFrame < timingBFrame;
    final fl = isFast ? _FastLateDir.fast : _FastLateDir.late;

    if (dtFrame >= w.fastJhv && dtFrame < w.lateJhv) {
      return _TapJudgeDetail.jhvHit;
    }
    if (dtFrame >= w.fastJcr && dtFrame < w.lateJcr) {
      return _TapJudgeDetail(
        code: isFast ? 5 : 7,
        isHit: true,
        tier: _JudgeTier.justiceCritical,
        flDir: fl,
      );
    }
    if (dtFrame >= w.fastJus && dtFrame < w.lateJus) {
      return _TapJudgeDetail(
        code: isFast ? 4 : 8,
        isHit: true,
        tier: _JudgeTier.justice,
        flDir: fl,
      );
    }
    if (dtFrame >= w.fastAtk && dtFrame < w.lateAtk) {
      return _TapJudgeDetail(
        code: isFast ? 3 : 9,
        isHit: true,
        tier: _JudgeTier.attack,
        flDir: fl,
      );
    }
    return _TapJudgeDetail(
      code: isFast ? 2 : 10,
      isHit: true,
      tier: _JudgeTier.miss,
      flDir: fl,
    );
  }

  /// Pass 1A (`vf[12]`, `0x00c3ec00`): writes `targetFrame.truncate()` (`cvttss2si`) on lanes
  /// where `dt ∈ [lane.fastMis, lane.lateMis)`, reducing into `earliestTargetPerLane`.
  void preJudgeLaneCandidate(double curFrame, List<int> earliestTargetPerLane) {
    final dt = curFrame - targetFrame;
    final candFrame = targetFrame.truncate();
    final l0 = rawLane.clamp(0, 15);
    final r0 = (rawLane + math.max(1, rawWidth)).clamp(0, 16);
    for (int l = 0; l < 16; l++) {
      laneTargetCand[l] = -1;
    }
    for (int l = l0; l < r0; l++) {
      final w = lanes[l];
      if (dt >= w.fastMis && dt < w.lateMis) {
        laneTargetCand[l] = candFrame;
        if (candFrame >= 0 &&
            (earliestTargetPerLane[l] < 0 ||
                candFrame < earliestTargetPerLane[l])) {
          earliestTargetPerLane[l] = candFrame;
        }
      }
    }
  }

  /// Pass 1B (`vf[13]`, `0x00c3c2a0`): collapse `fastJhv = fastJcr` when `|fastJcr - fastJus| < 1e-5`
  /// (and symmetrically on the late side).
  void collapseJhv() {
    final l0 = rawLane.clamp(0, 15);
    final r0 = (rawLane + math.max(1, rawWidth)).clamp(0, 16);
    for (int l = l0; l < r0; l++) {
      final w = lanes[l];
      if ((w.fastJcr - w.fastJus).abs() < 1e-5) {
        w.fastJhv = w.fastJcr;
      }
      if ((w.lateJcr - w.lateJus).abs() < 1e-5) {
        w.lateJhv = w.lateJcr;
      }
    }
  }

  /// Pass 2 (`NotesBase::judgeTap`, `0x00c3f0a0`): leftmost-first exact-lane rising edge scan (`break`
  /// on first hit), then timeout MISS (`dt >= maxLateMis`). Never consumes `ctx.laneTrig16`.
  _TapJudgeDetail? judgeTap(
    _SubstepInputCtx ctx,
    List<int> earliestTargetPerLane,
    double autoplayOffsetFrame,
  ) {
    final dt = ctx.curFrame - targetFrame;
    if (ctx.autoPlay) {
      if (dt >= autoplayOffsetFrame + timingBFrame) {
        return _TapJudgeDetail.jhvHit;
      }
      return null;
    }
    if (dt < minFastMis) return null;

    final l0 = rawLane.clamp(0, 15);
    final r0 = (rawLane + math.max(1, rawWidth)).clamp(0, 16);
    for (int l = l0; l < r0; l++) {
      if (ctx.isLaneTrig(l) &&
          earliestTargetPerLane[l] >= 0 &&
          earliestTargetPerLane[l] == laneTargetCand[l]) {
        final res = judgeLane(l, dt);
        if (res.isHit) {
          return res;
        }
      }
    }
    if (dt >= maxLateMis) {
      return _TapJudgeDetail.timeoutMiss;
    }
    return null;
  }
}

/// Authentic `MineNote` (`0x00c42f70`) `[IN=-2.1F, OUT=+1.0F]` `NG=2.1F` contact integrator.
class _MineState {
  _MineState({
    required this.noteId,
    required this.targetFrame,
    required this.lane,
    required this.width,
  }) : exactLaneMask16 = DartJudgeSession.laneSpanMask16(lane, width);

  final int noteId;
  final double targetFrame;
  final int lane;
  final int width;
  final int exactLaneMask16;

  /// `0` = pending, `1` = exploded (`MISS`), `2` = safe (`JHV`).
  int state = 0;
  double touchAccum = 0.0;

  bool get isFinished => state != 0;

  _RawJudgeOutcome? stepMine(_SubstepInputCtx ctx, NativeJudgeTiming timing) {
    if (state != 0) return null;
    final tNow =
        ctx.curFrame - targetFrame - timing.mine.offset - ctx.timingBFrame;
    final tPrev =
        ctx.prevFrame - targetFrame - timing.mine.offset - ctx.timingBFrame;

    if (ctx.autoPlay) {
      if (tNow >= timing.offset.autoplay) {
        state = 2;
        return _RawJudgeOutcome(
          noteId: noteId,
          noteType: NoteType.damage,
          isAir: false,
          tier: _JudgeTier.justiceHeaven,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: lane,
          width: width,
          scoreCategory: _ScoreCategory.tap,
          sfxStage: 0,
          tickSeq: 0,
          countsForScore: true,
          recordTimingHistory: false,
        );
      }
      return null;
    }

    if (tNow >= timing.mine.inFrame) {
      if ((ctx.laneOn16 & exactLaneMask16) != 0) {
        final dt = math.min(tNow, timing.mine.outFrame) -
            math.max(tPrev, timing.mine.inFrame);
        if (dt > 0.0) {
          touchAccum += dt;
        }
      }
      if (tNow >= 0.0) {
        final remaining = math.max(timing.mine.outFrame - tNow, 0.0);
        if (touchAccum + remaining < timing.mine.ngFrame) {
          state = 2;
          return _RawJudgeOutcome(
            noteId: noteId,
            noteType: NoteType.damage,
            isAir: false,
            tier: _JudgeTier.justiceHeaven,
            flDir: _FastLateDir.none,
            deltaMs: 0.0,
            lane: lane,
            width: width,
            scoreCategory: _ScoreCategory.tap,
            sfxStage: 0,
            tickSeq: 0,
            countsForScore: true,
            recordTimingHistory: false,
          );
        } else if (touchAccum >= timing.mine.ngFrame) {
          state = 1;
          return _RawJudgeOutcome(
            noteId: noteId,
            noteType: NoteType.damage,
            isAir: false,
            tier: _JudgeTier.miss,
            flDir: _FastLateDir.none,
            deltaMs: tNow * kFrame60ToMs,
            lane: lane,
            width: width,
            scoreCategory: _ScoreCategory.tap,
            sfxStage: 0,
            tickSeq: 0,
            countsForScore: true,
            recordTimingHistory: false,
          );
        }
      }
    }
    return null;
  }
}

/// Authentic `FlickNote` (`0x00c444b0`) two-stage dual-checker + 3-stream centroid + `0x01c1ee08` LUT.
class _FlickState {
  _FlickState({
    required this.noteId,
    required this.targetFrame,
    required this.lane,
    required this.width,
    required NativeJudgeTiming timing,
    required double timingBFrame,
    _OverlapCut? tapCut,
  })  : clampedLane = lane.clamp(0, 15),
        clampedWidth = math.max(
          0,
          (lane + math.max(1, width)).clamp(0, 16).toInt() -
              lane.clamp(0, 15).toInt(),
        ),
        tapChecker = _JudgeTapChecker.init(
          param: timing.flickTap,
          rawLane: lane,
          rawWidth: width,
          targetFrame: targetFrame,
          timingBFrame: timingBFrame,
          cut: tapCut,
        ),
        slashChecker = _JudgeTapChecker.init(
          param: timing.flickSlash,
          rawLane: lane,
          rawWidth: width,
          targetFrame: targetFrame,
          timingBFrame: timingBFrame,
        ) {
    final fw = timing.flickForWidth(math.max(1, clampedWidth));
    flickWidth = fw.width;
    flickWidthMove = fw.widthMove;
  }

  /// Authentic read-only table `0x01c1ee08`: `sum = tapGrade + slashGrade -> finalGrade`.
  static const List<int> _sumGradeLut = <int>[0, 1, 1, 2, 2, 4, 4, 4, 4, 4, 0];

  final int noteId;
  final double targetFrame;
  final int lane;
  final int width;
  final int clampedLane;
  final int clampedWidth;
  late final int flickWidth;
  late final double flickWidthMove;

  final _JudgeTapChecker tapChecker;
  final _JudgeTapChecker slashChecker;

  /// `0=waitTap, 1=waitSlash, 2=miss, 3=lateAtk, 4=slashLeft, 5=slashRight`.
  int state = 0;
  _TapJudgeDetail? tapResult;
  double tapDeltaFrame = 0.0;
  double slashDeltaFrame = 0.0;

  /// 3 independent centroid streams: `[0]=row0||row1`, `[1]=row0`, `[2]=row1`.
  final List<bool> hasInitPos = List<bool>.filled(3, false);
  final List<double> minPos = List<double>.filled(3, 0.0);
  final List<double> maxPos = List<double>.filled(3, 0.0);
  final List<double> curPos = List<double>.filled(3, 0.0);

  /// Edge escape flags: `0=none, 1=leftEdge(lane 0), 2=rightEdge(lane 15)`.
  final List<int> edgeFlag = List<int>.filled(3, 0);
  bool finished = false;

  bool get isFinished => finished;

  /// Pass 1A (`0x00c43ef0`): registers candidate ONLY while `state == 0`.
  void preJudgeLaneCandidate(double curFrame, List<int> earliestTargetPerLane) {
    if (state == 0 && !finished) {
      tapChecker.preJudgeLaneCandidate(curFrame, earliestTargetPerLane);
    } else {
      for (int l = 0; l < 16; l++) {
        tapChecker.laneTargetCand[l] = -1;
      }
    }
  }

  /// Pass 1B (`0x00c43f20`): collapses `JHV` on `tapChecker`.
  void collapseJhv() {
    tapChecker.collapseJhv();
  }

  void stepFlick(
    _SubstepInputCtx ctx,
    NativeJudgeTiming timing,
    List<_RawJudgeOutcome> outEvents,
  ) {
    if (finished) return;
    final delta = ctx.curFrame - targetFrame;

    // AutoPlay (`0x00c44504`): commits JHV at `delta >= AUTOPLAY (-0.5F) + TimingB`.
    if (ctx.autoPlay) {
      if (delta >= timing.offset.autoplay + ctx.timingBFrame) {
        state = 4;
        finished = true;
        outEvents.add(_RawJudgeOutcome(
          noteId: noteId,
          noteType: NoteType.flick,
          isAir: false,
          tier: _JudgeTier.justiceHeaven,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: lane,
          width: width,
          scoreCategory: _ScoreCategory.flick,
          sfxStage: 2,
          tickSeq: 1,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
      return;
    }

    // Gate 0: skip before `FLICK.SLASH.FAST_MIS` (`-10F + TimingB`).
    if (delta < slashChecker.minFastMis) return;

    // Stage 1 (`0x00c4462d..0x00c44739`): wait for rising edge on exact span (`FLICK.TAP`, no earliest check!).
    if (state == 0) {
      if (delta >= tapChecker.maxLateMis) {
        state = 2; // TIMEOUT_MISS (+5F default, or CUT-clipped >= +2F)
      } else if (clampedWidth > 0) {
        final lStart = clampedLane;
        final lEnd = clampedLane + clampedWidth - 1;
        for (int l = lStart; l <= lEnd; l++) {
          if (!ctx.isLaneTrig(l)) continue;
          final res = tapChecker.judgeLane(l, delta);
          if (res.isHit) {
            tapResult = res;
            tapDeltaFrame = delta;
            state = 1;
            // Stage 1 pre-play Tap SE (`sfxStage = 1`, non-scoring / no popup).
            outEvents.add(_RawJudgeOutcome(
              noteId: noteId,
              noteType: NoteType.flick,
              isAir: false,
              tier: res.tier,
              flDir: res.flDir,
              deltaMs: (delta - ctx.timingBFrame) * kFrame60ToMs,
              lane: lane,
              width: width,
              scoreCategory: _ScoreCategory.flick,
              sfxStage: 1,
              tickSeq: 0,
              countsForScore: false,
              recordTimingHistory: false,
            ));
            break;
          }
        }
      }
    }

    // Stage 2 (`0x00c4473f..0x00c44a86`): falls through on same substep as Stage 1 hit to seed centroids!
    if (state == 1) {
      if (delta >= slashChecker.maxLateMis) {
        state = 3; // TIMEOUT_TAP_ONLY (+10F default -> LATE ATTACK)
      } else if (clampedWidth > 0) {
        final pad = (flickWidth - clampedWidth + 1) ~/ 2;
        final sStart = (clampedLane - pad).clamp(0, 15);
        final sEnd = (clampedLane + clampedWidth - 1 + pad).clamp(0, 15);

        final count = <int>[0, 0, 0];
        final sum = <double>[0.0, 0.0, 0.0];
        for (int l = sStart; l <= sEnd; l++) {
          final r0 = ctx.isCellOn(l, 0);
          final r1 = ctx.isCellOn(l, 1);
          if (r0 || r1) {
            count[0]++;
            sum[0] += l;
          }
          if (r0) {
            count[1]++;
            sum[1] += l;
          }
          if (r1) {
            count[2]++;
            sum[2] += l;
          }
        }

        // Compute 3-stream centroids + outer-edge escape flags.
        for (int i = 0; i < 3; i++) {
          if (count[i] != 0) {
            curPos[i] = sum[i] / count[i] + 0.5;
            if (clampedLane == 0 && ctx.isLaneOn(0)) {
              edgeFlag[i] = 1;
            } else if (clampedLane + clampedWidth == 16 && ctx.isLaneOn(15)) {
              edgeFlag[i] = 2;
            } else {
              edgeFlag[i] = 0;
            }
          } else {
            if (edgeFlag[i] == 1) {
              curPos[i] = -0.5;
            } else if (edgeFlag[i] == 2) {
              curPos[i] = 16.5;
            }
            edgeFlag[i] = 0;
          }
        }

        // Seed minPos/maxPos on first touch per stream; NEVER reset on lift-off!
        for (int i = 0; i < 3; i++) {
          if (!hasInitPos[i] && count[i] != 0) {
            hasInitPos[i] = true;
            minPos[i] = curPos[i];
            maxPos[i] = curPos[i];
          }
        }

        // Peak-to-peak centroid travel check across all 3 streams.
        for (int i = 0; i < 3; i++) {
          if (!hasInitPos[i]) continue;
          final cur = curPos[i];
          if (cur < minPos[i]) {
            minPos[i] = cur;
            if ((maxPos[i] - cur).abs() >= flickWidthMove - 1e-6) {
              state = 4; // SLASH_LEFT
              slashDeltaFrame = delta;
              break;
            }
          }
          if (cur > maxPos[i]) {
            maxPos[i] = cur;
            if ((cur - minPos[i]).abs() >= flickWidthMove - 1e-6) {
              state = 5; // SLASH_RIGHT
              slashDeltaFrame = delta;
              break;
            }
          }
        }
      }
    }

    // Settlement (`0x00c44a87..0x00c44c5f`).
    if (state < 2) return;
    finished = true;

    _JudgeTier finalTier = _JudgeTier.miss;
    _FastLateDir finalFl = _FastLateDir.late;
    int sfxStage = 0;
    double reportDeltaMs = (delta - ctx.timingBFrame) * kFrame60ToMs;

    switch (state) {
      case 2: // Stage 1 timeout -> MISS (LATE)
        finalTier = _JudgeTier.miss;
        finalFl = _FastLateDir.late;
        sfxStage = 0;
        break;
      case 3: // Stage 2 timeout -> LATE ATTACK
        finalTier = _JudgeTier.attack;
        finalFl = _FastLateDir.late;
        sfxStage = 0;
        break;
      case 4:
      case 5:
        final tapRes = tapResult!;
        final tapGrade = tapRes.tier.index;
        var tapFl = tapRes.flDir;
        // Authentic `0x00c44b19`: evaluate `slashChecker` grade only; NEVER read `slashFL`!
        final slashRes = slashChecker.judgeLane(clampedLane, slashDeltaFrame);
        final slashGrade = slashRes.tier.index;

        int sum = tapGrade + slashGrade;
        if (sum < 3) {
          sum = 3;
          tapFl = _FastLateDir.late;
        }
        final finalGradeIdx = _sumGradeLut[sum.clamp(0, 10)];
        finalTier = _JudgeTier.values[finalGradeIdx];
        finalFl =
            finalTier == _JudgeTier.justiceHeaven ? _FastLateDir.none : tapFl;
        sfxStage = finalTier != _JudgeTier.miss ? 2 : 0;
        if (finalTier == _JudgeTier.justiceHeaven) {
          reportDeltaMs = 0.0;
        } else {
          final tapEffMs = (tapDeltaFrame - ctx.timingBFrame) * kFrame60ToMs;
          final slashEffMs =
              (slashDeltaFrame - ctx.timingBFrame) * kFrame60ToMs;
          if (finalFl == _FastLateDir.fast) {
            reportDeltaMs = -tapEffMs.abs();
          } else if (finalFl == _FastLateDir.late) {
            reportDeltaMs = tapEffMs > 0.0 ? tapEffMs : math.max(0.0, slashEffMs);
          } else {
            reportDeltaMs = 0.0;
          }
        }
        break;
    }

    outEvents.add(_RawJudgeOutcome(
      noteId: noteId,
      noteType: NoteType.flick,
      isAir: false,
      tier: finalTier,
      flDir: finalFl,
      deltaMs: reportDeltaMs,
      lane: lane,
      width: width,
      scoreCategory: _ScoreCategory.flick,
      sfxStage: sfxStage,
      tickSeq: 1,
      countsForScore: true,
      recordTimingHistory: false,
    ));
  }
}

// ============================================================================
// KeepChecker, SlidePreCalc, & Hold/HeavenHold/Slide Body (`0x00c3d940`, `0x00b3e1a0`)
// ============================================================================

/// Authentic `chusanApp.exe` `KeepChecker` (`0x00c3ced0`, `0x00c3d160`, `0x00c3d940`, `0x00c3c660`, `0x00c3d6f0`).
class _KeepChecker {
  _KeepChecker({
    required this.startOffsetFrame,
    required this.keepOffsetFrame,
    required this.endFrame,
    required this.thresholds,
  });

  factory _KeepChecker.initGround(
    KeepTimingParam keep,
    double headMinFastMis,
    double durationFrame,
  ) {
    return _KeepChecker(
      startOffsetFrame: keep.offset + headMinFastMis,
      keepOffsetFrame: keep.offset,
      endFrame: math.max(durationFrame + keep.offset, keep.offset),
      thresholds: <double>[
        keep.keepJhv,
        keep.keepJcr,
        keep.keepJus,
        keep.keepAtk,
      ],
    );
  }

  factory _KeepChecker.initAir(
    AirHoldTimingParam airHold,
    double headFastMis,
    double durationFrame,
  ) {
    return _KeepChecker(
      startOffsetFrame: airHold.offset + headFastMis,
      keepOffsetFrame: airHold.offset,
      endFrame: math.max(durationFrame + airHold.offset, airHold.offset),
      thresholds: <double>[
        airHold.keepJhv,
        airHold.keepJcr,
        airHold.keepJus,
        airHold.keepAtk,
      ],
    );
  }

  final double startOffsetFrame;
  final double keepOffsetFrame;
  final double endFrame;
  final List<double> thresholds;
  bool everHeld = false;
  double lastHeldFrame = 0.0;
  double lastUpdateFrame = 0.0;
  double maxReleaseSpan = 0.0;

  /// Returns instantaneous level (`-1`=pre-window, `0`=JHV lit, `1..4`=decayed/dim).
  int update(double elapsedFrame, bool isHeld) {
    if (elapsedFrame < startOffsetFrame) return -1;
    final clamped = math.min(endFrame, elapsedFrame);
    everHeld = everHeld || isHeld;
    lastUpdateFrame = clamped;
    if (isHeld) {
      lastHeldFrame = clamped;
    }
    final curRel = clamped - math.max(lastHeldFrame, keepOffsetFrame);
    if (curRel > maxReleaseSpan) {
      maxReleaseSpan = curRel;
    }
    if (!everHeld) return 4;
    for (int i = 0; i < 4; i++) {
      if (curRel <= thresholds[i] + 1e-6) return i;
    }
    return 4;
  }

  /// Immediate tick settlement query (`0x00c3c660`): evaluates `maxReleaseSpan`, zero late rescue.
  int getWorstLevel() {
    if (lastUpdateFrame < keepOffsetFrame) return -1;
    if (!everHeld) return 4;
    for (int i = 0; i < 4; i++) {
      if (maxReleaseSpan <= thresholds[i] + 1e-6) return i;
    }
    return 4;
  }

  /// Reset peak release span after EVERY `ProgJudge` tick (including `isJudge == false`, `0x00c3d6f0`).
  void resetMaxRelease() {
    maxReleaseSpan =
        lastUpdateFrame - math.max(lastHeldFrame, keepOffsetFrame);
  }

  static _JudgeTier levelToTier(int level) {
    switch (level) {
      case 0:
        return _JudgeTier.justiceHeaven;
      case 1:
        return _JudgeTier.justiceCritical;
      case 2:
        return _JudgeTier.justice;
      case 3:
        return _JudgeTier.attack;
      default:
        return _JudgeTier.miss;
    }
  }
}

class _SlideLaneTiming {
  const _SlideLaneTiming({
    required this.enabled,
    required this.trigStart,
    required this.areaStart,
    required this.areaEnd,
    required this.trigEnd,
  });

  static const _SlideLaneTiming disabled = _SlideLaneTiming(
    enabled: false,
    trigStart: 0.0,
    areaStart: 0.0,
    areaEnd: 0.0,
    trigEnd: 0.0,
  );

  final bool enabled;
  final double trigStart;
  final double areaStart;
  final double areaEnd;
  final double trigEnd;
}

class _SlideSegmentPreCalc {
  const _SlideSegmentPreCalc({
    required this.segTrigStart,
    required this.segAreaStart,
    required this.segAreaEnd,
    required this.segTrigEnd,
    required this.lanes,
  });

  final double segTrigStart;
  final double segAreaStart;
  final double segAreaEnd;
  final double segTrigEnd;
  final List<_SlideLaneTiming> lanes;
}

/// Authentic `SlidePreCalc` (`0x00b3e1a0`): pure piecewise-linear segments, strict axis-aligned
/// bounding-box culling (straight 1..3-lane slides NEVER widen!), `extra=0.45`, `AREA ±3F`, `TRIG ±9F`.
class _SlidePreCalc {
  const _SlidePreCalc({
    required this.minTrigFast,
    required this.segments,
  });

  final double minTrigFast;
  final List<_SlideSegmentPreCalc> segments;

  factory _SlidePreCalc.build(
    ChartNote note,
    NativeJudgeTiming timing,
    double timingBFrame,
  ) {
    final pts = note.slidePoints.length >= 2
        ? note.slidePoints
        : <SlideControlPoint>[
            SlideControlPoint(
              timeMs: note.timeMs,
              lane: note.lane.toDouble(),
              width: math.max(1, note.width).toDouble(),
            ),
            SlideControlPoint(
              timeMs: note.effectiveEndMs,
              lane: note.lane.toDouble(),
              width: math.max(1, note.width).toDouble(),
            ),
          ];

    final segs = <_SlideSegmentPreCalc>[];
    double minTrigFast = double.infinity;

    for (int k = 0; k < pts.length - 1; k++) {
      final p0 = pts[k];
      final p1 = pts[k + 1];
      final l0 = p0.lane;
      final w0 = math.max(1.0, p0.width);
      final r0 = l0 + w0;
      final t0 = p0.timeMs * kMsToFrame60;

      final l1 = p1.lane;
      final w1 = math.max(1.0, p1.width);
      final r1 = l1 + w1;
      final t1 = p1.timeMs * kMsToFrame60;

      final wIdx0 = w0.round().clamp(1, 16);
      final wIdx1 = w1.round().clamp(1, 16);
      final tbl0 = timing.slideForWidth(wIdx0);
      final tbl1 = timing.slideForWidth(wIdx1);
      final extra0 = math.max(0.0, (tbl0.width - wIdx0) * 0.5);
      final extra1 = math.max(0.0, (tbl1.width - wIdx1) * 0.5);

      final tf0 = tbl0.trigFast + timingBFrame;
      final af0 = tbl0.areaFast + timingBFrame;
      final al0 = tbl0.areaLate + timingBFrame;
      final tl0 = tbl0.trigLate + timingBFrame;

      final tf1 = tbl1.trigFast + timingBFrame;
      final af1 = tbl1.areaFast + timingBFrame;
      final al1 = tbl1.areaLate + timingBFrame;
      final tl1 = tbl1.trigLate + timingBFrame;

      final segTrigStart = t0 + tf0;
      final segAreaStart = t0 + af0;
      final segAreaEnd = t1 + al1;
      final segTrigEnd = t1 + tl1;
      if (segTrigStart < minTrigFast) minTrigFast = segTrigStart;

      final laneWins = List<_SlideLaneTiming>.generate(16, (c) {
        // Strict axis-aligned bounding-box culling (`0x00b3e808..0x00b3e847`):
        // straight 1..3-lane slides NEVER widen outside `[min(L0,L1), max(R0,R1))`!
        if ((c < l0 && c < l1) || (c >= r0 && c >= r1)) {
          return _SlideLaneTiming.disabled;
        }

        double trigStart = t0 + tf0;
        double areaStart = t0 + af0;
        double areaEnd = t1 + al1;
        double trigEnd = t1 + tl1;
        final cx = c + 0.5;

        // Slide-in leading edge (`0x00b3e873..0x00b3e9b7`):
        if (c < l0 || c >= r0) {
          final double e0;
          final double e1;
          if (c >= r0) {
            e0 = r0 + extra0;
            e1 = r1 + extra1;
          } else {
            e0 = l0 - extra0;
            e1 = l1 - extra1;
          }
          final d0 = (cx - e0).abs();
          final d1 = (cx - e1).abs();
          final denom = d0 + d1;
          if (denom > 1e-6) {
            final inv = 1.0 / denom;
            final wt0 = d1 * inv;
            final wt1 = d0 * inv;
            final tEnter = wt0 * t0 + wt1 * t1;
            trigStart = tEnter + (wt0 * tf0 + wt1 * tf1);
            areaStart = tEnter + (wt0 * af0 + wt1 * af1);
          }
        }

        // Slide-out trailing edge (`0x00b3e9cf..0x00b3eaf4`):
        if (c < l1 || c >= r1) {
          final double e0;
          final double e1;
          if (c < l1) {
            e0 = l0 - extra0;
            e1 = l1 - extra1;
          } else {
            e0 = r0 + extra0;
            e1 = r1 + extra1;
          }
          final d0 = (cx - e0).abs();
          final d1 = (cx - e1).abs();
          final denom = d0 + d1;
          if (denom > 1e-6) {
            final inv = 1.0 / denom;
            final wt0 = d1 * inv;
            final wt1 = d0 * inv;
            final tExit = wt0 * t0 + wt1 * t1;
            areaEnd = tExit + (wt0 * al0 + wt1 * al1);
            trigEnd = tExit + (wt0 * tl0 + wt1 * tl1);
          }
        }

        return _SlideLaneTiming(
          enabled: true,
          trigStart: trigStart,
          areaStart: areaStart,
          areaEnd: areaEnd,
          trigEnd: trigEnd,
        );
      }, growable: false);

      segs.add(_SlideSegmentPreCalc(
        segTrigStart: segTrigStart,
        segAreaStart: segAreaStart,
        segAreaEnd: segAreaEnd,
        segTrigEnd: segTrigEnd,
        lanes: laneWins,
      ));
    }

    if (!minTrigFast.isFinite) {
      minTrigFast = note.timeMs * kMsToFrame60 - 9.0 + timingBFrame;
    }

    return _SlidePreCalc(
      minTrigFast: minTrigFast,
      segments: segs,
    );
  }

  /// Evaluates per-lane state across active segments (`0`=disabled, `1`=`<trig`, `2`=`>trig`,
  /// `3`=pre-TRIG `[-9F,-3F)`, `4`=post-TRIG `(+3F,+9F]`, `5`=AREA `[-3F,+3F]`).
  void evalLaneStates(double curFrame, List<int> outStates) {
    for (int c = 0; c < 16; c++) {
      outStates[c] = 0;
    }
    for (final seg in segments) {
      if (curFrame < seg.segTrigStart || curFrame > seg.segTrigEnd) continue;
      for (int c = 0; c < 16; c++) {
        if (outStates[c] == 5) continue;
        final lw = seg.lanes[c];
        if (!lw.enabled) continue;
        final int st;
        if (curFrame < lw.trigStart) {
          st = 1;
        } else if (curFrame < lw.areaStart) {
          st = 3;
        } else if (curFrame <= lw.areaEnd) {
          st = 5;
        } else if (curFrame <= lw.trigEnd) {
          st = 4;
        } else {
          st = 2;
        }
        if (st > outStates[c]) outStates[c] = st;
      }
    }
  }
}

/// Unified ground sustain state for `HoldNote` (`HLD`/`HXD`), `HeavenHoldNote` (`HHD`/`HHX`),
/// and `SlideNote` (`SLD`/`SLC`/`SXD`/`SXC`) with head/body decoupling and 32-cell `canKeepCell`.
class _GroundSustainState {
  _GroundSustainState({
    required this.note,
    required this.isSlide,
    required this.headChecker,
    required this.headFinished,
    required this.keepChecker,
    required this.slidePreCalc,
    required this.progTicks,
    required this.hasBody,
  })  : startFrame = note.timeMs * kMsToFrame60,
        endFrame = math.max(note.effectiveEndMs, note.timeMs) * kMsToFrame60,
        canKeepCell = List<List<bool>>.generate(
          16,
          (_) => List<bool>.filled(2, false),
          growable: false,
        ),
        bodyCompleted = !hasBody;

  final ChartNote note;
  final bool isSlide;
  final _JudgeTapChecker headChecker;
  bool headFinished;
  final _KeepChecker keepChecker;
  final _SlidePreCalc? slidePreCalc;
  final List<ProgJudgeTick> progTicks;
  final bool hasBody;
  final double startFrame;
  final double endFrame;
  final List<List<bool>> canKeepCell;

  int nextTickIdx = 0;
  bool isLit = false;
  bool bodyCompleted;

  bool get isCompleted => headFinished && bodyCompleted;

  static final List<int> _scratchLaneStates = List<int>.filled(16, 0);

  void preJudgeLaneCandidate(double curFrame, List<int> earliestTargetPerLane) {
    if (!headFinished) {
      headChecker.preJudgeLaneCandidate(curFrame, earliestTargetPerLane);
    }
  }

  void collapseJhv() {
    if (!headFinished) {
      headChecker.collapseJhv();
    }
  }

  void step(
    _SubstepInputCtx ctx,
    NativeJudgeTiming timing,
    List<int> earliestTargetPerLane,
    List<_RawJudgeOutcome> outEvents,
  ) {
    // 1. Head judgement (completely decoupled from body!).
    if (!headFinished) {
      final res = headChecker.judgeTap(
        ctx,
        earliestTargetPerLane,
        timing.offset.autoplay,
      );
      if (res != null) {
        headFinished = true;
        final dt = ctx.curFrame - startFrame;
        final isExHead = note.isEx;
        final isHit = res.tier != _JudgeTier.miss;
        final effTier =
            (isExHead && isHit) ? _JudgeTier.justiceHeaven : res.tier;
        final effFl =
            effTier == _JudgeTier.justiceHeaven ? _FastLateDir.none : res.flDir;
        final deltaMs = (ctx.autoPlay || (isExHead && isHit))
            ? 0.0
            : (dt - ctx.timingBFrame) * kFrame60ToMs;
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: note.type,
          isAir: false,
          tier: effTier,
          flDir: effFl,
          deltaMs: deltaMs,
          lane: note.lane,
          width: note.width,
          scoreCategory: _ScoreCategory.tap, // HoldHead/SlideHead/HeavenHoldHead -> Cat 0!
          sfxStage: 0,
          tickSeq: 0,
          countsForScore: true,
          recordTimingHistory: !ctx.autoPlay && !isExHead && isHit,
        ));
      }
    }

    // 2. Body judgement (runs independently even when head is missed -> zero +100ms blind spot!).
    if (!bodyCompleted) {
      if (isSlide && slidePreCalc != null) {
        _stepSlideBody(ctx, outEvents);
      } else {
        _stepHoldBody(ctx, outEvents);
      }
    }
  }

  void _stepHoldBody(
    _SubstepInputCtx ctx,
    List<_RawJudgeOutcome> outEvents,
  ) {
    final headTime = startFrame + ctx.timingBFrame;
    final endTime = endFrame + ctx.timingBFrame;
    if (ctx.curFrame < startFrame + headChecker.minFastMis) {
      isLit = false;
      return;
    }

    final activeBody = ctx.curFrame >= headTime;
    bool isHeld = ctx.autoPlay && activeBody;

    // Hold & HeavenHold both check exact fixed `[lane, lane + width)` (`tol = 0`).
    final l0 = note.lane.clamp(0, 15);
    final r0 = (note.lane + math.max(1, note.width)).clamp(0, 16);
    for (int col = l0; col < r0; col++) {
      final p0 = ctx.isCellOn(col, 0);
      final p1 = ctx.isCellOn(col, 1);
      final inheritedKeep = (p0 && ctx.wasKeepClaimed(col, 0)) ||
          (p1 && ctx.wasKeepClaimed(col, 1));
      if (inheritedKeep) {
        canKeepCell[col][0] = canKeepCell[col][0] || p0;
        canKeepCell[col][1] = canKeepCell[col][1] || p1;
      } else {
        canKeepCell[col][0] =
            canKeepCell[col][0] || !p0 || ctx.isCellTrig(col, 0);
        canKeepCell[col][1] =
            canKeepCell[col][1] || !p1 || ctx.isCellTrig(col, 1);
      }
      if (activeBody) {
        if (canKeepCell[col][0] && p0) {
          ctx.markKeepClaimed(col, 0);
          isHeld = true;
        }
        if (canKeepCell[col][1] && p1) {
          ctx.markKeepClaimed(col, 1);
          isHeld = true;
        }
      }
    }

    // Ground KeepChecker: `elapsed = curFrame - headTime` (mid ticks NOT shifted by -0.5F!).
    final curLevel = keepChecker.update(ctx.curFrame - headTime, isHeld);
    if (!activeBody) {
      isLit = false;
      return;
    }
    isLit = curLevel == 0;

    while (nextTickIdx < progTicks.length) {
      final tk = progTicks[nextTickIdx];
      if (ctx.curFrame < tk.timeMs * kMsToFrame60 + ctx.timingBFrame) break;
      final tier = ctx.autoPlay
          ? _JudgeTier.justiceHeaven
          : _KeepChecker.levelToTier(keepChecker.getWorstLevel());
      // MUST call `resetMaxRelease()` on EVERY tick including `isJudge == false`!
      keepChecker.resetMaxRelease();
      if (tk.isJudge) {
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: note.type,
          isAir: false,
          tier: tier,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: note.lane,
          width: note.width,
          scoreCategory: _ScoreCategory.hold,
          sfxStage: 0,
          tickSeq: nextTickIdx + 1,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
      nextTickIdx++;
    }

    if (nextTickIdx >= progTicks.length && ctx.curFrame >= endTime) {
      bodyCompleted = true;
      isLit = false;
    }
  }

  void _stepSlideBody(
    _SubstepInputCtx ctx,
    List<_RawJudgeOutcome> outEvents,
  ) {
    final pre = slidePreCalc!;
    final headTime = startFrame + ctx.timingBFrame;
    final endTime = endFrame + ctx.timingBFrame;
    if (ctx.curFrame < pre.minTrigFast) {
      isLit = false;
      return;
    }

    pre.evalLaneStates(ctx.curFrame, _scratchLaneStates);
    bool isHeld = ctx.autoPlay && ctx.curFrame >= headTime;

    for (int c = 0; c < 16; c++) {
      final st = _scratchLaneStates[c];
      final p0 = ctx.isCellOn(c, 0);
      final p1 = ctx.isCellOn(c, 1);

      if (st == 3 || st == 4 || st == 5) {
        // Inside `TRIG [-9F, +9F]`: allow `canKeepCell` arming & handover.
        final inheritedKeep = (p0 && ctx.wasKeepClaimed(c, 0)) ||
            (p1 && ctx.wasKeepClaimed(c, 1));
        if (inheritedKeep) {
          canKeepCell[c][0] = canKeepCell[c][0] || p0;
          canKeepCell[c][1] = canKeepCell[c][1] || p1;
        } else {
          canKeepCell[c][0] = canKeepCell[c][0] || !p0 || ctx.isCellTrig(c, 0);
          canKeepCell[c][1] = canKeepCell[c][1] || !p1 || ctx.isCellTrig(c, 1);
        }
      } else {
        // Outside `TRIG ±9F`: force clear every substep (`0x00c322ed`)!
        canKeepCell[c][0] = false;
        canKeepCell[c][1] = false;
      }

      if (st == 5) {
        // Inside `AREA [-3F, +3F]`: counts as valid hold & claims cell for handover.
        if (canKeepCell[c][0] && p0) {
          ctx.markKeepClaimed(c, 0);
          isHeld = true;
        }
        if (canKeepCell[c][1] && p1) {
          ctx.markKeepClaimed(c, 1);
          isHeld = true;
        }
      }
    }

    final curLevel = keepChecker.update(ctx.curFrame - headTime, isHeld);
    if (ctx.curFrame < headTime) {
      isLit = false;
      return;
    }
    isLit = curLevel == 0;

    while (nextTickIdx < progTicks.length) {
      final tk = progTicks[nextTickIdx];
      if (ctx.curFrame < tk.timeMs * kMsToFrame60 + ctx.timingBFrame) break;
      final tier = ctx.autoPlay
          ? _JudgeTier.justiceHeaven
          : _KeepChecker.levelToTier(keepChecker.getWorstLevel());
      // MUST call `resetMaxRelease()` on EVERY tick including `isJudge == false`!
      keepChecker.resetMaxRelease();
      if (tk.isJudge) {
        final (tickLane, tickWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, tk.timeMs);
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: note.type,
          isAir: false,
          tier: tier,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: tickLane.round().clamp(0, 15),
          width: tickWidth.round().clamp(1, 16),
          scoreCategory: _ScoreCategory.slide,
          sfxStage: 0,
          tickSeq: nextTickIdx + 1,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
      nextTickIdx++;
    }

    if (nextTickIdx >= progTicks.length && ctx.curFrame >= endTime) {
      bodyCompleted = true;
      isLit = false;
    }
  }
}

// ============================================================================
// 6-Beam IR AirInputState, JudgeAirChecker, & Air Family (`0x00c51e10`, `0x00c3be50`)
// ============================================================================

/// Authentic 6-beam IR `InputManager` air pipeline (`0x00c51e10`, `0x00c52527..0x00c52da0`).
class _AirInputState {
  _AirInputState(NativeJudgeTiming timing, bool is120Hz)
      : disLog = math.max(1, timing.air.disLog) * (is120Hz ? 2 : 1),
        disLimit =
            is120Hz ? (timing.air.disLimit * 2 + 1) : timing.air.disLimit,
        modeLogs = List<int>.generate(8, (i) {
          if (i == 7) return is120Hz ? 2 : 1;
          return math.max(1, timing.airCategories[i].log) * (is120Hz ? 2 : 1);
        }, growable: false);

  final int disLog;
  final int disLimit;
  final List<int> modeLogs;

  final List<int> rawHistory = <int>[];
  final List<int> deltaHistory = <int>[];
  int disabledMask6 = 0;
  bool prevBlockAutoDisable = false;
  bool curBlockAutoDisable = false;
  int handHeight = 65;
  final List<bool> airTrig = List<bool>.filled(8, false);

  void setBlockAutoDisable() {
    curBlockAutoDisable = true;
  }

  void step(int rawAirMask6, int airMotion, NativeJudgeTiming timing) {
    prevBlockAutoDisable = curBlockAutoDisable;
    curBlockAutoDisable = false;

    final rawMask = rawAirMask6 & 0x3F;
    final window = math.min(rawHistory.length, disLog);
    final counts = List<int>.filled(6, 0);
    for (int k = 0; k < window; k++) {
      final h = rawHistory[rawHistory.length - 1 - k];
      for (int b = 0; b < 6; b++) {
        if ((h & (1 << b)) != 0) counts[b]++;
      }
    }

    // Verified V-04 (`0x00c526d2`): `blockAutoDisable` ONLY blocks NEW disables (`|=`),
    // NEVER blocks un-disabling (`&= ~`) when `counts[b] < disLimit`!
    for (int b = 0; b < 6; b++) {
      final bit = 1 << b;
      if (!prevBlockAutoDisable && counts[b] >= disLimit) {
        disabledMask6 |= bit;
      }
      if (counts[b] < disLimit) {
        disabledMask6 &= ~bit;
      }
    }

    final validMask = rawMask & (~disabledMask6 & 0x3F);
    rawHistory.add(rawMask);
    final rawCap = math.max(disLog, 64);
    if (rawHistory.length > rawCap) {
      rawHistory.removeAt(0);
    }

    // Exact 6-beam -> handHeight mapping (`65..215`, `0x00c5280a..0x00c52a01`).
    final prevHeight = handHeight;
    final int nextHeight;
    switch (validMask) {
      case 0x00:
        // Above-top-beam (`prev >= 140` -> `215 > 205`) genuinely breaks AirHold!
        nextHeight = prevHeight >= 140 ? 215 : 65;
        break;
      case 0x01:
        nextHeight = 75;
        break;
      case 0x03:
        nextHeight = 95;
        break;
      case 0x30:
        nextHeight = 185;
        break;
      case 0x20:
        nextHeight = 205;
        break;
      default:
        int sumIdx = 0;
        int popcnt = 0;
        for (int b = 0; b < 6; b++) {
          if ((validMask & (1 << b)) != 0) {
            sumIdx += b;
            popcnt++;
          }
        }
        nextHeight = popcnt > 0 ? ((sumIdx / popcnt) * 20.0).floor() + 90 : 140;
        break;
    }

    handHeight = nextHeight;

    // Single-frame jump clamp `|delta| > 50 => 0` (`0x00c52a01..0x00c52a1e`).
    int delta = nextHeight - prevHeight;
    if (delta > 50 || delta < -50) {
      delta = 0;
    }
    // Mobile synthetic swipe hint (`airMotion != 0`) injects nominal `±25` delta into
    // the authentic `LOG` sliding window while preserving pure 6-beam IR when `airMotion == 0`.
    if (airMotion != 0 && delta.abs() < 25) {
      delta = airMotion > 0 ? 25 : -25;
    }

    deltaHistory.add(delta);
    int maxLog = 64;
    for (final l in modeLogs) {
      if (l > maxLog) maxLog = l;
    }
    if (deltaHistory.length > maxLog) {
      deltaHistory.removeAt(0);
    }

    // `airTrig[7]`: AIRHOLD KEEP (`75 <= handHeight <= 205`).
    airTrig[7] = handHeight >= timing.airHold.heightDown &&
        handHeight <= timing.airHold.heightUp;

    // `airTrig[0..6]`: sliding-window `LOG` frames (`sumAbs >= 25`, direction-agnostic, read-only).
    for (int cat = 0; cat < 7; cat++) {
      final p = timing.airCategories[cat];
      final n = math.min(deltaHistory.length, modeLogs[cat]);
      int sumAbs = 0;
      int sumUp = 0;
      int sumDown = 0;
      for (int k = 0; k < n; k++) {
        final d = deltaHistory[deltaHistory.length - 1 - k];
        sumAbs += d.abs();
        if (d > 0) sumUp += d;
        if (d < 0) sumDown += -d;
      }
      airTrig[cat] = sumAbs >= p.heightAbs ||
          sumUp >= p.heightUp ||
          sumDown >= p.heightDown;
    }
  }
}

/// Authentic `JudgeAirChecker` (`0x00c3c6c0`, `0x00c3d080`, `0x00c3c510`, `0x00c3be50`).
class _JudgeAirChecker {
  _JudgeAirChecker({
    required this.airCat,
    required this.airMode,
    required this.centerOff,
    required this.fastMis,
    required this.fastAtk,
    required this.fastJus,
    required this.fastJcr,
    required this.fastJhv,
    required this.lateJhv,
    required this.lateJcr,
    required this.lateJus,
    required this.lateAtk,
    required this.lateMis,
  });

  /// Authentic `0x01c1e550` priority table for detail codes `0..11`.
  static const List<int> _detailPrio = <int>[
    0, // 0 NONE
    1, // 1 WAITING
    4, // 2 FAST_MIS
    6, // 3 FAST_ATK
    8, // 4 FAST_JUS
    10, // 5 FAST_JCR
    11, // 6 JHV
    9, // 7 LATE_JCR
    7, // 8 LATE_JUS
    5, // 9 LATE_ATK
    3, // 10 LATE_MIS
    2, // 11 THROUGH_MIS
  ];

  /// Authentic parent-note mapping (`0x00c3d080`):
  /// - `Hold`/`HeavenHold`/`Slide` -> `AIR.KEEPUP (0)` / `AIR.KEEPDOWN (1)` (Slide is KEEP, NEVER FLICK!)
  /// - `Flick` -> `AIR.FLICKUP (4)` / `AIR.FLICKDOWN (5)`
  /// - `Tap`/`ExTap`/`Mine`/`null` -> `AIR.TAPUP (2)` / `AIR.TAPDOWN (3)`
  static int resolveAirCategory(bool isUp, NoteType? parentType) {
    if (parentType == NoteType.hold ||
        parentType == NoteType.slide ||
        parentType == NoteType.slideCurve) {
      return isUp ? 0 : 1;
    }
    if (parentType == NoteType.flick) {
      return isUp ? 4 : 5;
    }
    return isUp ? 2 : 3;
  }

  factory _JudgeAirChecker.init(
    int airCat,
    NativeJudgeTiming timing,
    double timingBFrame,
  ) {
    final cat = airCat.clamp(0, 7);
    final p = timing.airCategory(cat);
    // Table `0x01914cdc`: `[0, 1, 2, 3, 4, 5, 6, 6]` -> `AIR.LADDER (7)` maps to `mode 6`!
    final airMode = cat == 7 ? 6 : cat;
    final centerOff = timingBFrame + timing.air.offset + p.offset;
    return _JudgeAirChecker(
      airCat: cat,
      airMode: airMode,
      centerOff: centerOff,
      fastMis: p.fastMis + centerOff,
      fastAtk: p.fastAtk + centerOff,
      fastJus: p.fastJus + centerOff,
      fastJcr: p.fastJcr + centerOff,
      fastJhv: p.fastJhv + centerOff,
      lateJhv: p.lateJhv + centerOff,
      lateJcr: p.lateJcr + centerOff,
      lateJus: p.lateJus + centerOff,
      lateAtk: p.lateAtk + centerOff,
      lateMis: p.lateMis + centerOff,
    );
  }

  final int airCat;
  final int airMode;
  final double centerOff;
  final double fastMis;
  final double fastAtk;
  final double fastJus;
  final double fastJcr;
  final double fastJhv;
  final double lateJhv;
  final double lateJcr;
  final double lateJus;
  final double lateAtk;
  final double lateMis;

  int bestDetail = 0;
  int finalDetail = 0;
  bool decided = false;

  int _evalWindow(double dtFrame) {
    final isFast = dtFrame < centerOff;
    if (dtFrame >= fastJhv && dtFrame < lateJhv) return 6;
    if (dtFrame >= fastJcr && dtFrame < lateJcr) return isFast ? 5 : 7;
    if (dtFrame >= fastJus && dtFrame < lateJus) return isFast ? 4 : 8;
    if (dtFrame >= fastAtk && dtFrame < lateAtk) return isFast ? 3 : 9;
    if (dtFrame >= fastMis && dtFrame < lateMis) return isFast ? 2 : 10;
    return dtFrame < fastMis ? 0 : 11;
  }

  /// Deferred best-latch evaluator (`0x00c3be50`, verified V-03).
  int checkJudge(double dtFrame, bool triggered) {
    final raw = _evalWindow(dtFrame);
    if (triggered && _detailPrio[raw] >= _detailPrio[bestDetail]) {
      bestDetail = raw;
    }
    if (dtFrame < fastMis) return 0;
    if (dtFrame < centerOff) return 1; // Never commit before centerOff -> allows upgrade!
    if (bestDetail == 6) {
      finalDetail = 6;
      decided = true;
      return 6;
    }
    if (dtFrame >= lateMis) {
      // Verified V-03 (`0x00c3bedd`): unconditionally returns 11 (`THROUGH_MIS`).
      finalDetail = 11;
      decided = true;
      return 11;
    }
    if (_detailPrio[bestDetail] > _detailPrio[raw]) {
      finalDetail = bestDetail;
      decided = true;
      return bestDetail;
    }
    if (triggered) {
      finalDetail = raw;
      decided = true;
      return raw;
    }
    return 1;
  }

  static (_JudgeTier tier, _FastLateDir fl) detailToTierFl(int detail) {
    switch (detail) {
      case 6:
        return (_JudgeTier.justiceHeaven, _FastLateDir.none);
      case 5:
        return (_JudgeTier.justiceCritical, _FastLateDir.fast);
      case 7:
        return (_JudgeTier.justiceCritical, _FastLateDir.late);
      case 4:
        return (_JudgeTier.justice, _FastLateDir.fast);
      case 8:
        return (_JudgeTier.justice, _FastLateDir.late);
      case 3:
        return (_JudgeTier.attack, _FastLateDir.fast);
      case 9:
        return (_JudgeTier.attack, _FastLateDir.late);
      case 2:
        return (_JudgeTier.miss, _FastLateDir.fast);
      case 10:
      case 11:
        return (_JudgeTier.miss, _FastLateDir.late);
      default:
        return (_JudgeTier.miss, _FastLateDir.none);
    }
  }
}

class _AirNoteState {
  _AirNoteState({
    required this.note,
    required this.checker,
  }) : targetFrame = note.timeMs * kMsToFrame60;

  final ChartNote note;
  final double targetFrame;
  final _JudgeAirChecker checker;
  bool finished = false;

  void step(
    _SubstepInputCtx ctx,
    _AirInputState airInput,
    NativeJudgeTiming timing,
    List<_RawJudgeOutcome> outEvents,
  ) {
    if (finished) return;
    final dt = ctx.curFrame - targetFrame;
    if (ctx.autoPlay) {
      if (dt >= timing.offset.autoplay + ctx.timingBFrame) {
        finished = true;
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: note.type,
          isAir: true,
          tier: _JudgeTier.justiceHeaven,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: note.lane,
          width: note.width,
          scoreCategory: _ScoreCategory.air,
          sfxStage: 0,
          tickSeq: 0,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
      return;
    }

    if (dt >= checker.fastMis && dt < checker.lateMis) {
      airInput.setBlockAutoDisable();
    }
    final detail = checker.checkJudge(dt, ctx.airTrig[checker.airMode]);
    if (detail >= 2) {
      finished = true;
      final (tier, fl) = _JudgeAirChecker.detailToTierFl(detail);
      final deltaMs = tier == _JudgeTier.justiceHeaven
          ? 0.0
          : (dt - checker.centerOff) * kFrame60ToMs;
      outEvents.add(_RawJudgeOutcome(
        noteId: note.id,
        noteType: note.type,
        isAir: true,
        tier: tier,
        flDir: fl,
        deltaMs: deltaMs,
        lane: note.lane,
        width: note.width,
        scoreCategory: _ScoreCategory.air,
        sfxStage: 0,
        tickSeq: 0,
        countsForScore: true,
        recordTimingHistory: false,
      ));
    }
  }
}

class _AirHoldSlideState {
  _AirHoldSlideState({
    required this.note,
    required this.headChecker,
    required this.headFinished,
    required this.keepChecker,
    required this.progTicks,
    required this.hasBody,
  })  : startFrame = note.timeMs * kMsToFrame60,
        endFrame = math.max(note.effectiveEndMs, note.timeMs) * kMsToFrame60,
        bodyCompleted = !hasBody;

  final ChartNote note;
  final _JudgeAirChecker headChecker;
  bool headFinished;
  final _KeepChecker keepChecker;
  final List<ProgJudgeTick> progTicks;
  final bool hasBody;
  final double startFrame;
  final double endFrame;

  bool armed = false;
  int nextTickIdx = 0;
  bool isLit = false;
  bool bodyCompleted;

  bool get isCompleted => headFinished && bodyCompleted;

  void step(
    _SubstepInputCtx ctx,
    _AirInputState airInput,
    NativeJudgeTiming timing,
    List<_RawJudgeOutcome> outEvents,
  ) {
    // Stage A: Head AirUp judgement (`0x00c46260` / `0x00c4a1d0`).
    if (!headFinished) {
      final dt = ctx.curFrame - startFrame;
      if (ctx.autoPlay) {
        if (dt >= timing.offset.autoplay + ctx.timingBFrame) {
          headFinished = true;
          outEvents.add(_RawJudgeOutcome(
            noteId: note.id,
            noteType: note.type,
            isAir: true,
            tier: _JudgeTier.justiceHeaven,
            flDir: _FastLateDir.none,
            deltaMs: 0.0,
            lane: note.lane,
            width: note.width,
            scoreCategory: _ScoreCategory.air,
            sfxStage: 0,
            tickSeq: 0,
            countsForScore: true,
            recordTimingHistory: false,
          ));
        }
      } else {
        if (dt >= headChecker.fastMis && dt < headChecker.lateMis) {
          airInput.setBlockAutoDisable();
        }
        final detail =
            headChecker.checkJudge(dt, ctx.airTrig[headChecker.airMode]);
        if (detail >= 2) {
          headFinished = true;
          final (tier, fl) = _JudgeAirChecker.detailToTierFl(detail);
          final deltaMs = tier == _JudgeTier.justiceHeaven
              ? 0.0
              : (dt - headChecker.centerOff) * kFrame60ToMs;
          outEvents.add(_RawJudgeOutcome(
            noteId: note.id,
            noteType: note.type,
            isAir: true,
            tier: tier,
            flDir: fl,
            deltaMs: deltaMs,
            lane: note.lane,
            width: note.width,
            scoreCategory: _ScoreCategory.air,
            sfxStage: 0,
            tickSeq: 0,
            countsForScore: true,
            recordTimingHistory: false,
          ));
        }
      }
    }

    // Stage B: Body KeepChecker + armed gate + explicit double `-0.5F` (`0x00c46363` / `0x00c4a387`).
    if (!bodyCompleted) {
      final tAdj = ctx.curFrame - timing.airHold.offset; // curFrame + 0.5F
      final startRef =
          note.isAirSlide ? startFrame : (startFrame + ctx.timingBFrame);
      if (tAdj < startRef + headChecker.fastMis) {
        isLit = false;
        return;
      }

      final activeBody = tAdj >= startRef;
      final inZone = ctx.airTrig[7]; // `75 <= handHeight <= 205` (`215` breaks!)
      final hasMotion = ctx.airTrig[6]; // `mode 6`: `sumAbs >= 25`
      armed = armed || !inZone;
      if (hasMotion) armed = true;

      final keeping = activeBody && ((armed && inZone) || ctx.autoPlay);
      final visTier = keepChecker.update(tAdj - startRef, keeping);

      if (!activeBody) {
        isLit = false;
        return;
      }
      isLit = visTier == 0;
      airInput.setBlockAutoDisable();

      while (nextTickIdx < progTicks.length) {
        final tk = progTicks[nextTickIdx];
        if (tAdj < tk.timeMs * kMsToFrame60 + ctx.timingBFrame) break;
        final tier = ctx.autoPlay
            ? _JudgeTier.justiceHeaven
            : _KeepChecker.levelToTier(keepChecker.getWorstLevel());
        // MUST call `resetMaxRelease()` on EVERY tick including `isJudge == false`!
        keepChecker.resetMaxRelease();
        if (tk.isJudge) {
          final (tickLane, tickWidth) =
              DartJudgeSession.sampleNoteLaneWidth(note, tk.timeMs);
          outEvents.add(_RawJudgeOutcome(
            noteId: note.id,
            noteType: note.type,
            isAir: true,
            tier: tier,
            flDir: _FastLateDir.none,
            deltaMs: 0.0,
            lane: tickLane.round().clamp(0, 15),
            width: tickWidth.round().clamp(1, 16),
            scoreCategory: _ScoreCategory.air,
            sfxStage: 0,
            tickSeq: nextTickIdx + 1,
            countsForScore: true,
            recordTimingHistory: false,
          ));
        }
        nextTickIdx++;
      }

      if (nextTickIdx >= progTicks.length &&
          tAdj >= endFrame + ctx.timingBFrame) {
        bodyCompleted = true;
        isLit = false;
      }
    }
  }
}

class _AirActionState {
  _AirActionState({
    required this.note,
    required this.checker,
  }) : targetFrame = note.timeMs * kMsToFrame60;

  final ChartNote note;
  final double targetFrame;
  final _JudgeAirChecker checker;
  bool finished = false;

  void step(
    _SubstepInputCtx ctx,
    _AirInputState airInput,
    NativeJudgeTiming timing,
    List<_RawJudgeOutcome> outEvents,
  ) {
    if (finished) return;
    final dt = ctx.curFrame - targetFrame;
    if (ctx.autoPlay) {
      if (dt >= timing.offset.autoplay + ctx.timingBFrame) {
        finished = true;
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: NoteType.airAction,
          isAir: true,
          tier: _JudgeTier.justiceHeaven,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: note.lane,
          width: note.width,
          scoreCategory: _ScoreCategory.air,
          sfxStage: 0,
          tickSeq: 0,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
      return;
    }

    if (dt >= checker.fastMis && dt < checker.lateMis) {
      airInput.setBlockAutoDisable();
    }
    final detail = checker.checkJudge(dt, ctx.airTrig[checker.airMode]);
    if (detail >= 2) {
      finished = true;
      final (tier, fl) = _JudgeAirChecker.detailToTierFl(detail);
      final deltaMs = tier == _JudgeTier.justiceHeaven
          ? 0.0
          : (dt - checker.centerOff) * kFrame60ToMs;
      outEvents.add(_RawJudgeOutcome(
        noteId: note.id,
        noteType: NoteType.airAction,
        isAir: true,
        tier: tier,
        flDir: fl,
        deltaMs: deltaMs,
        lane: note.lane,
        width: note.width,
        scoreCategory: _ScoreCategory.air,
        sfxStage: 0,
        tickSeq: 0,
        countsForScore: true,
        recordTimingHistory: false,
      ));
    }
  }
}

class _AirLadderTickState {
  _AirLadderTickState({
    required this.timeMs,
    required this.targetFrame,
    required this.tickSeq,
    required this.checker,
  });

  final double timeMs;
  final double targetFrame;
  final int tickSeq;
  final _JudgeAirChecker checker;
  bool finished = false;
}

/// Authentic `AirLadderNote` (`ALD`, `0x00c35d70`): each tick has an independent
/// `JudgeAirChecker(airCat=7 -> mode 6 motion detection)`, evaluated in parallel!
/// Decorative `AirSolid` (`ASO`) / `ALD density==0` has 0 ticks and 0 judge units.
class _AirLadderState {
  _AirLadderState({
    required this.note,
    required this.ticks,
  }) : endFrame = math.max(note.effectiveEndMs, note.timeMs) * kMsToFrame60;

  final ChartNote note;
  final List<_AirLadderTickState> ticks;
  final double endFrame;
  int finishedCount = 0;
  bool finished = false;

  void step(
    _SubstepInputCtx ctx,
    _AirInputState airInput,
    NativeJudgeTiming timing,
    List<_RawJudgeOutcome> outEvents,
  ) {
    if (finished) return;
    if (ticks.isEmpty) {
      if (ctx.curFrame >= endFrame + ctx.timingBFrame) {
        finished = true;
      }
      return;
    }

    for (final tk in ticks) {
      if (tk.finished) continue;
      final dt = ctx.curFrame - tk.targetFrame;
      if (ctx.autoPlay) {
        if (dt >= timing.offset.autoplay + ctx.timingBFrame) {
          tk.finished = true;
          finishedCount++;
          final (tickLane, tickWidth) =
              DartJudgeSession.sampleNoteLaneWidth(note, tk.timeMs);
          outEvents.add(_RawJudgeOutcome(
            noteId: note.id,
            noteType: note.type,
            isAir: true,
            tier: _JudgeTier.justiceHeaven,
            flDir: _FastLateDir.none,
            deltaMs: 0.0,
            lane: tickLane.round().clamp(0, 15),
            width: tickWidth.round().clamp(1, 16),
            scoreCategory: _ScoreCategory.air,
            sfxStage: 0,
            tickSeq: tk.tickSeq,
            countsForScore: true,
            recordTimingHistory: false,
          ));
        }
        continue;
      }

      if (dt >= tk.checker.fastMis && dt < tk.checker.lateMis) {
        airInput.setBlockAutoDisable();
      }
      // `tk.checker.airMode == 6`: REQUIRES motion (`sumAbs >= 25`), NEVER motionless hand!
      final detail = tk.checker.checkJudge(dt, ctx.airTrig[tk.checker.airMode]);
      if (detail >= 2) {
        tk.finished = true;
        finishedCount++;
        final (tier, _) = _JudgeAirChecker.detailToTierFl(detail);
        final (tickLane, tickWidth) =
            DartJudgeSession.sampleNoteLaneWidth(note, tk.timeMs);
        outEvents.add(_RawJudgeOutcome(
          noteId: note.id,
          noteType: note.type,
          isAir: true,
          tier: tier,
          flDir: _FastLateDir.none,
          deltaMs: 0.0,
          lane: tickLane.round().clamp(0, 15),
          width: tickWidth.round().clamp(1, 16),
          scoreCategory: _ScoreCategory.air,
          sfxStage: 0,
          tickSeq: tk.tickSeq,
          countsForScore: true,
          recordTimingHistory: false,
        ));
      }
    }

    if (finishedCount >= ticks.length &&
        ctx.curFrame >= endFrame + ctx.timingBFrame) {
      finished = true;
    }
  }
}

// ============================================================================
// ScoreCalc (`0x00bb2d40`, `0x00bb0fa5`, `0x00bb1ac0`, `0x00bb2520`, `0x00bb1ad0`)
// ============================================================================

enum _GaugeMode {
  normal,
  guard,
  hard,
  absolute,
}

class _ScoreCalc {
  _ScoreCalc({
    required this.totalNotes,
    required String skillGaugeMode,
  })  : gaugeMode = _parseGaugeMode(skillGaugeMode),
        gaugeValue = _initialGaugeValue(_parseGaugeMode(skillGaugeMode)),
        matrix = List<List<List<int>>>.generate(
          5,
          (_) => List<List<int>>.generate(
            5,
            (_) => List<int>.filled(3, 0),
            growable: false,
          ),
          growable: false,
        ),
        tierCounts = List<int>.filled(5, 0);

  static _GaugeMode _parseGaugeMode(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'guard':
      case 'easy':
      case 'recovery':
        return _GaugeMode.guard;
      case 'hard':
      case 'danger':
      case 'limit':
        return _GaugeMode.hard;
      case 'absolute':
      case 'catastrophy':
      case 'catastrophe':
      case 'sudden_death':
        return _GaugeMode.absolute;
      default:
        return _GaugeMode.normal;
    }
  }

  static double _initialGaugeValue(_GaugeMode mode) {
    switch (mode) {
      case _GaugeMode.normal:
      case _GaugeMode.guard:
        return 0.0;
      case _GaugeMode.hard:
      case _GaugeMode.absolute:
        return 100.0;
    }
  }

  final int totalNotes;
  final _GaugeMode gaugeMode;

  /// `matrix[cat 0..4][tier 0..4][dir 0..2]` matching `ScoreCalc + 0x5c + cat*0x94 + tier*0x0c + dir*4`.
  final List<List<List<int>>> matrix;
  final List<int> tierCounts;
  int judgedCount = 0;
  int combo = 0;
  int maxCombo = 0;
  int heavenCombo = 0;
  int maxHeavenCombo = 0;
  double gaugeValue;
  bool hardFailed = false;
  final List<double> deltaHistoryMs = <double>[];
  final List<int> _cat0DetailBuf = List<int>.filled(7, 0);
  late final List<int> _cat0DetailView = UnmodifiableListView<int>(_cat0DetailBuf);

  int get miss => tierCounts[_JudgeTier.miss.index];
  int get attack => tierCounts[_JudgeTier.attack.index];
  int get justice => tierCounts[_JudgeTier.justice.index];
  int get justiceCriticalOuter => tierCounts[_JudgeTier.justiceCritical.index];
  int get justiceHeaven => tierCounts[_JudgeTier.justiceHeaven.index];
  int get justiceCriticalCombined => justiceCriticalOuter + justiceHeaven;
  double get gaugeRatio => (gaugeValue / 100.0).clamp(0.0, 1.0);

  /// Result-screen FAST count (`0x00bb1ac0`, `cat_mask = 0x01`): strictly `Cat 0` `{ATK, JUS, outer-JCR}`.
  int get cat0FastTotal {
    final m = matrix[0];
    final f = _FastLateDir.fast.index;
    return m[_JudgeTier.attack.index][f] +
        m[_JudgeTier.justice.index][f] +
        m[_JudgeTier.justiceCritical.index][f];
  }

  /// Result-screen LATE count (`0x00bb2520`, `cat_mask = 0x01`): strictly `Cat 0` `{ATK, JUS, outer-JCR}`.
  int get cat0LateTotal {
    final m = matrix[0];
    final l = _FastLateDir.late.index;
    return m[_JudgeTier.attack.index][l] +
        m[_JudgeTier.justice.index][l] +
        m[_JudgeTier.justiceCritical.index][l];
  }

  /// Authentic 7-bar distribution (`0x00bb1ad0`) strictly for `Cat 0`:
  /// `[fastAtk, fastJus, fastJcr, jhv, lateJcr, lateJus, lateAtk]`.
  ///
  /// Updates and returns the cached zero-allocation [UnmodifiableListView]
  /// for real-time [SessionSnapshot] construction (OPT-1 / iOS-R1).
  List<int> cat0JudgeDetailView() {
    final m = matrix[0];
    final f = _FastLateDir.fast.index;
    final l = _FastLateDir.late.index;
    _cat0DetailBuf[0] = m[_JudgeTier.attack.index][f];
    _cat0DetailBuf[1] = m[_JudgeTier.justice.index][f];
    _cat0DetailBuf[2] = m[_JudgeTier.justiceCritical.index][f];
    _cat0DetailBuf[3] = m[_JudgeTier.justiceHeaven.index][0] +
        m[_JudgeTier.justiceHeaven.index][1] +
        m[_JudgeTier.justiceHeaven.index][2];
    _cat0DetailBuf[4] = m[_JudgeTier.justiceCritical.index][l];
    _cat0DetailBuf[5] = m[_JudgeTier.justice.index][l];
    _cat0DetailBuf[6] = m[_JudgeTier.attack.index][l];
    return _cat0DetailView;
  }

  /// Allocates a frozen 7-element list for final [PlayResult] settlement.
  List<int> cat0JudgeDetail() {
    cat0JudgeDetailView();
    return List<int>.unmodifiable(_cat0DetailBuf);
  }

  /// Exact integer-floor 1,010,000 formula (`0x00bb2d40`).
  int get liveScore {
    if (totalNotes <= 0) return 0;
    final weighted = justiceCriticalCombined * 101 + justice * 100 + attack * 50;
    return ((weighted * 10000) ~/ totalNotes).clamp(0, 1010000);
  }

  /// Deduction-mode maximum possible score using exact integer ceil deduction.
  int get maxPossibleScore {
    if (totalNotes <= 0) return 1010000;
    final lostWeight = justice + attack * 51 + miss * 101;
    final num = lostWeight * 10000;
    final deduction = (num + totalNotes - 1) ~/ totalNotes;
    return math.max(0, 1010000 - deduction);
  }

  JudgeEvent commit(_RawJudgeOutcome outcome, double eventTimeMs) {
    final isHeaven = outcome.tier == _JudgeTier.justiceHeaven;
    final JudgeKind kind;
    switch (outcome.tier) {
      case _JudgeTier.miss:
        kind = JudgeKind.miss;
        break;
      case _JudgeTier.attack:
        kind = JudgeKind.attack;
        break;
      case _JudgeTier.justice:
        kind = JudgeKind.justice;
        break;
      case _JudgeTier.justiceCritical:
      case _JudgeTier.justiceHeaven:
        kind = JudgeKind.justiceCritical;
        break;
    }

    final effDir = isHeaven ? _FastLateDir.none : outcome.flDir;
    // HUD aperture: NOT category-filtered, ZERO ±1.0ms deadband!
    // Non-scoring pre-play events (`countsForScore == false`, e.g. Flick Stage 1 `sfxStage == 1`),
    // JHV, and Miss are always false (exact 1:1 parity with Rust `score_calc.rs`).
    final hudFast = outcome.countsForScore &&
        !isHeaven &&
        kind != JudgeKind.miss &&
        effDir == _FastLateDir.fast;
    final hudLate = outcome.countsForScore &&
        !isHeaven &&
        kind != JudgeKind.miss &&
        effDir == _FastLateDir.late;

    if (outcome.countsForScore) {
      final cat = outcome.scoreCategory.index;
      final tier = outcome.tier.index;
      final dir = effDir.index;
      matrix[cat][tier][dir]++;
      tierCounts[tier]++;
      judgedCount++;

      if (outcome.tier == _JudgeTier.miss) {
        combo = 0;
        heavenCombo = 0;
      } else {
        combo = math.min(combo + 1, kMaxComboCap);
        if (combo > maxCombo) maxCombo = combo;
        if (outcome.tier == _JudgeTier.justiceHeaven) {
          heavenCombo = math.min(heavenCombo + 1, kMaxComboCap);
          if (heavenCombo > maxHeavenCombo) maxHeavenCombo = heavenCombo;
        } else {
          heavenCombo = 0;
        }
      }

      if (outcome.recordTimingHistory && kind != JudgeKind.miss) {
        deltaHistoryMs.add(outcome.deltaMs);
      }
      _applyGauge(kind);
    }

    return JudgeEvent(
      noteId: outcome.noteId,
      kind: kind,
      deltaMs: outcome.deltaMs,
      lane: outcome.lane,
      width: outcome.width,
      isAir: outcome.isAir,
      timeMs: eventTimeMs,
      isHeaven: isHeaven,
      isFast: hudFast,
      isLate: hudLate,
      scoreCategory: outcome.scoreCategory.index,
      sfxStage: outcome.sfxStage,
      tickSeq: outcome.tickSeq,
    );
  }

  void _applyGauge(JudgeKind kind) {
    final n = math.max(1, totalNotes).toDouble();
    final baseGain = 120.0 / n;
    switch (gaugeMode) {
      case _GaugeMode.normal:
        final double delta;
        switch (kind) {
          case JudgeKind.justiceCritical:
            delta = baseGain * 1.1;
            break;
          case JudgeKind.justice:
            delta = baseGain;
            break;
          case JudgeKind.attack:
            delta = baseGain * 0.25;
            break;
          case JudgeKind.miss:
            delta = -math.max(baseGain * 2.0, 2.0);
            break;
        }
        gaugeValue = (gaugeValue + delta).clamp(0.0, 100.0);
        break;
      case _GaugeMode.guard:
        final double delta;
        switch (kind) {
          case JudgeKind.justiceCritical:
            delta = baseGain * 1.35;
            break;
          case JudgeKind.justice:
            delta = baseGain * 1.2;
            break;
          case JudgeKind.attack:
            delta = baseGain * 0.5;
            break;
          case JudgeKind.miss:
            delta = -math.max(baseGain * 0.75, 0.75);
            break;
        }
        gaugeValue = (gaugeValue + delta).clamp(0.0, 100.0);
        break;
      case _GaugeMode.hard:
        if (hardFailed) return;
        final double delta;
        switch (kind) {
          case JudgeKind.justiceCritical:
            delta = baseGain * 0.35;
            break;
          case JudgeKind.justice:
            delta = baseGain * 0.25;
            break;
          case JudgeKind.attack:
            delta = -4.0;
            break;
          case JudgeKind.miss:
            delta = -10.0;
            break;
        }
        gaugeValue = (gaugeValue + delta).clamp(0.0, 100.0);
        if (gaugeValue <= 0.0) {
          hardFailed = true;
          gaugeValue = 0.0;
        }
        break;
      case _GaugeMode.absolute:
        if (hardFailed) return;
        if (kind == JudgeKind.attack) {
          gaugeValue = math.max(0.0, gaugeValue - 25.0);
        } else if (kind == JudgeKind.miss) {
          gaugeValue = 0.0;
        }
        if (gaugeValue <= 0.0) {
          hardFailed = true;
        }
        break;
    }
  }
}

// ============================================================================
// Unified Note Tracker Entry (Preserves Exact Chart / Spawn Order)
// ============================================================================

enum _TrackerKind {
  tap,
  exTap,
  mine,
  flick,
  groundSustain,
  airNote,
  airHoldSlide,
  airAction,
  airLadder,
}

class _SessionNoteEntry {
  _SessionNoteEntry({
    required this.note,
    required this.kind,
    this.tapChecker,
    this.mine,
    this.flick,
    this.groundSustain,
    this.airNote,
    this.airHoldSlide,
    this.airAction,
    this.airLadder,
  });

  final ChartNote note;
  final _TrackerKind kind;
  final _JudgeTapChecker? tapChecker;
  final _MineState? mine;
  final _FlickState? flick;
  final _GroundSustainState? groundSustain;
  final _AirNoteState? airNote;
  final _AirHoldSlideState? airHoldSlide;
  final _AirActionState? airAction;
  final _AirLadderState? airLadder;

  bool tapFinished = false;
  bool completionRecorded = false;

  bool get isCompleted {
    switch (kind) {
      case _TrackerKind.tap:
      case _TrackerKind.exTap:
        return tapFinished;
      case _TrackerKind.mine:
        return mine!.isFinished;
      case _TrackerKind.flick:
        return flick!.isFinished;
      case _TrackerKind.groundSustain:
        return groundSustain!.isCompleted;
      case _TrackerKind.airNote:
        return airNote!.finished;
      case _TrackerKind.airHoldSlide:
        return airHoldSlide!.isCompleted;
      case _TrackerKind.airAction:
        return airAction!.finished;
      case _TrackerKind.airLadder:
        return airLadder!.finished;
    }
  }
}

// ============================================================================
// Public `DartJudgeSession` (1:1 Isomorphic Pure-Dart Fallback Engine)
// ============================================================================

/// Clean-room pure Dart real-time judgement state machine, 1:1 isomorphic to
/// `chusanApp.exe` and the native Rust `chuni-session` single source of truth.
class DartJudgeSession implements ChuniJudgeSession {
  DartJudgeSession({
    required this.chart,
    this.config = const JudgeTimingConfig(),
    this.enablePrefixCursor = true,
  }) : _timing = config.resolveNativeTiming(),
       _effectiveDiffIdx = (config.diffIdx ?? chart.diffIdx).clamp(0, 5),
       _isCustom = config.isCustom,
       _timingAFrame = config.effectivePlayTimingOffsetMs * kMsToFrame60,
       _timingBFrame = config.effectiveJudgeTimingOffsetMs * kMsToFrame60,
       _stepFrame = config.is120Hz ? 0.5 : 1.0 {
    _airInput = _AirInputState(_timing, config.is120Hz);

    final notes = chart.notes;
    for (final n in notes) {
      _noteById[n.id] = n;
    }

    // Verify if chart notes are monotonic in time for safe early-exit optimization.
    bool sorted = true;
    for (int i = 1; i < notes.length; i++) {
      if (notes[i].timeMs < notes[i - 1].timeMs - 1e-6) {
        sorted = false;
        break;
      }
    }
    _isSortedByTimeMs = sorted;

    // 1. Precompute load-time `CUT` + `MINIMALIZE` overlaps (`0x011f0cd0`) across all
    //    participating ground head types: Tap, ExTap, Hold/HeavenHold/Slide head, & Flick (`FLICK.TAP`).
    final tapParam = _timing.tapWindow(_effectiveDiffIdx, _isCustom);
    final extParam = _timing.extWindow(_effectiveDiffIdx, _isCustom);

    final overlapInputs = <_OverlapNoteInput>[];
    final noteIdxToOverlapPos = <int, int>{};
    for (int i = 0; i < notes.length; i++) {
      final n = notes[i];
      if (!isCutEligibleHead(n)) continue;
      final TapWindowParam param;
      if (n.type == NoteType.flick) {
        param = _timing.flickTap;
      } else if (n.type == NoteType.exTap || n.isEx) {
        param = extParam;
      } else {
        param = tapParam;
      }
      if (!param.cut) continue;
      noteIdxToOverlapPos[i] = overlapInputs.length;
      overlapInputs.add(_OverlapNoteInput(
        noteIdx: i,
        absTick: _timeMsToAbsTick(chart, n.timeMs),
        targetFrame: n.timeMs * kMsToFrame60,
        lane: n.lane,
        width: math.max(1, n.width),
        param: param,
      ));
    }
    final overlapCuts = _calcNoteOverlaps(overlapInputs);

    // 2. Construct all note trackers in exact chart order (mixed types, zero re-sorting!).
    int units = 0;
    for (int i = 0; i < notes.length; i++) {
      final n = notes[i];
      final targetFrame = n.timeMs * kMsToFrame60;
      final overlapPos = noteIdxToOverlapPos[i];
      final _OverlapCut? cut =
          overlapPos != null ? overlapCuts[overlapPos] : null;

      if (n.isAirCrush) {
        final List<_AirLadderTickState> ladderTicks;
        if (n.isDecorativeAirCrush) {
          ladderTicks = const <_AirLadderTickState>[];
        } else {
          final rawTimes = n.progJudgeTicks.isNotEmpty
              ? n.progJudgeTicks
                  .where((t) => t.isJudge)
                  .map((t) => t.timeMs)
                  .toList(growable: false)
              : n.tickTimesMs;
          ladderTicks = List<_AirLadderTickState>.generate(
            rawTimes.length,
            (idx) => _AirLadderTickState(
              timeMs: rawTimes[idx],
              targetFrame: rawTimes[idx] * kMsToFrame60,
              tickSeq: idx,
              checker: _JudgeAirChecker.init(7, _timing, _timingBFrame),
            ),
            growable: false,
          );
        }
        units += ladderTicks.length;
        _entries.add(_SessionNoteEntry(
          note: n,
          kind: _TrackerKind.airLadder,
          airLadder: _AirLadderState(note: n, ticks: ladderTicks),
        ));
        continue;
      }

      switch (n.type) {
        case NoteType.tap:
          final checker = _JudgeTapChecker.init(
            param: tapParam,
            rawLane: n.lane,
            rawWidth: n.width,
            targetFrame: targetFrame,
            timingBFrame: _timingBFrame,
            cut: cut,
          );
          units += 1;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.tap,
            tapChecker: checker,
          ));
          break;

        case NoteType.exTap:
          final checker = _JudgeTapChecker.init(
            param: extParam,
            rawLane: n.lane,
            rawWidth: n.width,
            targetFrame: targetFrame,
            timingBFrame: _timingBFrame,
            cut: cut,
          );
          units += 1;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.exTap,
            tapChecker: checker,
          ));
          break;

        case NoteType.damage:
          units += 1;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.mine,
            mine: _MineState(
              noteId: n.id,
              targetFrame: targetFrame,
              lane: n.lane,
              width: math.max(1, n.width),
            ),
          ));
          break;

        case NoteType.flick:
          units += 1;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.flick,
            flick: _FlickState(
              noteId: n.id,
              targetFrame: targetFrame,
              lane: n.lane,
              width: math.max(1, n.width),
              timing: _timing,
              timingBFrame: _timingBFrame,
              tapCut: cut,
            ),
          ));
          break;

        case NoteType.hold:
        case NoteType.slide:
        case NoteType.slideCurve:
          final isSlide =
              n.type == NoteType.slide || n.type == NoteType.slideCurve;
          final headParam = n.isEx ? extParam : tapParam;
          final headChecker = _JudgeTapChecker.init(
            param: headParam,
            rawLane: n.lane,
            rawWidth: n.width,
            targetFrame: targetFrame,
            timingBFrame: _timingBFrame,
            cut: cut,
          );
          final progTicks = _resolveSustainProgTicks(n, isSlide: isSlide);
          final bodyFlag = hasSustainBody(n);
          final endFrame = math.max(n.effectiveEndMs, n.timeMs) * kMsToFrame60;
          final durationFrame = math.max(0.0, endFrame - targetFrame);
          final keepChecker = _KeepChecker.initGround(
            _timing.keep,
            headChecker.minFastMis,
            durationFrame,
          );
          final slidePreCalc = (isSlide && bodyFlag)
              ? _SlidePreCalc.build(n, _timing, _timingBFrame)
              : null;
          final headUnits = n.omitHeadJudge ? 0 : 1;
          final bodyUnits = progTicks.where((t) => t.isJudge).length;
          units += headUnits + bodyUnits;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.groundSustain,
            groundSustain: _GroundSustainState(
              note: n,
              isSlide: isSlide,
              headChecker: headChecker,
              headFinished: n.omitHeadJudge,
              keepChecker: keepChecker,
              slidePreCalc: slidePreCalc,
              progTicks: progTicks,
              hasBody: bodyFlag,
            ),
          ));
          break;

        case NoteType.airUp:
        case NoteType.airUpLeft:
        case NoteType.airUpRight:
        case NoteType.airDown:
        case NoteType.airDownLeft:
        case NoteType.airDownRight:
          final isUp = n.type == NoteType.airUp ||
              n.type == NoteType.airUpLeft ||
              n.type == NoteType.airUpRight;
          final parentType = _resolveAirParentType(n);
          final cat = _JudgeAirChecker.resolveAirCategory(isUp, parentType);
          units += 1;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.airNote,
            airNote: _AirNoteState(
              note: n,
              checker: _JudgeAirChecker.init(cat, _timing, _timingBFrame),
            ),
          ));
          break;

        case NoteType.airHold:
          final parentType = _resolveAirParentType(n);
          final cat = _JudgeAirChecker.resolveAirCategory(true, parentType);
          final headChecker = _JudgeAirChecker.init(cat, _timing, _timingBFrame);
          final progTicks = _resolveSustainProgTicks(n, isSlide: false, isAir: true);
          final bodyFlag = hasSustainBody(n);
          final endFrame = math.max(n.effectiveEndMs, n.timeMs) * kMsToFrame60;
          final durationFrame = math.max(0.0, endFrame - targetFrame);
          final keepChecker = _KeepChecker.initAir(
            _timing.airHold,
            headChecker.fastMis,
            durationFrame,
          );
          final headUnits = n.omitHeadJudge ? 0 : 1;
          final bodyUnits = progTicks.where((t) => t.isJudge).length;
          units += headUnits + bodyUnits;
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.airHoldSlide,
            airHoldSlide: _AirHoldSlideState(
              note: n,
              headChecker: headChecker,
              headFinished: n.omitHeadJudge,
              keepChecker: keepChecker,
              progTicks: progTicks,
              hasBody: bodyFlag,
            ),
          ));
          break;

        case NoteType.airAction:
          units += 1;
          final actionState = _AirActionState(
            note: n,
            checker: _JudgeAirChecker.init(6, _timing, _timingBFrame),
          );
          if (n.parentNoteId != null) {
            _actionsByParent
                .putIfAbsent(n.parentNoteId!, () => <_AirActionState>[])
                .add(actionState);
          }
          _entries.add(_SessionNoteEntry(
            note: n,
            kind: _TrackerKind.airAction,
            airAction: actionState,
          ));
          break;
      }
    }

    // Ensure sequential AirActions per parent AirHold/AirSlide are ordered by targetFrame.
    for (final list in _actionsByParent.values) {
      list.sort((a, b) => a.targetFrame.compareTo(b.targetFrame));
    }

    _totalUnits = units;
    _scoreCalc = _ScoreCalc(
      totalNotes: units,
      skillGaugeMode: config.skillGaugeMode,
    );

    // Safe conservative lookahead (in frames) for sorted early-exit.
    double maxWinF = 30.0 + _timingBFrame.abs();
    for (final ac in _timing.airCategories) {
      if (ac.fastMis.abs() + 10.0 > maxWinF) maxWinF = ac.fastMis.abs() + 10.0;
    }
    _maxLookaheadFrame = maxWinF;
  }

  final CompiledChart chart;
  final JudgeTimingConfig config;
  final NativeJudgeTiming _timing;
  final int _effectiveDiffIdx;
  final bool _isCustom;
  final double _timingAFrame;
  final double _timingBFrame;
  final double _stepFrame;
  final bool enablePrefixCursor;

  late final _AirInputState _airInput;
  late final _ScoreCalc _scoreCalc;
  late final int _totalUnits;
  late final bool _isSortedByTimeMs;
  late final double _maxLookaheadFrame;

  final Map<int, ChartNote> _noteById = <int, ChartNote>{};
  final List<_SessionNoteEntry> _entries = <_SessionNoteEntry>[];
  final Map<int, List<_AirActionState>> _actionsByParent =
      <int, List<_AirActionState>>{};

  // Ping-pong double buffer for lit sustain IDs so adjacent snapshots never
  // clobber each other while avoiding per-substep `Set.unmodifiable` copies (iOS-R1).
  final Set<int> _litSetA = <int>{};
  final Set<int> _litSetB = <int>{};
  late final Set<int> _litViewA = UnmodifiableSetView<int>(_litSetA);
  late final Set<int> _litViewB = UnmodifiableSetView<int>(_litSetB);
  bool _useLitSetA = true;

  // Monotonically growing completed ID set wrapped in a single O(1) cached view (OPT-1).
  final Set<int> _completedNoteIds = <int>{};
  late final Set<int> _completedNoteIdsView =
      UnmodifiableSetView<int>(_completedNoteIds);
  final List<int> _earliestTargetPerLane = List<int>.filled(16, -1);
  final List<_RawJudgeOutcome> _rawOutcomesScratch = <_RawJudgeOutcome>[];
  final List<JudgeEvent> _emittedEventsScratch = <JudgeEvent>[];

  int _firstUncompletedIndex = 0;
  bool _hasStepped = false;
  double _lastFrame = 0.0;
  double _lastNowMs = 0.0;
  int _prevSliderMask32 = 0;
  int _prevAirMask6 = 0;
  int _keepClaimedPrev32 = 0;
  bool _disposed = false;

  /// Legacy constant retained ONLY for compile compatibility with existing bridges.
  /// Authentic `MineNote` uses `[IN=-2.1F, OUT=+1.0F]` `NG=2.1F` integration with ZERO immunity.
  @Deprecated('Authentic MineNote uses NG=2.1F integrator with zero 50ms immunity')
  static const double minePostHoldImmunityMs = 50.0;

  NoteType? _resolveAirParentType(ChartNote note) {
    if (note.airParentType != null) return note.airParentType;
    final pid = note.parentNoteId;
    if (pid == null) return null;
    return _noteById[pid]?.type;
  }

  static double _timeMsToAbsTick(CompiledChart chart, double timeMs) {
    final bpms = chart.bpmEvents;
    if (bpms.isNotEmpty) {
      BpmEvent seg = bpms.first;
      for (int i = bpms.length - 1; i >= 0; i--) {
        if (bpms[i].timeMs <= timeMs + 1e-6) {
          seg = bpms[i];
          break;
        }
      }
      final bpm = seg.bpm > 0.0 ? seg.bpm : 150.0;
      return seg.measure * 384.0 + seg.tick + (timeMs - seg.timeMs) * bpm / 625.0;
    }
    final bpm = chart.baseBpm > 0.0 ? chart.baseBpm : 150.0;
    return timeMs * bpm / 625.0;
  }

  static List<ProgJudgeTick> _resolveSustainProgTicks(
    ChartNote note, {
    required bool isSlide,
    bool isAir = false,
  }) {
    if (note.progJudgeTicks.isNotEmpty) {
      return note.progJudgeTicks;
    }
    final legacyTicks = extractSustainTicks(note);
    if (legacyTicks.isEmpty) return const <ProgJudgeTick>[];
    final kind = isAir ? 5 : (isSlide ? 2 : 0);
    return List<ProgJudgeTick>.generate(
      legacyTicks.length,
      (i) => ProgJudgeTick(
        absTick: 0,
        timeMs: legacyTicks[i],
        kind: kind,
        isJudge: true,
      ),
      growable: false,
    );
  }

  // --------------------------------------------------------------------------
  // Public Static Helpers (Backward-Compatible & Authentic)
  // --------------------------------------------------------------------------

  static bool isSustainedNoteType(NoteType type) =>
      type == NoteType.hold ||
      type == NoteType.slide ||
      type == NoteType.slideCurve ||
      type == NoteType.airHold;

  /// Whether [note] participates in load-time `CUT = 1` ground head overlap clipping:
  /// `Tap`, `ExTap`, non-omitted `Hold`/`HeavenHold`/`Slide` head, and `Flick` (`[FLICK.TAP]`).
  static bool isCutEligibleHead(ChartNote note) {
    if (note.isAirCrush) return false;
    if (note.type == NoteType.tap ||
        note.type == NoteType.exTap ||
        note.type == NoteType.flick) {
      return true;
    }
    if ((note.type == NoteType.hold ||
            note.type == NoteType.slide ||
            note.type == NoteType.slideCurve) &&
        !note.omitHeadJudge) {
      return true;
    }
    return false;
  }

  /// Authentic `FumenData::calcNoteOverlaps` (`0x011f0cd0`) + `JudgeTapChecker::init` (`0x00c3cc69`)
  /// per-lane clipped windows in milliseconds (including `ExTap FIX = ±2F = ±33.333ms` and `FLICK.TAP`).
  static List<NoteLaneWindows?> computeAuthenticCutWindows(
    List<ChartNote> notes,
    JudgeTimingConfig config, {
    int? diffIdx,
    bool? isCustom,
  }) {
    final result = List<NoteLaneWindows?>.filled(notes.length, null);
    final timing = config.resolveNativeTiming();
    final effDiffIdx = (diffIdx ?? config.diffIdx ?? 0).clamp(0, 5);
    final effIsCustom = isCustom ?? config.isCustom;
    final tapParam = timing.tapWindow(effDiffIdx, effIsCustom);
    final extParam = timing.extWindow(effDiffIdx, effIsCustom);

    final inputs = <_OverlapNoteInput>[];
    for (int i = 0; i < notes.length; i++) {
      final n = notes[i];
      if (!isCutEligibleHead(n)) continue;
      final TapWindowParam p;
      if (n.type == NoteType.flick) {
        p = timing.flickTap;
      } else if (n.type == NoteType.exTap || n.isEx) {
        p = extParam;
      } else {
        p = tapParam;
      }
      if (!p.cut) continue;
      inputs.add(_OverlapNoteInput(
        noteIdx: i,
        absTick: n.timeMs * 150.0 / 625.0,
        targetFrame: n.timeMs * kMsToFrame60,
        lane: n.lane,
        width: math.max(1, n.width),
        param: p,
      ));
    }
    if (inputs.isEmpty) return result;

    final cuts = _calcNoteOverlaps(inputs);
    for (int k = 0; k < inputs.length; k++) {
      final inp = inputs[k];
      final checker = _JudgeTapChecker.init(
        param: inp.param,
        rawLane: inp.lane,
        rawWidth: inp.width,
        targetFrame: inp.targetFrame,
        timingBFrame: 0.0,
        cut: cuts[k],
      );
      result[inp.noteIdx] = NoteLaneWindows(
        laneFastMis: List<double>.generate(
          16,
          (l) => checker.lanes[l].fastMis * kFrame60ToMs,
          growable: false,
        ),
        laneLateMis: List<double>.generate(
          16,
          (l) => checker.lanes[l].lateMis * kFrame60ToMs,
          growable: false,
        ),
        maxLateMis: checker.maxLateMis * kFrame60ToMs,
      );
    }
    return result;
  }

  /// Extracts sustain tick timestamps strictly after `note.timeMs + 0.5`.
  static List<double> extractSustainTicks(ChartNote note) {
    if (note.isAirCrush ||
        !isSustainedNoteType(note.type) ||
        note.tickTimesMs.isEmpty) {
      return const <double>[];
    }
    final filtered = <double>[];
    for (final tick in note.tickTimesMs) {
      if (tick > note.timeMs + 0.5) {
        filtered.add(tick);
      }
    }
    return filtered;
  }

  /// Whether [note] has a sustained body ribbon extending beyond its head timestamp.
  static bool hasSustainBody(ChartNote note) {
    if (note.isAirCrush || !isSustainedNoteType(note.type)) return false;
    return note.effectiveEndMs > note.timeMs + 0.5 ||
        note.progJudgeTicks.isNotEmpty ||
        extractSustainTicks(note).isNotEmpty;
  }

  /// Maps 32-bit `sliderMask32` (`bit = 2 * lane + row`) into a 16-bit lane mask.
  static int sliderMask32ToLaneMask16(int sliderMask32) {
    int lanes = 0;
    for (int lane = 0; lane < 16; lane++) {
      if ((sliderMask32 & (3 << (lane * 2))) != 0) {
        lanes |= (1 << lane);
      }
    }
    return lanes;
  }

  static int laneSpanMask16(int lane, int width, {int expand = 0}) {
    final start = (lane - expand).clamp(0, 15);
    final end = (lane + math.max(1, width) + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  static int laneRangeMask16(double lane, double width, {int expand = 0}) {
    final start = (lane.floor() - expand).clamp(0, 15);
    final end = ((lane + math.max(1.0, width)).ceil() + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  static int cellSpanMask32(int lane, int width, {int expand = 0}) {
    final start = (lane - expand).clamp(0, 15);
    final end = (lane + math.max(1, width) + expand).clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (3 << (i * 2));
    }
    return mask;
  }

  /// Retained for bridge compatibility; `DartJudgeSession` internally uses authentic `SlidePreCalc`.
  static int sustainBodyLaneMask16(NoteType type, double lane, double width) {
    final effWidth = math.max(1.0, width);
    final start = (lane + 1e-4).floor().clamp(0, 15);
    final end = (lane + effWidth - 1e-4).ceil().clamp(1, 16);
    int mask = 0;
    for (int i = start; i < end; i++) {
      mask |= (1 << i);
    }
    return mask;
  }

  /// 32-cell equivalent of [sustainBodyLaneMask16].
  static int sustainBodyCellMask32(NoteType type, double lane, double width) {
    final lanes16 = sustainBodyLaneMask16(type, lane, width);
    int mask = 0;
    for (int i = 0; i < 16; i++) {
      if ((lanes16 & (1 << i)) != 0) {
        mask |= (3 << (i * 2));
      }
    }
    return mask;
  }

  static double? computeLaneCentroid16(int laneMask16) {
    final m = laneMask16 & 0xFFFF;
    if (m == 0) return null;
    double sum = 0.0;
    int count = 0;
    for (int l = 0; l < 16; l++) {
      if ((m & (1 << l)) != 0) {
        sum += l + 0.5;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
  }

  /// Pure piecewise-linear sampling of `(lane, width)` along `note.slidePoints`
  /// (authentic `chusanApp.exe` `SlidePreCalc` — zero Catmull-Rom spline overshoot!).
  static (double lane, double width) sampleNoteLaneWidth(
    ChartNote note,
    double timeMs,
  ) {
    final pts = note.slidePoints;
    if (pts.length < 2) {
      return (note.lane.toDouble(), math.max(1, note.width).toDouble());
    }
    if (timeMs <= pts.first.timeMs) {
      return (pts.first.lane, math.max(1.0, pts.first.width));
    }
    if (timeMs >= pts.last.timeMs) {
      return (pts.last.lane, math.max(1.0, pts.last.width));
    }
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (timeMs >= a.timeMs && timeMs <= b.timeMs) {
        final span = b.timeMs - a.timeMs;
        final u =
            span <= 1e-6 ? 1.0 : ((timeMs - a.timeMs) / span).clamp(0.0, 1.0);
        final lane = (a.lane + (b.lane - a.lane) * u).clamp(0.0, 16.0);
        final width = (a.width + (b.width - a.width) * u).clamp(1.0, 16.0);
        return (lane, width);
      }
    }
    return (pts.last.lane, math.max(1.0, pts.last.width));
  }

  /// Legacy compatibility helper retained for existing bridge callers.
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickSlide(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    if (deltaMs.abs() < cfg.flickJcMs) {
      return (kind: JudgeKind.justiceCritical, deltaMs: 0.0);
    }
    if (deltaMs < -cfg.flickJcMs) {
      return (kind: JudgeKind.justice, deltaMs: deltaMs);
    }
    if (deltaMs < cfg.flickJMs) {
      return (kind: JudgeKind.justice, deltaMs: deltaMs);
    }
    return (kind: JudgeKind.attack, deltaMs: deltaMs);
  }

  /// Legacy compatibility helper retained for existing bridge callers.
  static ({JudgeKind kind, double deltaMs}) classifyAuthenticFlickTapOnlyTimeout(
    double deltaMs,
    JudgeTimingConfig cfg,
  ) {
    return (
      kind: JudgeKind.attack,
      deltaMs: math.max(cfg.flickAMs, deltaMs),
    );
  }

  // --------------------------------------------------------------------------
  // Fixed-Step Discrete Substep Driver & Dual-Pass Main Loop
  // --------------------------------------------------------------------------

  /// Convenience batch driver for 120Hz `InputSubstep` queues.
  SessionSnapshot stepSubsteps(List<InputSubstep> substeps) {
    if (substeps.isEmpty) {
      return _buildSnapshot(_lastNowMs, const <JudgeEvent>[]);
    }
    final combined = <JudgeEvent>[];
    SessionSnapshot? lastSnap;
    for (final s in substeps) {
      final snap = step(
        nowMs: s.nowMs,
        sliderMask32: s.sliderMask32,
        airMask6: s.airMask6,
        airMotion: s.airMotion,
      );
      combined.addAll(snap.recentEvents);
      lastSnap = snap;
    }
    return lastSnap!.copyWith(
      recentEvents: List<JudgeEvent>.unmodifiable(combined),
    );
  }

  @override
  SessionSnapshot step({
    required double nowMs,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
  }) {
    final safeNowMs = nowMs.isFinite ? nowMs : _lastNowMs;
    if (_disposed) {
      return _buildSnapshot(safeNowMs, const <JudgeEvent>[]);
    }

    final mask32 = sliderMask32 & 0xFFFFFFFF;
    final air6 = airMask6 & 0x3F;
    final motion = airMotion.clamp(-1, 1);

    // Clock synthesis (`0x00b4430c`): `curFrame = rawMusicFrame + [OFFSET].MUSIC - TimingA`.
    final targetFrame =
        safeNowMs * kMsToFrame60 + _timing.offset.music - _timingAFrame;
    _lastNowMs = safeNowMs;

    // Flip ping-pong lit sustain buffer ONCE per `step()` call so the previous
    // snapshot's `UnmodifiableSetView` stays intact across multi-substep catch-up.
    _useLitSetA = !_useLitSetA;

    final emittedEvents = _emittedEventsScratch;
    emittedEvents.clear();

    if (!_hasStepped) {
      _hasStepped = true;
      _runSubstep(
        prevFrame: targetFrame - _stepFrame,
        curFrame: targetFrame,
        sliderMask32: mask32,
        airMask6: air6,
        airMotion: motion,
        outEvents: emittedEvents,
      );
      _lastFrame = targetFrame;
      final snap = _buildSnapshot(safeNowMs, emittedEvents);
      emittedEvents.clear();
      return snap;
    }

    final deltaF = targetFrame - _lastFrame;
    if (deltaF <= 1.5 * _stepFrame) {
      // `0 < deltaF <= 1.5 * stepF` (<= 0.75F @ 120Hz) or non-advancing:
      // directly advance 1 substep to `curFrame` — never swallow or leave hanging!
      final clampedCur = deltaF < 0.0 ? _lastFrame : targetFrame;
      _runSubstep(
        prevFrame: _lastFrame,
        curFrame: clampedCur,
        sliderMask32: mask32,
        airMask6: air6,
        airMotion: motion,
        outEvents: emittedEvents,
      );
      _lastFrame = clampedCur;
      final snap = _buildSnapshot(safeNowMs, emittedEvents);
      emittedEvents.clear();
      return snap;
    }

    // Multi-step catch-up: intermediate substeps preserve previous `prevMask` (`airMotion = 0`),
    // capped at `kMaxCatchupSubsteps`, and ONLY the final substep at `targetFrame` feeds new inputs!
    double prevF = _lastFrame;
    if (deltaF > kMaxCatchupSubsteps * _stepFrame) {
      final subDt = deltaF / kMaxCatchupSubsteps;
      for (int s = 1; s < kMaxCatchupSubsteps; s++) {
        final nextF = _lastFrame + subDt * s;
        _runSubstep(
          prevFrame: prevF,
          curFrame: nextF,
          sliderMask32: _prevSliderMask32,
          airMask6: _prevAirMask6,
          airMotion: 0,
          outEvents: emittedEvents,
        );
        prevF = nextF;
      }
    } else {
      int steps = 0;
      while (targetFrame - prevF > 1.5 * _stepFrame &&
          steps < kMaxCatchupSubsteps - 1) {
        final nextF = prevF + _stepFrame;
        _runSubstep(
          prevFrame: prevF,
          curFrame: nextF,
          sliderMask32: _prevSliderMask32,
          airMask6: _prevAirMask6,
          airMotion: 0,
          outEvents: emittedEvents,
        );
        prevF = nextF;
        steps++;
      }
    }

    _runSubstep(
      prevFrame: prevF,
      curFrame: targetFrame,
      sliderMask32: mask32,
      airMask6: air6,
      airMotion: motion,
      outEvents: emittedEvents,
    );
    _lastFrame = targetFrame;

    final snap = _buildSnapshot(safeNowMs, emittedEvents);
    emittedEvents.clear();
    return snap;
  }

  void _runSubstep({
    required double prevFrame,
    required double curFrame,
    required int sliderMask32,
    required int airMask6,
    required int airMotion,
    required List<JudgeEvent> outEvents,
  }) {
    // 1. 32-cell independent rising edges (`bit = 2 * lane + row`), OR-folded to 16 lanes (NEVER consumed!).
    final cellOn32 = sliderMask32 & 0xFFFFFFFF;
    final cellTrig32 = cellOn32 & (~_prevSliderMask32 & 0xFFFFFFFF);
    final laneOn16 = sliderMask32ToLaneMask16(cellOn32);
    final laneTrig16 = sliderMask32ToLaneMask16(cellTrig32);

    // 2. Step 6-beam IR `AirInputState` (`DIS_LOG/DIS_LIMIT`, `65..215`, `|delta|<=50`, `LOG` `sumAbs>=25`).
    _airInput.step(airMask6, airMotion, _timing);

    final ctx = _SubstepInputCtx(
      is120Hz: config.is120Hz,
      stepFrame: _stepFrame,
      curFrame: curFrame,
      prevFrame: prevFrame,
      timingBFrame: _timingBFrame,
      cellOn32: cellOn32,
      cellTrig32: cellTrig32,
      laneOn16: laneOn16,
      laneTrig16: laneTrig16,
      keepClaimedPrev32: _keepClaimedPrev32,
      rawAirMask6: airMask6,
      airMotion: airMotion,
      airTrig: _airInput.airTrig,
      airHandHeight: _airInput.handHeight,
      autoPlay: config.autoPlay,
    );

    // 3. Pass 1 (`0x00b444a1..0x00b44564`): freeze `earliestTargetPerLane[0..15]` (`cvttss2si`) + `collapseJhv`.
    for (int l = 0; l < 16; l++) {
      _earliestTargetPerLane[l] = -1;
    }
    final lookaheadCutoffFrame = curFrame + _maxLookaheadFrame;

    // Monotonic completed-prefix cursor (OPT-1): `isCompleted` is irreversible
    // and Pass 1/Pass 2 both start with `if (entry.isCompleted) continue;`, so
    // skipping an all-completed prefix is mathematically identical to scanning from 0.
    if (_isSortedByTimeMs && enablePrefixCursor) {
      while (_firstUncompletedIndex < _entries.length &&
          _entries[_firstUncompletedIndex].isCompleted) {
        _firstUncompletedIndex++;
      }
    }
    final startIdx =
        (_isSortedByTimeMs && enablePrefixCursor) ? _firstUncompletedIndex : 0;

    for (int i = startIdx; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.isCompleted) continue;
      if (_isSortedByTimeMs &&
          entry.note.timeMs * kMsToFrame60 > lookaheadCutoffFrame) {
        break;
      }
      switch (entry.kind) {
        case _TrackerKind.tap:
        case _TrackerKind.exTap:
          if (!entry.tapFinished) {
            final checker = entry.tapChecker!;
            checker.preJudgeLaneCandidate(curFrame, _earliestTargetPerLane);
            checker.collapseJhv();
          }
          break;
        case _TrackerKind.flick:
          final flick = entry.flick!;
          flick.preJudgeLaneCandidate(curFrame, _earliestTargetPerLane);
          flick.collapseJhv();
          break;
        case _TrackerKind.groundSustain:
          final gs = entry.groundSustain!;
          gs.preJudgeLaneCandidate(curFrame, _earliestTargetPerLane);
          gs.collapseJhv();
          break;
        case _TrackerKind.mine:
        case _TrackerKind.airNote:
        case _TrackerKind.airHoldSlide:
        case _TrackerKind.airAction:
        case _TrackerKind.airLadder:
          break;
      }
    }

    // 4. Pass 2 (`0x00b44580`): single mixed chart-order traversal (NO separate Pass 0 timeout!).
    final rawOutcomes = _rawOutcomesScratch;
    rawOutcomes.clear();
    final currentLitSet = _useLitSetA ? _litSetA : _litSetB;
    currentLitSet.clear();

    for (int i = startIdx; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.isCompleted) continue;
      if (_isSortedByTimeMs &&
          entry.note.timeMs * kMsToFrame60 > lookaheadCutoffFrame) {
        break;
      }

      switch (entry.kind) {
        case _TrackerKind.tap:
          final checker = entry.tapChecker!;
          final res = checker.judgeTap(
            ctx,
            _earliestTargetPerLane,
            _timing.offset.autoplay,
          );
          if (res != null) {
            entry.tapFinished = true;
            final dt = curFrame - checker.targetFrame;
            final deltaMs = ctx.autoPlay
                ? 0.0
                : (dt - ctx.timingBFrame) * kFrame60ToMs;
            rawOutcomes.add(_RawJudgeOutcome(
              noteId: entry.note.id,
              noteType: NoteType.tap,
              isAir: false,
              tier: res.tier,
              flDir: res.flDir,
              deltaMs: deltaMs,
              lane: entry.note.lane,
              width: entry.note.width,
              scoreCategory: _ScoreCategory.tap,
              sfxStage: 0,
              tickSeq: 0,
              countsForScore: true,
              recordTimingHistory: !ctx.autoPlay && res.tier != _JudgeTier.miss,
            ));
          }
          break;

        case _TrackerKind.exTap:
          final checker = entry.tapChecker!;
          final res = checker.judgeTap(
            ctx,
            _earliestTargetPerLane,
            _timing.offset.autoplay,
          );
          if (res != null) {
            entry.tapFinished = true;
            final isHit = res.tier != _JudgeTier.miss;
            final dt = curFrame - checker.targetFrame;
            rawOutcomes.add(_RawJudgeOutcome(
              noteId: entry.note.id,
              noteType: NoteType.exTap,
              isAir: false,
              tier: isHit ? _JudgeTier.justiceHeaven : _JudgeTier.miss,
              flDir: isHit ? _FastLateDir.none : _FastLateDir.late,
              deltaMs: isHit ? 0.0 : (dt - ctx.timingBFrame) * kFrame60ToMs,
              lane: entry.note.lane,
              width: entry.note.width,
              scoreCategory: _ScoreCategory.tap,
              sfxStage: 0,
              tickSeq: 0,
              countsForScore: true,
              recordTimingHistory: false,
            ));
          }
          break;

        case _TrackerKind.mine:
          final out = entry.mine!.stepMine(ctx, _timing);
          if (out != null) rawOutcomes.add(out);
          break;

        case _TrackerKind.flick:
          entry.flick!.stepFlick(ctx, _timing, rawOutcomes);
          break;

        case _TrackerKind.groundSustain:
          final gs = entry.groundSustain!;
          gs.step(ctx, _timing, _earliestTargetPerLane, rawOutcomes);
          if (gs.isLit && !gs.isCompleted) {
            currentLitSet.add(entry.note.id);
          }
          break;

        case _TrackerKind.airNote:
          entry.airNote!.step(ctx, _airInput, _timing, rawOutcomes);
          break;

        case _TrackerKind.airHoldSlide:
          final ah = entry.airHoldSlide!;
          ah.step(ctx, _airInput, _timing, rawOutcomes);
          if (ah.isLit && !ah.isCompleted) {
            currentLitSet.add(entry.note.id);
          }
          break;

        case _TrackerKind.airAction:
          final act = entry.airAction!;
          final pid = entry.note.parentNoteId;
          bool canEval = true;
          if (pid != null) {
            final siblings = _actionsByParent[pid];
            if (siblings != null) {
              for (final s in siblings) {
                if (identical(s, act)) break;
                if (!s.finished) {
                  canEval = false;
                  break;
                }
              }
            }
          }
          if (canEval) {
            act.step(ctx, _airInput, _timing, rawOutcomes);
          }
          break;

        case _TrackerKind.airLadder:
          entry.airLadder!.step(ctx, _airInput, _timing, rawOutcomes);
          break;
      }

      if (entry.isCompleted && !entry.completionRecorded) {
        entry.completionRecorded = true;
        _completedNoteIds.add(entry.note.id);
      }
    }

    // 5. Commit outcomes into `ScoreCalc` and emit HUD `JudgeEvent`s.
    final substepTimeMs = curFrame * kFrame60ToMs;
    for (final outcome in rawOutcomes) {
      outEvents.add(_scoreCalc.commit(outcome, substepTimeMs));
    }
    rawOutcomes.clear();

    // 6. Rotate frame-to-frame touch & keep-claim bitmaps.
    _prevSliderMask32 = cellOn32;
    _prevAirMask6 = airMask6;
    _keepClaimedPrev32 = ctx.keepClaimedNext32;
  }

  SessionSnapshot _buildSnapshot(double nowMs, List<JudgeEvent> recentEvents) {
    // Authentic `allJudged` gating on FC / AJ / AJC (`0x00bb2d40`, exact parity with `ChartAwareNativeJudgeSession`).
    final allJudged = _totalUnits > 0 && _scoreCalc.judgedCount >= _totalUnits;
    final isFcLive = allJudged && _scoreCalc.miss == 0;
    final isAjLive = isFcLive && _scoreCalc.attack == 0;
    final isAjcLive = isAjLive && _scoreCalc.justice == 0;
    final currentLitSet = _useLitSetA ? _litSetA : _litSetB;
    final litSet = currentLitSet.isEmpty
        ? const <int>{}
        : (_useLitSetA ? _litViewA : _litViewB);

    return SessionSnapshot(
      nowMs: nowMs,
      score: _scoreCalc.liveScore,
      maxPossibleScore: _scoreCalc.maxPossibleScore,
      combo: _scoreCalc.combo,
      maxCombo: _scoreCalc.maxCombo,
      justiceCritical: _scoreCalc.justiceCriticalCombined,
      justice: _scoreCalc.justice,
      attack: _scoreCalc.attack,
      miss: _scoreCalc.miss,
      fastCount: _scoreCalc.cat0FastTotal,
      lateCount: _scoreCalc.cat0LateTotal,
      gaugeRatio: _scoreCalc.gaugeRatio,
      isFullCombo: isFcLive,
      isAllJustice: isAjLive,
      recentEvents: recentEvents.isEmpty
          ? const <JudgeEvent>[]
          : List<JudgeEvent>.unmodifiable(recentEvents),
      activeNoteIds: litSet,
      completedNoteIds: _completedNoteIdsView,
      deltaHistoryMs: const <double>[],
      litSustainNoteIds: litSet,
      justiceHeaven: _scoreCalc.justiceHeaven,
      heavenCombo: _scoreCalc.heavenCombo,
      isAllJusticeCritical: isAjcLive,
      cat0JudgeDetail: _scoreCalc.cat0JudgeDetailView(),
    );
  }

  @override
  PlayResult finish({
    required SongEntry? song,
    required CompiledChart chart,
    bool practiceMode = false,
  }) {
    final score = _scoreCalc.liveScore;
    final constant = song?.fumenFor(chart.diffIdx)?.constant ?? chart.constant;
    final title = song?.title.isNotEmpty == true ? song!.title : chart.title;
    final rank = ChuniRatingMath.rankForScore(score);
    final singleRating = ChuniRatingMath.singleSongRating(constant, score);
    // Authentic `allJudged` gating on FC / AJ / AJC (`0x00bb2d40`).
    final allJudged = _totalUnits > 0 && _scoreCalc.judgedCount >= _totalUnits;
    final isFc = allJudged && _scoreCalc.miss == 0;
    final isAj = isFc && _scoreCalc.attack == 0;
    final isAjc = isAj && _scoreCalc.justice == 0;

    return PlayResult(
      musicId: song?.musicId ?? chart.musicId,
      diffIdx: chart.diffIdx,
      songTitle: title,
      constant: constant,
      score: score,
      rank: rank,
      singleRating: singleRating,
      maxCombo: _scoreCalc.maxCombo,
      totalNotes: _totalUnits,
      justiceCritical: _scoreCalc.justiceCriticalCombined,
      justice: _scoreCalc.justice,
      attack: _scoreCalc.attack,
      miss: _scoreCalc.miss,
      fastCount: _scoreCalc.cat0FastTotal,
      lateCount: _scoreCalc.cat0LateTotal,
      isFullCombo: isFc,
      isAllJustice: isAj,
      deltaHistoryMs: List<double>.unmodifiable(_scoreCalc.deltaHistoryMs),
      playedAtIso: DateTime.now().toUtc().toIso8601String(),
      syncedOnline: false,
      practiceMode: practiceMode,
      justiceHeaven: _scoreCalc.justiceHeaven,
      heavenCombo: _scoreCalc.maxHeavenCombo,
      isAllJusticeCritical: isAjc,
      cat0JudgeDetail: _scoreCalc.cat0JudgeDetail(),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _litSetA.clear();
    _litSetB.clear();
  }

  /// Exposed for unit testing / telemetry.
  double get lastNowMs => _lastNowMs;
  int get totalUnits => _totalUnits;
  bool get isDisposed => _disposed;
  bool get usesHardProfile =>
      NativeJudgeTiming.isHardDifficulty(_effectiveDiffIdx, _isCustom);
  NativeJudgeTiming get effectiveTiming => _timing;
  int get currentAirHandHeight => _airInput.handHeight;
  int get airDisabledMask6 => _airInput.disabledMask6;
}
