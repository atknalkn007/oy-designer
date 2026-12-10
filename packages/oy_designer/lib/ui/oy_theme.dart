import 'package:flutter/material.dart';

/// Shared minimal clinical UI tokens & form controls matching the OY Dashboard
/// design system (crisp white cards, cool light canvas, medical teal accent).
/// Knows no feature.
class OyTheme {
  static const Color bg = Color(0xFFF4F7F8);
  static const Color panel = Color(0xFFFFFFFF);
  static const Color viewportBg = Color(0xFFEEF3F5);
  static const Color border = Color(0xFFE0E7EB);
  static const Color fg = Color(0xFF182226);
  static const Color muted = Color(0xFF5F6F78);
  static const Color accent = Color(0xFF00897B);
  static const Color accentSoft = Color(0xFFE6F4F2);
  static const Color accentDark = Color(0xFF00695C);
  static const Color accentWarm = Color(0xFFD97706);

  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: accent,
      onPrimary: Colors.white,
      secondary: accentWarm,
      onSecondary: Colors.white,
      surface: panel,
      onSurface: fg,
      outline: border,
    );
    return ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: bg,
      colorScheme: scheme,
      dividerColor: border,
      cardColor: panel,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panel,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        labelStyle: const TextStyle(fontSize: 12, color: muted),
        hintStyle: const TextStyle(fontSize: 12, color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: accent, width: 1.5),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? accent : Colors.transparent,
        ),
        side: const BorderSide(color: Color(0xFF9FB0B8), width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? accentSoft
                : panel,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? accentDark
                : muted,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.selected) ? accent : border,
            ),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          visualDensity: VisualDensity.compact,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: panel,
        selectedColor: accent,
        labelStyle: const TextStyle(fontSize: 11.5, color: fg),
        secondaryLabelStyle: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
        side: const BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: border,
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: 0.14),
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          side: const BorderSide(color: border),
          backgroundColor: panel,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
      ),
      useMaterial3: true,
    );
  }

  /// Backwards-compatible alias pointing to the minimal OY clinical light theme.
  static ThemeData dark() => light();
}

/// Clean white OY Dashboard-style section card with optional subtitle.
class OySectionCard extends StatelessWidget {
  const OySectionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: OyTheme.panel,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: OyTheme.fg,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: const TextStyle(fontSize: 11, color: OyTheme.muted),
            ),
          ],
          const Divider(height: 14),
          child,
        ],
      ),
    );
  }
}

class OySectionHeader extends StatelessWidget {
  const OySectionHeader(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: OyTheme.fg,
        ),
      ),
    );
  }
}

/// Compact side-by-side numeric input pair (`Sol` | `Sağ`) matching OY Dashboard's
/// clinical form fields, supporting live typing and stepper adjustments.
class OyDualNumericField extends StatefulWidget {
  const OyDualNumericField({
    super.key,
    required this.label,
    this.hint,
    required this.leftValue,
    required this.rightValue,
    required this.unit,
    required this.min,
    required this.max,
    required this.onLeftChanged,
    required this.onRightChanged,
    this.enabled = true,
    this.decimals = 1,
  });

  final String label;
  final String? hint;
  final double leftValue;
  final double rightValue;
  final String unit;
  final double min;
  final double max;
  final ValueChanged<double> onLeftChanged;
  final ValueChanged<double> onRightChanged;
  final bool enabled;
  final int decimals;

  @override
  State<OyDualNumericField> createState() => _OyDualNumericFieldState();
}

class _OyDualNumericFieldState extends State<OyDualNumericField> {
  late final TextEditingController _leftCtrl;
  late final TextEditingController _rightCtrl;
  final FocusNode _leftFocus = FocusNode();
  final FocusNode _rightFocus = FocusNode();

  String _fmt(double v) {
    if (v.abs() < 1e-4) return '0';
    if ((v - v.roundToDouble()).abs() < 0.04) return v.round().toString();
    return v.toStringAsFixed(widget.decimals);
  }

  @override
  void initState() {
    super.initState();
    _leftCtrl = TextEditingController(text: _fmt(widget.leftValue));
    _rightCtrl = TextEditingController(text: _fmt(widget.rightValue));
  }

