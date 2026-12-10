import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';

/// Plantar pressure import (JSON/CSV/IMG), synthetic preset, and patient load controls.
/// Knows no mesh, no viewport.
class PressurePanel extends StatelessWidget {
  const PressurePanel({
    super.key,
    required this.profile,
    required this.onChanged,
    required this.onImportPressure,
    required this.onClearPressure,
    this.activeSide = FootSide.right,
    this.onActiveSideChanged,
    this.onAutoAlignHeel,
    this.importBusy = false,
    this.importStatus,
    this.previewOnModel = false,
    this.onTogglePreviewOnModel,
  });

  final PatientProfile profile;
  final ValueChanged<PatientProfile> onChanged;
  final VoidCallback onImportPressure;
  final VoidCallback onClearPressure;
  final FootSide activeSide;
  final ValueChanged<FootSide>? onActiveSideChanged;
  final VoidCallback? onAutoAlignHeel;
  final bool importBusy;
  final String? importStatus;
  final bool previewOnModel;
  final VoidCallback? onTogglePreviewOnModel;

  @override
  Widget build(BuildContext context) {
    final imp = profile.importedPressure;
    final activeMap = imp?.mapForSide(activeSide);
    final activeAlign = profile.pressureAlignmentForSide(activeSide);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OySectionHeader('1A · Plantar Pressure & Patient'),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: importBusy ? null : onImportPressure,
                icon: const Icon(Icons.upload_file_outlined, size: 16),
                label: const Text('Import Pressure (JSON/CSV)', overflow: TextOverflow.ellipsis),
              ),
            ),
            if (imp != null)
              IconButton(
                tooltip: 'Clear imported pressure (use preset)',
                onPressed: importBusy ? null : onClearPressure,
                icon: const Icon(Icons.close, size: 16, color: OyTheme.muted),
              ),
          ],
        ),
        if (imp != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: OyTheme.bg,
              border: Border.all(color: OyTheme.border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                if (imp.previewPng.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.memory(
                      imp.previewPng,
                      width: 88,
                      height: 50,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  )
                else
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: OyTheme.panel,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Icon(Icons.grid_on_rounded,
                        size: 20, color: OyTheme.accentWarm),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        imp.title,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: OyTheme.accent,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${imp.frameCount} kare${imp.leftFoot != null && imp.rightFoot != null ? ' · Çift L+R' : ''} · 452×344 mm ped',
                        style: const TextStyle(fontSize: 11, color: OyTheme.muted),
                      ),
                      if (activeMap != null)
                        Text(
                          '${activeSide == FootSide.left ? 'Sol' : 'Sağ'}: ${activeMap.lengthMm.toStringAsFixed(0)} × ${activeMap.widthMm.toStringAsFixed(0)} mm',
                          style: const TextStyle(
                            fontSize: 10.5,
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
          if (onActiveSideChanged != null) ...[
            const SizedBox(height: 6),
            SegmentedButton<FootSide>(
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: const [
                ButtonSegment(
                  value: FootSide.left,
                  label: Text('Sol Basınç', style: TextStyle(fontSize: 11.5)),
                ),
                ButtonSegment(
                  value: FootSide.right,
                  label: Text('Sağ Basınç', style: TextStyle(fontSize: 11.5)),
                ),
              ],
              selected: {activeSide},
              onSelectionChanged: (s) => onActiveSideChanged!(s.first),
            ),
          ],
          const SizedBox(height: 8),
          OyAlignmentControls(
            title:
                'Pressure Alignment (${activeSide == FootSide.left ? 'Sol' : 'Sağ'})',
            rotationDeg: activeAlign.rotationDeg,
            offsetXMm: activeAlign.offsetXMm,
            offsetYMm: activeAlign.offsetYMm,
            flipY: activeAlign.flipY,
            mirrorX: activeAlign.mirrorX,
            isIdentity: activeAlign.isIdentity,
            onRotationChanged: (v) => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                activeAlign.copyWith(rotationDeg: v),
              ),
            ),
            onOffsetXChanged: (v) => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                activeAlign.copyWith(offsetXMm: v),
              ),
            ),
            onOffsetYChanged: (v) => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                activeAlign.copyWith(offsetYMm: v),
              ),
            ),
            onFlipYChanged: (v) => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                activeAlign.copyWith(flipY: v),
              ),
            ),
            onMirrorXChanged: (v) => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                activeAlign.copyWith(mirrorX: v),
              ),
            ),
            onReset: () => onChanged(
              profile.withPressureAlignmentForSide(
                activeSide,
                const LayerAlignment2D(),
              ),
            ),
            onAutoAlignHeel: onAutoAlignHeel,
            previewOnModel: previewOnModel,
            onTogglePreviewOnModel: onTogglePreviewOnModel,
          ),
        ] else ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<PressurePreset>(
            initialValue: profile.pressurePreset,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Synthetic Foot Preset',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: PressurePreset.values
                .map(
                  (p) => DropdownMenuItem(
                    value: p,
                    child: Text(p.label, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (p) {
              if (p != null) onChanged(profile.copyWith(pressurePreset: p));
            },
          ),
        ],
        if (importStatus != null) ...[
          const SizedBox(height: 4),
          Text(
            importStatus!,
            style: const TextStyle(fontSize: 11, color: OyTheme.muted),
          ),
        ],
        const SizedBox(height: 8),
        OySlider(
          label: 'Body mass',
          valueText: '${profile.bodyMassKg.round()} kg',
          value: profile.bodyMassKg,
          min: 40,
          max: 135,
          onChanged: (v) => onChanged(profile.copyWith(bodyMassKg: v)),
        ),
        SegmentedButton<ActivityLevel>(
          segments: ActivityLevel.values
              .map((a) => ButtonSegment(value: a, label: Text(a.label)))
              .toList(),
          selected: {profile.activity},
          onSelectionChanged: (s) => onChanged(profile.copyWith(activity: s.first)),
        ),
      ],
    );
  }
}

