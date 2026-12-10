import 'dart:math' as math;

import 'design_models.dart';

/// Pure Dart closed periodic centripetal Catmull-Rom spline utilities for smooth,
/// curve-based insole boundary editing in canonical millimeters (heel Y >= 0).
/// Knows no Flutter widgets and no Rust bridge.
abstract final class InsoleOutlineSpline {
  static const int defaultHandleCount = 24;
  static const List<int> handleCountPresets = [16, 24, 32];

  /// Evaluates normalized `(xLat, xMed)` width fractions for a Left foot (medial = +X)
  /// matching Rust `orthotic::insole_normalized_bounds` 1:1.
  static (double, double) _normalizedBounds(double v, InsoleShape shape) {
    const sneakerLat = [
      (0.13, -0.340), (0.26, -0.345), (0.42, -0.375), (0.58, -0.450), (0.71, -0.475),
    ];
    const sneakerMed = [
      (0.13, 0.340), (0.25, 0.325), (0.38, 0.310), (0.54, 0.425), (0.71, 0.525),
    ];
    const wideLat = [
      (0.13, -0.360), (0.28, -0.375), (0.45, -0.415), (0.60, -0.475), (0.72, -0.495),
    ];
    const wideMed = [
      (0.13, 0.360), (0.26, 0.350), (0.40, 0.345), (0.56, 0.440), (0.72, 0.505),
    ];
    const dressLat = [
      (0.12, -0.310), (0.25, -0.315), (0.40, -0.335), (0.56, -0.425), (0.69, -0.470),
    ];
    const dressMed = [
      (0.12, 0.310), (0.25, 0.290), (0.38, 0.260), (0.54, 0.395), (0.69, 0.530),
    ];
    const shellLat = [
      (0.16, -0.350), (0.34, -0.365), (0.52, -0.410), (0.68, -0.460), (0.80, -0.480),
    ];
    const shellMed = [
      (0.16, 0.350), (0.34, 0.330), (0.50, 0.350), (0.66, 0.465), (0.80, 0.520),
    ];

    final (vh, hwh, vt, xApex, pMed, pLat, latPts, medPts) = switch (shape) {
      InsoleShape.sneaker =>
        (0.13, 0.34, 0.71, 0.14, 2.35, 1.85, sneakerLat, sneakerMed),
      InsoleShape.wideComfort =>
        (0.13, 0.36, 0.72, 0.11, 2.60, 2.15, wideLat, wideMed),
      InsoleShape.dressSlim =>
        (0.12, 0.31, 0.69, 0.08, 2.10, 1.75, dressLat, dressMed),
      InsoleShape.threeQuarterShell =>
        (0.16, 0.35, 0.80, 0.05, 2.70, 2.40, shellLat, shellMed),
    };

    if (v <= 0.0) return (0.0, 0.0);
    if (v >= 1.0) return (xApex, xApex);
    if (v < vh) {
      final s = (vh - v) / vh;
      final e = math.sqrt(math.max(0.0, 1.0 - s * s));
      return (-hwh * e, hwh * e);
    }
    if (v > vt) {
      final s = ((v - vt) / (1.0 - vt)).clamp(0.0, 1.0);
      final eMed =
          math.pow(math.max(0.0, 1.0 - math.pow(s, pMed)), 1.0 / pMed).toDouble();
      final eLat =
          math.pow(math.max(0.0, 1.0 - math.pow(s, pLat)), 1.0 / pLat).toDouble();
      return (
        xApex + (latPts.last.$2 - xApex) * eLat,
        xApex + (medPts.last.$2 - xApex) * eMed,
      );
    }
    return (_hermite(v, latPts), _hermite(v, medPts));
  }

