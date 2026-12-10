import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../model/insole_outline_spline.dart';
import '../ui/oy_theme.dart';
import 'viewport_renderer.dart';

const Color _kEditOutlineAccent = Color(0xFF00897B);

enum _DragAlignTarget { pressure, scan }

/// Interactive GPU-batched main 3D design viewport with independent Pressure &
/// Ghosted 3D Scan overlay toggles, toggleable smooth Catmull-Rom Edit Outline mode,
/// camera presets (3D / Top / Side), cross-section clipping, and direct drag-to-move alignment.
class MeshViewport extends StatefulWidget {
  const MeshViewport({
    super.key,
    required this.mesh,
    this.secondaryMesh,
    this.footView = ViewportFootView.right,
    this.onFootViewChanged,
    this.maps,
    this.hudText = '',
    this.isLatticeLegend = false,
    this.showPressureOverlay = false,
    this.onTogglePressureOverlay,
    this.showScanOverlay = false,
    this.onToggleScanOverlay,
    this.showRefInsoleOverlay = false,
    this.onToggleRefInsoleOverlay,
    this.refInsoleImage,
    this.refInsoleXMinMm = -46.0,
    this.refInsoleXMaxMm = 46.0,
    this.refInsoleLengthMm = 255.0,
    this.refInsoleMirrorPrimary = false,
    this.refInsoleMeasurements,
    this.onEditRefDimension,
    this.editOutlineMode = false,
    this.onToggleEditOutline,
    this.outlineHandles,
    this.onOutlineHandlesChanged,
    this.onResetOutline,
    this.insoleLengthMm = 255.0,
    this.insoleWidthMm = 92.0,
    this.baseThicknessMm = 9.0,
    this.importedPressure,
    this.pressureAlignment = const LayerAlignment2D(),
    this.onPressureAlignmentChanged,
    this.onAutoAlignPressure,
    this.secondaryImportedPressure,
    this.secondaryPressureAlignment = const LayerAlignment2D(),
    this.scanHeightField,
    this.scanGhostMesh,
    this.scanAlignment = const LayerAlignment2D(),
    this.onScanAlignmentChanged,
    this.onAutoAlignScan,
    this.secondaryScanHeightField,
    this.secondaryScanGhostMesh,
    this.secondaryScanAlignment = const LayerAlignment2D(),
    this.scanOpacity = 0.68,
    this.onScanOpacityChanged,
  });

  final DesignMesh? mesh;
  final DesignMesh? secondaryMesh;
  final ViewportFootView footView;
  final ValueChanged<ViewportFootView>? onFootViewChanged;
  final DesignMaps? maps;
  final String hudText;
  final bool isLatticeLegend;

  final bool showPressureOverlay;
  final VoidCallback? onTogglePressureOverlay;
  final bool showScanOverlay;
  final VoidCallback? onToggleScanOverlay;

  final bool showRefInsoleOverlay;
  final VoidCallback? onToggleRefInsoleOverlay;
  final ui.Image? refInsoleImage;
  final double refInsoleXMinMm;
  final double refInsoleXMaxMm;
  final double refInsoleLengthMm;
  final bool refInsoleMirrorPrimary;
  final InsoleOutlineMeasurements? refInsoleMeasurements;
  final void Function(String dimensionId, double targetMm)? onEditRefDimension;

  final bool editOutlineMode;
  final VoidCallback? onToggleEditOutline;
  final List<OutlinePoint2D>? outlineHandles;
  final ValueChanged<List<OutlinePoint2D>>? onOutlineHandlesChanged;
  final VoidCallback? onResetOutline;

  final double insoleLengthMm;
  final double insoleWidthMm;
  final double baseThicknessMm;

  final ImportedPressureMap2D? importedPressure;
  final LayerAlignment2D pressureAlignment;
  final ValueChanged<LayerAlignment2D>? onPressureAlignmentChanged;
  final VoidCallback? onAutoAlignPressure;
  final ImportedPressureMap2D? secondaryImportedPressure;
  final LayerAlignment2D secondaryPressureAlignment;

  final ScanHeightField2D? scanHeightField;
  final ScanGhostMesh? scanGhostMesh;
  final LayerAlignment2D scanAlignment;
  final ValueChanged<LayerAlignment2D>? onScanAlignmentChanged;
  final VoidCallback? onAutoAlignScan;
  final ScanHeightField2D? secondaryScanHeightField;
  final ScanGhostMesh? secondaryScanGhostMesh;
  final LayerAlignment2D secondaryScanAlignment;
  final double scanOpacity;
  final ValueChanged<double>? onScanOpacityChanged;

  @override
  State<MeshViewport> createState() => _MeshViewportState();
}

