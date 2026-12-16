import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'air_input_controller.dart';
import 'ground_slider_engine.dart';

/// Transport layer used by the LAN Wi-Fi wireless controller.
enum WirelessTransportMode {
  udp,
  websocket,
}

/// RFC 1982 wrap-safe 32-bit signed sequence difference (`specs/touch_air_controller.md` §3.3).
@pragma('vm:prefer-inline')
int seqDiff32(int sPkt, int sMax) {
  final u32 = (sPkt - sMax) & 0xFFFFFFFF;
  return (u32 & 0x80000000) != 0 ? (u32 - 0x100000000) : u32;
}

/// Decoded Brokenithm / ChuniMate CBN1 input frame (6-byte Air + 32-byte Slider).
class BrokenithmInputFrame {
  const BrokenithmInputFrame({
    required this.airBytes6,
    required this.sliderBytes32,
    required this.airMask6,
    required this.sliderMask32,
    this.sequence,
    this.timestampUs,
    this.airMotion,
    this.sysButtons = 0,
    this.recentRisingOrMask32 = 0,
    this.isCbn1 = false,
  });

  final Uint8List airBytes6;
  final Uint8List sliderBytes32;
  final int airMask6;
  final int sliderMask32;

  /// Optional uint32 monotonically increasing sequence number.
  final int? sequence;

  /// Optional sender monotonic microsecond timestamp (mod 2^32).
  final int? timestampUs;

  /// Optional explicit Air motion (`-1`, `0`, `+1`). Null means derive via 6-beam centroid.
  final int? airMotion;

  /// Optional system buttons bitmask (`bit0=COIN, bit1=SERVICE, bit2=TEST, bit3=AIME`).
  final int sysButtons;

  /// Sliding rising-edge OR latch over the last 2 input cycles for zero-latency
  /// missing-Tap recovery over lossy Wi-Fi UDP (`specs/touch_air_controller.md` §3.3).
  final int recentRisingOrMask32;

  /// True when decoded from the 56-byte `CBN1` frame format.
  final bool isCbn1;
}

/// Decoded Brokenithm / CBN1 32x3 RGB LED feedback frame.
class BrokenithmLedFrame {
  const BrokenithmLedFrame({
    required this.rgb96,
    this.sequence,
    this.airTowerRgb18,
  });

  /// 96 bytes: `r0, g0, b0, ..., r31, g31, b31` (canonical LTR RGB order).
  final Uint8List rgb96;

  /// Optional CBN1 sequence number.
  final int? sequence;

  /// Optional 6x3 RGB infrared tower glow (`18 bytes` when packet is 126B).
  final Uint8List? airTowerRgb18;
}

/// Decoded heartbeat Ping/Pong (`CBN1 HBT` 28B or legacy `PIN`/`PON` 12B).
class BrokenithmHeartbeatFrame {
  const BrokenithmHeartbeatFrame({
    required this.isPong,
    required this.pingSeq,
    required this.t1ClientTxUs,
    this.t2ServerRxUs = 0,
    this.t3ServerTxUs = 0,
    this.isCbn1 = true,
  });

  final bool isPong;
  final int pingSeq;
  final int t1ClientTxUs;
  final int t2ServerRxUs;
  final int t3ServerTxUs;
  final bool isCbn1;
}

/// Decoded LAN discovery announcement (`CBN1 ANN` 64B or legacy `ACK`).
class BrokenithmDiscoveryInfo {
  const BrokenithmDiscoveryInfo({
    required this.hostName,
    required this.wsPort,
    required this.udpPort,
    this.echoNonce = 0,
    this.sessionEpoch = 0,
    this.serverFlags = 0,
  });

  final String hostName;
  final int wsPort;
  final int udpPort;
  final int echoNonce;
  final int sessionEpoch;
  final int serverFlags;
}

/// Open community Brokenithm & ChuniMate `CBN1` auto-demux binary codec.
///
/// Strictly aligned with `specs/touch_air_controller.md` §3.2 (Little-Endian
/// `CBN1` headers + seamless zero-config backwards compatibility with community
/// Brokenithm `38B` / `41..43B` `INP` and `96B` / `97B` / `99B` / `100B` `LED`).
class BrokenithmCodec {
  static const int airCount = 6;
  static const int sliderCount = 32;
  static const int ledRgbLength = sliderCount * 3; // 96 bytes

  /// Spec §3.1 default ports (`UDP 24864` primary, `WS 24865` fallback/PWA).
  static const int defaultUdpPort = 24864;
  static const int defaultWsPort = 24865;
  static const int defaultPort = defaultUdpPort;

  static const int cbn1VerBase = 0x10;
  static const int flagRtlOrder = 0x01;
  static const int flagBrgColor = 0x02;
  static const int flagHasRisingEdgeMask = 0x04;
  static const int flagRequestReply = 0x08;
  static const int airMotionUnknown = 0x7F;

  static const int _chI = 0x49;
  static const int _chN = 0x4E;
  static const int _chP = 0x50;
  static const int _chL = 0x4C;
  static const int _chE = 0x45;
  static const int _chD = 0x44;
  static const int _chH = 0x48;
  static const int _chB = 0x42;
  static const int _chT = 0x54;
  static const int _chS = 0x53;
  static const int _chC = 0x43;
  static const int _chA = 0x41;
  static const int _chO = 0x4F;
  static const int _chK = 0x4B;

  /// Encodes a 56-byte `CBN1` standard Little-Endian `INP` packet (Spec §3.2.4 Format A).
  static Uint8List encodeCbn1Input({
    required Uint8List airBytes6,
    required Uint8List sliderBytes32,
    required int sequence,
    int timestampUs = 0,
    int? airMotion,
    int sysButtons = 0,
    int recentRisingOrMask32 = 0,
    bool rtlOrder = false,
  }) {
    final out = Uint8List(56);
    final bd = ByteData.sublistView(out);
    out[0] = _chI;
    out[1] = _chN;
    out[2] = _chP;
    out[3] = cbn1VerBase |
        flagHasRisingEdgeMask |
        (rtlOrder ? flagRtlOrder : 0);
    bd.setUint32(4, sequence & 0xFFFFFFFF, Endian.little);
    bd.setUint32(8, timestampUs & 0xFFFFFFFF, Endian.little);

    for (int i = 0; i < airCount; i++) {
      out[12 + i] = i < airBytes6.length ? airBytes6[i] : 0;
    }
    for (int c = 0; c < sliderCount; c++) {
      final srcIdx = rtlOrder ? GroundSliderEngine.rtlInvolutionCell(c) : c;
      out[18 + c] = srcIdx < sliderBytes32.length ? sliderBytes32[srcIdx] : 0;
    }
    bd.setInt8(
      50,
      airMotion == null ? airMotionUnknown : airMotion.clamp(-1, 1),
    );
    out[51] = sysButtons & 0xFF;
    bd.setUint32(52, recentRisingOrMask32 & 0xFFFFFFFF, Endian.little);
    return out;
  }