  static double _hermite(double v, List<(double, double)> pts) {
    if (v <= pts.first.$1) return pts.first.$2;
    if (v >= pts.last.$1) return pts.last.$2;
    for (int i = 0; i < pts.length - 1; i++) {
      final (v0, y0) = pts[i];
      final (v1, y1) = pts[i + 1];
      if (v >= v0 && v <= v1) {
        final dv = v1 - v0;
        final t = (v - v0) / dv;
        final m0 = i == 0
            ? 0.0
            : (pts[i + 1].$2 - pts[i - 1].$2) /
                (pts[i + 1].$1 - pts[i - 1].$1) *
                dv;
        final m1 = i + 1 == pts.length - 1
            ? 0.0
            : (pts[i + 2].$2 - pts[i].$2) /
                (pts[i + 2].$1 - pts[i].$1) *
                dv;
        final t2 = t * t;
        final t3 = t2 * t;
        return (2 * t3 - 3 * t2 + 1) * y0 +
            (t3 - 2 * t2 + t) * m0 +
            (-2 * t3 + 3 * t2) * y1 +
            (t3 - t2) * m1;
      }
    }
    return pts.last.$2;
  }

  /// Generates a dense closed polygon (mm) for the parametric insole shape.
  static List<OutlinePoint2D> sampleParametricPolygon({
    required InsoleShape shape,
    required FootSide footSide,
    required double footLengthMm,
    required double footWidthMm,
    int halfSteps = 48,
  }) {
    final effLen = shape == InsoleShape.threeQuarterShell
        ? footLengthMm * 0.72
        : footLengthMm;
    final leftSide = <OutlinePoint2D>[];
    final rightSide = <OutlinePoint2D>[];

    for (int i = 0; i <= halfSteps; i++) {
      final v = i / halfSteps;
      final (xLat, xMed) = _normalizedBounds(v, shape);
      final y = v * effLen;
      // Right foot: medial = -X, lateral = +X. Left foot: medial = +X, lateral = -X.
      final xA = footSide == FootSide.right ? -xMed * footWidthMm : xLat * footWidthMm;
      final xB = footSide == FootSide.right ? -xLat * footWidthMm : xMed * footWidthMm;
      leftSide.add(OutlinePoint2D(xA, y));
      if (i > 0 && i < halfSteps) {
        rightSide.add(OutlinePoint2D(xB, y));
      }
    }
    // Closed CCW/CW loop starting at heel (v=0) -> left edge -> toe (v=1) -> right edge
    return [...leftSide, ...rightSide.reversed];
  }

  /// Extracts [handleCount] evenly arc-length spaced control handles from the active
  /// insole outline (either an imported A4 contour or the current parametric shape).
  static List<OutlinePoint2D> extractControlHandles(
    OrthoticParams params, {
    int handleCount = defaultHandleCount,
  }) {
    final basePoly = params.customOutline != null &&
            params.customOutline!.pointsMm.length >= 6
        ? params.customOutline!.pointsMm
        : sampleParametricPolygon(
            shape: params.insoleShape,
            footSide: params.footSide,
            footLengthMm: params.footLengthMm,
            footWidthMm: params.footWidthMm,
          );
    return resampleClosedLoop(basePoly, handleCount);
  }

  /// Resamples any closed polygon into [count] uniformly arc-length-spaced vertices,
  /// rotating the loop so index 0 sits at the heel back (`minY`).
  static List<OutlinePoint2D> resampleClosedLoop(
    List<OutlinePoint2D> pts,
    int count,
  ) {
    final n = pts.length;
    if (n < 3 || count < 4) return List<OutlinePoint2D>.of(pts);

    // Rotate starting point to minimum Y (heel back)
    int minIdx = 0;
    for (int i = 1; i < n; i++) {
      if (pts[i].yMm < pts[minIdx].yMm) minIdx = i;
    }
    final ordered = List<OutlinePoint2D>.generate(
      n,
      (i) => pts[(minIdx + i) % n],
      growable: false,
    );

    final cum = List<double>.filled(n + 1, 0.0);
    for (int i = 0; i < n; i++) {
      final a = ordered[i];
      final b = ordered[(i + 1) % n];
      cum[i + 1] = cum[i] + math.sqrt(
        (b.xMm - a.xMm) * (b.xMm - a.xMm) + (b.yMm - a.yMm) * (b.yMm - a.yMm),
      );
    }
    final total = cum[n];
    if (total <= 1e-3) return List<OutlinePoint2D>.of(ordered);

    final out = <OutlinePoint2D>[];
    int seg = 0;
    for (int k = 0; k < count; k++) {
      final target = (k / count) * total;
      while (seg < n - 1 && cum[seg + 1] < target) {
        seg++;
      }
      final segLen = (cum[seg + 1] - cum[seg]).clamp(1e-6, double.infinity);
      final t = ((target - cum[seg]) / segLen).clamp(0.0, 1.0);
      final a = ordered[seg];
      final b = ordered[(seg + 1) % n];
      out.add(
        OutlinePoint2D(
          a.xMm + (b.xMm - a.xMm) * t,
          a.yMm + (b.yMm - a.yMm) * t,
        ),
      );
    }
    return out;
  }