  @override
  void didUpdateWidget(covariant OyDualNumericField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_leftFocus.hasFocus &&
        (oldWidget.leftValue - widget.leftValue).abs() > 1e-3) {
      _leftCtrl.text = _fmt(widget.leftValue);
    }
    if (!_rightFocus.hasFocus &&
        (oldWidget.rightValue - widget.rightValue).abs() > 1e-3) {
      _rightCtrl.text = _fmt(widget.rightValue);
    }
  }

  @override
  void dispose() {
    _leftCtrl.dispose();
    _rightCtrl.dispose();
    _leftFocus.dispose();
    _rightFocus.dispose();
    super.dispose();
  }

  void _parseAndEmit(String raw, ValueChanged<double> emit) {
    final trimmed = raw.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) {
      emit(0.0.clamp(widget.min, widget.max));
      return;
    }
    final parsed = double.tryParse(trimmed);
    if (parsed != null) {
      emit(parsed.clamp(widget.min, widget.max));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.45,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: OyTheme.fg,
            ),
          ),
          if (widget.hint != null) ...[
            const SizedBox(height: 1),
            Text(
              widget.hint!,
              style: const TextStyle(fontSize: 10.5, color: OyTheme.muted),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _leftCtrl,
                  focusNode: _leftFocus,
                  enabled: widget.enabled,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 12.5, color: OyTheme.fg),
                  decoration: InputDecoration(
                    labelText: 'Sol',
                    suffixText: widget.unit,
                    suffixStyle:
                        const TextStyle(fontSize: 11, color: OyTheme.muted),
                  ),
                  onChanged: (v) => _parseAndEmit(v, widget.onLeftChanged),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _rightCtrl,
                  focusNode: _rightFocus,
                  enabled: widget.enabled,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 12.5, color: OyTheme.fg),
                  decoration: InputDecoration(
                    labelText: 'Sağ',
                    suffixText: widget.unit,
                    suffixStyle:
                        const TextStyle(fontSize: 11, color: OyTheme.muted),
                  ),
                  onChanged: (v) => _parseAndEmit(v, widget.onRightChanged),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class OySlider extends StatelessWidget {
  const OySlider({
    super.key,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 12, color: OyTheme.fg),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 11.5,
                fontFamily: 'Consolas',
                fontWeight: FontWeight.w600,
                color: OyTheme.accentDark,
              ),
            ),
          ],
        ),
        SizedBox(
          height: 28,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class OyMetricTile extends StatelessWidget {
  const OyMetricTile({
    super.key,
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: OyTheme.panel,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: OyTheme.fg,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: OyTheme.muted),
          ),
        ],
      ),
    );
  }
}

/// Compact reusable 2D orientation & offset control group (rotation, X/Y shift, flip, mirror, reset).
/// Knows no feature — communicates only via primitive values and callbacks.
class OyAlignmentControls extends StatelessWidget {
  const OyAlignmentControls({
    super.key,
    required this.title,
    required this.rotationDeg,
    required this.offsetXMm,
    required this.offsetYMm,
    required this.flipY,
    required this.mirrorX,
    required this.isIdentity,
    required this.onRotationChanged,
    required this.onOffsetXChanged,
    required this.onOffsetYChanged,
    required this.onFlipYChanged,
    required this.onMirrorXChanged,
    required this.onReset,
    this.previewOnModel = false,
    this.onTogglePreviewOnModel,
    this.onAutoAlignHeel,
  });

  final String title;
  final double rotationDeg;
  final double offsetXMm;
  final double offsetYMm;
  final bool flipY;
  final bool mirrorX;
  final bool isIdentity;
  final ValueChanged<double> onRotationChanged;
  final ValueChanged<double> onOffsetXChanged;
  final ValueChanged<double> onOffsetYChanged;
  final ValueChanged<bool> onFlipYChanged;
  final ValueChanged<bool> onMirrorXChanged;
  final VoidCallback onReset;
  final bool previewOnModel;
  final VoidCallback? onTogglePreviewOnModel;
  final VoidCallback? onAutoAlignHeel;

  static String _signed(double v, String unit, {int decimals = 1}) {
    final prefix = v > 0.04 ? '+' : '';
    return '$prefix${v.toStringAsFixed(decimals)}$unit';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: OyTheme.bg,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, size: 14, color: OyTheme.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: OyTheme.fg,
                  ),
                ),
              ),
              if (onAutoAlignHeel != null)
                Tooltip(
                  message: 'Topuk referansına göre otomatik döndür ve oturt',
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                      minimumSize: const Size(0, 24),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: OyTheme.accentDark,
                    ),
                    onPressed: onAutoAlignHeel,
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 13),
                    label: const Text('Oto (Topuk)',
                        style: TextStyle(fontSize: 10.5)),
                  ),
                ),
              if (onTogglePreviewOnModel != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                    minimumSize: const Size(0, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor:
                        previewOnModel ? OyTheme.accent : OyTheme.muted,
                  ),
                  onPressed: onTogglePreviewOnModel,
                  icon: Icon(
                    previewOnModel
                        ? Icons.visibility_rounded
                        : Icons.visibility_outlined,
                    size: 13,
                  ),
                  label: const Text('On 3D', style: TextStyle(fontSize: 11)),
                ),
              if (!isIdentity)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                    minimumSize: const Size(0, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onReset,
                  child: const Text('Reset', style: TextStyle(fontSize: 11)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          OySlider(
            label: 'Rotation',
            valueText: _signed(rotationDeg, '°'),
            value: rotationDeg,
            min: -45.0,
            max: 45.0,
            divisions: 180,
            onChanged: onRotationChanged,
          ),
          OySlider(
            label: 'Shift X',
            valueText: _signed(offsetXMm, ' mm', decimals: 0),
            value: offsetXMm,
            min: -40.0,
            max: 40.0,
            divisions: 80,
            onChanged: onOffsetXChanged,
          ),
          OySlider(
            label: 'Shift Y',
            valueText: _signed(offsetYMm, ' mm', decimals: 0),
            value: offsetYMm,
            min: -50.0,
            max: 50.0,
            divisions: 100,
            onChanged: onOffsetYChanged,
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilterChip(
                label: const Text('Flip Heel/Toe', style: TextStyle(fontSize: 11)),
                selected: flipY,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: onFlipYChanged,
              ),
              FilterChip(
                label: const Text('Mirror L/R', style: TextStyle(fontSize: 11)),
                selected: mirrorX,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: onMirrorXChanged,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