  /// Convenience `CBN1` encoder from bitmasks (`sliderMask32` + `airMask6`).
  static Uint8List encodeInputMasks({
    required int sliderMask32,
    required int airMask6,
    List<int>? sliderIntensities32,
    int sequence = 1,
    int timestampUs = 0,
    int? airMotion,
    int sysButtons = 0,
    int recentRisingOrMask32 = 0,
    bool rtlOrder = false,
  }) {
    final air = Uint8List(airCount);
    for (int i = 0; i < airCount; i++) {
      air[i] = (airMask6 & (1 << i)) != 0 ? 0xFF : 0x00;
    }
    final slider = Uint8List(sliderCount);
    for (int c = 0; c < sliderCount; c++) {
      if ((sliderMask32 & (1 << c)) != 0) {
        final intensity =
            (sliderIntensities32 != null && c < sliderIntensities32.length)
                ? sliderIntensities32[c].clamp(64, 255)
                : 255;
        slider[c] = intensity;
      } else {
        slider[c] = 0;
      }
    }
    return encodeCbn1Input(
      airBytes6: air,
      sliderBytes32: slider,
      sequence: sequence,
      timestampUs: timestampUs,
      airMotion: airMotion,
      sysButtons: sysButtons,
      recentRisingOrMask32: recentRisingOrMask32,
      rtlOrder: rtlOrder,
    );
  }

  /// Encodes a community legacy 41-byte Brokenithm `INP` packet (`"INP"+air[6]+slider[32]`).
  static Uint8List encodeLegacyInput41({
    required Uint8List airBytes6,
    required Uint8List sliderBytes32,
    bool rtlOrder = true,
  }) {
    final out = Uint8List(41);
    out[0] = _chI;
    out[1] = _chN;
    out[2] = _chP;
    for (int i = 0; i < airCount; i++) {
      out[3 + i] = i < airBytes6.length ? airBytes6[i] : 0;
    }
    for (int c = 0; c < sliderCount; c++) {
      final src = rtlOrder ? GroundSliderEngine.rtlInvolutionCell(c) : c;
      out[9 + c] = src < sliderBytes32.length ? sliderBytes32[src] : 0;
    }
    return out;
  }

  /// Auto-demux decoder for `INP` frames supporting ALL 3 Spec §3.2.4 formats:
  /// - Format A: 56B `CBN1` (`"INP"`, `verFlags`, `seq`, `ts`, `air[6]`, `slider[32]`, `motion`, `sys`, `risingOr`)
  /// - Format B: Legacy 41B/42B (`"INP"+air+slider`) or length-prefixed 42B/43B (`[len,"INP",air,slider]`)
  /// - Format C: Raw 38B (`air[6]+slider[32]`)
  static BrokenithmInputFrame? decodeInput(
    Uint8List packet, {
    int threshold = 1,
    bool legacyAssumeRtl = false,
  }) {
    // Format A: CBN1 56-byte frame (`"INP"` at 0..2, ver == 0x1).
    if (packet.length >= 56 &&
        packet[0] == _chI &&
        packet[1] == _chN &&
        packet[2] == _chP &&
        (packet[3] & 0xF0) == cbn1VerBase) {
      final bd = ByteData.sublistView(packet);
      final flags = packet[3] & 0x0F;
      final isRtl = (flags & flagRtlOrder) != 0;
      final hasRising = (flags & flagHasRisingEdgeMask) != 0;
      final seq = bd.getUint32(4, Endian.little);
      final ts = bd.getUint32(8, Endian.little);

      final airBytes = Uint8List(airCount);
      int airMask = 0;
      for (int i = 0; i < airCount; i++) {
        final v = packet[12 + i];
        airBytes[i] = v;
        if (v >= threshold) airMask |= (1 << i);
      }

      final sliderBytes = Uint8List(sliderCount);
      int sliderMask = 0;
      for (int c = 0; c < sliderCount; c++) {
        final v = packet[18 + c];
        final dst = isRtl ? GroundSliderEngine.rtlInvolutionCell(c) : c;
        sliderBytes[dst] = v;
        if (v >= threshold) sliderMask |= (1 << dst);
      }

      final rawMotion = bd.getInt8(50);
      final int? motion =
          rawMotion == airMotionUnknown ? null : rawMotion.clamp(-1, 1);
      final sysButtons = packet[51];
      int risingMask = hasRising ? bd.getUint32(52, Endian.little) : 0;
      if (isRtl && risingMask != 0) {
        risingMask = GroundSliderEngine.flipMask32Rtl(risingMask);
      }

      return BrokenithmInputFrame(
        airBytes6: airBytes,
        sliderBytes32: sliderBytes,
        airMask6: airMask & 0x3F,
        sliderMask32: sliderMask & 0xFFFFFFFF,
        sequence: seq,
        timestampUs: ts,
        airMotion: motion,
        sysButtons: sysButtons,
        recentRisingOrMask32: risingMask & 0xFFFFFFFF,
        isCbn1: true,
      );
    }

    // Format B1: Length-prefixed legacy Brokenithm (`[len, 'I', 'N', 'P', air[6], slider[32]]`).
    if (packet.length >= 42 &&
        packet[1] == _chI &&
        packet[2] == _chN &&
        packet[3] == _chP) {
      return _decodeRawAirSliderSlice(
        packet,
        airOffset: 4,
        sliderOffset: 10,
        threshold: threshold,
        rtlOrder: legacyAssumeRtl,
      );
    }

    // Format B2: Unprefixed legacy Brokenithm (`['I', 'N', 'P', air[6], slider[32]]`, 41..43B).
    if (packet.length >= 41 &&
        packet.length <= 43 &&
        packet[0] == _chI &&
        packet[1] == _chN &&
        packet[2] == _chP) {
      return _decodeRawAirSliderSlice(
        packet,
        airOffset: 3,
        sliderOffset: 9,
        threshold: threshold,
        rtlOrder: legacyAssumeRtl,
      );
    }

    // Format C: Raw 38-byte frame (`air[6] + slider[32]`).
    if (packet.length == 38) {
      return _decodeRawAirSliderSlice(
        packet,
        airOffset: 0,
        sliderOffset: 6,
        threshold: threshold,
        rtlOrder: legacyAssumeRtl,
      );
    }

    return null;
  }