/// Four-panel 2D heatmap strip showing Pressure, Cell Size, Wall Thickness, and Relative Density.
class DesignMapsStrip extends StatelessWidget {
  const DesignMapsStrip({
    super.key,
    required this.maps,
    required this.metrics,
  });

  final DesignMaps? maps;
  final DesignMetrics? metrics;

  @override
  Widget build(BuildContext context) {
    final m = maps;
    final met = metrics;
    if (m == null || met == null) {
      return const SizedBox.shrink();
    }
    return Row(
      children: [
        Expanded(
          child: _HeatmapCard(
            title: 'Pressure (kPa)',
            subtitle: 'max ${met.peakPressureKpa.round()} kPa',
            nx: m.nx,
            ny: m.ny,
            mask: m.mask,
            values: m.pressureKpa,
            minVal: 0,
            maxVal: met.peakPressureKpa.clamp(1.0, 2000.0),
            palette: _Palette.inferno,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _HeatmapCard(
            title: 'Cell Size (mm)',
            subtitle:
                '${met.minCellMm.toStringAsFixed(1)}–${met.maxCellMm.toStringAsFixed(1)} mm',
            nx: m.nx,
            ny: m.ny,
            mask: m.mask,
            values: m.cellMm,
            minVal: 5.0,
            maxVal: 10.0,
            palette: _Palette.viridis,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _HeatmapCard(
            title: 'Wall (mm)',
            subtitle:
                '${met.minWallMm.toStringAsFixed(2)}–${met.maxWallMm.toStringAsFixed(2)} mm',
            nx: m.nx,
            ny: m.ny,
            mask: m.mask,
            values: m.wallMm,
            minVal: 0.8,
            maxVal: 1.8,
            palette: _Palette.viridisReversed,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _HeatmapCard(
            title: 'Density (ρ*)',
            subtitle:
                '${(met.minRho * 100).round()}–${(met.maxRho * 100).round()}%',
            nx: m.nx,
            ny: m.ny,
            mask: m.mask,
            values: m.rho,
            minVal: met.minRho,
            maxVal: met.maxRho <= met.minRho ? met.minRho + 0.05 : met.maxRho,
            palette: _Palette.viridisReversed,
          ),
        ),
      ],
    );
  }
}

enum _Palette { inferno, viridis, viridisReversed }

class _HeatmapCard extends StatelessWidget {
  const _HeatmapCard({
    required this.title,
    required this.subtitle,
    required this.nx,
    required this.ny,
    required this.mask,
    required this.values,
    required this.minVal,
    required this.maxVal,
    required this.palette,
  });

  final String title;
  final String subtitle;
  final int nx;
  final int ny;
  final Uint8List mask;
  final Float32List values;
  final double minVal;
  final double maxVal;
  final _Palette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: OyTheme.panel,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 76,
            child: CustomPaint(
              painter: _GridHeatmapPainter(
                nx: nx,
                ny: ny,
                mask: mask,
                values: values,
                minVal: minVal,
                maxVal: maxVal,
                palette: palette,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: OyTheme.fg,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'Consolas',
                    color: OyTheme.muted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GridHeatmapPainter extends CustomPainter {
  _GridHeatmapPainter({
    required this.nx,
    required this.ny,
    required this.mask,
    required this.values,
    required this.minVal,
    required this.maxVal,
    required this.palette,
  });

  final int nx;
  final int ny;
  final Uint8List mask;
  final Float32List values;
  final double minVal;
  final double maxVal;
  final _Palette palette;

  static const _vir = [
    [0.267, 0.005, 0.329],
    [0.254, 0.265, 0.530],
    [0.164, 0.471, 0.558],
    [0.135, 0.659, 0.518],
    [0.478, 0.821, 0.318],
    [0.993, 0.906, 0.144],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final cw = size.width / nx;
    final ch = size.height / ny;
    final span = (maxVal - minVal).abs() < 1e-6 ? 1.0 : (maxVal - minVal);
    final paint = Paint()..style = PaintingStyle.fill;

    for (int y = 0; y < ny; y++) {
      final dy = (ny - 1 - y) * ch; // heel at bottom, toes at top
      for (int x = 0; x < nx; x++) {
        final idx = y * nx + x;
        if (mask[idx] == 0) continue;
        final t = ((values[idx] - minVal) / span).clamp(0.0, 1.0);
        paint.color = _mapColor(t);
        canvas.drawRect(Rect.fromLTWH(x * cw, dy, cw + 0.4, ch + 0.4), paint);
      }
    }
  }

  Color _mapColor(double t) {
    switch (palette) {
      case _Palette.inferno:
        final r = (1.6 * t).clamp(0.0, 1.0);
        final g = (1.9 * t - 0.7).clamp(0.0, 1.0);
        final b = t < 0.5 ? 0.5 * t + 0.25 * (1.0 - 2.0 * t) : (1.6 * t - 0.9).clamp(0.0, 1.0);
        return Color.fromARGB(255, (r * 255).round(), (g * 255).round(), (b * 255).round());
      case _Palette.viridis:
        return _viridis(t);
      case _Palette.viridisReversed:
        return _viridis(1.0 - t);
    }
  }

  Color _viridis(double t) {
    final x = t.clamp(0.0, 1.0) * (_vir.length - 1);
    final i = x.floor().clamp(0, _vir.length - 2);
    final f = x - i;
    final r = _vir[i][0] + (_vir[i + 1][0] - _vir[i][0]) * f;
    final g = _vir[i][1] + (_vir[i + 1][1] - _vir[i][1]) * f;
    final b = _vir[i][2] + (_vir[i + 1][2] - _vir[i][2]) * f;
    return Color.fromARGB(255, (r * 255).round(), (g * 255).round(), (b * 255).round());
  }

  @override
  bool shouldRepaint(covariant _GridHeatmapPainter oldDelegate) {
    return oldDelegate.values != values || oldDelegate.mask != mask;
  }
}
