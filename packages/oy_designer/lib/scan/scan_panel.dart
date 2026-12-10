import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';

/// Optional dual L+R 3D foot scan import (STL / OBJ / PLY), opacity, heel auto-alignment,
/// and plantar surface blend control. Knows no lattice, no pressure, no viewport.
class ScanPanel extends StatelessWidget {
  const ScanPanel({
    super.key,
    required this.activeSide,
    required this.onActiveSideChanged,
    required this.leftScanResult,
    required this.rightScanResult,
    required this.scanBlend,
    required this.scanMaxHeightMm,
    required this.scanSmoothness,
    required this.scanAlignment,
    required this.scanOpacity,
    required this.onScanOpacityChanged,
    required this.busy,
    required this.statusText,
    required this.onImportLeftScan,
    required this.onImportRightScan,
    required this.onClearLeftScan,
    required this.onClearRightScan,
    required this.onBlendChanged,
    required this.onMaxHeightChanged,
    required this.onSmoothnessChanged,
    required this.onAlignmentChanged,
    this.onAutoAlignHeel,
    this.previewOnModel = false,
    this.onTogglePreviewOnModel,
  });

  final FootSide activeSide;
  final ValueChanged<FootSide> onActiveSideChanged;
  final ScanImportOutput? leftScanResult;
  final ScanImportOutput? rightScanResult;
  final double scanBlend;
  final double scanMaxHeightMm;
  final double scanSmoothness;
  final LayerAlignment2D scanAlignment;
  final double scanOpacity;
  final ValueChanged<double> onScanOpacityChanged;
  final bool busy;
  final String? statusText;
  final VoidCallback onImportLeftScan;
  final VoidCallback onImportRightScan;
  final VoidCallback onClearLeftScan;
  final VoidCallback onClearRightScan;
  final ValueChanged<double> onBlendChanged;
  final ValueChanged<double> onMaxHeightChanged;
  final ValueChanged<double> onSmoothnessChanged;
  final ValueChanged<LayerAlignment2D> onAlignmentChanged;
  final VoidCallback? onAutoAlignHeel;
  final bool previewOnModel;
  final VoidCallback? onTogglePreviewOnModel;