  static BrokenithmInputFrame _decodeRawAirSliderSlice(
    Uint8List packet, {
    required int airOffset,
    required int sliderOffset,
    required int threshold,
    required bool rtlOrder,
  }) {
    final airBytes = Uint8List(airCount);
    int airMask = 0;
    for (int i = 0; i < airCount; i++) {
      final v = packet[airOffset + i];
      airBytes[i] = v;
      if (v >= threshold) airMask |= (1 << i);
    }
    final sliderBytes = Uint8List(sliderCount);
    int sliderMask = 0;
    for (int c = 0; c < sliderCount; c++) {
      final v = packet[sliderOffset + c];
      final dst = rtlOrder ? GroundSliderEngine.rtlInvolutionCell(c) : c;
      sliderBytes[dst] = v;
      if (v >= threshold) sliderMask |= (1 << dst);
    }
    return BrokenithmInputFrame(
      airBytes6: airBytes,
      sliderBytes32: sliderBytes,
      airMask6: airMask & 0x3F,
      sliderMask32: sliderMask & 0xFFFFFFFF,
    );
  }

  /// Encodes a 108-byte `CBN1` `LED` frame (or 126-byte with optional 18B `airTowerRgb18`).
  static Uint8List encodeLedRgb96(
    Uint8List rgb96, {
    int sequence = 1,
    int timestampUs = 0,
    bool rtlOrder = false,
    bool brgColorOrder = false,
    Uint8List? airTowerRgb18,
  }) {
    final hasAirLed = airTowerRgb18 != null && airTowerRgb18.length >= 18;
    final out = Uint8List(hasAirLed ? 126 : 108);
    final bd = ByteData.sublistView(out);
    out[0] = _chL;
    out[1] = _chE;
    out[2] = _chD;
    out[3] = cbn1VerBase |
        (rtlOrder ? flagRtlOrder : 0) |
        (brgColorOrder ? flagBrgColor : 0) |
        (hasAirLed ? flagRequestReply : 0);
    bd.setUint32(4, sequence & 0xFFFFFFFF, Endian.little);
    bd.setUint32(8, timestampUs & 0xFFFFFFFF, Endian.little);

    for (int cell = 0; cell < sliderCount; cell++) {
      final srcCell = rtlOrder ? GroundSliderEngine.rtlInvolutionCell(cell) : cell;
      final srcOff = srcCell * 3;
      final dstOff = 12 + cell * 3;
      final r = srcOff + 0 < rgb96.length ? rgb96[srcOff + 0] : 0;
      final g = srcOff + 1 < rgb96.length ? rgb96[srcOff + 1] : 0;
      final b = srcOff + 2 < rgb96.length ? rgb96[srcOff + 2] : 0;
      if (brgColorOrder) {
        out[dstOff] = b;
        out[dstOff + 1] = r;
        out[dstOff + 2] = g;
      } else {
        out[dstOff] = r;
        out[dstOff + 1] = g;
        out[dstOff + 2] = b;
      }
    }

    if (hasAirLed) {
      out.setRange(108, 126, airTowerRgb18);
    }
    return out;
  }

  /// Auto-demux decoder for `LED` frames supporting:
  /// - `CBN1` 108B / 126B (`"LED"`, `verFlags`, `seq`, `ts`, `rgb[96]` (+ `air[18]`))
  /// - Legacy 99B (`"LED"+96B`), 100B (`[0x63,"LED",96B]`), 97B (`[0x60,"LED",93B]`), and raw 96B.
  static BrokenithmLedFrame? decodeLed(Uint8List packet) {
    // Format A: CBN1 108B / 126B.
    if (packet.length >= 108 &&
        packet[0] == _chL &&
        packet[1] == _chE &&
        packet[2] == _chD &&
        (packet[3] & 0xF0) == cbn1VerBase) {
      final bd = ByteData.sublistView(packet);
      final flags = packet[3] & 0x0F;
      final isRtl = (flags & flagRtlOrder) != 0;
      final isBrg = (flags & flagBrgColor) != 0;
      final seq = bd.getUint32(4, Endian.little);
      final rgb96 = Uint8List(ledRgbLength);

      for (int cell = 0; cell < sliderCount; cell++) {
        final dstCell = isRtl ? GroundSliderEngine.rtlInvolutionCell(cell) : cell;
        final srcOff = 12 + cell * 3;
        final dstOff = dstCell * 3;
        if (isBrg) {
          final b = packet[srcOff];
          final r = packet[srcOff + 1];
          final g = packet[srcOff + 2];
          rgb96[dstOff] = r;
          rgb96[dstOff + 1] = g;
          rgb96[dstOff + 2] = b;
        } else {
          rgb96[dstOff] = packet[srcOff];
          rgb96[dstOff + 1] = packet[srcOff + 1];
          rgb96[dstOff + 2] = packet[srcOff + 2];
        }
      }

      Uint8List? airRgb;
      if (packet.length >= 126) {
        airRgb = Uint8List.fromList(packet.sublist(108, 126));
      }
      return BrokenithmLedFrame(
        rgb96: rgb96,
        sequence: seq,
        airTowerRgb18: airRgb,
      );
    }

    // Format B1: Legacy 99B (`"LED"` + 96B).
    if (packet.length == 99 &&
        packet[0] == _chL &&
        packet[1] == _chE &&
        packet[2] == _chD) {
      return BrokenithmLedFrame(
        rgb96: Uint8List.fromList(packet.sublist(3, 99)),
      );
    }

    // Format B2: Length-prefixed 100B (`[len,"LED",96B]`) or 97B (`[len,"LED",93B]`).
    if (packet.length >= 97 &&
        packet[1] == _chL &&
        packet[2] == _chE &&
        packet[3] == _chD) {
      final rgb96 = Uint8List(ledRgbLength);
      if (packet.length >= 100) {
        rgb96.setRange(0, ledRgbLength, packet, 4);
      } else {
        for (int lane = 0; lane < 16; lane++) {
          final srcIdx = math.min(30, lane * 2);
          final r = packet[4 + srcIdx * 3];
          final g = packet[4 + srcIdx * 3 + 1];
          final b = packet[4 + srcIdx * 3 + 2];
          for (int row = 0; row < 2; row++) {
            final dst = (lane * 2 + row) * 3;
            rgb96[dst] = r;
            rgb96[dst + 1] = g;
            rgb96[dst + 2] = b;
          }
        }
      }
      return BrokenithmLedFrame(rgb96: rgb96);
    }

    // Format B3: Pure raw 96B RGB array.
    if (packet.length == 96) {
      return BrokenithmLedFrame(rgb96: Uint8List.fromList(packet));
    }

    return null;
  }

