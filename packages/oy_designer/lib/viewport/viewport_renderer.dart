import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';

/// Shared fixed canonical camera reference span (mm) and world anchor so changing
/// insole dimensions visibly resizes only the insole while 1:1 3D scans stay stationary.
const double kViewportWorldRefSpanMm = 300.0;
const double kViewportPairRefSpanMm = 345.0;
const double kViewportPairHalfGapMm = 58.0;
const double kViewportWorldCenterXMm = 0.0;
const double kViewportWorldCenterYMm = 135.0;
const double kViewportWorldCenterZMm = 10.0;

const int _kDepthBuckets = 256;

/// Precomputed per-mesh render cache (smooth per-vertex normals & Gouraud ARGB colors, bounds,
/// and reusable projection/bucket-sort scratch buffers) so camera orbit/zoom does ZERO
/// per-triangle `sqrt`, ZERO closure sorting, and ZERO GC churn while delivering silky-smooth CAD shading.
class _PreparedMeshCache {
  _PreparedMeshCache._({
    required this.nVerts,
    required this.nTris,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.maxZ,
    required this.triMaxY,
    required this.vertDesignColor,
    required this.vertDesignColorClip,
    required this.vertNeutralColor,
    required this.vertNeutralColorClip,
  })  : projX = Float32List(nVerts),
        projY = Float32List(nVerts),
        viewDepth = Float32List(nVerts),
        visTri = Int32List(nTris),
        visDepth = Float32List(nTris),
        bucketCounts = Int32List(_kDepthBuckets),
        bucketOffsets = Int32List(_kDepthBuckets);

  static final Expando<_PreparedMeshCache> _cache =
      Expando<_PreparedMeshCache>('oy_mesh_render_cache');

  static const _vir = [
    [0.993, 0.906, 0.144],
    [0.478, 0.821, 0.318],
    [0.135, 0.659, 0.518],
    [0.164, 0.471, 0.558],
    [0.254, 0.265, 0.530],
    [0.267, 0.005, 0.329],
  ];

  static _PreparedMeshCache of(DesignMesh mesh) {
    final existing = _cache[mesh];
    if (existing != null) return existing;

    final verts = mesh.verticesMm;
    final idx = mesh.indices;
    final scalars = mesh.scalars;
    final nVerts = verts.length ~/ 3;
    final nTris = idx.length ~/ 3;

    double minX = double.infinity, maxX = double.negativeInfinity;
    double minY = double.infinity, maxY = double.negativeInfinity;
    double maxZ = double.negativeInfinity;
    for (int i = 0; i < nVerts; i++) {
      final x = verts[3 * i];
      final y = verts[3 * i + 1];
      final z = verts[3 * i + 2];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z > maxZ) maxZ = z;
    }

    final triMaxY = Float32List(nTris);
    // Accumulate area-weighted smooth vertex normals for silky Gouraud CAD shading
    final vnx = Float32List(nVerts);
    final vny = Float32List(nVerts);
    final vnz = Float32List(nVerts);

    for (int t = 0; t < nTris; t++) {
      final a = idx[3 * t];
      final b = idx[3 * t + 1];
      final c = idx[3 * t + 2];

      final ax = verts[3 * a], ay = verts[3 * a + 1], az = verts[3 * a + 2];
      final bx = verts[3 * b], by = verts[3 * b + 1], bz = verts[3 * b + 2];
      final cx = verts[3 * c], cy = verts[3 * c + 1], cz = verts[3 * c + 2];

      double my = ay;
      if (by > my) my = by;
      if (cy > my) my = cy;
      triMaxY[t] = my;

      final ux = bx - ax, uy = by - ay, uz = bz - az;
      final vx = cx - ax, vy = cy - ay, vz = cz - az;
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;

      vnx[a] += nx;
      vny[a] += ny;
      vnz[a] += nz;
      vnx[b] += nx;
      vny[b] += ny;
      vnz[b] += nz;
      vnx[c] += nx;
      vny[c] += ny;
      vnz[c] += nz;
    }

    final vertDesignColor = Int32List(nVerts);
    final vertDesignColorClip = Int32List(nVerts);
    final vertNeutralColor = Int32List(nVerts);
    final vertNeutralColorClip = Int32List(nVerts);

    for (int i = 0; i < nVerts; i++) {
      final nx = vnx[i], ny = vny[i], nz = vnz[i];
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      double shade = 0.62;
      double shadeClip = 0.62;
      if (len > 1e-6) {
        // Soft studio two-point lighting (key light top-front-left + gentle rim fill)
        final ndl1 = (-0.32 * nx - 0.44 * ny + 0.84 * nz) / len;
        final ndl2 = (0.45 * nx + 0.30 * ny + 0.45 * nz) / len;
        final lit1 = ndl1 < 0.0 ? 0.0 : (ndl1 > 1.0 ? 1.0 : ndl1);
        final lit2 = ndl2 < 0.0 ? 0.0 : (ndl2 > 1.0 ? 1.0 : ndl2);
        shade = (0.34 + 0.56 * lit1 + 0.14 * lit2).clamp(0.28, 1.0);
        shadeClip = (0.34 + 0.64 * ndl1.abs().clamp(0.0, 1.0)).clamp(0.28, 1.0);
      }
      final s = scalars[i];
      vertDesignColor[i] = _viridisArgb(s, shade);
      vertDesignColorClip[i] = _viridisArgb(s, shadeClip);
      vertNeutralColor[i] = _slateArgb(shade);
      vertNeutralColorClip[i] = _slateArgb(shadeClip);
    }

    final created = _PreparedMeshCache._(
      nVerts: nVerts,
      nTris: nTris,
      minX: minX,
      maxX: maxX,
      minY: minY,
      maxY: maxY,
      maxZ: maxZ,
      triMaxY: triMaxY,
      vertDesignColor: vertDesignColor,
      vertDesignColorClip: vertDesignColorClip,
      vertNeutralColor: vertNeutralColor,
      vertNeutralColorClip: vertNeutralColorClip,
    );
    _cache[mesh] = created;
    return created;
  }

  static int _viridisArgb(double t, double shade) {
    final v = t.clamp(0.0, 1.0);
    final x = v * (_vir.length - 1);
    final i = x.floor().clamp(0, _vir.length - 2);
    final f = x - i;
    final r = ((_vir[i][0] + (_vir[i + 1][0] - _vir[i][0]) * f) * shade * 255)
        .round()
        .clamp(0, 255);
    final g = ((_vir[i][1] + (_vir[i + 1][1] - _vir[i][1]) * f) * shade * 255)
        .round()
        .clamp(0, 255);
    final b = ((_vir[i][2] + (_vir[i + 1][2] - _vir[i][2]) * f) * shade * 255)
        .round()
        .clamp(0, 255);
    return (0xFF << 24) | (r << 16) | (g << 8) | b;
  }

  static int _slateArgb(double shade) {
    final r = (0.48 * shade * 255).round().clamp(0, 255);
    final g = (0.53 * shade * 255).round().clamp(0, 255);
    final b = (0.57 * shade * 255).round().clamp(0, 255);
    return (0xFF << 24) | (r << 16) | (g << 8) | b;
  }

  final int nVerts;
  final int nTris;
  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
  final double maxZ;
  final Float32List triMaxY;
  final Int32List vertDesignColor;
  final Int32List vertDesignColorClip;
  final Int32List vertNeutralColor;
  final Int32List vertNeutralColorClip;

  final Float32List projX;
  final Float32List projY;
  final Float32List viewDepth;
  final Int32List visTri;
  final Float32List visDepth;
  final Int32List bucketCounts;
  final Int32List bucketOffsets;
}

