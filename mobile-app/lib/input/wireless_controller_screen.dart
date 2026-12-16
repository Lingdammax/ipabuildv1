import 'package:flutter/material.dart';

import '../core_types/core_types.dart';
import 'air_input_controller.dart';
import 'ground_slider_widget.dart';
import 'wireless_controller_server.dart';

/// Operating role in [WirelessControllerScreen].
enum WirelessControllerRole {
  /// Phone/tablet acts as a 120Hz+ Brokenithm-compatible wireless controller.
  transmitter,

  /// Local game client hosts a LAN WS/UDP receiver so external phones/tablets
  /// can wirelessly control the 32-cell Slider & 6-sensor Air.
  receiver,
}

/// Full-featured LAN Wi-Fi Wireless Touch Controller screen supporting both:
/// - **Transmitter (发射端)**: Connects to target host IP:Port via WebSocket or
///   UDP, streams 32-cell Slider + 6-Air at 120Hz+, and lights up its 32 cells
///   with real-time 32x3 RGB LED data echoed from the host.
/// - **Receiver (接收端)**: Starts an embedded LAN WS + UDP listener, displays
///   local LAN IPv4 addresses & port, and lets external devices take over input.
class WirelessControllerScreen extends StatefulWidget {
  const WirelessControllerScreen({
    super.key,
    this.initialRole = WirelessControllerRole.transmitter,
    this.externalServer,
    this.gameCoordinator,
    this.initialHost = '192.168.1.100',
    this.initialPort = BrokenithmCodec.defaultPort,
    this.sliderHeightRatio = 0.44,
    this.onBack,
  });

  final WirelessControllerRole initialRole;

  /// Optional app-scoped [WirelessControllerServer] so the receiver stays alive
  /// after leaving this screen to play a chart.
  final WirelessControllerServer? externalServer;

  /// Optional game [ChuniInputCoordinator] bound when creating an internal server.
  final ChuniInputCoordinator? gameCoordinator;

  final String initialHost;
  final int initialPort;
  final double sliderHeightRatio;
  final VoidCallback? onBack;

  @override
  State<WirelessControllerScreen> createState() =>
      _WirelessControllerScreenState();
}

class _WirelessControllerScreenState extends State<WirelessControllerScreen> {
  late WirelessControllerRole _role;
  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  late final TextEditingController _serverPortController;

  late final ChuniInputCoordinator _localControllerCoordinator;
  late final WirelessControllerClient _client;
  late final WirelessControllerServer _server;
  bool _ownsServer = false;

  WirelessTransportMode _transport = WirelessTransportMode.udp;
  bool _compactPlayMode = false;
  bool _busy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _role = widget.initialRole;
    _hostController = TextEditingController(text: widget.initialHost);
    _portController = TextEditingController(text: widget.initialPort.toString());
    _serverPortController =
        TextEditingController(text: widget.initialPort.toString());

    _localControllerCoordinator = ChuniInputCoordinator(
      initialAirMode: AirInputMode.topZone,
    );
    _client = WirelessControllerClient(
      coordinator: _localControllerCoordinator,
      targetSendHz: 120,
    );