  /// Encodes a 28-byte `CBN1 HBT` heartbeat Ping (`isPong = false`) or Pong (`isPong = true`).
  static Uint8List encodeHeartbeat({
    required bool isPong,
    required int pingSeq,
    required int t1ClientTxUs,
    int t2ServerRxUs = 0,
    int t3ServerTxUs = 0,
    int seq = 0,
  }) {
    final out = Uint8List(28);
    final bd = ByteData.sublistView(out);
    out[0] = _chH;
    out[1] = _chB;
    out[2] = _chT;
    out[3] = cbn1VerBase | (isPong ? 0 : flagRequestReply);
    bd.setUint32(4, seq & 0xFFFFFFFF, Endian.little);
    bd.setUint32(8, (isPong ? t3ServerTxUs : t1ClientTxUs) & 0xFFFFFFFF, Endian.little);
    bd.setUint32(12, pingSeq & 0xFFFFFFFF, Endian.little);
    bd.setUint32(16, t1ClientTxUs & 0xFFFFFFFF, Endian.little);
    bd.setUint32(20, t2ServerRxUs & 0xFFFFFFFF, Endian.little);
    bd.setUint32(24, t3ServerTxUs & 0xFFFFFFFF, Endian.little);
    return out;
  }

  /// Decodes `CBN1 HBT` (28B) or legacy `PIN`/`PON` (12B) heartbeat packets.
  static BrokenithmHeartbeatFrame? decodeHeartbeat(Uint8List packet) {
    if (packet.length >= 28 &&
        packet[0] == _chH &&
        packet[1] == _chB &&
        packet[2] == _chT &&
        (packet[3] & 0xF0) == cbn1VerBase) {
      final bd = ByteData.sublistView(packet);
      final isPing = (packet[3] & flagRequestReply) != 0;
      return BrokenithmHeartbeatFrame(
        isPong: !isPing,
        pingSeq: bd.getUint32(12, Endian.little),
        t1ClientTxUs: bd.getUint32(16, Endian.little),
        t2ServerRxUs: bd.getUint32(20, Endian.little),
        t3ServerTxUs: bd.getUint32(24, Endian.little),
        isCbn1: true,
      );
    }

    // Legacy 12-byte `[11, 'P', 'I'/'O', 'N', int64 BE ts]`.
    if (packet.length >= 12 &&
        packet[1] == _chP &&
        (packet[2] == _chI || packet[2] == _chO) &&
        packet[3] == _chN) {
      final ts = ByteData.sublistView(packet).getInt64(4, Endian.big);
      return BrokenithmHeartbeatFrame(
        isPong: packet[2] == _chO,
        pingSeq: 0,
        t1ClientTxUs: ts & 0xFFFFFFFF,
        isCbn1: false,
      );
    }

    return null;
  }

  /// Encodes a 24-byte `CBN1 DSC` LAN discovery query (Spec §3.2.2).
  static Uint8List encodeDiscoveryQuery({
    int clientNonce = 0,
    int clientUdpPort = 0,
    int capabilities = 0x03,
  }) {
    final out = Uint8List(24);
    final bd = ByteData.sublistView(out);
    out[0] = _chD;
    out[1] = _chS;
    out[2] = _chC;
    out[3] = cbn1VerBase;
    bd.setUint32(4, 1, Endian.little);
    bd.setUint32(8, 0, Endian.little);
    // "CBN1" magic
    out[12] = 0x43;
    out[13] = 0x42;
    out[14] = 0x4E;
    out[15] = 0x31;
    bd.setUint32(16, clientNonce & 0xFFFFFFFF, Endian.little);
    bd.setUint16(20, clientUdpPort & 0xFFFF, Endian.little);
    bd.setUint16(22, capabilities & 0xFFFF, Endian.little);
    return out;
  }

  static bool isDiscoveryQuery(Uint8List packet) {
    if (packet.length >= 24 &&
        packet[0] == _chD &&
        packet[1] == _chS &&
        packet[2] == _chC &&
        packet[12] == 0x43 &&
        packet[13] == 0x42 &&
        packet[14] == 0x4E &&
        packet[15] == 0x31) {
      return true;
    }
    // Legacy `[3, 'D', 'S', 'C']`.
    return packet.length >= 4 &&
        packet[1] == _chD &&
        packet[2] == _chS &&
        packet[3] == _chC;
  }

  static int extractDiscoveryNonce(Uint8List packet) {
    if (packet.length >= 20 && packet[0] == _chD) {
      return ByteData.sublistView(packet).getUint32(16, Endian.little);
    }
    return 0;
  }

  /// Encodes a 64-byte `CBN1 ANN` discovery announcement (Spec §3.2.2).
  static Uint8List encodeDiscoveryAnnounce(BrokenithmDiscoveryInfo info) {
    final out = Uint8List(64);
    final bd = ByteData.sublistView(out);
    out[0] = _chA;
    out[1] = _chN;
    out[2] = _chN;
    out[3] = cbn1VerBase;
    bd.setUint32(4, 1, Endian.little);
    bd.setUint32(8, 0, Endian.little);
    out[12] = 0x43;
    out[13] = 0x42;
    out[14] = 0x4E;
    out[15] = 0x31;
    bd.setUint32(16, info.echoNonce & 0xFFFFFFFF, Endian.little);
    bd.setUint32(20, info.sessionEpoch & 0xFFFFFFFF, Endian.little);
    bd.setUint16(24, info.udpPort & 0xFFFF, Endian.little);
    bd.setUint16(26, info.wsPort & 0xFFFF, Endian.little);
    bd.setUint32(28, info.serverFlags & 0xFFFFFFFF, Endian.little);

    final nameBytes = utf8.encode(info.hostName);
    final copyLen = math.min(31, nameBytes.length);
    out.setRange(32, 32 + copyLen, nameBytes);
    return out;
  }