class _MeshViewportState extends State<MeshViewport> {
  double _yaw = -0.62;
  double _pitch = 0.62;
  double _zoom = 1.05;
  double _clipFraction = 1.0;
  bool _dragAlignMode = false;
  _DragAlignTarget _dragTarget = _DragAlignTarget.scan;
  double _lastScalePxPerMm = 2.0;
  Size _lastCanvasSize = Size.zero;

  bool _broadCurvePull = true;
  int? _hoveredHandle;
  int? _activeHandle;

  String? _hoveredDimensionId;
  DimensionCalloutHit? _editingDimension;
  final TextEditingController _dimEditCtrl = TextEditingController();
  final FocusNode _dimEditFocus = FocusNode();

  @override
  void dispose() {
    _dimEditCtrl.dispose();
    _dimEditFocus.dispose();
    super.dispose();
  }

  bool get _isPairMode => widget.footView == ViewportFootView.pair;

  bool get _canAlignPressure =>
      !_isPairMode &&
      !widget.editOutlineMode &&
      widget.showPressureOverlay &&
      widget.importedPressure != null &&
      widget.onPressureAlignmentChanged != null;

  bool get _canAlignScan =>
      !_isPairMode &&
      !widget.editOutlineMode &&
      widget.showScanOverlay &&
      widget.scanHeightField != null &&
      widget.onScanAlignmentChanged != null;

  bool get _canAlignAny => _canAlignPressure || _canAlignScan;

  _DragAlignTarget get _resolvedTarget {
    if (_canAlignScan && _canAlignPressure) return _dragTarget;
    if (_canAlignScan) return _DragAlignTarget.scan;
    return _DragAlignTarget.pressure;
  }

  LayerAlignment2D get _activeAlignment =>
      _resolvedTarget == _DragAlignTarget.pressure
          ? widget.pressureAlignment
          : widget.scanAlignment;

  void _updateActiveAlignment(LayerAlignment2D next) {
    if (_resolvedTarget == _DragAlignTarget.pressure) {
      widget.onPressureAlignmentChanged?.call(next);
    } else {
      widget.onScanAlignmentChanged?.call(next);
    }
  }

