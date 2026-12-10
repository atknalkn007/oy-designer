import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';

/// A4 insole photo capture controls & rectified contour preview.
/// Knows no orthotic, no lattice, no geometry.
class CapturePanel extends StatelessWidget {
  const CapturePanel({
    super.key,
    required this.options,
    required this.captureResult,
    required this.busy,
    required this.statusText,
    this.previewOnModel = false,
    this.onTogglePreviewOnModel,
    this.onResetDimensions,
    required this.onOptionsChanged,
    required this.onImportPhoto,
    required this.onTrySamplePhoto,
    required this.onSaveCalibrationSheet,
    required this.onClearOutline,
  });

  final A4CaptureOptions options;
  final A4CaptureOutput? captureResult;
  final bool busy;
  final String? statusText;
  final bool previewOnModel;
  final VoidCallback? onTogglePreviewOnModel;
  final VoidCallback? onResetDimensions;
  final ValueChanged<A4CaptureOptions> onOptionsChanged;
  final VoidCallback onImportPhoto;
  final VoidCallback onTrySamplePhoto;
  final VoidCallback onSaveCalibrationSheet;
  final VoidCallback onClearOutline;

  @override
  Widget build(BuildContext context) {
    final res = captureResult;
    final dims = res?.outline.measureKeyDimensions();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OySectionHeader('0 · A4 Insole Outline (1:1 mm)'),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: busy ? null : onImportPhoto,
                icon: const Icon(Icons.photo_camera_outlined, size: 16),
                label: const Text('A4 Photo', overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton(
                onPressed: busy ? null : onTrySamplePhoto,
                child: const Text('Sample A4', overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextButton.icon(
                onPressed: busy ? null : onSaveCalibrationSheet,
                icon: const Icon(Icons.print_outlined, size: 15),
                label: const Text(
                  'Save A4 Calibration Sheet',
                  style: TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (res != null)
              IconButton(
                tooltip: 'Clear captured outline (revert to parametric)',
                onPressed: busy ? null : onClearOutline,
                icon: const Icon(Icons.close, size: 16, color: OyTheme.muted),
              ),
          ],
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<A4DetectionMode>(
          initialValue: options.detectionMode,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'A4 Sheet Detection',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: A4DetectionMode.values
              .map(
                (m) => DropdownMenuItem(
                  value: m,
                  child: Text(m.label, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: (m) {
            if (m != null) onOptionsChanged(options.copyWith(detectionMode: m));
          },
        ),
        if (res != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: OyTheme.bg,
              border: Border.all(color: OyTheme.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.memory(
                    res.previewPng,
                    width: 82,
                    height: 116,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${res.outline.lengthMm.toStringAsFixed(1)} × ${res.outline.widthMm.toStringAsFixed(1)} mm',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: OyTheme.accentDark,
                        ),
                      ),
                      const SizedBox(height: 3),
                      if (dims != null)
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          children: [
                            for (final w in dims.widths)
                              Text(
                                '${w.label}: ${w.widthMm.toStringAsFixed(1)} mm',
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontFamily: 'Consolas',
                                  color: OyTheme.muted,
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (onTogglePreviewOnModel != null)
                            FilterChip(
                              label: const Text('On 3D', style: TextStyle(fontSize: 11)),
                              selected: previewOnModel,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => onTogglePreviewOnModel!(),
                            ),
                          if (onResetDimensions != null)
                            ActionChip(
                              label: const Text('Ölçü Sıfırla',
                                  style: TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                              onPressed: onResetDimensions,
                            ),
                          FilterChip(
                            label: const Text('Flip', style: TextStyle(fontSize: 11)),
                            selected: options.flipHeelToe,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) =>
                                onOptionsChanged(options.copyWith(flipHeelToe: v)),
                          ),
                          FilterChip(
                            label: const Text('Mirror L/R', style: TextStyle(fontSize: 11)),
                            selected: options.mirrorX,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) =>
                                onOptionsChanged(options.copyWith(mirrorX: v)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          OySlider(
            label: 'Contour threshold',
            valueText:
                '${options.thresholdBias >= 0 ? '+' : ''}${(options.thresholdBias * 100).round()}%',
            value: options.thresholdBias,
            min: -0.35,
            max: 0.35,
            onChanged: (v) => onOptionsChanged(options.copyWith(thresholdBias: v)),
          ),
        ],
        if (statusText != null) ...[
          const SizedBox(height: 4),
          Text(
            statusText!,
            style: const TextStyle(fontSize: 11, color: OyTheme.muted),
          ),
        ],
      ],
    );
  }
}
