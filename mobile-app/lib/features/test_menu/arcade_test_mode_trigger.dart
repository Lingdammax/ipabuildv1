import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Non-intrusive trigger wrapper for entering the Sega ALLS `SYSTEM TEST MENU`.
///
/// Renders ZERO visible dev buttons on the game UI:
/// - Listens globally for `F1` or `1` (cabinet TEST switch) when no text input
///   is currently focused.
/// - Places an invisible `48x48` corner hit zone in the top-left corner that
///   fires [onEnterTestMode] after a continuous [holdDuration] (default 1.5s)
///   press, preventing accidental taps during gameplay.
class ArcadeTestModeTrigger extends StatefulWidget {
  const ArcadeTestModeTrigger({
    super.key,
    required this.child,
    required this.onEnterTestMode,
    this.enabled = true,
    this.enableF1Shortcut = true,
    this.enableDigitOneShortcut = true,
    this.holdDuration = const Duration(milliseconds: 1500),
    this.cornerZoneSize = 48.0,
  });

  final Widget child;
  final VoidCallback onEnterTestMode;
  final bool enabled;
  final bool enableF1Shortcut;
  final bool enableDigitOneShortcut;
  final Duration holdDuration;
  final double cornerZoneSize;

  static const Key cornerZoneKey = Key('arcade_test_mode_corner_trigger');

  @override
  State<ArcadeTestModeTrigger> createState() => _ArcadeTestModeTriggerState();
}

class _ArcadeTestModeTriggerState extends State<ArcadeTestModeTrigger> {
  Timer? _holdTimer;
  int? _activePointer;
  bool _triggeredForCurrentHold = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    _cancelHold();
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    super.dispose();
  }

  bool _isEditableTextFocused() {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!widget.enabled || !mounted) return false;
    if (event is! KeyDownEvent) return false;
    if (_isEditableTextFocused()) return false;

    final key = event.logicalKey;
    final isF1 = widget.enableF1Shortcut && key == LogicalKeyboardKey.f1;
    final isTestOne = widget.enableDigitOneShortcut &&
        (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1);

    if (isF1 || isTestOne) {
      widget.onEnterTestMode();
      return true;
    }
    return false;
  }

  void _startHold(int pointer) {
    if (!widget.enabled) return;
    _cancelHold();
    _activePointer = pointer;
    _triggeredForCurrentHold = false;
    _holdTimer = Timer(widget.holdDuration, () {
      if (!mounted || !widget.enabled) return;
      _triggeredForCurrentHold = true;
      _holdTimer = null;
      widget.onEnterTestMode();
    });
  }

  void _cancelHold([int? pointer]) {
    if (pointer != null && _activePointer != null && pointer != _activePointer) {
      return;
    }
    _holdTimer?.cancel();
    _holdTimer = null;
    _activePointer = null;
    _triggeredForCurrentHold = false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.enabled)
          Positioned(
            top: 0,
            left: 0,
            width: widget.cornerZoneSize,
            height: widget.cornerZoneSize,
            child: Listener(
              key: ArcadeTestModeTrigger.cornerZoneKey,
              behavior: HitTestBehavior.translucent,
              onPointerDown: (e) => _startHold(e.pointer),
              onPointerUp: (e) {
                if (!_triggeredForCurrentHold) {
                  _cancelHold(e.pointer);
                } else {
                  _activePointer = null;
                  _triggeredForCurrentHold = false;
                }
              },
              onPointerCancel: (e) => _cancelHold(e.pointer),
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}