    if (widget.externalServer != null) {
      _server = widget.externalServer!;
      _ownsServer = false;
    } else {
      _server = WirelessControllerServer(
        coordinator: widget.gameCoordinator,
        autoEchoLedFeedback: true,
      );
      _ownsServer = true;
    }
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _serverPortController.dispose();
    _client.dispose();
    _localControllerCoordinator.dispose();
    if (_ownsServer) {
      _server.dispose();
    }
    super.dispose();
  }

  Future<void> _toggleClientConnection() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      if (_client.isConnected) {
        await _client.disconnect();
        setState(() => _statusMessage = '已断开与主机的连接');
      } else {
        final host = _hostController.text.trim();
        final port = int.tryParse(_portController.text.trim()) ??
            BrokenithmCodec.defaultPort;
        if (host.isEmpty) {
          throw const FormatException('请输入目标主机 IP 地址');
        }
        await _client.connect(
          host: host,
          port: port,
          transport: _transport,
        );
        setState(() => _statusMessage = '已连接 $host:$port (${_transport.name.toUpperCase()})');
      }
    } catch (e) {
      setState(() => _statusMessage = '连接失败: $e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _toggleServer() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      if (_server.isRunning) {
        await _server.stop();
        setState(() => _statusMessage = '无线手台接收服务已停止');
      } else {
        final udpPort = int.tryParse(_serverPortController.text.trim()) ??
            BrokenithmCodec.defaultUdpPort;
        await _server.start(udpPort: udpPort, wsPort: udpPort + 1);
        setState(() => _statusMessage =
            '接收服务已启动: UDP ${_server.udpPort} / WS ${_server.wsPort}');
      }
    } catch (e) {
      setState(() => _statusMessage = '启动服务失败: $e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _handleBack() {
    if (widget.onBack != null) {
      widget.onBack!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ChuniColors.bgDeep,
      body: SafeArea(
        child: Column(
          children: [
            if (!_compactPlayMode) _buildTopBar(),
            if (_compactPlayMode) _buildCompactBar(),
            Expanded(
              child: _role == WirelessControllerRole.transmitter
                  ? _buildTransmitterDeck()
                  : _buildReceiverPanel(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: ChuniColors.bgPanel,
        border: Border(
          bottom: BorderSide(color: ChuniColors.borderGlow, width: 1),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _handleBack,
            icon: const Icon(Icons.arrow_back_rounded, color: ChuniColors.cyanAccent),
            tooltip: '返回',
          ),
          const SizedBox(width: 4),
          const Icon(Icons.wifi_tethering_rounded,
              color: ChuniColors.cyanAccent, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Wi-Fi 无线触控手台 (Brokenithm 兼容)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                Text(
                  '120Hz+ 局域网 WebSocket / UDP 低延迟手台与 32×3 RGB 同步灯光',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white60, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SegmentedButton<WirelessControllerRole>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: WirelessControllerRole.transmitter,
                label: Text('发射端'),
                icon: Icon(Icons.touch_app_rounded, size: 16),
              ),
              ButtonSegment(
                value: WirelessControllerRole.receiver,
                label: Text('接收端'),
                icon: Icon(Icons.router_rounded, size: 16),
              ),
            ],
            selected: {_role},
            onSelectionChanged: (sel) {
              setState(() => _role = sel.first);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCompactBar() {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: ChuniColors.bgDeep,
      child: ListenableBuilder(
        listenable: _client,
        builder: (context, _) => Row(
          children: [
            Icon(
              _client.isConnected ? Icons.circle : Icons.circle_outlined,
              size: 10,
              color: _client.isConnected
                  ? ChuniColors.limeAccent
                  : Colors.orangeAccent,
            ),
            const SizedBox(width: 6),
            Text(
              _client.isConnected
                  ? '${_transport.name.toUpperCase()} ${_client.actualSendHz.toStringAsFixed(0)}Hz · RTT ${_client.rttMs.toStringAsFixed(1)}ms · LED ${_client.ledPacketsReceived}'
                  : '未连接主机',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => setState(() => _compactPlayMode = false),
              icon: const Icon(Icons.tune_rounded, size: 14),
              label: const Text('展开设置', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransmitterDeck() {
    return Column(
      children: [
        if (!_compactPlayMode)
          ListenableBuilder(
            listenable: _client,
            builder: (context, _) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: ChuniColors.bgCard,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 155,
                    child: TextField(
                      controller: _hostController,
                      enabled: !_client.isConnected,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '主机 IP',
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 82,
                    child: TextField(
                      controller: _portController,
                      enabled: !_client.isConnected,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '端口',
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                    ),
                  ),
                  SegmentedButton<WirelessTransportMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: WirelessTransportMode.websocket,
                        label: Text('WS'),
                      ),
                      ButtonSegment(
                        value: WirelessTransportMode.udp,
                        label: Text('UDP'),
                      ),
                    ],
                    selected: {_transport},
                    onSelectionChanged: _client.isConnected
                        ? null
                        : (sel) {
                            setState(() {
                              _transport = sel.first;
                              final cur = int.tryParse(_portController.text.trim());
                              if (cur == BrokenithmCodec.defaultUdpPort &&
                                  _transport == WirelessTransportMode.websocket) {
                                _portController.text =
                                    BrokenithmCodec.defaultWsPort.toString();
                              } else if (cur == BrokenithmCodec.defaultWsPort &&
                                  _transport == WirelessTransportMode.udp) {
                                _portController.text =
                                    BrokenithmCodec.defaultUdpPort.toString();
                              }
                            });
                          },
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _toggleClientConnection,
                    style: FilledButton.styleFrom(
                      backgroundColor: _client.isConnected
                          ? Colors.redAccent
                          : ChuniColors.cyanAccent,
                      foregroundColor: Colors.black,
                    ),
                    icon: Icon(
                      _client.isConnected ? Icons.link_off_rounded : Icons.link_rounded,
                      size: 18,
                    ),
                    label: Text(_client.isConnected ? '断开连接' : '连接主机'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _compactPlayMode = true),
                    icon: const Icon(Icons.fullscreen_rounded, size: 16),
                    label: const Text('专注手台'),
                  ),
                  _buildTelemetryChip(
                    label: _client.isConnected ? '已连接' : '待机',
                    value:
                        '${_client.actualSendHz.toStringAsFixed(0)}Hz · ${_client.rttMs.toStringAsFixed(1)}ms',
                    active: _client.isConnected,
                  ),
                  if (_statusMessage != null)
                    Text(
                      _statusMessage!,
                      style: const TextStyle(
                        color: ChuniColors.goldAccent,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ),
        // Upper 6-band infrared Air zone.
        Expanded(
          flex: 4,
          child: AirTopZoneWidget(
            airController: _localControllerCoordinator.air,
            transparentOverlay: false,
            showLabels: true,
          ),
        ),
        // Bottom 32-cell arcade glass Ground Slider illuminated by host LEDs.
        Expanded(
          flex: 6,
          child: LayoutBuilder(
            builder: (context, constraints) => GroundSliderWidget(
              coordinator: _localControllerCoordinator,
              height: constraints.maxHeight,
              showLaneNumbers: true,
              onInputChanged: (_) {
                if (_client.isConnected) {
                  _client.sendCoordinatorSnapshot();
                }
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReceiverPanel() {
    return ListenableBuilder(
      listenable: _server,
      builder: (context, _) {
        final ips = _server.localIps.isEmpty ? const ['点击启动以探测本机局域网 IP'] : _server.localIps;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: ChuniColors.bgCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _server.isRunning
                        ? ChuniColors.limeAccent.withValues(alpha: 0.7)
                        : ChuniColors.borderGlow,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _server.isRunning
                              ? Icons.podcasts_rounded
                              : Icons.router_outlined,
                          color: _server.isRunning
                              ? ChuniColors.limeAccent
                              : ChuniColors.cyanAccent,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '本机局域网无线手台接收服务 (Brokenithm WS + UDP)',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _serverPortController,
                            enabled: !_server.isRunning,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '监听端口',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _busy ? null : _toggleServer,
                          style: FilledButton.styleFrom(
                            backgroundColor: _server.isRunning
                                ? Colors.redAccent
                                : ChuniColors.limeAccent,
                            foregroundColor: Colors.black,
                          ),
                          icon: Icon(
                            _server.isRunning
                                ? Icons.stop_circle_outlined
                                : Icons.play_arrow_rounded,
                          ),
                          label: Text(_server.isRunning ? '停止接收服务' : '一键开启接收服务'),
                        ),
                        _buildTelemetryChip(
                          label: '已连接设备',
                          value: '${_server.connectedClientCount} (WS:${_server.wsClientCount} UDP:${_server.udpPeerCount})',
                          active: _server.connectedClientCount > 0,
                        ),
                        _buildTelemetryChip(
                          label: '接收速率',
                          value: '${_server.incomingHz.toStringAsFixed(0)} Hz · 总计 ${_server.packetsReceived}',
                          active: _server.isRunning,
                        ),
                        if (_server.droppedOutOfOrder > 0)
                          _buildTelemetryChip(
                            label: 'UDP防乱序丢弃',
                            value: '${_server.droppedOutOfOrder}',
                            active: false,
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '局域网接入地址（在手机/平板端填入以下任一 IP 与端口）：',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ips
                          .map(
                            (ip) => Chip(
                              avatar: const Icon(Icons.lan_rounded,
                                  size: 16, color: ChuniColors.cyanAccent),
                              backgroundColor: ChuniColors.bgPanel,
                              label: Text(
                                _server.isRunning
                                    ? '$ip  (WS:${_server.wsPort} / UDP:${_server.udpPort})'
                                    : ip,
                                style: const TextStyle(
                                  color: ChuniColors.cyanAccent,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _statusMessage!,
                        style: const TextStyle(
                          color: ChuniColors.goldAccent,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // Real-time 32-cell & 6-Air telemetry visualizer.
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: ChuniColors.bgCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: ChuniColors.borderGlow),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '实时手台输入监视器（32 格 Slider + 6 段 Air）',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: List.generate(6, (idx) {
                        final active = (_server.latestAirMask6 & (1 << idx)) != 0;
                        return Expanded(
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: active
                                  ? ChuniColors.noteAirUp.withValues(alpha: 0.8)
                                  : ChuniColors.bgPanel,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: active
                                    ? ChuniColors.noteAirUp
                                    : ChuniColors.borderGlow,
                              ),
                            ),
                            child: Text(
                              'AIR ${idx + 1}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: active ? Colors.black : Colors.white54,
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 88,
                      child: Row(
                        children: List.generate(16, (lane) {
                          final upper =
                              (_server.latestSliderMask32 & (1 << (lane * 2))) != 0;
                          final lower =
                              (_server.latestSliderMask32 & (1 << (lane * 2 + 1))) != 0;
                          return Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 1),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: upper
                                            ? ChuniColors.cyanAccent
                                            : ChuniColors.bgPanel,
                                        borderRadius: const BorderRadius.vertical(
                                          top: Radius.circular(3),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Expanded(
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: lower
                                            ? ChuniColors.magentaAccent
                                            : ChuniColors.bgPanel,
                                        borderRadius: const BorderRadius.vertical(
                                          bottom: Radius.circular(3),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTelemetryChip({
    required String label,
    required String value,
    required bool active,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: ChuniColors.bgPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? ChuniColors.limeAccent : ChuniColors.borderGlow,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active ? Icons.circle : Icons.circle_outlined,
            size: 8,
            color: active ? ChuniColors.limeAccent : Colors.white38,
          ),
          const SizedBox(width: 6),
          Text(
            '$label: $value',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