  /// Evaluates a closed periodic **centripetal Catmull-Rom spline** (`alpha = 0.5`)
  /// passing smoothly through every control handle with guaranteed C1 continuity and no cusps.
  static List<OutlinePoint2D> evaluateClosedCatmullRom(
    List<OutlinePoint2D> handles, {
    int subdivisionsPerSegment = 12,
  }) {
    final n = handles.length;
    if (n < 3) return List<OutlinePoint2D>.of(handles);
    final subs = subdivisionsPerSegment.clamp(3, 32);
    final out = <OutlinePoint2D>[];

    for (int i = 0; i < n; i++) {
      final p0 = handles[(i - 1 + n) % n];
      final p1 = handles[i];
      final p2 = handles[(i + 1) % n];
      final p3 = handles[(i + 2) % n];

      const t0 = 0.0;
      final t1 = t0 + _knotDelta(p0, p1);
      final t2 = t1 + _knotDelta(p1, p2);
      final t3 = t2 + _knotDelta(p2, p3);

      for (int s = 0; s < subs; s++) {
        final t = t1 + (t2 - t1) * (s / subs);
        out.add(_catmullRomPoint(p0, p1, p2, p3, t0, t1, t2, t3, t));
      }
    }
    return out;
  }

  static double _knotDelta(OutlinePoint2D a, OutlinePoint2D b) {
    final dx = b.xMm - a.xMm;
    final dy = b.yMm - a.yMm;
    final dist = math.sqrt(dx * dx + dy * dy);
    return math.pow(math.max(dist, 0.25), 0.5).toDouble();
  }

  static OutlinePoint2D _lerpPt(
    OutlinePoint2D a,
    OutlinePoint2D b,
    double tA,
    double tB,
    double t,
  ) {
    final denom = tB - tA;
    if (denom.abs() < 1e-6) return a;
    final w = (t - tA) / denom;
    return OutlinePoint2D(
      a.xMm + (b.xMm - a.xMm) * w,
      a.yMm + (b.yMm - a.yMm) * w,
    );
  }

  static OutlinePoint2D _catmullRomPoint(
    OutlinePoint2D p0,
    OutlinePoint2D p1,
    OutlinePoint2D p2,
    OutlinePoint2D p3,
    double t0,
    double t1,
    double t2,
    double t3,
    double t,
  ) {
    final a1 = _lerpPt(p0, p1, t0, t1, t);
    final a2 = _lerpPt(p1, p2, t1, t2, t);
    final a3 = _lerpPt(p2, p3, t2, t3, t);
    final b1 = _lerpPt(a1, a2, t0, t2, t);
    final b2 = _lerpPt(a2, a3, t1, t3, t);
    return _lerpPt(b1, b2, t1, t2, t);
  }

  /// Resamples an existing set of spline handles to [newCount] evenly spaced handles
  /// along the current smooth Catmull-Rom curve (preserving all sculpted edits).
  static List<OutlinePoint2D> resampleHandles(
    List<OutlinePoint2D> handles,
    int newCount,
  ) {
    final curve = evaluateClosedCatmullRom(handles, subdivisionsPerSegment: 10);
    return resampleClosedLoop(curve, newCount);
  }