/// Hit-testable screen geometry for one of the 5 live CAD dimension pills on the 3D viewport.
class DimensionCalloutHit {
  const DimensionCalloutHit({
    required this.id,
    required this.label,
    required this.valueMm,
    required this.center,
    required this.rect,
  });

  final String id;
  final String label;
  final double valueMm;
  final Offset center;
  final Rect rect;
}

/// Shared GPU-batched 3D painter used by both the main design viewport and the
/// independent left-side Scan / Pressure reference viewports. Knows no domain math.
class OyScenePainter extends CustomPainter {
  OyScenePainter({
    required this.mesh,
    this.secondaryMesh,
    this.pairMode = false,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    this.maps,
    this.clipFraction = 1.0,
    this.insoleLengthMm = 255.0,
    this.insoleWidthMm = 92.0,
    this.baseThicknessMm = 9.0,
    this.neutralInsole = false,
    this.dimInsoleAlpha = 255,
    this.showPressure = false,
    this.importedPressure,
    this.pressureAlignment = const LayerAlignment2D(),
    this.secondaryImportedPressure,
    this.secondaryPressureAlignment = const LayerAlignment2D(),
    this.showScan = false,
    this.scanHeightField,
    this.scanGhostMesh,
    this.scanAlignment = const LayerAlignment2D(),
    this.secondaryScanHeightField,
    this.secondaryScanGhostMesh,
    this.secondaryScanAlignment = const LayerAlignment2D(),
    this.scanOpacity = 0.68,
    this.showRefInsole = false,
    this.refInsoleImage,
    this.refInsoleXMinMm = -46.0,
    this.refInsoleXMaxMm = 46.0,
    this.refInsoleLengthMm = 255.0,
    this.refInsoleMirrorPrimary = false,
    this.refInsoleMeasurements,
    this.hoveredDimensionId,
    this.editingDimensionId,
    this.showReferenceAxes = true,
    this.editableSplineHandles,
    this.editableSplineCurve,
    this.hoveredHandleIndex,
    this.activeHandleIndex,
  });

  final DesignMesh? mesh;
  final DesignMesh? secondaryMesh;
  final bool pairMode;
  final DesignMaps? maps;
  final double yaw;
  final double pitch;
  final double zoom;
  final double clipFraction;
  final double insoleLengthMm;
  final double insoleWidthMm;
  final double baseThicknessMm;
  final bool neutralInsole;
  final int dimInsoleAlpha;

  final bool showPressure;
  final ImportedPressureMap2D? importedPressure;
  final LayerAlignment2D pressureAlignment;
  final ImportedPressureMap2D? secondaryImportedPressure;
  final LayerAlignment2D secondaryPressureAlignment;

  final bool showScan;
  final ScanHeightField2D? scanHeightField;
  final ScanGhostMesh? scanGhostMesh;
  final LayerAlignment2D scanAlignment;
  final ScanHeightField2D? secondaryScanHeightField;
  final ScanGhostMesh? secondaryScanGhostMesh;
  final LayerAlignment2D secondaryScanAlignment;
  final double scanOpacity;

  final bool showRefInsole;
  final ui.Image? refInsoleImage;
  final double refInsoleXMinMm;
  final double refInsoleXMaxMm;
  final double refInsoleLengthMm;
  final bool refInsoleMirrorPrimary;
  final InsoleOutlineMeasurements? refInsoleMeasurements;
  final String? hoveredDimensionId;
  final String? editingDimensionId;

  final bool showReferenceAxes;

  /// Computes exact screen-space centers & bounding boxes for all visible CAD dimension pills
  /// so painter rendering and double-click / hover hit-testing stay 100% pixel-synchronized.
  static List<DimensionCalloutHit> computeDimensionCallouts({
    required Size canvasSize,
    required double yaw,
    required double pitch,
    required double zoom,
    required bool pairMode,
    required bool mirrorPrimary,
    required InsoleOutlineMeasurements measurements,
    required double zMm,
    required double clipFraction,
    required double minY,
    required double maxY,
  }) {
    if (canvasSize.width <= 1 || canvasSize.height <= 1) return const [];
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final cosP = math.cos(pitch), sinP = math.sin(pitch);
    final refSpan = pairMode ? kViewportPairRefSpanMm : kViewportWorldRefSpanMm;
    final scale =
        math.min(canvasSize.width, canvasSize.height) * 0.78 * zoom / refSpan;
    final ox = canvasSize.width * 0.5;
    final oy = canvasSize.height * 0.52;

    Offset project(double wx, double wy, double wz) {
      final x0 = wx - kViewportWorldCenterXMm;
      final y0 = wy - kViewportWorldCenterYMm;
      final z0 = wz - kViewportWorldCenterZMm;
      final xr = x0 * cosY - y0 * sinY;
      final yr = x0 * sinY + y0 * cosY;
      final zp = yr * sinP + z0 * cosP;
      return Offset(ox + xr * scale, oy - zp * scale);
    }

    final dims =
        (!pairMode && mirrorPrimary) ? measurements.mirroredX() : measurements;
    final xOffsetMm = pairMode ? kViewportPairHalfGapMm : 0.0;
    final yClipLimit = minY + (maxY - minY) * clipFraction + 0.5;

    final hits = <DimensionCalloutHit>[];

    Rect pillRectFor(Offset center, String text) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(
            fontSize: 9.8,
            fontFamily: 'Consolas',
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return Rect.fromCenter(
        center: center,
        width: tp.width + 12,
        height: tp.height + 6,
      );
    }

    // 1. Longitudinal length callout
    final xBar = dims.xMaxMm + 11.0 + xOffsetMm;
    final pBarHeel = project(xBar, 0.0, zMm);
    final pBarToe = project(xBar, dims.lengthMm, zMm);
    final lenCenter = Offset(
      0.5 * (pBarHeel.dx + pBarToe.dx),
      0.5 * (pBarHeel.dy + pBarToe.dy),
    );
    final lenText = 'L ${dims.lengthMm.toStringAsFixed(1)} mm';
    hits.add(DimensionCalloutHit(
      id: 'length',
      label: 'Uzunluk',
      valueMm: dims.lengthMm,
      center: lenCenter,
      rect: pillRectFor(lenCenter, lenText),
    ));

    // 2. Key horizontal width callouts (Parmak, Ön Ayak, Ark Beli, Topuk)
    for (final w in dims.widths) {
      if (clipFraction < 0.999 && w.yMm > yClipLimit) continue;
      final pL = project(w.xLeftMm + xOffsetMm, w.yMm, zMm);
      final pR = project(w.xRightMm + xOffsetMm, w.yMm, zMm);
      final mid = Offset(0.5 * (pL.dx + pR.dx), 0.5 * (pL.dy + pR.dy));
      final txt = '${w.label} ${w.widthMm.toStringAsFixed(1)} mm';
      hits.add(DimensionCalloutHit(
        id: w.label,
        label: w.label,
        valueMm: w.widthMm,
        center: mid,
        rect: pillRectFor(mid, txt),
      ));
    }
    return hits;
  }