  @override
  void didUpdateWidget(covariant MeshViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.showPressureOverlay && widget.showPressureOverlay) {
      _dragTarget = _DragAlignTarget.pressure;
    } else if (!oldWidget.showScanOverlay && widget.showScanOverlay) {
      _dragTarget = _DragAlignTarget.scan;
    }
    if (!oldWidget.editOutlineMode && widget.editOutlineMode) {
      _dragAlignMode = false;
      _editingDimension = null;
      _hoveredDimensionId = null;
      _yaw = 0.0;
      _pitch = math.pi * 0.5;
      _zoom = 1.08;
    } else if (oldWidget.editOutlineMode && !widget.editOutlineMode) {
      _hoveredHandle = null;
      _activeHandle = null;
    }
    if (!widget.showRefInsoleOverlay && _editingDimension != null) {
      _editingDimension = null;
      _hoveredDimensionId = null;
    }
    if (!_canAlignAny && _dragAlignMode) {
      _dragAlignMode = false;
    }
  }

  void _setCamera3d() => setState(() {
        _yaw = -0.62;
        _pitch = 0.62;
        _zoom = 1.05;
      });

  void _setCameraTop() => setState(() {
        _yaw = 0.0;
        _pitch = math.pi * 0.5;
        _zoom = 1.08;
      });

  void _setCameraSide() => setState(() {
        _yaw = -math.pi * 0.5;
        _pitch = 0.08;
        _zoom = 1.15;
      });

  Offset _projectWorldToScreen(double wx, double wy, double wz) {
    final cosY = math.cos(_yaw), sinY = math.sin(_yaw);
    final cosP = math.cos(_pitch), sinP = math.sin(_pitch);
    final ox = _lastCanvasSize.width * 0.5;
    final oy = _lastCanvasSize.height * 0.52;
    final x0 = wx - kViewportWorldCenterXMm;
    final y0 = wy - kViewportWorldCenterYMm;
    final z0 = wz - kViewportWorldCenterZMm;
    final xr = x0 * cosY - y0 * sinY;
    final yr = x0 * sinY + y0 * cosY;
    final zp = yr * sinP + z0 * cosP;
    return Offset(ox + xr * _lastScalePxPerMm, oy - zp * _lastScalePxPerMm);
  }

  (double, double) _screenDeltaToWorldXy(Offset delta) {
    final scale = _lastScalePxPerMm.clamp(0.25, 40.0);
    final cosY = math.cos(_yaw);
    final sinY = math.sin(_yaw);
    final rawSinP = math.sin(_pitch);
    final sinP =
        rawSinP.abs() < 0.25 ? (rawSinP >= 0 ? 0.25 : -0.25) : rawSinP;
    final dxr = delta.dx / scale;
    final dyr = -delta.dy / (scale * sinP);
    return (dxr * cosY + dyr * sinY, -dxr * sinY + dyr * cosY);
  }

  double _estimatedCurveZMm() {
    final m = widget.mesh;
    if (m != null && m.verticesMm.length >= 3) {
      double maxZ = widget.baseThicknessMm;
      final v = m.verticesMm;
      for (int i = 2; i < v.length; i += 3) {
        if (v[i] > maxZ) maxZ = v[i];
      }
      return maxZ + 1.6;
    }
    return widget.baseThicknessMm + 14.0;
  }

  List<DimensionCalloutHit> _currentDimensionHits() {
    if (!widget.showRefInsoleOverlay ||
        widget.editOutlineMode ||
        widget.refInsoleMeasurements == null ||
        widget.onEditRefDimension == null) {
      return const [];
    }
    double maxZ = widget.baseThicknessMm + 12.0;
    double minY = 0.0;
    double maxY = widget.insoleLengthMm;
    void scanBounds(DesignMesh? m) {
      if (m == null || m.verticesMm.length < 3) return;
      final v = m.verticesMm;
      double my0 = double.infinity, my1 = double.negativeInfinity;
      for (int i = 0; i < v.length; i += 3) {
        final y = v[i + 1];
        final z = v[i + 2];
        if (y < my0) my0 = y;
        if (y > my1) my1 = y;
        if (z > maxZ) maxZ = z;
      }
      if (my0.isFinite) {
        minY = my0;
        maxY = my1;
      }
    }
    scanBounds(widget.mesh);
    if (_isPairMode) scanBounds(widget.secondaryMesh);

    return OyScenePainter.computeDimensionCallouts(
      canvasSize: _lastCanvasSize,
      yaw: _yaw,
      pitch: _pitch,
      zoom: _zoom,
      pairMode: _isPairMode,
      mirrorPrimary: widget.refInsoleMirrorPrimary,
      measurements: widget.refInsoleMeasurements!,
      zMm: maxZ + 1.8,
      clipFraction: _clipFraction,
      minY: minY,
      maxY: maxY,
    );
  }

  DimensionCalloutHit? _hitTestDimensionCallout(Offset localPos) {
    for (final hit in _currentDimensionHits()) {
      if (hit.rect.inflate(6.0).contains(localPos)) {
        return hit;
      }
    }
    return null;
  }

  void _openDimensionEditor(DimensionCalloutHit hit) {
    final text = hit.valueMm.toStringAsFixed(1);
    _dimEditCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    setState(() {
      _editingDimension = hit;
      _hoveredDimensionId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editingDimension != null) {
        _dimEditFocus.requestFocus();
      }
    });
  }

  void _commitDimensionEditor() {
    final editing = _editingDimension;
    if (editing == null) return;
    final parsed =
        double.tryParse(_dimEditCtrl.text.trim().replaceAll(',', '.'));
    setState(() => _editingDimension = null);
    if (parsed != null && parsed > 10.0) {
      widget.onEditRefDimension?.call(editing.id, parsed);
    }
  }

  void _cancelDimensionEditor() {
    if (_editingDimension != null) {
      setState(() => _editingDimension = null);
    }
  }

  int? _hitTestOutlineHandle(
    Offset localPos,
    List<OutlinePoint2D> handles,
    List<OutlinePoint2D> curve,
  ) {
    final zMm = _estimatedCurveZMm();
    int? bestIdx;
    double bestDist = 18.0;

    // 1. Direct handle hit test
    for (int i = 0; i < handles.length; i++) {
      final o = _projectWorldToScreen(handles[i].xMm, handles[i].yMm, zMm);
      final d = (o - localPos).distance;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    if (bestIdx != null) return bestIdx;

    // 2. Hit anywhere along the smooth curve -> grab nearest handle smoothly
    double bestCurveDist = 14.0;
    int? nearestCurvePt;
    for (int i = 0; i < curve.length; i++) {
      final o = _projectWorldToScreen(curve[i].xMm, curve[i].yMm, zMm);
      final d = (o - localPos).distance;
      if (d < bestCurveDist) {
        bestCurveDist = d;
        nearestCurvePt = i;
      }
    }
    if (nearestCurvePt != null) {
      final pt = curve[nearestCurvePt];
      double minH = double.infinity;
      int hIdx = 0;
      for (int i = 0; i < handles.length; i++) {
        final dx = handles[i].xMm - pt.xMm;
        final dy = handles[i].yMm - pt.yMm;
        final d2 = dx * dx + dy * dy;
        if (d2 < minH) {
          minH = d2;
          hIdx = i;
        }
      }
      return hIdx;
    }
    return null;
  }

  void _handlePanStart(
    DragStartDetails details,
    List<OutlinePoint2D>? curve,
  ) {
    if (widget.editOutlineMode &&
        widget.outlineHandles != null &&
        curve != null) {
      final hit = _hitTestOutlineHandle(
        details.localPosition,
        widget.outlineHandles!,
        curve,
      );
      setState(() => _activeHandle = hit);
    }
  }

  void _handlePanEnd() {
    if (_activeHandle != null) {
      setState(() => _activeHandle = null);
    }
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (widget.editOutlineMode &&
        _activeHandle != null &&
        widget.outlineHandles != null &&
        widget.onOutlineHandlesChanged != null) {
      final (dWorldX, dWorldY) = _screenDeltaToWorldXy(details.delta);
      final next = InsoleOutlineSpline.dragHandle(
        widget.outlineHandles!,
        _activeHandle!,
        dWorldX,
        dWorldY,
        falloffSigmaMm: _broadCurvePull ? 36.0 : 14.0,
      );
      widget.onOutlineHandlesChanged!(next);
      return;
    }

    if (_dragAlignMode && _canAlignAny) {
      final (dWorldX, dWorldY) = _screenDeltaToWorldXy(details.delta);
      final cur = _activeAlignment;
      _updateActiveAlignment(
        cur.copyWith(
          offsetXMm: (cur.offsetXMm + dWorldX).clamp(-40.0, 40.0),
          offsetYMm: (cur.offsetYMm + dWorldY).clamp(-50.0, 50.0),
        ),
      );
      return;
    }

    setState(() {
      _editingDimension = null;
      _yaw += details.delta.dx * 0.01;
      _pitch = (_pitch + details.delta.dy * 0.01).clamp(-1.57, 1.57);
    });
  }

  @override
  Widget build(BuildContext context) {
    final canAlign = _canAlignAny;
    final align = _activeAlignment;
    final hasScan = widget.scanHeightField != null ||
        (_isPairMode && widget.secondaryScanHeightField != null);
    final hasAnyImportedPressure = widget.importedPressure != null ||
        (_isPairMode && widget.secondaryImportedPressure != null);
    final hasRefInsole = widget.refInsoleImage != null ||
        widget.refInsoleMeasurements != null;
    final isTopView =
        (_yaw.abs() < 0.05) && ((_pitch - math.pi * 0.5).abs() < 0.08);
    final isSideView =
        ((_yaw + math.pi * 0.5).abs() < 0.1) && (_pitch.abs() < 0.2);

    final activeSplineCurve =
        (widget.editOutlineMode && widget.outlineHandles != null)
            ? InsoleOutlineSpline.evaluateClosedCatmullRom(
                widget.outlineHandles!,
                subdivisionsPerSegment: 10,
              )
            : null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: OyTheme.viewportBg,
          border: Border.all(color: OyTheme.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            _lastCanvasSize = Size(constraints.maxWidth, constraints.maxHeight);
            final refSpan =
                _isPairMode ? kViewportPairRefSpanMm : kViewportWorldRefSpanMm;
            _lastScalePxPerMm =
                math.min(constraints.maxWidth, constraints.maxHeight) *
                    0.78 *
                    _zoom /
                    refSpan;

            return Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  setState(() {
                    final factor = event.scrollDelta.dy > 0 ? 0.92 : 1.08;
                    _zoom = (_zoom * factor).clamp(0.45, 4.0);
                  });
                }
              },
              child: MouseRegion(
                onHover: (event) {
                  if (widget.editOutlineMode &&
                      widget.outlineHandles != null &&
                      activeSplineCurve != null) {
                    final hit = _hitTestOutlineHandle(
                      event.localPosition,
                      widget.outlineHandles!,
                      activeSplineCurve,
                    );
                    if (hit != _hoveredHandle) {
                      setState(() => _hoveredHandle = hit);
                    }
                    return;
                  }
                  if (_hoveredHandle != null) {
                    setState(() => _hoveredHandle = null);
                  }
                  final dimHit = _hitTestDimensionCallout(event.localPosition);
                  final nextId = dimHit?.id;
                  if (nextId != _hoveredDimensionId) {
                    setState(() => _hoveredDimensionId = nextId);
                  }
                },
                onExit: (_) {
                  if (_hoveredHandle != null || _hoveredDimensionId != null) {
                    setState(() {
                      _hoveredHandle = null;
                      _hoveredDimensionId = null;
                    });
                  }
                },
                cursor: _hoveredDimensionId != null
                    ? SystemMouseCursors.click
                    : ((_activeHandle != null ||
                            _hoveredHandle != null ||
                            (_dragAlignMode && canAlign))
                        ? SystemMouseCursors.move
                        : SystemMouseCursors.grab),
                child: GestureDetector(
                  onTapDown: (_) {
                    if (_editingDimension != null) {
                      _commitDimensionEditor();
                    }
                  },
                  onDoubleTapDown: (details) {
                    final dimHit =
                        _hitTestDimensionCallout(details.localPosition);
                    if (dimHit != null) {
                      _openDimensionEditor(dimHit);
                    }
                  },
                  onDoubleTap: () {},
                  onPanStart: (d) => _handlePanStart(d, activeSplineCurve),
                  onPanUpdate: _handlePanUpdate,
                  onPanEnd: (_) => _handlePanEnd(),
                  onPanCancel: _handlePanEnd,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(
                        painter: OyScenePainter(
                          mesh: widget.mesh,
                          secondaryMesh: widget.secondaryMesh,
                          pairMode: _isPairMode,
                          maps: widget.maps,
                          yaw: _yaw,
                          pitch: _pitch,
                          zoom: _zoom,
                          clipFraction: _clipFraction,
                          insoleLengthMm: widget.insoleLengthMm,
                          insoleWidthMm: widget.insoleWidthMm,
                          baseThicknessMm: widget.baseThicknessMm,
                          neutralInsole: widget.showPressureOverlay,
                          showPressure: widget.showPressureOverlay,
                          importedPressure: widget.importedPressure,
                          pressureAlignment: widget.pressureAlignment,
                          secondaryImportedPressure:
                              widget.secondaryImportedPressure,
                          secondaryPressureAlignment:
                              widget.secondaryPressureAlignment,
                          showScan: widget.showScanOverlay && hasScan,
                          scanHeightField: widget.scanHeightField,
                          scanGhostMesh: widget.scanGhostMesh,
                          scanAlignment: widget.scanAlignment,
                          secondaryScanHeightField:
                              widget.secondaryScanHeightField,
                          secondaryScanGhostMesh: widget.secondaryScanGhostMesh,
                          secondaryScanAlignment: widget.secondaryScanAlignment,
                          scanOpacity: widget.scanOpacity,
                          showRefInsole:
                              widget.showRefInsoleOverlay && hasRefInsole,
                          refInsoleImage: widget.refInsoleImage,
                          refInsoleXMinMm: widget.refInsoleXMinMm,
                          refInsoleXMaxMm: widget.refInsoleXMaxMm,
                          refInsoleLengthMm: widget.refInsoleLengthMm,
                          refInsoleMirrorPrimary: widget.refInsoleMirrorPrimary,
                          refInsoleMeasurements: widget.refInsoleMeasurements,
                          hoveredDimensionId: _hoveredDimensionId,
                          editingDimensionId: _editingDimension?.id,
                          editableSplineHandles:
                              (!_isPairMode && widget.editOutlineMode)
                                  ? widget.outlineHandles
                                  : null,
                          editableSplineCurve:
                              !_isPairMode ? activeSplineCurve : null,
                          hoveredHandleIndex: _hoveredHandle,
                          activeHandleIndex: _activeHandle,
                        ),
                      ),
                      // Top-left foot-view selector + HUD
                      Positioned(
                        left: 10,
                        top: 8,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.onFootViewChanged != null) ...[
                              _ToolbarPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (final v in ViewportFootView.values)
                                      _PillToggle(
                                        label: v.label,
                                        selected: widget.footView == v,
                                        accentColor: OyTheme.accent,
                                        onTap: () =>
                                            widget.onFootViewChanged!(v),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (widget.hudText.isNotEmpty)
                              IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: OyTheme.panel.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: OyTheme.border),
                                  ),
                                  child: Text(
                                    widget.hudText,
                                    style: const TextStyle(
                                      fontFamily: 'Consolas',
                                      fontSize: 11,
                                      color: OyTheme.muted,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      // Top-right independent overlay toggles + camera presets
                      Positioned(
                        top: 8,
                        right: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _ToolbarPill(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _PillToggle(
                                        label: 'Pressure',
                                        icon: widget.showPressureOverlay
                                            ? Icons.visibility_rounded
                                            : Icons.visibility_off_outlined,
                                        selected: widget.showPressureOverlay,
                                        accentColor: OyTheme.accentWarm,
                                        onTap: widget.onTogglePressureOverlay,
                                      ),
                                      const SizedBox(width: 2),
                                      _PillToggle(
                                        label: '3D Scan',
                                        icon: widget.showScanOverlay && hasScan
                                            ? Icons.visibility_rounded
                                            : Icons.visibility_off_outlined,
                                        selected:
                                            widget.showScanOverlay && hasScan,
                                        enabled: hasScan,
                                        accentColor: OyTheme.accent,
                                        onTap: hasScan
                                            ? widget.onToggleScanOverlay
                                            : null,
                                      ),
                                      const SizedBox(width: 2),
                                      _PillToggle(
                                        label: 'Ref. Taban',
                                        icon: widget.showRefInsoleOverlay &&
                                                hasRefInsole
                                            ? Icons.visibility_rounded
                                            : Icons.visibility_off_outlined,
                                        selected: widget.showRefInsoleOverlay &&
                                            hasRefInsole,
                                        enabled: hasRefInsole,
                                        accentColor: OyTheme.accentDark,
                                        onTap: hasRefInsole
                                            ? widget.onToggleRefInsoleOverlay
                                            : null,
                                      ),
                                      if (widget.onToggleEditOutline != null) ...[
                                        const SizedBox(width: 2),
                                        _PillToggle(
                                          label: 'Edit Outline',
                                          icon: Icons.gesture_rounded,
                                          selected: widget.editOutlineMode,
                                          accentColor: _kEditOutlineAccent,
                                          onTap: widget.onToggleEditOutline,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _ToolbarPill(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _PillToggle(
                                        label: '3D',
                                        selected: !isTopView && !isSideView,
                                        onTap: _setCamera3d,
                                      ),
                                      _PillToggle(
                                        label: 'Top',
                                        selected: isTopView,
                                        onTap: _setCameraTop,
                                      ),
                                      _PillToggle(
                                        label: 'Side',
                                        selected: isSideView,
                                        onTap: _setCameraSide,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (widget.editOutlineMode) ...[
                              const SizedBox(height: 6),
                              _ToolbarPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4, right: 4),
                                      child: Text(
                                        'Pts:',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: OyTheme.muted,
                                        ),
                                      ),
                                    ),
                                    for (final count in InsoleOutlineSpline
                                        .handleCountPresets)
                                      _PillToggle(
                                        label: '$count',
                                        selected:
                                            widget.outlineHandles?.length ==
                                                count,
                                        accentColor: _kEditOutlineAccent,
                                        onTap: widget.outlineHandles == null ||
                                                widget.onOutlineHandlesChanged ==
                                                    null
                                            ? null
                                            : () {
                                                if (widget.outlineHandles!
                                                        .length ==
                                                    count) {
                                                  return;
                                                }
                                                setState(() {
                                                  _hoveredHandle = null;
                                                  _activeHandle = null;
                                                });
                                                widget.onOutlineHandlesChanged!(
                                                  InsoleOutlineSpline
                                                      .resampleHandles(
                                                    widget.outlineHandles!,
                                                    count,
                                                  ),
                                                );
                                              },
                                      ),
                                    const SizedBox(width: 6),
                                    const Text(
                                      'Curve:',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: OyTheme.muted,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    _PillToggle(
                                      label: 'Broad',
                                      selected: _broadCurvePull,
                                      accentColor: _kEditOutlineAccent,
                                      onTap: () => setState(
                                          () => _broadCurvePull = true),
                                    ),
                                    _PillToggle(
                                      label: 'Local',
                                      selected: !_broadCurvePull,
                                      accentColor: _kEditOutlineAccent,
                                      onTap: () => setState(
                                          () => _broadCurvePull = false),
                                    ),
                                    if (widget.onResetOutline != null) ...[
                                      const SizedBox(width: 4),
                                      _PillToggle(
                                        label: 'Reset',
                                        selected: false,
                                        onTap: widget.onResetOutline,
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    _PillToggle(
                                      label: 'Done',
                                      selected: true,
                                      accentColor: _kEditOutlineAccent,
                                      onTap: widget.onToggleEditOutline,
                                    ),
                                  ],
                                ),
                              ),
                            ] else if (canAlign) ...[
                              const SizedBox(height: 6),
                              _ToolbarPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_canAlignPressure && _canAlignScan) ...[
                                      _PillToggle(
                                        label: 'P',
                                        selected: _resolvedTarget ==
                                            _DragAlignTarget.pressure,
                                        accentColor: OyTheme.accentWarm,
                                        onTap: () => setState(() =>
                                            _dragTarget =
                                                _DragAlignTarget.pressure),
                                      ),
                                      _PillToggle(
                                        label: 'S',
                                        selected: _resolvedTarget ==
                                            _DragAlignTarget.scan,
                                        accentColor: OyTheme.accent,
                                        onTap: () => setState(() =>
                                            _dragTarget =
                                                _DragAlignTarget.scan),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    _PillToggle(
                                      label: _dragAlignMode
                                          ? 'Move: ON'
                                          : 'Drag to Move',
                                      icon: Icons.open_with_rounded,
                                      selected: _dragAlignMode,
                                      accentColor: OyTheme.accentWarm,
                                      onTap: () {
                                        setState(() {
                                          _dragAlignMode = !_dragAlignMode;
                                          if (_dragAlignMode && !isTopView) {
                                            _yaw = 0.0;
                                            _pitch = math.pi * 0.5;
                                            _zoom = 1.08;
                                          }
                                        });
                                      },
                                    ),
                                    const SizedBox(width: 4),
                                    _MiniIconButton(
                                      tooltip: 'Rotate -1°',
                                      icon: Icons.rotate_left_rounded,
                                      onTap: () => _updateActiveAlignment(
                                        align.copyWith(
                                          rotationDeg: (align.rotationDeg - 1.0)
                                              .clamp(-45.0, 45.0),
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 4),
                                      child: Text(
                                        '${align.rotationDeg >= 0 ? '+' : ''}${align.rotationDeg.toStringAsFixed(1)}°',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontFamily: 'Consolas',
                                          color: OyTheme.fg,
                                        ),
                                      ),
                                    ),
                                    _MiniIconButton(
                                      tooltip: 'Rotate +1°',
                                      icon: Icons.rotate_right_rounded,
                                      onTap: () => _updateActiveAlignment(
                                        align.copyWith(
                                          rotationDeg: (align.rotationDeg + 1.0)
                                              .clamp(-45.0, 45.0),
                                        ),
                                      ),
                                    ),
                                    if ((_resolvedTarget ==
                                                _DragAlignTarget.pressure &&
                                            widget.onAutoAlignPressure !=
                                                null) ||
                                        (_resolvedTarget ==
                                                _DragAlignTarget.scan &&
                                            widget.onAutoAlignScan !=
                                                null)) ...[
                                      const SizedBox(width: 4),
                                      _PillToggle(
                                        label: 'Oto (Topuk)',
                                        icon: Icons.auto_fix_high_rounded,
                                        selected: false,
                                        accentColor: OyTheme.accent,
                                        onTap: () {
                                          if (_resolvedTarget ==
                                              _DragAlignTarget.pressure) {
                                            widget.onAutoAlignPressure?.call();
                                          } else {
                                            widget.onAutoAlignScan?.call();
                                          }
                                        },
                                      ),
                                    ],
                                    if (!align.isIdentity) ...[
                                      const SizedBox(width: 4),
                                      _PillToggle(
                                        label: 'Reset',
                                        selected: false,
                                        onTap: () => _updateActiveAlignment(
                                          const LayerAlignment2D(),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ] else if (_isPairMode &&
                                ((widget.showScanOverlay &&
                                        hasScan &&
                                        widget.onAutoAlignScan != null) ||
                                    (widget.showPressureOverlay &&
                                        hasAnyImportedPressure &&
                                        widget.onAutoAlignPressure !=
                                            null))) ...[
                              const SizedBox(height: 6),
                              _ToolbarPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.showScanOverlay &&
                                        hasScan &&
                                        widget.onAutoAlignScan != null)
                                      _PillToggle(
                                        label: 'Scan Oto (Topuk)',
                                        icon: Icons.auto_fix_high_rounded,
                                        selected: false,
                                        accentColor: OyTheme.accent,
                                        onTap: widget.onAutoAlignScan,
                                      ),
                                    if (widget.showPressureOverlay &&
                                        hasAnyImportedPressure &&
                                        widget.onAutoAlignPressure != null) ...[
                                      const SizedBox(width: 4),
                                      _PillToggle(
                                        label: 'Basınç Oto (Topuk)',
                                        icon: Icons.auto_fix_high_rounded,
                                        selected: false,
                                        accentColor: OyTheme.accentWarm,
                                        onTap: widget.onAutoAlignPressure,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                            if (!widget.editOutlineMode &&
                                widget.showScanOverlay &&
                                hasScan &&
                                widget.onScanOpacityChanged != null) ...[
                              const SizedBox(height: 6),
                              _ToolbarPill(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(left: 5),
                                      child: Icon(
                                        Icons.opacity_rounded,
                                        size: 13,
                                        color: OyTheme.accent,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Text(
                                      'Tarama',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: OyTheme.muted,
                                      ),
                                    ),
                                    SizedBox(
                                      width: 96,
                                      height: 24,
                                      child: Slider(
                                        value:
                                            widget.scanOpacity.clamp(0.15, 1.0),
                                        min: 0.15,
                                        max: 1.0,
                                        onChanged: widget.onScanOpacityChanged,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(right: 5),
                                      child: Text(
                                        '${(widget.scanOpacity * 100).round()}%',
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontFamily: 'Consolas',
                                          fontWeight: FontWeight.w700,
                                          color: OyTheme.accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Cross-section clipping slider (bottom-left)
                      Positioned(
                        left: 12,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 2),
                          decoration: BoxDecoration(
                            color: OyTheme.panel.withValues(alpha: 0.94),
                            border: Border.all(color: OyTheme.border),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Slice',
                                style: TextStyle(
                                    fontSize: 11, color: OyTheme.muted),
                              ),
                              SizedBox(
                                width: 110,
                                height: 28,
                                child: Slider(
                                  value: _clipFraction,
                                  min: 0.1,
                                  max: 1.0,
                                  onChanged: (v) =>
                                      setState(() => _clipFraction = v),
                                ),
                              ),
                              Text(
                                '${(_clipFraction * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'Consolas',
                                  color: OyTheme.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Color legend + hint (bottom-right)
                      Positioned(
                        right: 12,
                        bottom: 10,
                        child: IgnorePointer(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _LegendBar(
                                showPressure: widget.showPressureOverlay,
                                isLatticeLegend: widget.isLatticeLegend,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                widget.editOutlineMode
                                    ? 'Drag boundary curve or handles · Drag background to orbit'
                                    : (widget.showRefInsoleOverlay &&
                                            widget.onEditRefDimension != null
                                        ? 'Ölçüye çift tıkla: düzenle · Drag orbit · Scroll zoom'
                                        : (_dragAlignMode && canAlign
                                            ? 'Drag moves layer · Scroll zoom'
                                            : 'Drag orbit · Scroll zoom')),
                                style: const TextStyle(
                                    fontSize: 11, color: OyTheme.muted),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Floating inline editor when double-clicking any of the 5 CAD dimensions
                      if (_editingDimension != null)
                        Positioned(
                          left: (_editingDimension!.center.dx - 78).clamp(
                            10.0,
                            (constraints.maxWidth - 170).clamp(10.0, 4000.0),
                          ),
                          top: (_editingDimension!.center.dy - 17).clamp(
                            44.0,
                            (constraints.maxHeight - 48).clamp(44.0, 4000.0),
                          ),
                          child: _InlineDimensionEditor(
                            label: _editingDimension!.label,
                            controller: _dimEditCtrl,
                            focusNode: _dimEditFocus,
                            onCommit: _commitDimensionEditor,
                            onCancel: _cancelDimensionEditor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ToolbarPill extends StatelessWidget {
  const _ToolbarPill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: OyTheme.panel.withValues(alpha: 0.94),
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    );
  }
}

/// Floating inline numeric editor opened directly on top of a double-clicked CAD dimension pill.
class _InlineDimensionEditor extends StatelessWidget {
  const _InlineDimensionEditor({
    required this.label,
    required this.controller,
    required this.focusNode,
    required this.onCommit,
    required this.onCancel,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onCommit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 4,
      color: OyTheme.panel,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: OyTheme.accent, width: 1.6),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: OyTheme.accentDark,
              ),
            ),
            const SizedBox(width: 5),
            SizedBox(
              width: 58,
              height: 24,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'Consolas',
                  fontWeight: FontWeight.w700,
                  color: OyTheme.fg,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  filled: true,
                  fillColor: OyTheme.bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(5),
                    borderSide: const BorderSide(color: OyTheme.border),
                  ),
                ),
                onSubmitted: (_) => onCommit(),
              ),
            ),
            const SizedBox(width: 3),
            const Text(
              'mm',
              style: TextStyle(fontSize: 10, color: OyTheme.muted),
            ),
            const SizedBox(width: 4),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: onCommit,
              child: const Padding(
                padding: EdgeInsets.all(2),
                child: Icon(Icons.check_rounded,
                    size: 16, color: OyTheme.accent),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: onCancel,
              child: const Padding(
                padding: EdgeInsets.all(2),
                child:
                    Icon(Icons.close_rounded, size: 15, color: OyTheme.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PillToggle extends StatelessWidget {
  const _PillToggle({
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.icon,
    this.accentColor = OyTheme.accent,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final IconData? icon;
  final Color accentColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = !enabled
        ? OyTheme.muted.withValues(alpha: 0.35)
        : (selected ? Colors.white : OyTheme.fg);
    return InkWell(
      borderRadius: BorderRadius.circular(5),
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? accentColor : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniIconButton extends StatelessWidget {
  const _MiniIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 15, color: OyTheme.fg),
        ),
      ),
    );
  }
}

class _LegendBar extends StatelessWidget {
  const _LegendBar({
    required this.showPressure,
    required this.isLatticeLegend,
  });

  final bool showPressure;
  final bool isLatticeLegend;

  @override
  Widget build(BuildContext context) {
    final (leftLabel, rightLabel, colors) = showPressure
        ? (
            'low kPa',
            'peak kPa',
            const [
              Color(0xFF28104E),
              Color(0xFF9E2A6B),
              Color(0xFFED6925),
              Color(0xFFFCFDBF),
            ],
          )
        : (
            isLatticeLegend ? 'soft' : 'base',
            isLatticeLegend ? 'stiff' : 'peak',
            const [
              Color(0xFFFDE725),
              Color(0xFF35B779),
              Color(0xFF31688E),
              Color(0xFF440154),
            ],
          );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(leftLabel,
            style: const TextStyle(fontSize: 11, color: OyTheme.muted)),
        const SizedBox(width: 6),
        Container(
          width: 72,
          height: 8,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            gradient: LinearGradient(colors: colors),
          ),
        ),
        const SizedBox(width: 6),
        Text(rightLabel,
            style: const TextStyle(fontSize: 11, color: OyTheme.muted)),
      ],
    );
  }
}