  /// Decodes `CBN1 ANN` (64B) or legacy `ACK` discovery reply.
  static BrokenithmDiscoveryInfo? decodeDiscoveryAnnounce(Uint8List packet) {
    if (packet.length >= 64 &&
        packet[0] == _chA &&
        packet[1] == _chN &&
        packet[2] == _chN &&
        packet[12] == 0x43 &&
        packet[13] == 0x42 &&
        packet[14] == 0x4E &&
        packet[15] == 0x31) {
      final bd = ByteData.sublistView(packet);
      final nameEnd = packet.indexOf(0, 32);
      final sliceEnd = (nameEnd >= 32 && nameEnd < 64) ? nameEnd : 64;
      final hostName = utf8.decode(packet.sublist(32, sliceEnd), allowMalformed: true);
      return BrokenithmDiscoveryInfo(
        hostName: hostName.isEmpty ? 'ChuniMate' : hostName,
        echoNonce: bd.getUint32(16, Endian.little),
        sessionEpoch: bd.getUint32(20, Endian.little),
        udpPort: bd.getUint16(24, Endian.little),
        wsPort: bd.getUint16(26, Endian.little),
        serverFlags: bd.getUint32(28, Endian.little),
      );
    }

    if (packet.length >= 6 &&
        packet[1] == _chA &&
        packet[2] == _chC &&
        packet[3] == _chK) {
      try {
        final map =
            jsonDecode(utf8.decode(packet.sublist(4))) as Map<String, dynamic>;
        return BrokenithmDiscoveryInfo(
          hostName: (map['hostName'] ?? 'ChuniMate') as String,
          wsPort: (map['wsPort'] ?? defaultWsPort) as int,
          udpPort: (map['udpPort'] ?? defaultUdpPort) as int,
        );
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Generates a vibrant 32x3 RGB LED array reflecting active cells and air state.
  static Uint8List buildLedRgb96FromInput({
    required int sliderMask32,
    List<int>? cellIntensities32,
    int airMask6 = 0,
  }) {
    final out = Uint8List(ledRgbLength);
    final airBoost = airMask6 != 0;
    for (int cell = 0; cell < sliderCount; cell++) {
      final lane = cell >> 1;
      final pressed = (sliderMask32 & (1 << cell)) != 0;
      final intensity =
          (cellIntensities32 != null && cell < cellIntensities32.length)
              ? cellIntensities32[cell].clamp(0, 255)
              : (pressed ? 255 : 0);

      if (pressed || intensity > 16) {
        final t = lane / 15.0;
        final scale = (intensity / 255.0).clamp(0.15, 1.0);
        final r = ((airBoost ? 140 : 40) + 215 * t) * scale;
        final g = ((airBoost ? 255 : 225) - 140 * t) * scale;
        final b = ((airBoost ? 120 : 255) - 40 * (1.0 - t)) * scale;
        out[cell * 3] = r.round().clamp(0, 255);
        out[cell * 3 + 1] = g.round().clamp(0, 255);
        out[cell * 3 + 2] = b.round().clamp(0, 255);
      } else {
        out[cell * 3] = 8;
        out[cell * 3 + 1] = 20;
        out[cell * 3 + 2] = 44;
      }
    }
    return out;
  }
}

/// Decision returned by [UdpSequenceTracker.evaluate].
class SequenceEvaluation {
  const SequenceEvaluation({
    required this.accepted,
    required this.delta,
    required this.gapDetected,
  });

  final bool accepted;
  final int delta;
  final bool gapDetected;
}

/// RFC 1982 wrap-safe uint32 sequence tracker with lost-packet accounting &
/// session-restart auto-recovery (`specs/touch_air_controller.md` §3.3).
class UdpSequenceTracker {
  int? _lastSeq;
  int _droppedCount = 0;
  int _lostCount = 0;
  int _farJumpStreak = 0;
  int _lastFarSeq = 0;

  int get droppedCount => _droppedCount;
  int get lostCount => _lostCount;
  int? get lastSequence => _lastSeq;

  /// Evaluates [seq] against highest watermark using `seqDiff32`.
  SequenceEvaluation evaluate(int seq) {
    final masked = seq & 0xFFFFFFFF;
    final prev = _lastSeq;
    if (prev == null) {
      _lastSeq = masked;
      return const SequenceEvaluation(
        accepted: true,
        delta: 1,
        gapDetected: false,
      );
    }

    final diff = seqDiff32(masked, prev);
    if (diff > 0) {
      _farJumpStreak = 0;
      _lastSeq = masked;
      if (diff > 1) {
        _lostCount += (diff - 1);
      }
      return SequenceEvaluation(
        accepted: true,
        delta: diff,
        gapDetected: diff >= 2,
      );
    }

    // Session restart self-healing: 4 consecutive monotonically increasing
    // packets far away from watermark (`|diff| > 65536`) reset watermark.
    if (diff.abs() > 65536) {
      if (_farJumpStreak > 0 && seqDiff32(masked, _lastFarSeq) > 0) {
        _farJumpStreak++;
      } else {
        _farJumpStreak = 1;
      }
      _lastFarSeq = masked;
      if (_farJumpStreak >= 4) {
        _farJumpStreak = 0;
        _lastSeq = masked;
        return const SequenceEvaluation(
          accepted: true,
          delta: 1,
          gapDetected: false,
        );
      }
    }

    _droppedCount++;
    return SequenceEvaluation(
      accepted: false,
      delta: diff,
      gapDetected: false,
    );
  }

  /// Convenience bool wrapper for simple callers.
  bool accept(int seq) => evaluate(seq).accepted;

  void reset() {
    _lastSeq = null;
    _droppedCount = 0;
    _lostCount = 0;
    _farJumpStreak = 0;
  }
}

class _UdpPeerRecord {
  _UdpPeerRecord({
    required this.address,
    required this.port,
    required this.lastSeen,
  });

  final InternetAddress address;
  final int port;
  DateTime lastSeen;
  final UdpSequenceTracker seqTracker = UdpSequenceTracker();
}

/// Host-side LAN Wireless Controller Receiver Service.
///
/// Opens both a native `dart:io` WebSocket server (default `24865`, `tcpNoDelay`)
/// and a `RawDatagramSocket` UDP listener (default `24864`) with auto-demux
/// for `CBN1` & legacy Brokenithm frames, RFC 1982 anti-rollback, missing-Tap
/// rising-edge recovery, 32x3 RGB LED feedback, and an 80ms anti-stuck-key
/// watchdog (`specs/touch_air_controller.md` §3).
class WirelessControllerServer extends ChangeNotifier {
  WirelessControllerServer({
    this.coordinator,
    this.autoEchoLedFeedback = true,
    this.staleZeroTimeoutMs = 80,
  });

  /// Optional game input coordinator to inject incoming wireless frames into.
  final ChuniInputCoordinator? coordinator;

  /// When true, synthesizes & echoes 32x3 RGB LED packets back to peers.
  final bool autoEchoLedFeedback;

  /// Anti-stuck-key watchdog timeout (default `80ms`, Spec §3.3).
  /// If wireless input stream stalls beyond this threshold, active wireless
  /// keys are safely released to zero so keys never stick on Wi-Fi disconnect.
  final int staleZeroTimeoutMs;

  static final Stopwatch _clock = Stopwatch()..start();

  HttpServer? _httpServer;
  RawDatagramSocket? _udpSocket;
  StreamSubscription<RawSocketEvent>? _udpSub;
  Timer? _statsTimer;
  Timer? _watchdogTimer;

  final Set<WebSocket> _wsClients = <WebSocket>{};
  final Map<String, _UdpPeerRecord> _udpPeers = <String, _UdpPeerRecord>{};

  bool _running = false;
  bool _disposed = false;
  int _wsPort = BrokenithmCodec.defaultWsPort;
  int _udpPort = BrokenithmCodec.defaultUdpPort;
  int _sessionEpoch = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
  int _ledSeq = 1;
  List<String> _localIps = const <String>[];
  String? _lastError;

  int _latestSliderMask32 = 0;
  int _latestAirMask6 = 0;
  Uint8List _latestSliderBytes32 = Uint8List(BrokenithmCodec.sliderCount);
  int _packetsReceived = 0;
  int _droppedOutOfOrder = 0;
  int _lostPackets = 0;
  int _recoveredTapPulses = 0;
  int _packetsWindow = 0;
  double _incomingHz = 0.0;
  int _lastInputRxUs = 0;

  /// Optional callback invoked on every accepted wireless input frame.
  void Function(BrokenithmInputFrame frame)? onInputFrame;

  bool get isRunning => _running;
  int get wsPort => _wsPort;
  int get udpPort => _udpPort;
  List<String> get localIps => _localIps;
  String? get lastError => _lastError;
  int get connectedClientCount => _wsClients.length + _udpPeers.length;
  int get wsClientCount => _wsClients.length;
  int get udpPeerCount => _udpPeers.length;
  int get latestSliderMask32 => _latestSliderMask32;
  int get latestAirMask6 => _latestAirMask6;
  Uint8List get latestSliderBytes32 => _latestSliderBytes32;
  int get packetsReceived => _packetsReceived;
  int get droppedOutOfOrder => _droppedOutOfOrder;
  int get lostPackets => _lostPackets;
  int get recoveredTapPulses => _recoveredTapPulses;
  double get incomingHz => _incomingHz;

  /// Enumerates local IPv4 LAN addresses suitable for display to mobile peers.
  static Future<List<String>> discoverLocalLanIps() async {
    final ips = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !ips.contains(addr.address)) {
            ips.add(addr.address);
          }
        }
      }
    } catch (_) {}
    if (ips.isEmpty) {
      ips.add('127.0.0.1');
    }
    return ips;
  }

  /// Starts both UDP (default `24864`) and WebSocket (default `24865`) listeners.
  /// Pass `0` for OS-assigned ephemeral ports in tests.
  Future<void> start({
    int udpPort = BrokenithmCodec.defaultUdpPort,
    int wsPort = BrokenithmCodec.defaultWsPort,
    InternetAddress? bindAddress,
  }) async {
    if (_running) return;
    _lastError = null;
    _sessionEpoch = DateTime.now().millisecondsSinceEpoch & 0xFFFFFFFF;
    final addr = bindAddress ?? InternetAddress.anyIPv4;

    try {
      _httpServer = await HttpServer.bind(addr, wsPort, shared: true);
      _wsPort = _httpServer!.port;
      _httpServer!.listen(
        _handleHttpRequest,
        onError: (Object err) {
          _lastError = err.toString();
          _safeNotify();
        },
      );

      _udpSocket = await RawDatagramSocket.bind(addr, udpPort);
      _udpPort = _udpSocket!.port;
      _udpSub = _udpSocket!.listen(_handleUdpEvent);

      _localIps = await discoverLocalLanIps();
      _running = true;

      _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        _incomingHz = _packetsWindow.toDouble();
        _packetsWindow = 0;
        _pruneStaleUdpPeers();
        _safeNotify();
      });

      // Anti-stuck-key watchdog: checks every 25ms if wireless input stalled > 80ms.
      if (staleZeroTimeoutMs > 0) {
        _watchdogTimer = Timer.periodic(const Duration(milliseconds: 25), (_) {
          _checkStaleWatchdog();
        });
      }

      _safeNotify();
    } catch (e) {
      _lastError = e.toString();
      await stop();
      rethrow;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Stops listeners, disconnects all peers, and clears timers.
  Future<void> stop({bool notify = true}) async {
    _statsTimer?.cancel();
    _statsTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;

    await _udpSub?.cancel();
    _udpSub = null;
    _udpSocket?.close();
    _udpSocket = null;

    for (final ws in _wsClients.toList()) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _wsClients.clear();
    _udpPeers.clear();

    try {
      await _httpServer?.close(force: true);
    } catch (_) {}
    _httpServer = null;

    _running = false;
    _incomingHz = 0.0;
    if (!_disposed) {
      _clearActiveWirelessState();
    }
    if (notify) {
      _safeNotify();
    }
  }

  /// Broadcasts a 32x3 RGB LED feedback buffer (96 bytes) to all connected
  /// WebSocket clients and active UDP wireless controllers.
  void broadcastLedRgb(Uint8List rgb96, {Uint8List? airTowerRgb18}) {
    if (!_running) return;
    final packet = BrokenithmCodec.encodeLedRgb96(
      rgb96,
      sequence: _ledSeq++,
      timestampUs: _clock.elapsedMicroseconds & 0xFFFFFFFF,
      airTowerRgb18: airTowerRgb18,
    );

    for (final ws in _wsClients.toList()) {
      if (ws.readyState == WebSocket.open) {
        try {
          ws.add(packet);
        } catch (_) {}
      }
    }

    final sock = _udpSocket;
    if (sock != null) {
      for (final peer in _udpPeers.values) {
        try {
          sock.send(packet, peer.address, peer.port);
        } catch (_) {}
      }
    }
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      try {
        final ws = await WebSocketTransformer.upgrade(request);
        _wsClients.add(ws);
        _safeNotify();

        ws.listen(
          (dynamic data) {
            if (data is List<int>) {
              final bytes = data is Uint8List ? data : Uint8List.fromList(data);
              _handlePacket(
                bytes,
                replyFn: (reply) {
                  if (ws.readyState == WebSocket.open) {
                    ws.add(reply);
                  }
                },
              );
            }
          },
          onDone: () {
            _wsClients.remove(ws);
            if (connectedClientCount == 0) _clearActiveWirelessState();
            _safeNotify();
          },
          onError: (_) {
            _wsClients.remove(ws);
            if (connectedClientCount == 0) _clearActiveWirelessState();
            _safeNotify();
          },
        );
      } catch (e) {
        _lastError = e.toString();
        _safeNotify();
      }
    } else {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'service': 'ChuniMate Brokenithm/CBN1 Wireless Receiver',
          'wsPort': _wsPort,
          'udpPort': _udpPort,
          'clients': connectedClientCount,
        }));
      await request.response.close();
    }
  }

  void _handleUdpEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final sock = _udpSocket;
    if (sock == null) return;

    Datagram? dg;
    while ((dg = sock.receive()) != null) {
      final key = '${dg!.address.address}:${dg.port}';
      final now = DateTime.now();
      final peer = _udpPeers.putIfAbsent(
        key,
        () => _UdpPeerRecord(
          address: dg!.address,
          port: dg.port,
          lastSeen: now,
        ),
      );
      peer.lastSeen = now;

      _handlePacket(
        dg.data,
        udpPeer: peer,
        replyFn: (reply) {
          sock.send(reply, dg!.address, dg.port);
        },
      );
    }
  }

  void _handlePacket(
    Uint8List packet, {
    _UdpPeerRecord? udpPeer,
    required void Function(Uint8List reply) replyFn,
  }) {
    final rxUs = _clock.elapsedMicroseconds & 0xFFFFFFFF;

    // 1. Heartbeat Ping -> immediately reply Pong with t2/t3 timestamps.
    final hb = BrokenithmCodec.decodeHeartbeat(packet);
    if (hb != null && !hb.isPong) {
      final txUs = _clock.elapsedMicroseconds & 0xFFFFFFFF;
      replyFn(BrokenithmCodec.encodeHeartbeat(
        isPong: true,
        pingSeq: hb.pingSeq,
        t1ClientTxUs: hb.t1ClientTxUs,
        t2ServerRxUs: rxUs,
        t3ServerTxUs: txUs,
      ));
      return;
    }

    // 2. LAN Discovery Query -> reply CBN1 ANN.
    if (BrokenithmCodec.isDiscoveryQuery(packet)) {
      replyFn(BrokenithmCodec.encodeDiscoveryAnnounce(
        BrokenithmDiscoveryInfo(
          hostName: Platform.localHostname,
          wsPort: _wsPort,
          udpPort: _udpPort,
          echoNonce: BrokenithmCodec.extractDiscoveryNonce(packet),
          sessionEpoch: _sessionEpoch,
          serverFlags: connectedClientCount,
        ),
      ));
      return;
    }

    // 3. Input Frame (`INP`).
    final input = BrokenithmCodec.decodeInput(packet);
    if (input != null) {
      int missingTapPulseMask = 0;
      if (udpPeer != null && input.sequence != null) {
        final eval = udpPeer.seqTracker.evaluate(input.sequence!);
        if (!eval.accepted) {
          _droppedOutOfOrder++;
          // Spec §3.3 exception: if |delta| <= 2 and carries rising edge not
          // currently active, recover short Tap without rolling back levels!
          if (eval.delta.abs() <= 2 && input.recentRisingOrMask32 != 0) {
            final recover = input.recentRisingOrMask32 & ~_latestSliderMask32;
            if (recover != 0) {
              _recoveredTapPulses++;
              coordinator?.slider.injectTransientRisingMask(recover);
            }
          }
          return;
        }
        if (eval.gapDetected) {
          _lostPackets += (eval.delta - 1);
          missingTapPulseMask = input.recentRisingOrMask32 & ~input.sliderMask32;
          if (missingTapPulseMask != 0) {
            _recoveredTapPulses++;
          }
        }
      }

      _latestSliderMask32 = input.sliderMask32;
      _latestAirMask6 = input.airMask6;
      _latestSliderBytes32 = input.sliderBytes32;
      _packetsReceived++;
      _packetsWindow++;
      _lastInputRxUs = _clock.elapsedMicroseconds;

      coordinator?.applyWirelessInput(
        sliderMask32: input.sliderMask32,
        airMask6: input.airMask6,
        airMotion: input.airMotion,
        sliderIntensities32: input.sliderBytes32,
        missingRisingEdgeMask32: missingTapPulseMask,
      );

      onInputFrame?.call(input);

      if (autoEchoLedFeedback) {
        final ledRgb = BrokenithmCodec.buildLedRgb96FromInput(
          sliderMask32: input.sliderMask32,
          cellIntensities32: input.sliderBytes32,
          airMask6: input.airMask6,
        );
        replyFn(BrokenithmCodec.encodeLedRgb96(
          ledRgb,
          sequence: _ledSeq++,
          timestampUs: _clock.elapsedMicroseconds & 0xFFFFFFFF,
        ));
      }

      _safeNotify();
    }
  }

  void _checkStaleWatchdog() {
    if (_latestSliderMask32 == 0 && _latestAirMask6 == 0) return;
    if (_lastInputRxUs == 0) return;
    final silenceMs = (_clock.elapsedMicroseconds - _lastInputRxUs) / 1000.0;
    if (silenceMs > staleZeroTimeoutMs) {
      _clearActiveWirelessState();
      _safeNotify();
    }
  }

  void _clearActiveWirelessState() {
    _latestSliderMask32 = 0;
    _latestAirMask6 = 0;
    _latestSliderBytes32 = Uint8List(BrokenithmCodec.sliderCount);
    coordinator?.applyWirelessInput(sliderMask32: 0, airMask6: 0);
  }

  void _pruneStaleUdpPeers() {
    final cutoff = DateTime.now().subtract(const Duration(seconds: 6));
    _udpPeers.removeWhere((_, peer) => peer.lastSeen.isBefore(cutoff));
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop(notify: false));
    super.dispose();
  }
}

