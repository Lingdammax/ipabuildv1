import 'package:flutter/widgets.dart';

/// Authentic Sega ALLS / CHUNITHM monochrome CRT service-screen palette.
/// Strictly zero Material widget dependencies.
class ArcadeTestPalette {
  const ArcadeTestPalette._();

  static const Color backdrop = Color(0xFF000000);
  static const Color panelFill = Color(0xFF070A0E);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textMuted = Color(0xFF9AA3AD);
  static const Color selectYellow = Color(0xFFFFE100);
  static const Color statusCyan = Color(0xFF00E5FF);
  static const Color warningRed = Color(0xFFFF3B30);
  static const Color okGreen = Color(0xFF39FF14);
  static const Color borderDim = Color(0xFF2B3440);
  static const Color selectBg = Color(0xFF1F1C00);
}

/// Crisp monospace typography helpers for the ALLS CRT terminal screen.
class ArcadeTestTypography {
  const ArcadeTestTypography._();

  static const String fontFamily = 'monospace';
  static const List<String> fallbackFamilies = <String>[
    'Consolas',
    'Courier New',
    'RobotoMono',
    'monospace',
  ];

  static TextStyle style({
    double size = 14,
    Color color = ArcadeTestPalette.textPrimary,
    FontWeight weight = FontWeight.w500,
    double letterSpacing = 0.6,
    double height = 1.35,
  }) {
    return TextStyle(
      fontFamily: fontFamily,
      fontFamilyFallback: fallbackFamilies,
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: letterSpacing,
      height: height,
      decoration: TextDecoration.none,
    );
  }
}

/// Subtle CRT scanline + phosphorescent border overlay painter.
class ArcadeCrtScanlinePainter extends CustomPainter {
  const ArcadeCrtScanlinePainter({
    this.lineSpacing = 3.0,
    this.lineAlpha = 0.14,
  });

  final double lineSpacing;
  final double lineAlpha;

  @override
  void paint(Canvas canvas, Size size) {
    final scanPaint = Paint()
      ..color = Color.fromRGBO(255, 255, 255, lineAlpha * 0.25)
      ..strokeWidth = 1.0;

    final darkPaint = Paint()
      ..color = Color.fromRGBO(0, 0, 0, lineAlpha)
      ..strokeWidth = 1.0;

    for (double y = 0; y < size.height; y += lineSpacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), darkPaint);
      if (y + 1.0 < size.height) {
        canvas.drawLine(
          Offset(0, y + 1.0),
          Offset(size.width, y + 1.0),
          scanPaint,
        );
      }
    }

    // Subtle cyan phosphor top/bottom frame accent
    final edgePaint = Paint()
      ..color = const Color(0x2200E5FF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRect(
      Rect.fromLTWH(0.5, 0.5, size.width - 1.0, size.height - 1.0),
      edgePaint,
    );
  }

  @override
  bool shouldRepaint(covariant ArcadeCrtScanlinePainter oldDelegate) {
    return oldDelegate.lineSpacing != lineSpacing ||
        oldDelegate.lineAlpha != lineAlpha;
  }
}