  @override
  Widget build(BuildContext context) {
    final res =
        activeSide == FootSide.left ? leftScanResult : rightScanResult;
    final hasAny = leftScanResult != null || rightScanResult != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OySectionHeader('1B · 3D Ayak Taraması (Sol & Sağ STL)'),
        Row(
          children: [
            Expanded(
              child: _SideScanImportButton(
                label: 'Sol STL (L)',
                loaded: leftScanResult != null,
                selected: activeSide == FootSide.left,
                busy: busy,
                onImport: onImportLeftScan,
                onClear: leftScanResult != null ? onClearLeftScan : null,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _SideScanImportButton(
                label: 'Sağ STL (R)',
                loaded: rightScanResult != null,
                selected: activeSide == FootSide.right,
                busy: busy,
                onImport: onImportRightScan,
                onClear: rightScanResult != null ? onClearRightScan : null,
              ),
            ),
          ],
        ),
        if (hasAny) ...[
          const SizedBox(height: 8),
          OySlider(
            label: '3D Tarama opaklığı',
            valueText: '${(scanOpacity * 100).round()}%',
            value: scanOpacity.clamp(0.15, 1.0),
            min: 0.15,
            max: 1.0,
            divisions: 17,
            onChanged: onScanOpacityChanged,
          ),
          const SizedBox(height: 4),
          SegmentedButton<FootSide>(
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: [
              ButtonSegment(
                value: FootSide.left,
                label: Text(
                  leftScanResult != null ? 'Sol Ayak ●' : 'Sol Ayak',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              ButtonSegment(
                value: FootSide.right,
                label: Text(
                  rightScanResult != null ? 'Sağ Ayak ●' : 'Sağ Ayak',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
            selected: {activeSide},
            onSelectionChanged: (s) => onActiveSideChanged(s.first),
          ),
        ],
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
                if (res.previewPng.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      width: 56,
                      height: 108,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..rotateZ(-scanAlignment.rotationDeg * math.pi / 180.0)
                          ..scaleByDouble(
                            scanAlignment.mirrorX ? -1.0 : 1.0,
                            scanAlignment.flipY ? -1.0 : 1.0,
                            1.0,
                            1.0,
                          ),
                        child: Image.memory(
                          res.previewPng,
                          width: 56,
                          height: 108,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    width: 52,
                    height: 76,
                    decoration: BoxDecoration(
                      color: OyTheme.panel,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Icon(Icons.view_in_ar_outlined,
                        size: 22, color: OyTheme.accent),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${activeSide == FootSide.left ? 'SOL' : 'SAĞ'} · ${res.fileLabel}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: OyTheme.accent,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${res.heightField.lengthMm.toStringAsFixed(0)} × ${res.heightField.widthMm.toStringAsFixed(0)} mm · Ark ${res.heightField.maxArchHeightMm.toStringAsFixed(1)} mm',
                        style: const TextStyle(fontSize: 11, color: OyTheme.muted),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${res.triangleCount} tris${res.detectedSide != null ? ' · ${res.detectedSide!.label} foot' : ''}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontFamily: 'Consolas',
                          color: OyTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          OySlider(
            label: '3D Scan surface blend',
            valueText: '${(scanBlend * 100).round()}%',
            value: scanBlend,
            min: 0.0,
            max: 1.0,
            onChanged: onBlendChanged,
          ),
          OySlider(
            label: 'Plantar height ceiling',
            valueText: '${scanMaxHeightMm.toStringAsFixed(1)} mm',
            value: scanMaxHeightMm,
            min: 6.0,
            max: 24.0,
            divisions: 36,
            onChanged: onMaxHeightChanged,
          ),
          OySlider(
            label: 'Surface fit smoothness',
            valueText: scanSmoothness.toStringAsFixed(1),
            value: scanSmoothness,
            min: 1.0,
            max: 6.0,
            divisions: 50,
            onChanged: onSmoothnessChanged,
          ),
          const SizedBox(height: 6),
          OyAlignmentControls(
            title:
                '3D Scan Alignment (${activeSide == FootSide.left ? 'Sol' : 'Sağ'})',
            rotationDeg: scanAlignment.rotationDeg,
            offsetXMm: scanAlignment.offsetXMm,
            offsetYMm: scanAlignment.offsetYMm,
            flipY: scanAlignment.flipY,
            mirrorX: scanAlignment.mirrorX,
            isIdentity: scanAlignment.isIdentity,
            onRotationChanged: (v) =>
                onAlignmentChanged(scanAlignment.copyWith(rotationDeg: v)),
            onOffsetXChanged: (v) =>
                onAlignmentChanged(scanAlignment.copyWith(offsetXMm: v)),
            onOffsetYChanged: (v) =>
                onAlignmentChanged(scanAlignment.copyWith(offsetYMm: v)),
            onFlipYChanged: (v) =>
                onAlignmentChanged(scanAlignment.copyWith(flipY: v)),
            onMirrorXChanged: (v) =>
                onAlignmentChanged(scanAlignment.copyWith(mirrorX: v)),
            onReset: () => onAlignmentChanged(const LayerAlignment2D()),
            onAutoAlignHeel: onAutoAlignHeel,
            previewOnModel: previewOnModel,
            onTogglePreviewOnModel: onTogglePreviewOnModel,
          ),
        ] else if (hasAny) ...[
          const SizedBox(height: 6),
          Text(
            '${activeSide == FootSide.left ? 'Sol' : 'Sağ'} ayak için 3D tarama henüz yüklenmedi.',
            style: const TextStyle(fontSize: 11, color: OyTheme.muted),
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

class _SideScanImportButton extends StatelessWidget {
  const _SideScanImportButton({
    required this.label,
    required this.loaded,
    required this.selected,
    required this.busy,
    required this.onImport,
    this.onClear,
  });

  final String label;
  final bool loaded;
  final bool selected;
  final bool busy;
  final VoidCallback onImport;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: loaded ? OyTheme.accentSoft : OyTheme.bg,
        border: Border.all(
          color: loaded
              ? (selected ? OyTheme.accent : OyTheme.accent.withValues(alpha: 0.45))
              : OyTheme.border,
          width: loaded && selected ? 1.4 : 1.0,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: busy ? null : onImport,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      loaded
                          ? Icons.check_circle_rounded
                          : Icons.view_in_ar_outlined,
                      size: 15,
                      color: loaded ? OyTheme.accentDark : OyTheme.muted,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: loaded ? OyTheme.accentDark : OyTheme.fg,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (onClear != null)
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: busy ? null : onClear,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                child: Icon(Icons.close, size: 14, color: OyTheme.muted),
              ),
            ),
        ],
      ),
    );
  }
}