  /// Moves control handle [activeIndex] by `(dxMm, dyMm)` using a physical-millimeter
  /// Gaussian influence falloff along the closed perimeter so pulling any point deforms
  /// a fair, organic curve regardless of how many control points (`16`, `24`, `32`) are active.
  ///
  /// - `falloffSigmaMm <= 0`: moves only `activeIndex` (pure Catmull-Rom local bend).
  /// - `falloffSigmaMm = 14..40 mm`: smoothly carries neighboring handles by `exp(-0.5*(d/sigma)^2)`.
  static List<OutlinePoint2D> dragHandle(
    List<OutlinePoint2D> handles,
    int activeIndex,
    double dxMm,
    double dyMm, {
    double falloffSigmaMm = 34.0,
  }) {
    final n = handles.length;
    if (n < 4 || activeIndex < 0 || activeIndex >= n) {
      return List<OutlinePoint2D>.of(handles);
    }

    // Compute cumulative perimeter arc-length distances so falloff is true physical mm
    final segLen = List<double>.filled(n, 0.0);
    double perimeter = 0.0;
    for (int i = 0; i < n; i++) {
      final a = handles[i];
      final b = handles[(i + 1) % n];
      final d = math.sqrt(
        (b.xMm - a.xMm) * (b.xMm - a.xMm) + (b.yMm - a.yMm) * (b.yMm - a.yMm),
      );
      segLen[i] = d;
      perimeter += d;
    }

    final cum = List<double>.filled(n, 0.0);
    for (int i = 1; i < n; i++) {
      cum[i] = cum[i - 1] + segLen[i - 1];
    }
    final activePos = cum[activeIndex];
    final inv2Sig2 = falloffSigmaMm > 0.5
        ? 1.0 / (2.0 * falloffSigmaMm * falloffSigmaMm)
        : 0.0;

    return List<OutlinePoint2D>.generate(n, (i) {
      final p = handles[i];
      double w;
      if (i == activeIndex) {
        w = 1.0;
      } else if (inv2Sig2 <= 0.0 || perimeter <= 1e-3) {
        w = 0.0;
      } else {
        final rawDiff = (cum[i] - activePos).abs();
        final arcDist = math.min(rawDiff, perimeter - rawDiff);
        w = math.exp(-arcDist * arcDist * inv2Sig2);
        if (w < 0.04) w = 0.0;
      }
      if (w == 0.0) return p;
      return OutlinePoint2D(
        (p.xMm + dxMm * w).clamp(-90.0, 90.0),
        (p.yMm + dyMm * w).clamp(0.0, 340.0),
      );
    }, growable: false);
  }

  /// Converts spline control handles into a complete canonical `InsoleOutline2D`
  /// (ensuring `y >= 0`, accurate `lengthMm = maxY`, `widthMm`, `heelWidthMm`, and `areaCm2`).
  static InsoleOutline2D buildOutlineFromHandles(
    List<OutlinePoint2D> handles, {
    int subdivisionsPerSegment = 12,
  }) {
    final rawPts = evaluateClosedCatmullRom(
      handles,
      subdivisionsPerSegment: subdivisionsPerSegment,
    );
    final pts = rawPts
        .map((p) => OutlinePoint2D(p.xMm, math.max(0.0, p.yMm)))
        .toList(growable: false);

    double minX = double.infinity, maxX = double.negativeInfinity;
    double maxY = 1.0;
    double heelMinX = double.infinity, heelMaxX = double.negativeInfinity;

    for (final p in pts) {
      if (p.xMm < minX) minX = p.xMm;
      if (p.xMm > maxX) maxX = p.xMm;
      if (p.yMm > maxY) maxY = p.yMm;
    }

    for (final p in pts) {
      if (p.yMm >= maxY * 0.08 && p.yMm <= maxY * 0.24) {
        if (p.xMm < heelMinX) heelMinX = p.xMm;
        if (p.xMm > heelMaxX) heelMaxX = p.xMm;
      }
    }

    // Shoelace polygon area (mm² -> cm²)
    double area2 = 0.0;
    for (int i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      area2 += a.xMm * b.yMm - b.xMm * a.yMm;
    }
    final areaCm2 = (area2.abs() * 0.5) / 100.0;
    final widthMm = (maxX - minX).clamp(10.0, 200.0);
    final heelWidthMm = (heelMinX.isFinite && heelMaxX > heelMinX)
        ? (heelMaxX - heelMinX)
        : widthMm * 0.66;

    return InsoleOutline2D(
      pointsMm: pts,
      lengthMm: maxY.clamp(60.0, 360.0),
      widthMm: widthMm,
      heelWidthMm: heelWidthMm,
      areaCm2: areaCm2,
    );
  }
}