/// Pure `#000000` CRT backdrop with a non-interactive scanline `CustomPaint` layer.
class ArcadeCrtBackdrop extends StatelessWidget {
  const ArcadeCrtBackdrop({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: ArcadeTestPalette.backdrop,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DefaultTextStyle(
            style: ArcadeTestTypography.style(),
            child: child,
          ),
          const IgnorePointer(
            child: CustomPaint(
              painter: ArcadeCrtScanlinePainter(),
              size: Size.infinite,
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontal CRT rule line rendered without Material `Divider`.
class ArcadeTestDivider extends StatelessWidget {
  const ArcadeTestDivider({
    super.key,
    this.color = ArcadeTestPalette.borderDim,
    this.verticalMargin = 8,
  });

  final Color color;
  final double verticalMargin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: verticalMargin),
      child: Container(
        height: 1,
        color: color,
      ),
    );
  }
}

/// Monospace bracket badge (`[NATIVE FFI]`, `[OK]`, `[ERR]`).
class ArcadeStatusBadge extends StatelessWidget {
  const ArcadeStatusBadge({
    super.key,
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1),
        color: color.withValues(alpha: 0.12),
      ),
      child: Text(
        label,
        style: ArcadeTestTypography.style(
          size: 11,
          color: color,
          weight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Selectable CRT menu row supporting keyboard highlight and direct tap/click.
class ArcadeMenuRow extends StatelessWidget {
  const ArcadeMenuRow({
    super.key,
    required this.label,
    this.value,
    this.valueColor,
    this.selected = false,
    this.onTap,
    this.prefix,
  });

  final String label;
  final String? value;
  final Color? valueColor;
  final bool selected;
  final VoidCallback? onTap;
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final textColor =
        selected ? ArcadeTestPalette.selectYellow : ArcadeTestPalette.textPrimary;
    final resolvedValueColor = valueColor ??
        (selected ? ArcadeTestPalette.selectYellow : ArcadeTestPalette.statusCyan);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? ArcadeTestPalette.selectBg : const Color(0x00000000),
          border: Border(
            left: BorderSide(
              color: selected
                  ? ArcadeTestPalette.selectYellow
                  : const Color(0x00000000),
              width: 3,
            ),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                selected ? '>' : (prefix ?? ' '),
                style: ArcadeTestTypography.style(
                  size: 14,
                  color: textColor,
                  weight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: Text(
                label,
                style: ArcadeTestTypography.style(
                  size: 14,
                  color: textColor,
                  weight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  value!,
                  textAlign: TextAlign.right,
                  style: ArcadeTestTypography.style(
                    size: 13,
                    color: resolvedValueColor,
                    weight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Bracketed CRT tactile action control (`[ ACTION ]`) with zero Material widgets.
class ArcadeActionButton extends StatelessWidget {
  const ArcadeActionButton({
    super.key,
    required this.label,
    this.onTap,
    this.color = ArcadeTestPalette.statusCyan,
    this.highlighted = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool highlighted;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = !enabled
        ? ArcadeTestPalette.textMuted
        : (highlighted ? ArcadeTestPalette.selectYellow : color);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: highlighted
              ? ArcadeTestPalette.selectBg
              : effectiveColor.withValues(alpha: 0.08),
          border: Border.all(
            color: effectiveColor,
            width: highlighted ? 1.5 : 1.0,
          ),
        ),
        child: Text(
          '[ $label ]',
          style: ArcadeTestTypography.style(
            size: 12,
            color: effectiveColor,
            weight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// Pure `EditableText` CRT input field requiring zero Material ancestors.
class ArcadeTextInputField extends StatelessWidget {
  const ArcadeTextInputField({
    super.key,
    required this.label,
    required this.controller,
    required this.focusNode,
    this.placeholder = '',
    this.onSubmitted,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([focusNode, controller]),
      builder: (context, _) {
        final focused = focusNode.hasFocus;
        final borderColor = focused
            ? ArcadeTestPalette.selectYellow
            : ArcadeTestPalette.borderDim;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => focusNode.requestFocus(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: ArcadeTestTypography.style(
                  size: 11,
                  color: focused
                      ? ArcadeTestPalette.selectYellow
                      : ArcadeTestPalette.textMuted,
                  weight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: ArcadeTestPalette.panelFill,
                  border: Border.all(color: borderColor, width: 1.0),
                ),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    if (controller.text.isEmpty && placeholder.isNotEmpty)
                      Text(
                        placeholder,
                        style: ArcadeTestTypography.style(
                          size: 13,
                          color: const Color(0xFF545E6A),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    EditableText(
                      controller: controller,
                      focusNode: focusNode,
                      style: ArcadeTestTypography.style(
                        size: 13,
                        color: ArcadeTestPalette.textPrimary,
                      ),
                      cursorColor: ArcadeTestPalette.selectYellow,
                      backgroundCursorColor: ArcadeTestPalette.borderDim,
                      selectionColor: const Color(0x55FFE100),
                      maxLines: 1,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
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
}
