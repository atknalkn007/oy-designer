import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';
import 'viewport_renderer.dart';

/// Independent, freely rotatable/zoomable 3D reference viewport showing the FULL
/// ghosted 3D foot scan aligned over the current insole mesh. Has its own camera
/// completely decoupled from the main design viewport. Knows no domain math.
class ScanReferenceViewport extends StatefulWidget {
  const ScanReferenceViewport({
    super.key,
    required this.mesh,
    required this.insoleLengthMm,
    required this.insoleWidthMm,
    required this.baseThicknessMm,
    required this.scanHeightField,
    required this.scanGhostMesh,
    required this.scanAlignment,
    this.scanOpacity = 0.68,
    this.onImportScan,
  });

  final DesignMesh? mesh;
  final double insoleLengthMm;
  final double insoleWidthMm;
  final double baseThicknessMm;
  final ScanHeightField2D? scanHeightField;
  final ScanGhostMesh? scanGhostMesh;
  final LayerAlignment2D scanAlignment;
  final double scanOpacity;
  final VoidCallback? onImportScan;

  @override
  State<ScanReferenceViewport> createState() => _ScanReferenceViewportState();
}

class _ScanReferenceViewportState extends State<ScanReferenceViewport> {
  double _yaw = -0.55;
  double _pitch = 0.58;
  double _zoom = 1.02;

  @override
  Widget build(BuildContext context) {
    final hasScan = widget.scanHeightField != null;
    return _IndependentMiniFrame(
      title: '3D Scan View',
      accent: OyTheme.accent,
      actions: [
        _MiniCamChip(
          label: '3D',
          onTap: () => setState(() {
            _yaw = -0.55;
            _pitch = 0.58;
            _zoom = 1.02;
          }),
        ),
        _MiniCamChip(
          label: 'Top',
          onTap: () => setState(() {
            _yaw = 0.0;
            _pitch = math.pi * 0.5;
            _zoom = 1.06;
          }),
        ),
        _MiniCamChip(
          label: 'Side',
          onTap: () => setState(() {
            _yaw = -math.pi * 0.5;
            _pitch = 0.08;
            _zoom = 1.12;
          }),
        ),
      ],
      child: !hasScan
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.view_in_ar_outlined,
                        size: 26, color: OyTheme.muted),
                    const SizedBox(height: 6),
                    const Text(
                      'No 3D Scan loaded',
                      style: TextStyle(fontSize: 12, color: OyTheme.muted),
                    ),
                    if (widget.onImportScan != null) ...[
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: widget.onImportScan,
                        icon: const Icon(Icons.upload_file_outlined, size: 14),
                        label: const Text('Import Scan',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ],
                ),
              ),
            )
          : Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  setState(() {
                    final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
                    _zoom = (_zoom * factor).clamp(0.45, 4.0);
                  });
                }
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: GestureDetector(
                  onPanUpdate: (d) => setState(() {
                    _yaw += d.delta.dx * 0.012;
                    _pitch = (_pitch + d.delta.dy * 0.012).clamp(-1.57, 1.57);
                  }),
                  child: CustomPaint(
                    painter: OyScenePainter(
                      mesh: widget.mesh,
                      yaw: _yaw,
                      pitch: _pitch,
                      zoom: _zoom,
                      insoleLengthMm: widget.insoleLengthMm,
                      insoleWidthMm: widget.insoleWidthMm,
                      baseThicknessMm: widget.baseThicknessMm,
                      neutralInsole: true,
                      dimInsoleAlpha: 220,
                      showScan: true,
                      scanHeightField: widget.scanHeightField,
                      scanGhostMesh: widget.scanGhostMesh,
                      scanAlignment: widget.scanAlignment,
                      scanOpacity: widget.scanOpacity,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Independent, freely rotatable/zoomable Plantar Pressure reference viewport
/// showing the aligned pressure heatmap over the current insole outline.
/// Has its own camera completely decoupled from the main design viewport.
class PressureReferenceViewport extends StatefulWidget {
  const PressureReferenceViewport({
    super.key,
    required this.mesh,
    required this.maps,
    required this.insoleLengthMm,
    required this.insoleWidthMm,
    required this.baseThicknessMm,
    required this.importedPressure,
    required this.pressureAlignment,
  });

  final DesignMesh? mesh;
  final DesignMaps? maps;
  final double insoleLengthMm;
  final double insoleWidthMm;
  final double baseThicknessMm;
  final ImportedPressureMap2D? importedPressure;
  final LayerAlignment2D pressureAlignment;

  @override
  State<PressureReferenceViewport> createState() =>
      _PressureReferenceViewportState();
}

class _PressureReferenceViewportState extends State<PressureReferenceViewport> {
  // Default to Top-Down plan view for effortless pressure placement inspection,
  // while still letting the user orbit freely in 3D via drag!
  double _yaw = 0.0;
  double _pitch = math.pi * 0.5;
  double _zoom = 1.06;

  @override
  Widget build(BuildContext context) {
    final tag = widget.importedPressure != null ? 'Imported' : 'Preset';
    return _IndependentMiniFrame(
      title: 'Pressure View · $tag',
      accent: OyTheme.accentWarm,
      actions: [
        _MiniCamChip(
          label: 'Top',
          onTap: () => setState(() {
            _yaw = 0.0;
            _pitch = math.pi * 0.5;
            _zoom = 1.06;
          }),
        ),
        _MiniCamChip(
          label: '3D',
          onTap: () => setState(() {
            _yaw = -0.55;
            _pitch = 0.68;
            _zoom = 1.02;
          }),
        ),
      ],
      child: Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            setState(() {
              final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
              _zoom = (_zoom * factor).clamp(0.45, 4.0);
            });
          }
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: GestureDetector(
            onPanUpdate: (d) => setState(() {
              _yaw += d.delta.dx * 0.012;
              _pitch = (_pitch + d.delta.dy * 0.012).clamp(-1.57, 1.57);
            }),
            child: CustomPaint(
              painter: OyScenePainter(
                mesh: widget.mesh,
                maps: widget.maps,
                yaw: _yaw,
                pitch: _pitch,
                zoom: _zoom,
                insoleLengthMm: widget.insoleLengthMm,
                insoleWidthMm: widget.insoleWidthMm,
                baseThicknessMm: widget.baseThicknessMm,
                neutralInsole: true,
                showPressure: true,
                importedPressure: widget.importedPressure,
                pressureAlignment: widget.pressureAlignment,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IndependentMiniFrame extends StatelessWidget {
  const _IndependentMiniFrame({
    required this.title,
    required this.accent,
    required this.actions,
    required this.child,
  });

  final String title;
  final Color accent;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: OyTheme.viewportBg,
          border: Border.all(color: OyTheme.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: const BoxDecoration(
                color: OyTheme.panel,
                border: Border(bottom: BorderSide(color: OyTheme.border)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: OyTheme.fg,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ...actions,
                ],
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _MiniCamChip extends StatelessWidget {
  const _MiniCamChip({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: OyTheme.muted,
          ),
        ),
      ),
    );
  }
}