/// Mobile/Tablet Transmitter Client for Wi-Fi Wireless Controller Mode.
///
/// Connects to a target PC/Host `ip:port` via UDP (primary, `24864`) or
/// WebSocket (`24865`), streams `CBN1` 32-cell Slider + 6-sensor Air frames
/// at 120Hz+ with sliding `recentRisingOrMask32` anti-loss protection, and
/// receives 32x3 RGB LED feedback packets in real time.
class WirelessControllerClient extends ChangeNotifier {
  WirelessControllerClient({
    this.coordinator,
    this.targetSendHz = 120,
  });

  final ChuniInputCoordinator? coordinator;
  final int targetSendHz;

  static final Stopwatch _clock = Stopwatch()..start();

  WirelessTransportMode _transport = WirelessTransportMode.udp;
  WebSocket? _ws;
  RawDatagramSocket? _udp;
  StreamSubscription<RawSocketEvent>? _udpSub;
  InternetAddress? _remoteAddr;
  int _remotePort = BrokenithmCodec.defaultUdpPort;

  Timer? _sendTimer;
  Timer? _pingTimer;
  Timer? _statsTimer;

  bool _connected = false;
  bool _disposed = false;
  String? _lastError;
  int _sequence = 1;
  int _pingSeq = 1;
  int _packetsSent = 0;
  int _ledPacketsReceived = 0;
  int _sentWindow = 0;
  double _actualSendHz = 0.0;
  double _rttMs = 0.0;