  final List<OutlinePoint2D>? editableSplineHandles;
  final List<OutlinePoint2D>? editableSplineCurve;
  final int? hoveredHandleIndex;
  final int? activeHandleIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final m = mesh;
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final cosP = math.cos(pitch), sinP = math.sin(pitch);
    final refSpan = pairMode ? kViewportPairRefSpanMm : kViewportWorldRefSpanMm;
    final scale = math.min(size.width, size.height) * 0.78 * zoom / refSpan;
    final ox = size.width * 0.5;
    final oy = size.height * 0.52;

    Offset projectPoint(double wx, double wy, double wz) {
      final x0 = wx - kViewportWorldCenterXMm;
      final y0 = wy - kViewportWorldCenterYMm;
      final z0 = wz - kViewportWorldCenterZMm;
      final xr = x0 * cosY - y0 * sinY;
      final yr = x0 * sinY + y0 * cosY;
      final zp = yr * sinP + z0 * cosP;
      return Offset(ox + xr * scale, oy - zp * scale);
    }

    double minX = -0.5 * insoleWidthMm;
    double maxX = 0.5 * insoleWidthMm;
    double minY = 0.0;
    double maxY = insoleLengthMm;
    double maxZ = baseThicknessMm + 12.0;

    void paintSingleMesh(DesignMesh target, double xOffsetMm) {
      if (target.indices.isEmpty) return;
      final prep = _PreparedMeshCache.of(target);
      if (prep.nVerts == 0 || prep.nTris == 0) return;

      minX = prep.minX;
      maxX = prep.maxX;
      minY = prep.minY;
      maxY = prep.maxY;
      if (prep.maxZ > maxZ) maxZ = prep.maxZ;

      final verts = target.verticesMm;
      final idx = target.indices;
      final nVerts = prep.nVerts;
      final nTris = prep.nTris;
      final projX = prep.projX;
      final projY = prep.projY;
      final viewDepth = prep.viewDepth;

      for (int i = 0; i < nVerts; i++) {
        final off = 3 * i;
        final x0 = verts[off] + xOffsetMm - kViewportWorldCenterXMm;
        final y0 = verts[off + 1] - kViewportWorldCenterYMm;
        final z0 = verts[off + 2] - kViewportWorldCenterZMm;
        final xr = x0 * cosY - y0 * sinY;
        final yr = x0 * sinY + y0 * cosY;
        projX[i] = ox + xr * scale;
        projY[i] = oy - (yr * sinP + z0 * cosP) * scale;
        viewDepth[i] = yr * cosP - z0 * sinP;
      }

      final isClipping = clipFraction < 0.999;
      final yClipLimit = prep.minY + (prep.maxY - prep.minY) * clipFraction + 0.5;
      final triMaxY = prep.triMaxY;
      final colorTable = neutralInsole
          ? (isClipping ? prep.vertNeutralColorClip : prep.vertNeutralColor)
          : (isClipping ? prep.vertDesignColorClip : prep.vertDesignColor);
      final alphaMask = dimInsoleAlpha < 255
          ? ((dimInsoleAlpha.clamp(40, 255) << 24) | 0x00FFFFFF)
          : 0xFFFFFFFF;
      final applyAlpha = dimInsoleAlpha < 255;

      final visTri = prep.visTri;
      final visDepth = prep.visDepth;
      int visCount = 0;
      double minD = double.infinity;
      double maxD = double.negativeInfinity;

      for (int t = 0; t < nTris; t++) {
        if (isClipping && triMaxY[t] > yClipLimit) continue;

        final t3 = 3 * t;
        final a = idx[t3];
        final b = idx[t3 + 1];
        final c = idx[t3 + 2];

        if (!isClipping) {
          final ax = projX[a], ay = projY[a];
          final cross2d = (projX[b] - ax) * (projY[c] - ay) -
              (projY[b] - ay) * (projX[c] - ax);
          if (cross2d > 0.0) continue;
        }

        final d = viewDepth[a] + viewDepth[b] + viewDepth[c];
        if (d < minD) minD = d;
        if (d > maxD) maxD = d;
        visTri[visCount] = t;
        visDepth[visCount] = d;
        visCount++;
      }

      if (visCount == 0) return;

      // O(N) 256-bucket far-to-near counting sort (bucket 0 = maxD farthest, 255 = minD nearest)
      final counts = prep.bucketCounts;
      final offsets = prep.bucketOffsets;
      counts.fillRange(0, _kDepthBuckets, 0);

      final span = maxD - minD;
      final invSpan = span > 1e-5 ? (_kDepthBuckets - 1) / span : 0.0;

      for (int k = 0; k < visCount; k++) {
        int bi = ((maxD - visDepth[k]) * invSpan).toInt();
        if (bi < 0) {
          bi = 0;
        } else if (bi >= _kDepthBuckets) {
          bi = _kDepthBuckets - 1;
        }
        counts[bi]++;
      }

      int running = 0;
      for (int b = 0; b < _kDepthBuckets; b++) {
        offsets[b] = running;
        running += counts[b];
      }

      final positions = Float32List(visCount * 6);
      final colors = Int32List(visCount * 3);

      for (int k = 0; k < visCount; k++) {
        int bi = ((maxD - visDepth[k]) * invSpan).toInt();
        if (bi < 0) {
          bi = 0;
        } else if (bi >= _kDepthBuckets) {
          bi = _kDepthBuckets - 1;
        }
        final dst = offsets[bi]++;
        final t = visTri[k];
        final t3 = 3 * t;
        final a = idx[t3];
        final b = idx[t3 + 1];
        final c = idx[t3 + 2];

        final pOff = dst * 6;
        positions[pOff] = projX[a];
        positions[pOff + 1] = projY[a];
        positions[pOff + 2] = projX[b];
        positions[pOff + 3] = projY[b];
        positions[pOff + 4] = projX[c];
        positions[pOff + 5] = projY[c];

        final cOff = dst * 3;
        if (applyAlpha) {
          colors[cOff] = colorTable[a] & alphaMask;
          colors[cOff + 1] = colorTable[b] & alphaMask;
          colors[cOff + 2] = colorTable[c] & alphaMask;
        } else {
          colors[cOff] = colorTable[a];
          colors[cOff + 1] = colorTable[b];
          colors[cOff + 2] = colorTable[c];
        }
      }

      canvas.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, positions, colors: colors),
        ui.BlendMode.srcOver,
        Paint(),
      );
    }

    // 1. Render base 3D insole mesh(es) using precomputed shading + O(N) 256-bucket depth sort
    if (pairMode) {
      // Left (mesh) sits at -X, Right (secondaryMesh) sits at +X so their medial arches face each other.
      final leftFarther = (sinY * cosP) < 0.0;
      if (leftFarther) {
        if (m != null) paintSingleMesh(m, -kViewportPairHalfGapMm);
        if (secondaryMesh != null) {
          paintSingleMesh(secondaryMesh!, kViewportPairHalfGapMm);
        }
      } else {
        if (secondaryMesh != null) {
          paintSingleMesh(secondaryMesh!, kViewportPairHalfGapMm);
        }
        if (m != null) paintSingleMesh(m, -kViewportPairHalfGapMm);
      }
      _paintFootSideBadge(
          canvas, projectPoint(-kViewportPairHalfGapMm, -16.0, 2.0), 'SOL');
      _paintFootSideBadge(
          canvas, projectPoint(kViewportPairHalfGapMm, -16.0, 2.0), 'SAĞ');
    } else if (m != null) {
      paintSingleMesh(m, 0.0);
    }

    final yClipLimit = minY + (maxY - minY) * clipFraction + 0.5;

    if (!pairMode && showReferenceAxes && (showPressure || showScan)) {
      _paintInsoleReferenceAxis(canvas, projectPoint, maxZ + 0.6);
    }

    // 2. Optional live plantar pressure overlay (supports both single-foot and L+R pair views)
    if (showPressure) {
      if (pairMode) {
        if (importedPressure != null) {
          _paintImportedPressureOverlay(
            canvas,
            projectPoint,
            importedPressure!,
            pressureAlignment,
            maxZ + 1.1,
            yClipLimit,
            xOffsetMm: -kViewportPairHalfGapMm,
          );
        }
        if (secondaryImportedPressure != null) {
          _paintImportedPressureOverlay(
            canvas,
            projectPoint,
            secondaryImportedPressure!,
            secondaryPressureAlignment,
            maxZ + 1.1,
            yClipLimit,
            xOffsetMm: kViewportPairHalfGapMm,
          );
        }
      } else if (importedPressure != null) {
        _paintImportedPressureOverlay(
          canvas,
          projectPoint,
          importedPressure!,
          pressureAlignment,
          maxZ + 1.1,
          yClipLimit,
        );
      } else if (maps != null) {
        _paintSyntheticPressureOverlay(
          canvas,
          projectPoint,
          maps!,
          minX,
          maxX,
          minY,
          maxY,
          maxZ + 1.1,
          yClipLimit,
        );
      }
    }

    // 3. Optional FULL 3D foot scan overlay (supports both single-foot and simultaneous L+R pair views)
    void paintOneScan(
      ScanHeightField2D? sf,
      ScanGhostMesh? ghost,
      LayerAlignment2D align,
      double xOffsetMm,
    ) {
      if (sf == null) return;
      if (ghost != null && !ghost.isEmpty) {
        _paintFullGhostScanMesh(
          canvas,
          ghost,
          sf,
          align,
          cosY,
          sinY,
          cosP,
          sinP,
          scale,
          ox,
          oy,
          yClipLimit,
          xOffsetMm: xOffsetMm,
        );
      } else {
        _paintPlantarFallbackOverlay(
          canvas,
          projectPoint,
          sf,
          align,
          yClipLimit,
          xOffsetMm: xOffsetMm,
        );
      }
      _paintLayerFrameAndAxis(
        canvas,
        projectPoint,
        align,
        sf.widthMm,
        sf.lengthMm,
        baseThicknessMm + 1.0,
        OyTheme.accent,
        xOffsetMm: xOffsetMm,
      );
    }

    if (showScan) {
      if (pairMode) {
        final leftFarther = (sinY * cosP) < 0.0;
        if (leftFarther) {
          paintOneScan(
            scanHeightField,
            scanGhostMesh,
            scanAlignment,
            -kViewportPairHalfGapMm,
          );
          paintOneScan(
            secondaryScanHeightField,
            secondaryScanGhostMesh,
            secondaryScanAlignment,
            kViewportPairHalfGapMm,
          );
        } else {
          paintOneScan(
            secondaryScanHeightField,
            secondaryScanGhostMesh,
            secondaryScanAlignment,
            kViewportPairHalfGapMm,
          );
          paintOneScan(
            scanHeightField,
            scanGhostMesh,
            scanAlignment,
            -kViewportPairHalfGapMm,
          );
        }
      } else {
        paintOneScan(scanHeightField, scanGhostMesh, scanAlignment, 0.0);
      }
    }

    // 3b. Optional ghosted A4 reference insole photo overlay + 1:1 CAD length/width callouts
    if (showRefInsole) {
      if (pairMode) {
        if (refInsoleImage != null) {
          _paintGhostedRefInsole(
            canvas,
            projectPoint,
            refInsoleImage!,
            xOffsetMm: -kViewportPairHalfGapMm,
            mirrorX: true,
            zMm: maxZ + 1.0,
            yClipLimit: yClipLimit,
          );
          _paintGhostedRefInsole(
            canvas,
            projectPoint,
            refInsoleImage!,
            xOffsetMm: kViewportPairHalfGapMm,
            mirrorX: false,
            zMm: maxZ + 1.0,
            yClipLimit: yClipLimit,
          );
        }
        if (refInsoleMeasurements != null) {
          _paintOutlineMeasurements(
            canvas,
            projectPoint,
            refInsoleMeasurements!,
            xOffsetMm: kViewportPairHalfGapMm,
            zMm: maxZ + 1.8,
            yClipLimit: yClipLimit,
          );
        }
      } else {
        if (refInsoleImage != null) {
          _paintGhostedRefInsole(
            canvas,
            projectPoint,
            refInsoleImage!,
            xOffsetMm: 0.0,
            mirrorX: refInsoleMirrorPrimary,
            zMm: maxZ + 1.0,
            yClipLimit: yClipLimit,
          );
        }
        if (refInsoleMeasurements != null) {
          _paintOutlineMeasurements(
            canvas,
            projectPoint,
            refInsoleMirrorPrimary
                ? refInsoleMeasurements!.mirroredX()
                : refInsoleMeasurements!,
            xOffsetMm: 0.0,
            zMm: maxZ + 1.8,
            yClipLimit: yClipLimit,
          );
        }
      }
    }

    // 4. Optional interactive Edit Outline closed Catmull-Rom spline + draggable handles
    if (!pairMode &&
        editableSplineHandles != null &&
        editableSplineCurve != null &&
        editableSplineCurve!.length >= 3) {
      _paintEditableOutline(
        canvas,
        projectPoint,
        editableSplineHandles!,
        editableSplineCurve!,
        maxZ + 1.6,
      );
    }
  }

  /// Renders the extracted transparent-background reference insole photo draped 1:1 in 3D space
  /// at ~56% ghost opacity using GPU-textured `ui.Vertices`.
  void _paintGhostedRefInsole(
    Canvas canvas,
    Offset Function(double, double, double) project,
    ui.Image img, {
    required double xOffsetMm,
    required bool mirrorX,
    required double zMm,
    required double yClipLimit,
  }) {
    const nx = 10;
    const ny = 24;
    final imgW = img.width.toDouble();
    final imgH = img.height.toDouble();
    if (imgW < 2 || imgH < 2) return;

    final x0Mm = mirrorX ? -refInsoleXMaxMm : refInsoleXMinMm;
    final x1Mm = mirrorX ? -refInsoleXMinMm : refInsoleXMaxMm;
    final spanX = x1Mm - x0Mm;
    final lenY = refInsoleLengthMm;

    final posList = <double>[];
    final texList = <double>[];

    for (int iy = 0; iy < ny; iy++) {
      final v0 = iy / ny;
      final v1 = (iy + 1) / ny;
      final wy0 = v0 * lenY;
      final wy1 = v1 * lenY;
      if (clipFraction < 0.999 && wy1 > yClipLimit) continue;
      final ty0 = v0 * imgH;
      final ty1 = v1 * imgH;

      for (int ix = 0; ix < nx; ix++) {
        final u0 = ix / nx;
        final u1 = (ix + 1) / nx;
        final wx0 = x0Mm + u0 * spanX + xOffsetMm;
        final wx1 = x0Mm + u1 * spanX + xOffsetMm;
        final tx0 = (mirrorX ? (1.0 - u0) : u0) * imgW;
        final tx1 = (mirrorX ? (1.0 - u1) : u1) * imgW;

        final p00 = project(wx0, wy0, zMm);
        final p10 = project(wx1, wy0, zMm);
        final p11 = project(wx1, wy1, zMm);
        final p01 = project(wx0, wy1, zMm);

        posList.addAll([
          p00.dx, p00.dy, p10.dx, p10.dy, p11.dx, p11.dy,
          p00.dx, p00.dy, p11.dx, p11.dy, p01.dx, p01.dy,
        ]);
        texList.addAll([
          tx0, ty0, tx1, ty0, tx1, ty1,
          tx0, ty0, tx1, ty1, tx0, ty1,
        ]);
      }
    }

    if (posList.isEmpty) return;

    final shader = ui.ImageShader(
      img,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      Float64List.fromList(Matrix4.identity().storage),
    );
    final paint = Paint()
      ..shader = shader
      ..filterQuality = FilterQuality.medium
      ..colorFilter = const ColorFilter.mode(
        Color.fromARGB(148, 255, 255, 255),
        BlendMode.modulate,
      );

    canvas.drawVertices(
      ui.Vertices.raw(
        ui.VertexMode.triangles,
        Float32List.fromList(posList),
        textureCoordinates: Float32List.fromList(texList),
      ),
      ui.BlendMode.srcOver,
      paint,
    );
  }

  /// Draws crisp 1:1 millimeter CAD length and key horizontal width calipers over the insole.
  void _paintOutlineMeasurements(
    Canvas canvas,
    Offset Function(double, double, double) project,
    InsoleOutlineMeasurements dims, {
    required double xOffsetMm,
    required double zMm,
    required double yClipLimit,
  }) {
    final lenColor = OyTheme.fg.withValues(alpha: 0.78);
    const widthColor = OyTheme.accentDark;

    final linePaint = Paint()
      ..color = widthColor
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final lenPaint = Paint()
      ..color = lenColor
      ..strokeWidth = 1.35
      ..style = PaintingStyle.stroke;
    final witnessPaint = Paint()
      ..color = lenColor.withValues(alpha: 0.35)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    void drawTick(Offset p, Offset dir, Paint paint) {
      final len = dir.distance;
      if (len < 1e-3) return;
      final nx = -dir.dy / len * 4.5;
      final ny = dir.dx / len * 4.5;
      canvas.drawLine(
        Offset(p.dx - nx, p.dy - ny),
        Offset(p.dx + nx, p.dy + ny),
        paint,
      );
    }

    void drawCalloutPill(String id, Offset center, String text, Color accent) {
      if (editingDimensionId == id) return;
      final isHovered = hoveredDimensionId == id;
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 9.8,
            fontFamily: 'Consolas',
            fontWeight: FontWeight.w700,
            color: isHovered ? OyTheme.accentDark : accent,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final rect = Rect.fromCenter(
        center: center,
        width: tp.width + 12,
        height: tp.height + 6,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(5)),
        Paint()
          ..color = isHovered
              ? OyTheme.accentSoft.withValues(alpha: 0.96)
              : OyTheme.panel.withValues(alpha: 0.92),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(5)),
        Paint()
          ..color = isHovered ? OyTheme.accent : accent.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isHovered ? 1.7 : 1.0,
      );
      tp.paint(
        canvas,
        Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
      );
    }

    // 1. Longitudinal total length caliper along outer right margin
    final xBar = dims.xMaxMm + 11.0 + xOffsetMm;
    final pHeelAnchor = project(xOffsetMm, 0.0, zMm);
    final pToeAnchor = project(xOffsetMm, dims.lengthMm, zMm);
    final pBarHeel = project(xBar, 0.0, zMm);
    final pBarToe = project(xBar, dims.lengthMm, zMm);

    canvas.drawLine(pHeelAnchor, pBarHeel, witnessPaint);
    canvas.drawLine(pToeAnchor, pBarToe, witnessPaint);
    canvas.drawLine(pBarHeel, pBarToe, lenPaint);
    final barDir = pBarToe - pBarHeel;
    drawTick(pBarHeel, barDir, lenPaint);
    drawTick(pBarToe, barDir, lenPaint);
    drawCalloutPill(
      'length',
      Offset(
        0.5 * (pBarHeel.dx + pBarToe.dx),
        0.5 * (pBarHeel.dy + pBarToe.dy),
      ),
      'L ${dims.lengthMm.toStringAsFixed(1)} mm',
      OyTheme.fg,
    );

    // 2. Horizontal key anatomical width calipers (Parmak, Ön Ayak, Ark Beli, Topuk)
    for (final w in dims.widths) {
      if (clipFraction < 0.999 && w.yMm > yClipLimit) continue;
      final pL = project(w.xLeftMm + xOffsetMm, w.yMm, zMm);
      final pR = project(w.xRightMm + xOffsetMm, w.yMm, zMm);
      canvas.drawLine(pL, pR, linePaint);
      final dir = pR - pL;
      drawTick(pL, dir, linePaint);
      drawTick(pR, dir, linePaint);
      drawCalloutPill(
        w.label,
        Offset(0.5 * (pL.dx + pR.dx), 0.5 * (pL.dy + pR.dy)),
        '${w.label} ${w.widthMm.toStringAsFixed(1)} mm',
        widthColor,
      );
    }
  }

  void _paintFootSideBadge(Canvas canvas, Offset center, String label) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: OyTheme.muted,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + 14,
      height: tp.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = OyTheme.panel.withValues(alpha: 0.90),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()
        ..color = OyTheme.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5));
  }

  void _paintEditableOutline(
    Canvas canvas,
    Offset Function(double, double, double) project,
    List<OutlinePoint2D> handles,
    List<OutlinePoint2D> curve,
    double zMm,
  ) {
    const curveColor = Color(0xFF00897B);
    final path = Path();
    for (int i = 0; i < curve.length; i++) {
      final o = project(curve[i].xMm, curve[i].yMm, zMm);
      if (i == 0) {
        path.moveTo(o.dx, o.dy);
      } else {
        path.lineTo(o.dx, o.dy);
      }
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..color = curveColor.withValues(alpha: 0.28)
        ..strokeWidth = 6.0
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = curveColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    final dense = handles.length >= 22;
    for (int i = 0; i < handles.length; i++) {
      final h = handles[i];
      final o = project(h.xMm, h.yMm, zMm + 0.3);
      final isActive = i == activeHandleIndex;
      final isHover = i == hoveredHandleIndex;
      final radius = isActive
          ? (dense ? 6.8 : 7.5)
          : (isHover ? (dense ? 5.6 : 6.5) : (dense ? 3.8 : 4.8));

      if (isActive || isHover) {
        canvas.drawCircle(
          o,
          radius + 4.0,
          Paint()..color = curveColor.withValues(alpha: 0.26),
        );
      }
      canvas.drawCircle(
        o,
        radius,
        Paint()
          ..color = isActive
              ? curveColor
              : (isHover ? curveColor : Colors.white),
      );
      canvas.drawCircle(
        o,
        radius,
        Paint()
          ..color = isActive ? Colors.white : (isHover ? Colors.white : curveColor)
          ..strokeWidth = isActive ? 2.4 : 1.8
          ..style = PaintingStyle.stroke,
      );
    }
  }

  /// Transforms normalized `(uSrc, vSrc) in [0, 1]^2` into canonical world mm.
  (double, double) _layerUvToWorldMm(
    double uSrc,
    double vSrc,
    LayerAlignment2D align,
    double layerWidthMm,
    double layerLengthMm,
  ) {
    final u = align.mirrorX ? (1.0 - uSrc) : uSrc;
    final v = align.flipY ? (1.0 - vSrc) : vSrc;
    final rx = (u - 0.5) * layerWidthMm;
    final ry = (v - 0.5) * layerLengthMm;
    final rad = align.rotationDeg.clamp(-60.0, 60.0) * math.pi / 180.0;
    final cosR = math.cos(rad);
    final sinR = math.sin(rad);
    final wx = rx * cosR - ry * sinR + align.offsetXMm;
    final wy = rx * sinR + ry * cosR + 0.5 * layerLengthMm + align.offsetYMm;
    return (wx, wy);
  }

  void _paintInsoleReferenceAxis(
    Canvas canvas,
    Offset Function(double, double, double) project,
    double zMm,
  ) {
    final axisPaint = Paint()
      ..color = OyTheme.fg.withValues(alpha: 0.24)
      ..strokeWidth = 1.1
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      project(0.0, 4.0, zMm),
      project(0.0, insoleLengthMm - 4.0, zMm),
      axisPaint,
    );
    final midY = 0.45 * insoleLengthMm;
    canvas.drawLine(
      project(-0.48 * insoleWidthMm, midY, zMm),
      project(0.48 * insoleWidthMm, midY, zMm),
      axisPaint,
    );
  }

  void _paintLayerFrameAndAxis(
    Canvas canvas,
    Offset Function(double, double, double) project,
    LayerAlignment2D align,
    double layerWidthMm,
    double layerLengthMm,
    double zMm,
    Color color, {
    double xOffsetMm = 0.0,
  }) {
    Offset corner(double u, double v) {
      final (wx, wy) =
          _layerUvToWorldMm(u, v, align, layerWidthMm, layerLengthMm);
      return project(wx + xOffsetMm, wy, zMm);
    }

    final c00 = corner(0.0, 0.0);
    final c10 = corner(1.0, 0.0);
    final c11 = corner(1.0, 1.0);
    final c01 = corner(0.0, 1.0);

    final framePaint = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..strokeWidth = 1.3
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(c00.dx, c00.dy)
        ..lineTo(c10.dx, c10.dy)
        ..lineTo(c11.dx, c11.dy)
        ..lineTo(c01.dx, c01.dy)
        ..close(),
      framePaint,
    );

    final heelMid = corner(0.5, 0.05);
    final toeMid = corner(0.5, 0.95);
    final arrowL = corner(0.43, 0.89);
    final arrowR = corner(0.57, 0.89);

    final axisPaint = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    canvas.drawLine(heelMid, toeMid, axisPaint);
    canvas.drawLine(toeMid, arrowL, axisPaint);
    canvas.drawLine(toeMid, arrowR, axisPaint);
  }

  /// Renders the ENTIRE 3D foot scan mesh with user-adjustable opacity (from X-ray ghost
  /// to near-solid shaded 3D foot) using O(N) 128-bucket depth sort.
  void _paintFullGhostScanMesh(
    Canvas canvas,
    ScanGhostMesh ghost,
    ScanHeightField2D sf,
    LayerAlignment2D align,
    double cosY,
    double sinY,
    double cosP,
    double sinP,
    double scale,
    double ox,
    double oy,
    double yClipLimit, {
    double xOffsetMm = 0.0,
  }) {
    final rawVerts = ghost.verticesMm;
    final idx = ghost.indices;
    final nVerts = rawVerts.length ~/ 3;
    final nTris = idx.length ~/ 3;
    if (nVerts < 3 || nTris == 0) return;

    final halfLen = 0.5 * sf.lengthMm;
    final rad = align.rotationDeg.clamp(-60.0, 60.0) * math.pi / 180.0;
    final cosR = math.cos(rad);
    final sinR = math.sin(rad);
    final zOffset = baseThicknessMm + 0.6;
    final op = scanOpacity.clamp(0.15, 1.0);
    final faceAlpha = (op * op * 0.92 + 0.08 * op).clamp(0.10, 1.0);
    final rimBoost = (1.0 - op) * 0.42 + 0.14;

    final viewX = -sinY * cosP;
    final viewY = -cosY * cosP;
    final viewZ = sinP;

    final wxArr = Float32List(nVerts);
    final wyArr = Float32List(nVerts);
    final wzArr = Float32List(nVerts);
    final projX = Float32List(nVerts);
    final projY = Float32List(nVerts);
    final viewDepth = Float32List(nVerts);

    for (int i = 0; i < nVerts; i++) {
      final vx = rawVerts[3 * i];
      final vy = rawVerts[3 * i + 1];
      final vz = rawVerts[3 * i + 2];

      final lx = align.mirrorX ? -vx : vx;
      final ly = (align.flipY ? (sf.lengthMm - vy) : vy) - halfLen;
      final wx = lx * cosR - ly * sinR + align.offsetXMm + xOffsetMm;
      final wy = lx * sinR + ly * cosR + halfLen + align.offsetYMm;
      final wz = vz + zOffset;

      wxArr[i] = wx;
      wyArr[i] = wy;
      wzArr[i] = wz;

      final x0 = wx - kViewportWorldCenterXMm;
      final y0 = wy - kViewportWorldCenterYMm;
      final z0 = wz - kViewportWorldCenterZMm;
      final xr = x0 * cosY - y0 * sinY;
      final yr = x0 * sinY + y0 * cosY;

      projX[i] = ox + xr * scale;
      projY[i] = oy - (yr * sinP + z0 * cosP) * scale;
      viewDepth[i] = yr * cosP - z0 * sinP;
    }

    final visible = Int32List(nTris);
    final triDepth = Float32List(nTris);
    final triColor = Int32List(nTris);
    int visCount = 0;
    double minD = double.infinity, maxD = double.negativeInfinity;

    for (int t = 0; t < nTris; t++) {
      final a = idx[3 * t];
      final b = idx[3 * t + 1];
      final c = idx[3 * t + 2];

      if (clipFraction < 0.999) {
        if (wyArr[a] > yClipLimit ||
            wyArr[b] > yClipLimit ||
            wyArr[c] > yClipLimit) {
          continue;
        }
      }

      final ux = wxArr[b] - wxArr[a];
      final uy = wyArr[b] - wyArr[a];
      final uz = wzArr[b] - wzArr[a];
      final vx = wxArr[c] - wxArr[a];
      final vy = wyArr[c] - wyArr[a];
      final vz = wzArr[c] - wzArr[a];
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (len <= 1e-6) continue;

      final ndv = ((nx * viewX + ny * viewY + nz * viewZ) / len).abs();
      final ndl = ((-0.35 * nx - 0.45 * ny + 0.82 * nz) / len).abs();

      final rim = math.pow(1.0 - ndv.clamp(0.0, 1.0), 1.55).toDouble();
      final aNorm = (faceAlpha + rimBoost * rim).clamp(0.10, 1.0);
      final alpha = op >= 0.98 ? 255 : (aNorm * 255).round().clamp(24, 255);
      final lum = 0.44 + 0.56 * ndl;
      final r = ((28.0 + 38.0 * rim) * lum).round().clamp(0, 255);
      final g = ((148.0 + 46.0 * rim) * lum).round().clamp(0, 255);
      final bCol = ((142.0 + 46.0 * rim) * lum).round().clamp(0, 255);

      final d = viewDepth[a] + viewDepth[b] + viewDepth[c];
      if (d < minD) minD = d;
      if (d > maxD) maxD = d;
      visible[visCount] = t;
      triDepth[visCount] = d;
      triColor[visCount] = (alpha << 24) | (r << 16) | (g << 8) | bCol;
      visCount++;
    }

    if (visCount == 0) return;

    const buckets = 128;
    final counts = Int32List(buckets);
    final offsets = Int32List(buckets);
    final span = maxD - minD;
    final invSpan = span > 1e-5 ? (buckets - 1) / span : 0.0;

    for (int k = 0; k < visCount; k++) {
      int bi = ((maxD - triDepth[k]) * invSpan).toInt();
      if (bi < 0) {
        bi = 0;
      } else if (bi >= buckets) {
        bi = buckets - 1;
      }
      counts[bi]++;
    }
    int running = 0;
    for (int b = 0; b < buckets; b++) {
      offsets[b] = running;
      running += counts[b];
    }

    final positions = Float32List(visCount * 6);
    final colors = Int32List(visCount * 3);
    for (int k = 0; k < visCount; k++) {
      int bi = ((maxD - triDepth[k]) * invSpan).toInt();
      if (bi < 0) {
        bi = 0;
      } else if (bi >= buckets) {
        bi = buckets - 1;
      }
      final dst = offsets[bi]++;
      final t = visible[k];
      final a = idx[3 * t];
      final b = idx[3 * t + 1];
      final c = idx[3 * t + 2];
      final col = triColor[k];
      final pOff = dst * 6;
      positions[pOff] = projX[a];
      positions[pOff + 1] = projY[a];
      positions[pOff + 2] = projX[b];
      positions[pOff + 3] = projY[b];
      positions[pOff + 4] = projX[c];
      positions[pOff + 5] = projY[c];
      final cOff = dst * 3;
      colors[cOff] = col;
      colors[cOff + 1] = col;
      colors[cOff + 2] = col;
    }

    canvas.drawVertices(
      ui.Vertices.raw(ui.VertexMode.triangles, positions, colors: colors),
      ui.BlendMode.srcOver,
      Paint(),
    );
  }

  void _paintPlantarFallbackOverlay(
    Canvas canvas,
    Offset Function(double, double, double) project,
    ScanHeightField2D sf,
    LayerAlignment2D align,
    double yClipLimit, {
    double xOffsetMm = 0.0,
  }) {
    final nx = sf.nx;
    final ny = sf.ny;
    if (nx < 2 || ny < 2) return;
    final maxH = sf.maxArchHeightMm.clamp(4.0, 26.0);
    final zBase = baseThicknessMm + 1.0;
    final op = scanOpacity.clamp(0.15, 1.0);

    const step = 2;
    final posList = <double>[];
    final colList = <int>[];

    for (int y = 0; y < ny - step; y += step) {
      final v0 = y / (ny - 1);
      final v1 = (y + step) / (ny - 1);
      for (int x = 0; x < nx - step; x += step) {
        final i00 = y * nx + x;
        final i10 = y * nx + (x + step);
        final i01 = (y + step) * nx + x;
        final i11 = (y + step) * nx + (x + step);
        if (sf.mask[i00] == 0 ||
            sf.mask[i10] == 0 ||
            sf.mask[i01] == 0 ||
            sf.mask[i11] == 0) {
          continue;
        }
        final u0 = x / (nx - 1);
        final u1 = (x + step) / (nx - 1);
        final (wx00, wy00) =
            _layerUvToWorldMm(u0, v0, align, sf.widthMm, sf.lengthMm);
        final (wx10, wy10) =
            _layerUvToWorldMm(u1, v0, align, sf.widthMm, sf.lengthMm);
        final (wx11, wy11) =
            _layerUvToWorldMm(u1, v1, align, sf.widthMm, sf.lengthMm);
        final (wx01, wy01) =
            _layerUvToWorldMm(u0, v1, align, sf.widthMm, sf.lengthMm);

        if (clipFraction < 0.999 &&
            (wy00 > yClipLimit ||
                wy10 > yClipLimit ||
                wy11 > yClipLimit ||
                wy01 > yClipLimit)) {
          continue;
        }
        final h00 = sf.heightMm[i00].clamp(0.0, 24.0);
        final h10 = sf.heightMm[i10].clamp(0.0, 24.0);
        final h11 = sf.heightMm[i11].clamp(0.0, 24.0);
        final h01 = sf.heightMm[i01].clamp(0.0, 24.0);
        final o00 = project(wx00 + xOffsetMm, wy00, zBase + h00);
        final o10 = project(wx10 + xOffsetMm, wy10, zBase + h10);
        final o11 = project(wx11 + xOffsetMm, wy11, zBase + h11);
        final o01 = project(wx01 + xOffsetMm, wy01, zBase + h01);
        final t = (0.25 * (h00 + h10 + h11 + h01) / maxH).clamp(0.0, 1.0);
        final a = ((op * (0.68 + 0.32 * t)) * 255).round().clamp(36, 255);
        final col = (a << 24) | (0 << 16) | (150 << 8) | 136;

        posList.addAll([
          o00.dx, o00.dy, o10.dx, o10.dy, o11.dx, o11.dy,
          o00.dx, o00.dy, o11.dx, o11.dy, o01.dx, o01.dy,
        ]);
        colList.addAll([col, col, col, col, col, col]);
      }
    }

    if (posList.isNotEmpty) {
      canvas.drawVertices(
        ui.Vertices.raw(
          ui.VertexMode.triangles,
          Float32List.fromList(posList),
          colors: Int32List.fromList(colList),
        ),
        ui.BlendMode.srcOver,
        Paint(),
      );
    }
  }

  void _paintImportedPressureOverlay(
    Canvas canvas,
    Offset Function(double, double, double) project,
    ImportedPressureMap2D imp,
    LayerAlignment2D align,
    double zMm,
    double yClipLimit, {
    double xOffsetMm = 0.0,
  }) {
    final nx = imp.nx;
    final ny = imp.ny;
    if (nx < 2 || ny < 2) return;
    final peak = imp.peakKpa.clamp(1.0, 5000.0);
    // Render in true 1:1 physical sensor-mat mm (452x344 mm / 64x32 pitch), never stretched to insole bounds!
    final pWidthMm = imp.widthMm.clamp(35.0, 220.0);
    final pLengthMm = imp.lengthMm.clamp(60.0, 344.0);

    final posList = <double>[];
    final colList = <int>[];

    for (int y = 0; y < ny - 1; y++) {
      final v0 = y / (ny - 1);
      final v1 = (y + 1) / (ny - 1);
      for (int x = 0; x < nx - 1; x++) {
        final avg = 0.25 *
            (imp.pressureKpa[y * nx + x] +
                imp.pressureKpa[y * nx + x + 1] +
                imp.pressureKpa[(y + 1) * nx + x] +
                imp.pressureKpa[(y + 1) * nx + x + 1]);
        final t = (avg / peak).clamp(0.0, 1.0);
        if (t < 0.025) continue;

        final u0 = x / (nx - 1);
        final u1 = (x + 1) / (nx - 1);
        final (wx00, wy00) =
            _layerUvToWorldMm(u0, v0, align, pWidthMm, pLengthMm);
        final (wx10, wy10) =
            _layerUvToWorldMm(u1, v0, align, pWidthMm, pLengthMm);
        final (wx11, wy11) =
            _layerUvToWorldMm(u1, v1, align, pWidthMm, pLengthMm);
        final (wx01, wy01) =
            _layerUvToWorldMm(u0, v1, align, pWidthMm, pLengthMm);

        if (clipFraction < 0.999 &&
            (wy00 > yClipLimit ||
                wy10 > yClipLimit ||
                wy11 > yClipLimit ||
                wy01 > yClipLimit)) {
          continue;
        }
        final o00 = project(wx00 + xOffsetMm, wy00, zMm);
        final o10 = project(wx10 + xOffsetMm, wy10, zMm);
        final o11 = project(wx11 + xOffsetMm, wy11, zMm);
        final o01 = project(wx01 + xOffsetMm, wy01, zMm);

        final alpha = ((0.34 + 0.54 * math.pow(t, 0.65)) * 255)
            .round()
            .clamp(68, 228);
        final col = _infernoArgb(t, alpha);

        posList.addAll([
          o00.dx, o00.dy, o10.dx, o10.dy, o11.dx, o11.dy,
          o00.dx, o00.dy, o11.dx, o11.dy, o01.dx, o01.dy,
        ]);
        colList.addAll([col, col, col, col, col, col]);
      }
    }

    if (posList.isNotEmpty) {
      canvas.drawVertices(
        ui.Vertices.raw(
          ui.VertexMode.triangles,
          Float32List.fromList(posList),
          colors: Int32List.fromList(colList),
        ),
        ui.BlendMode.srcOver,
        Paint(),
      );
    }

    _paintLayerFrameAndAxis(
      canvas,
      project,
      align,
      pWidthMm,
      pLengthMm,
      zMm + 0.4,
      OyTheme.accentWarm,
      xOffsetMm: xOffsetMm,
    );
  }

  void _paintSyntheticPressureOverlay(
    Canvas canvas,
    Offset Function(double, double, double) project,
    DesignMaps m,
    double minX,
    double maxX,
    double minY,
    double maxY,
    double zMm,
    double yClipLimit,
  ) {
    final nx = m.nx;
    final ny = m.ny;
    if (nx < 2 || ny < 2) return;
    double peak = 1.0;
    for (int i = 0; i < m.pressureKpa.length; i++) {
      if (m.mask[i] != 0 && m.pressureKpa[i] > peak) peak = m.pressureKpa[i];
    }

    final spanX = (maxX - minX).clamp(1.0, 300.0);
    final spanY = (maxY - minY).clamp(1.0, 500.0);
    final posList = <double>[];
    final colList = <int>[];

    for (int y = 0; y < ny - 1; y++) {
      final wy0 = minY + (y / (ny - 1)) * spanY;
      final wy1 = minY + ((y + 1) / (ny - 1)) * spanY;
      if (clipFraction < 0.999 && wy1 > yClipLimit) continue;
      for (int x = 0; x < nx - 1; x++) {
        final i00 = y * nx + x;
        final i10 = i00 + 1;
        final i01 = (y + 1) * nx + x;
        final i11 = i01 + 1;
        if (m.mask[i00] == 0 &&
            m.mask[i10] == 0 &&
            m.mask[i01] == 0 &&
            m.mask[i11] == 0) {
          continue;
        }
        final avg = 0.25 *
            (m.pressureKpa[i00] +
                m.pressureKpa[i10] +
                m.pressureKpa[i01] +
                m.pressureKpa[i11]);
        final t = (avg / peak).clamp(0.0, 1.0);
        if (t < 0.02) continue;

        final wx0 = minX + (x / (nx - 1)) * spanX;
        final wx1 = minX + ((x + 1) / (nx - 1)) * spanX;
        final o00 = project(wx0, wy0, zMm);
        final o10 = project(wx1, wy0, zMm);
        final o11 = project(wx1, wy1, zMm);
        final o01 = project(wx0, wy1, zMm);
        final alpha = ((0.30 + 0.55 * math.pow(t, 0.7)) * 255)
            .round()
            .clamp(65, 225);
        final col = _infernoArgb(t, alpha);

        posList.addAll([
          o00.dx, o00.dy, o10.dx, o10.dy, o11.dx, o11.dy,
          o00.dx, o00.dy, o11.dx, o11.dy, o01.dx, o01.dy,
        ]);
        colList.addAll([col, col, col, col, col, col]);
      }
    }

    if (posList.isNotEmpty) {
      canvas.drawVertices(
        ui.Vertices.raw(
          ui.VertexMode.triangles,
          Float32List.fromList(posList),
          colors: Int32List.fromList(colList),
        ),
        ui.BlendMode.srcOver,
        Paint(),
      );
    }
  }

  int _infernoArgb(double t, int alpha) {
    final r = ((1.6 * t).clamp(0.0, 1.0) * 255).round();
    final g = ((1.9 * t - 0.7).clamp(0.0, 1.0) * 255).round();
    final bVal = t < 0.5
        ? (0.5 * t + 0.25 * (1.0 - 2.0 * t))
        : (1.6 * t - 0.9).clamp(0.0, 1.0);
    final b = (bVal.clamp(0.0, 1.0) * 255).round();
    return (alpha << 24) | (r << 16) | (g << 8) | b;
  }

  @override
  bool shouldRepaint(covariant OyScenePainter oldDelegate) {
    return oldDelegate.mesh != mesh ||
        oldDelegate.secondaryMesh != secondaryMesh ||
        oldDelegate.pairMode != pairMode ||
        oldDelegate.maps != maps ||
        oldDelegate.yaw != yaw ||
        oldDelegate.pitch != pitch ||
        oldDelegate.zoom != zoom ||
        oldDelegate.clipFraction != clipFraction ||
        oldDelegate.insoleLengthMm != insoleLengthMm ||
        oldDelegate.insoleWidthMm != insoleWidthMm ||
        oldDelegate.baseThicknessMm != baseThicknessMm ||
        oldDelegate.neutralInsole != neutralInsole ||
        oldDelegate.dimInsoleAlpha != dimInsoleAlpha ||
        oldDelegate.showPressure != showPressure ||
        oldDelegate.importedPressure != importedPressure ||
        oldDelegate.pressureAlignment != pressureAlignment ||
        oldDelegate.secondaryImportedPressure != secondaryImportedPressure ||
        oldDelegate.secondaryPressureAlignment != secondaryPressureAlignment ||
        oldDelegate.showScan != showScan ||
        oldDelegate.scanHeightField != scanHeightField ||
        oldDelegate.scanGhostMesh != scanGhostMesh ||
        oldDelegate.scanAlignment != scanAlignment ||
        oldDelegate.secondaryScanHeightField != secondaryScanHeightField ||
        oldDelegate.secondaryScanGhostMesh != secondaryScanGhostMesh ||
        oldDelegate.secondaryScanAlignment != secondaryScanAlignment ||
        oldDelegate.scanOpacity != scanOpacity ||
        oldDelegate.showRefInsole != showRefInsole ||
        oldDelegate.refInsoleImage != refInsoleImage ||
        oldDelegate.refInsoleXMinMm != refInsoleXMinMm ||
        oldDelegate.refInsoleXMaxMm != refInsoleXMaxMm ||
        oldDelegate.refInsoleLengthMm != refInsoleLengthMm ||
        oldDelegate.refInsoleMirrorPrimary != refInsoleMirrorPrimary ||
        oldDelegate.refInsoleMeasurements != refInsoleMeasurements ||
        oldDelegate.hoveredDimensionId != hoveredDimensionId ||
        oldDelegate.editingDimensionId != editingDimensionId ||
        oldDelegate.editableSplineHandles != editableSplineHandles ||
        oldDelegate.editableSplineCurve != editableSplineCurve ||
        oldDelegate.hoveredHandleIndex != hoveredHandleIndex ||
        oldDelegate.activeHandleIndex != activeHandleIndex;
  }
}