  // Sliding 2-cycle rising-edge memory for Spec §3.3 anti-loss Tap recovery.
  int _prevSentSliderMask32 = 0;
  int _prevRisingCycle1 = 0;

  final Uint8List _ledRgb96 = Uint8List(BrokenithmCodec.ledRgbLength);
  final UdpSequenceTracker _ledSeqTracker = UdpSequenceTracker();

  /// Optional callback invoked whenever a 32x3 RGB LED packet arrives.
  void Function(Uint8List rgb96)? onLedReceived;

  WirelessTransportMode get transport => _transport;
  bool get isConnected => _connected;
  String? get lastError => _lastError;
  int get packetsSent => _packetsSent;
  int get ledPacketsReceived => _ledPacketsReceived;
  double get actualSendHz => _actualSendHz;
  double get rttMs => _rttMs;
  Uint8List get ledRgb96 => _ledRgb96;

  /// Connects to `host:port` using [transport] (`udp` or `websocket`).
  Future<void> connect({
    required String host,
    required int port,
    WirelessTransportMode transport = WirelessTransportMode.udp,
    bool startPeriodicStream = true,
  }) async {
    await disconnect();
    _transport = transport;
    _remotePort = port;
    _lastError = null;
    _sequence = 1;
    _pingSeq = 1;
    _prevSentSliderMask32 = 0;
    _prevRisingCycle1 = 0;
    _ledSeqTracker.reset();

    try {
      if (transport == WirelessTransportMode.websocket) {
        final uri = Uri(scheme: 'ws', host: host, port: port, path: '/brokenithm');
        _ws = await WebSocket.connect(uri.toString())
            .timeout(const Duration(seconds: 5));
        _ws!.listen(
          (dynamic data) {
            if (data is List<int>) {
              _handleIncomingPacket(
                data is Uint8List ? data : Uint8List.fromList(data),
              );
            }
          },
          onDone: () {
            _connected = false;
            _stopTimers();
            _safeNotify();
          },
          onError: (Object err) {
            _lastError = err.toString();
            _connected = false;
            _stopTimers();
            _safeNotify();
          },
        );
      } else {
        final resolved = await InternetAddress.lookup(host);
        if (resolved.isEmpty) {
          throw SocketException('Unable to resolve host: $host');
        }
        _remoteAddr = resolved.firstWhere(
          (a) => a.type == InternetAddressType.IPv4,
          orElse: () => resolved.first,
        );
        _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        _udpSub = _udp!.listen((event) {
          if (event != RawSocketEvent.read) return;
          Datagram? dg;
          while ((dg = _udp?.receive()) != null) {
            _handleIncomingPacket(dg!.data);
          }
        });
      }

      _connected = true;

      if (startPeriodicStream) {
        final intervalUs = math.max(2000, (1000000 / targetSendHz).round());
        _sendTimer = Timer.periodic(Duration(microseconds: intervalUs), (_) {
          sendCoordinatorSnapshot();
        });
      }

      _pingTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        sendPing();
      });

      _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        _actualSendHz = _sentWindow.toDouble();
        _sentWindow = 0;
        _safeNotify();
      });

      sendPing();
      if (coordinator != null) {
        sendCoordinatorSnapshot();
      }
      _safeNotify();
    } catch (e) {
      _lastError = e.toString();
      await disconnect();
      rethrow;
    }
  }

  /// Sends the current state from [coordinator] (if attached).
  void sendCoordinatorSnapshot() {
    final c = coordinator;
    if (!_connected || c == null) return;
    final frame = c.step();
    sendInputMasks(
      sliderMask32: frame.sliderMask32,
      airMask6: frame.airMask6,
      sliderIntensities32: frame.cellIntensities,
      airMotion: frame.airMotion,
    );
  }

  /// Immediately transmits a `CBN1` 32-cell Slider + 6-Air packet.
  void sendInputMasks({
    required int sliderMask32,
    required int airMask6,
    List<int>? sliderIntensities32,
    int? airMotion,
  }) {
    if (!_connected) return;
    final currentRising = sliderMask32 & ~_prevSentSliderMask32;
    final recentRisingOr = (currentRising | _prevRisingCycle1) & 0xFFFFFFFF;
    _prevRisingCycle1 = currentRising;
    _prevSentSliderMask32 = sliderMask32 & 0xFFFFFFFF;

    final seq = _sequence++;
    final packet = BrokenithmCodec.encodeInputMasks(
      sliderMask32: sliderMask32,
      airMask6: airMask6,
      sliderIntensities32: sliderIntensities32,
      sequence: seq,
      timestampUs: _clock.elapsedMicroseconds & 0xFFFFFFFF,
      airMotion: airMotion,
      recentRisingOrMask32: recentRisingOr,
    );
    _sendRaw(packet);
    _packetsSent++;
    _sentWindow++;
  }

  /// Sends a `CBN1 HBT` heartbeat Ping to measure accurate RTT (subtracting server dwell).
  void sendPing() {
    if (!_connected) return;
    final t1 = _clock.elapsedMicroseconds & 0xFFFFFFFF;
    _sendRaw(BrokenithmCodec.encodeHeartbeat(
      isPong: false,
      pingSeq: _pingSeq++,
      t1ClientTxUs: t1,
    ));
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Disconnects cleanly and stops streaming timers.
  Future<void> disconnect({bool notify = true}) async {
    _stopTimers();
    await _udpSub?.cancel();
    _udpSub = null;
    _udp?.close();
    _udp = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    _connected = false;
    _actualSendHz = 0.0;
    if (!_disposed) {
      coordinator?.slider.clearExternalLedRgb();
    }
    if (notify) {
      _safeNotify();
    }
  }

  void _sendRaw(Uint8List packet) {
    if (_transport == WirelessTransportMode.websocket) {
      final ws = _ws;
      if (ws != null && ws.readyState == WebSocket.open) {
        try {
          ws.add(packet);
        } catch (e) {
          _lastError = e.toString();
        }
      }
    } else {
      final sock = _udp;
      final addr = _remoteAddr;
      if (sock != null && addr != null) {
        try {
          sock.send(packet, addr, _remotePort);
        } catch (e) {
          _lastError = e.toString();
        }
      }
    }
  }

  void _handleIncomingPacket(Uint8List packet) {
    final hb = BrokenithmCodec.decodeHeartbeat(packet);
    if (hb != null && hb.isPong) {
      final t4 = _clock.elapsedMicroseconds & 0xFFFFFFFF;
      final totalUs = seqDiff32(t4, hb.t1ClientTxUs);
      final serverDwellUs = hb.isCbn1
          ? math.max(0, seqDiff32(hb.t3ServerTxUs, hb.t2ServerRxUs))
          : 0;
      final netRttMs = math.max(0.0, (totalUs - serverDwellUs) / 1000.0);
      if (netRttMs < 5000.0) {
        _rttMs = _rttMs == 0.0 ? netRttMs : (_rttMs * 0.7 + netRttMs * 0.3);
        _safeNotify();
      }
      return;
    }

    final led = BrokenithmCodec.decodeLed(packet);
    if (led != null) {
      if (led.sequence != null && !_ledSeqTracker.accept(led.sequence!)) {
        return;
      }
      _ledRgb96.setRange(0, _ledRgb96.length, led.rgb96);
      _ledPacketsReceived++;
      coordinator?.slider.setExternalLedRgb(_ledRgb96);
      onLedReceived?.call(_ledRgb96);
      _safeNotify();
    }
  }

  void _stopTimers() {
    _sendTimer?.cancel();
    _sendTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _statsTimer?.cancel();
    _statsTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(disconnect(notify: false));
    super.dispose();
  }
}
