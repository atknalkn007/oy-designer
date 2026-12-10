import 'dart:math' as math;
import 'dart:typed_data';

/// Anatomical foot side (top-down Z-up: Right medial = -X, Left medial = +X).
enum FootSide {
  right('Right'),
  left('Left');

  const FootSide(this.label);
  final String label;
}

/// Manufacturing output mode.
enum BuildMode {
  cncSolid,
  gradedLattice,
}

/// Footwear-matched 2D planform silhouette used when no custom A4 outline is supplied.
enum InsoleShape {
  sneaker('Sneaker'),
  wideComfort('Wide'),
  dressSlim('Dress'),
  threeQuarterShell('3/4 Shell');

  const InsoleShape(this.label);
  final String label;
}

/// Active 3D viewport display mode (Single Left, Single Right, or Side-by-Side L + R pair).
enum ViewportFootView {
  pair('Çift (L+R)'),
  left('Sol'),
  right('Sağ');

  const ViewportFootView(this.label);
  final String label;
}

/// Active visual overlay rendered on top of the 3D insole model in the viewport.
enum ViewportOverlayMode {
  design('Design'),
  pressure('Pressure'),
  scan('3D Scan');

  const ViewportOverlayMode(this.label);
  final String label;
}

/// Export file format for CNC / 3D printing.
enum ExportFormat {
  binaryStl('STL', 'stl'),
  wavefrontObj('OBJ', 'obj');

  const ExportFormat(this.label, this.extension);
  final String label;
  final String extension;
}

/// Mechanical response goal for graded lattice generation.
enum LatticeGoal {
  comfort,
  support,
}

/// Supported 3D-printing elastomer materials.
enum LatticeMaterial {
  tpu85A('TPU 85A', 12.0),
  tpu90A('TPU 90A', 18.0),
  tpu95A('TPU 95A', 25.0);

  const LatticeMaterial(this.label, this.bulkModulusMpa);
  final String label;
  final double bulkModulusMpa;
}

/// Activity pressure scaling multiplier.
enum ActivityLevel {
  standing('Standing', 0.45),
  walking('Walking', 1.0),
  running('Running', 1.6);

  const ActivityLevel(this.label, this.scale);
  final String label;
  final double scale;
}

/// Commercially cleared synthetic plantar pressure presets.
enum PressurePreset {
  normal('Normal foot'),
  flatFoot('Flat foot — midfoot loaded'),
  highArch('High arch — heel + forefoot'),
  heelPain('Heel pain — heel overload'),
  forefootHotspot('Forefoot hotspot — met heads'),
  supination('Supination — lateral edge'),
  pronation('Pronation — medial edge');

  const PressurePreset(this.label);
  final String label;
}

/// Grading complexity level for the continuous gyroid lattice.
enum LatticeIteration {
  wallOnly('1 Wall'),
  wallAndCell('2 Wall+Cell'),
  wallCellAndHeight('3 +Height');

  const LatticeIteration(this.label);
  final String label;
}

/// Strategy used to locate the A4 calibration sheet in an insole photo.
enum A4DetectionMode {
  auto('Auto (Markers / Plain A4)'),
  fiducialMarkers('A4 Calibration Sheet (4 Markers)'),
  plainPaper('Plain White A4 Sheet');

  const A4DetectionMode(this.label);
  final String label;
}

/// 2D point in canonical millimeters (heel Y = 0, X centered near 0).
class OutlinePoint2D {
  const OutlinePoint2D(this.xMm, this.yMm);
  final double xMm;
  final double yMm;
}

/// 1:1 millimeter insole contour extracted from an A4 sheet photo.
class InsoleOutline2D {
  const InsoleOutline2D({
    required this.pointsMm,
    required this.lengthMm,
    required this.widthMm,
    required this.heelWidthMm,
    required this.areaCm2,
  });

  final List<OutlinePoint2D> pointsMm;
  final double lengthMm;
  final double widthMm;
  final double heelWidthMm;
  final double areaCm2;

  /// Returns a horizontally mirrored copy (Left <-> Right) of this 1:1 outline.
  InsoleOutline2D mirroredX() {
    return InsoleOutline2D(
      pointsMm: pointsMm
          .map((p) => OutlinePoint2D(-p.xMm, p.yMm))
          .toList(growable: false),
      lengthMm: lengthMm,
      widthMm: widthMm,
      heelWidthMm: heelWidthMm,
      areaCm2: areaCm2,
    );
  }

  /// Scales this 1:1 outline to calibrated physical length and/or width (mm).
  InsoleOutline2D scaledTo({
    double? targetLengthMm,
    double? targetWidthMm,
  }) {
    final sx = (targetWidthMm != null && widthMm > 1.0)
        ? (targetWidthMm.clamp(45.0, 150.0) / widthMm)
        : 1.0;
    final sy = (targetLengthMm != null && lengthMm > 1.0)
        ? (targetLengthMm.clamp(140.0, 350.0) / lengthMm)
        : 1.0;
    return InsoleOutline2D(
      pointsMm: pointsMm
          .map((p) => OutlinePoint2D(p.xMm * sx, p.yMm * sy))
          .toList(growable: false),
      lengthMm: lengthMm * sy,
      widthMm: widthMm * sx,
      heelWidthMm: heelWidthMm * sx,
      areaCm2: areaCm2 * sx * sy,
    );
  }

  /// Edits one of the 5 key dimensions (`'length'`, `'Parmak'`, `'Ön Ayak'`, `'Ark Beli'`, `'Topuk'`)
  /// smoothly: `'length'` scales Y cleanly; any horizontal station applies a C1-smooth piecewise
  /// Hermite horizontal scale anchored at all 4 anatomical stations so the edited station reaches
  /// [targetMm] while the other 3 horizontal stations stay undisturbed.
  InsoleOutline2D withEditedDimension(String dimensionId, double targetMm) {
    if (dimensionId == 'length') {
      return scaledTo(targetLengthMm: targetMm.clamp(140.0, 350.0));
    }

    final dims = measureKeyDimensions();
    if (dims.widths.isEmpty) return this;

    // Sort stations from heel (low Y) to toe (high Y)
    final stations = List<InsoleWidthCallout>.of(dims.widths)
      ..sort((a, b) => a.yMm.compareTo(b.yMm));

    final targetIdx = stations.indexWhere((s) => s.label == dimensionId);
    if (targetIdx < 0) return this;

    final currentW = stations[targetIdx].widthMm;
    if (currentW < 1.0) return this;
    final desiredW = targetMm.clamp(25.0, 145.0);
    final stationScale = (desiredW / currentW).clamp(0.45, 2.2);

    final scales = List<double>.filled(stations.length, 1.0);
    scales[targetIdx] = stationScale;

    double scaleAtY(double y) {
      if (y <= stations.first.yMm) return scales.first;
      if (y >= stations.last.yMm) return scales.last;
      for (int i = 0; i < stations.length - 1; i++) {
        final y0 = stations[i].yMm;
        final y1 = stations[i + 1].yMm;
        if (y >= y0 && y <= y1) {
          final span = (y1 - y0).abs();
          if (span < 1e-4) return scales[i];
          final t = ((y - y0) / span).clamp(0.0, 1.0);
          final h = t * t * (3.0 - 2.0 * t); // C1 smooth Hermite blend
          return scales[i] + (scales[i + 1] - scales[i]) * h;
        }
      }
      return 1.0;
    }

    final nextPts = <OutlinePoint2D>[];
    for (final p in pointsMm) {
      final sx = scaleAtY(p.yMm);
      if ((sx - 1.0).abs() < 1e-5) {
        nextPts.add(p);
      } else {
        final span = horizontalSpanAtY(p.yMm);
        final cx = span != null ? 0.5 * (span.$1 + span.$2) : 0.0;
        nextPts.add(OutlinePoint2D(cx + (p.xMm - cx) * sx, p.yMm));
      }
    }

    // Recompute summary metrics from the smoothly deformed closed polygon
    double area2 = 0.0;
    for (int i = 0; i < nextPts.length; i++) {
      final a = nextPts[i];
      final b = nextPts[(i + 1) % nextPts.length];
      area2 += a.xMm * b.yMm - b.xMm * a.yMm;
    }
    final temp = InsoleOutline2D(
      pointsMm: nextPts,
      lengthMm: lengthMm,
      widthMm: widthMm,
      heelWidthMm: heelWidthMm,
      areaCm2: (area2.abs() * 0.5) / 100.0,
    );

    double maxW = 0.0;
    double heelW = heelWidthMm;
    for (int i = 1; i < 60; i++) {
      final v = i / 60.0;
      final sp = temp.horizontalSpanAtY(v * lengthMm);
      if (sp == null) continue;
      final w = sp.$2 - sp.$1;
      if (w > maxW) maxW = w;
      if (v >= 0.14 && v <= 0.22 && w > heelW) heelW = w;
    }
    final heelSpan = temp.horizontalSpanAtY(
      stations.firstWhere((s) => s.label == 'Topuk', orElse: () => stations.first).yMm,
    );
    if (heelSpan != null) {
      heelW = heelSpan.$2 - heelSpan.$1;
    }

    return InsoleOutline2D(
      pointsMm: nextPts,
      lengthMm: lengthMm,
      widthMm: maxW > 1.0 ? maxW : widthMm,
      heelWidthMm: heelW,
      areaCm2: temp.areaCm2,
    );
  }

  /// Intersects this closed 2D outline with horizontal line `y = yMm`, returning `(xLeftMm, xRightMm)`.
  (double, double)? horizontalSpanAtY(double yMm) {
    final n = pointsMm.length;
    if (n < 3) return null;
    double xMin = double.infinity;
    double xMax = double.negativeInfinity;
    int j = n - 1;
    for (int i = 0; i < n; i++) {
      final yi = pointsMm[i].yMm;
      final yj = pointsMm[j].yMm;
      if ((yi <= yMm && yj >= yMm) || (yj <= yMm && yi >= yMm)) {
        final denom = yj - yi;
        if (denom.abs() > 1e-6) {
          final t = ((yMm - yi) / denom).clamp(0.0, 1.0);
          final xi = pointsMm[i].xMm + t * (pointsMm[j].xMm - pointsMm[i].xMm);
          if (xi < xMin) xMin = xi;
          if (xi > xMax) xMax = xi;
        }
      }
      j = i;
    }
    if (!xMin.isFinite || !xMax.isFinite || xMax <= xMin + 0.5) return null;
    return (xMin, xMax);
  }

  /// Extracts canonical length and 4 fixed anatomical horizontal widths
  /// (Parmak 88%, Ön Ayak 70%, Ark Beli 42%, Topuk 18%) so direct double-click edits
  /// always hit the exact entered millimeter value without station drift.
  InsoleOutlineMeasurements measureKeyDimensions() {
    final len = lengthMm.clamp(10.0, 400.0);
    double overallXMin = double.infinity;
    double overallXMax = double.negativeInfinity;
    for (final p in pointsMm) {
      if (p.xMm < overallXMin) overallXMin = p.xMm;
      if (p.xMm > overallXMax) overallXMax = p.xMm;
    }
    if (!overallXMin.isFinite) {
      overallXMin = -0.5 * widthMm;
      overallXMax = 0.5 * widthMm;
    }

    const stations = [
      ('Parmak', 0.88),
      ('Ön Ayak', 0.70),
      ('Ark Beli', 0.42),
      ('Topuk', 0.18),
    ];

    final widths = <InsoleWidthCallout>[];
    for (final (label, v) in stations) {
      final y = v * len;
      final span = horizontalSpanAtY(y);
      if (span != null) {
        widths.add(InsoleWidthCallout(
          label: label,
          yMm: y,
          xLeftMm: span.$1,
          xRightMm: span.$2,
        ));
      }
    }

    return InsoleOutlineMeasurements(
      lengthMm: len,
      xMinMm: overallXMin,
      xMaxMm: overallXMax,
      widths: widths,
    );
  }
}

/// Single horizontal anatomical width measurement across an insole outline (mm).
class InsoleWidthCallout {
  const InsoleWidthCallout({
    required this.label,
    required this.yMm,
    required this.xLeftMm,
    required this.xRightMm,
  });

  final String label;
  final double yMm;
  final double xLeftMm;
  final double xRightMm;

  double get widthMm => (xRightMm - xLeftMm).abs();

  InsoleWidthCallout mirroredX() => InsoleWidthCallout(
        label: label,
        yMm: yMm,
        xLeftMm: -xRightMm,
        xRightMm: -xLeftMm,
      );
}

/// Canonical 1:1 millimeter measurements extracted from a reference insole outline.
class InsoleOutlineMeasurements {
  const InsoleOutlineMeasurements({
    required this.lengthMm,
    required this.xMinMm,
    required this.xMaxMm,
    required this.widths,
  });

  final double lengthMm;
  final double xMinMm;
  final double xMaxMm;
  final List<InsoleWidthCallout> widths;

  InsoleOutlineMeasurements mirroredX() => InsoleOutlineMeasurements(
        lengthMm: lengthMm,
        xMinMm: -xMaxMm,
        xMaxMm: -xMinMm,
        widths: widths.map((w) => w.mirroredX()).toList(growable: false),
      );
}

/// Configurable options for A4 photo rectification and insole segmentation.
class A4CaptureOptions {
  const A4CaptureOptions({
    this.detectionMode = A4DetectionMode.auto,
    this.thresholdBias = 0.0,
    this.flipHeelToe = false,
    this.mirrorX = false,
  });

  final A4DetectionMode detectionMode;
  final double thresholdBias;
  final bool flipHeelToe;
  final bool mirrorX;

  A4CaptureOptions copyWith({
    A4DetectionMode? detectionMode,
    double? thresholdBias,
    bool? flipHeelToe,
    bool? mirrorX,
  }) {
    return A4CaptureOptions(
      detectionMode: detectionMode ?? this.detectionMode,
      thresholdBias: thresholdBias ?? this.thresholdBias,
      flipHeelToe: flipHeelToe ?? this.flipHeelToe,
      mirrorX: mirrorX ?? this.mirrorX,
    );
  }
}

/// Result returned by Rust A4 photo rectification and contour extraction.
class A4CaptureOutput {
  const A4CaptureOutput({
    required this.outline,
    required this.detectedMethod,
    required this.previewPng,
    required this.alignedInsolePng,
    required this.alignedXMinMm,
    required this.alignedXMaxMm,
  });

  final InsoleOutline2D outline;
  final String detectedMethod;
  final Uint8List previewPng;

  /// Transparent RGBA PNG of only the extracted reference insole aligned to canonical mm
  /// `[alignedXMinMm .. alignedXMaxMm] x [0 .. outline.lengthMm]`.
  final Uint8List alignedInsolePng;
  final double alignedXMinMm;
  final double alignedXMaxMm;

  /// Returns a calibrated copy with both the 1:1 outline and ghosted overlay bounds scaled together.
  A4CaptureOutput scaledTo({
    double? targetLengthMm,
    double? targetWidthMm,
  }) {
    final sx = (targetWidthMm != null && outline.widthMm > 1.0)
        ? (targetWidthMm.clamp(45.0, 150.0) / outline.widthMm)
        : 1.0;
    return A4CaptureOutput(
      outline: outline.scaledTo(
        targetLengthMm: targetLengthMm,
        targetWidthMm: targetWidthMm,
      ),
      detectedMethod: detectedMethod,
      previewPng: previewPng,
      alignedInsolePng: alignedInsolePng,
      alignedXMinMm: alignedXMinMm * sx,
      alignedXMaxMm: alignedXMaxMm * sx,
    );
  }
}

/// File bytes and original file name returned by a host file picker.
class PickedFileData {
  const PickedFileData({required this.fileName, required this.bytes});
  final String fileName;
  final Uint8List bytes;
}

/// Single-foot canonical plantar pressure map (kPa, row 0 = heel, row ny-1 = toe).
class ImportedPressureMap2D {
  const ImportedPressureMap2D({
    required this.nx,
    required this.ny,
    required this.pressureKpa,
    required this.peakKpa,
    required this.meanKpa,
    this.widthMm = 90.0,
    this.lengthMm = 240.0,
  });

  final int nx;
  final int ny;
  final Float32List pressureKpa;
  final double peakKpa;
  final double meanKpa;

  /// True 1:1 physical footprint width (mm) derived from the sensor mat pitch.
  final double widthMm;

  /// True 1:1 physical footprint length (mm) derived from the sensor mat pitch.
  final double lengthMm;
}

/// Result of importing a plantar pressure recording (dual-foot JSON mat, CSV, or image).
class PressureImportOutput {
  const PressureImportOutput({
    required this.title,
    required this.frameCount,
    required this.durationMs,
    required this.detectedWeightKg,
    required this.detectedActivity,
    required this.leftFoot,
    required this.rightFoot,
    required this.previewPng,
  });

  final String title;
  final int frameCount;
  final int durationMs;
  final double? detectedWeightKg;
  final ActivityLevel? detectedActivity;
  final ImportedPressureMap2D? leftFoot;
  final ImportedPressureMap2D? rightFoot;
  final Uint8List previewPng;

  ImportedPressureMap2D? mapForSide(FootSide side) {
    return switch (side) {
      FootSide.left => leftFoot ?? rightFoot,
      FootSide.right => rightFoot ?? leftFoot,
    };
  }
}

/// Plantar height-field extracted from a 3D foot scan (STL / OBJ / PLY) in canonical mm.
class ScanHeightField2D {
  const ScanHeightField2D({
    required this.nx,
    required this.ny,
    required this.lengthMm,
    required this.widthMm,
    required this.maxArchHeightMm,
    required this.heightMm,
    required this.mask,
  });

  final int nx;
  final int ny;
  final double lengthMm;
  final double widthMm;
  final double maxArchHeightMm;
  final Float32List heightMm;
  final Uint8List mask;

  /// Horizontally mirrors the plantar height-field (Left <-> Right foot).
  ScanHeightField2D mirroredX() {
    final outH = Float32List(nx * ny);
    final outM = Uint8List(nx * ny);
    for (int y = 0; y < ny; y++) {
      final row = y * nx;
      for (int x = 0; x < nx; x++) {
        final src = row + (nx - 1 - x);
        outH[row + x] = heightMm[src];
        outM[row + x] = mask[src];
      }
    }
    return ScanHeightField2D(
      nx: nx,
      ny: ny,
      lengthMm: lengthMm,
      widthMm: widthMm,
      maxArchHeightMm: maxArchHeightMm,
      heightMm: outH,
      mask: outM,
    );
  }
}

/// Decimated full-foot 3D mesh (canonical mm: heel Y = 0, plantar floor Z = 0, X centered)
/// used for translucent ghosted 3D rendering in the main & independent scan viewports.
class ScanGhostMesh {
  const ScanGhostMesh({
    required this.verticesMm,
    required this.indices,
  });

  final Float32List verticesMm;
  final Uint32List indices;

  bool get isEmpty => verticesMm.length < 9 || indices.length < 3;
}

/// Result of importing a 3D foot scan mesh.
class ScanImportOutput {
  const ScanImportOutput({
    required this.fileLabel,
    required this.triangleCount,
    required this.detectedSide,
    required this.heightField,
    required this.previewPng,
    this.ghostMesh,
  });

  final String fileLabel;
  final int triangleCount;
  final FootSide? detectedSide;
  final ScanHeightField2D heightField;
  final Uint8List previewPng;
  final ScanGhostMesh? ghostMesh;
}

/// Rigid 2D orientation and offset adjustment for aligning imported pressure maps
/// or 3D foot scans to the insole outline in canonical millimeter space.
class LayerAlignment2D {
  const LayerAlignment2D({
    this.rotationDeg = 0.0,
    this.offsetXMm = 0.0,
    this.offsetYMm = 0.0,
    this.flipY = false,
    this.mirrorX = false,
  });

  /// Rotation around insole center in degrees (-45 to +45).
  final double rotationDeg;

  /// Horizontal X shift in millimeters (-30 to +30).
  final double offsetXMm;

  /// Longitudinal heel-to-toe Y shift in millimeters (-30 to +30).
  final double offsetYMm;

  /// Swap heel <-> toe along the Y axis.
  final bool flipY;

  /// Mirror medial <-> lateral along the X axis.
  final bool mirrorX;

  bool get isIdentity =>
      rotationDeg.abs() < 0.05 &&
      offsetXMm.abs() < 0.05 &&
      offsetYMm.abs() < 0.05 &&
      !flipY &&
      !mirrorX;

  LayerAlignment2D copyWith({
    double? rotationDeg,
    double? offsetXMm,
    double? offsetYMm,
    bool? flipY,
    bool? mirrorX,
  }) {
    return LayerAlignment2D(
      rotationDeg: rotationDeg ?? this.rotationDeg,
      offsetXMm: offsetXMm ?? this.offsetXMm,
      offsetYMm: offsetYMm ?? this.offsetYMm,
      flipY: flipY ?? this.flipY,
      mirrorX: mirrorX ?? this.mirrorX,
    );
  }

  /// Mirrors horizontal offset and rotation for the opposite foot (L+R pair export).
  LayerAlignment2D mirroredForOppositeFoot() {
    return LayerAlignment2D(
      rotationDeg: -rotationDeg,
      offsetXMm: -offsetXMm,
      offsetYMm: offsetYMm,
      flipY: flipY,
      mirrorX: mirrorX,
    );
  }

  /// Automatically aligns a 3D foot scan height-field onto the insole using the
  /// **heel** as the primary anatomical anchor (seating the posterior heel edge
  /// inside the heel cup and aligning the heel-to-forefoot axis straight along +Y).
  static LayerAlignment2D autoAlignScanToHeel(
    ScanHeightField2D sf, {
    LayerAlignment2D current = const LayerAlignment2D(),
    double targetHeelCenterXMm = 0.0,
    double targetHeelEdgeYMm = 3.5,
  }) {
    final nx = sf.nx;
    final ny = sf.ny;
    if (nx < 2 || ny < 2 || sf.lengthMm < 10.0 || sf.widthMm < 10.0) {
      return current;
    }

    final halfL = 0.5 * sf.lengthMm;
    double hxSum = 0.0, hySum = 0.0, hW = 0.0;
    double fxSum = 0.0, fySum = 0.0, fW = 0.0;
    double minHeelY = sf.lengthMm;
    bool foundAny = false;

    for (int y = 0; y < ny; y++) {
      final vSrc = y / (ny - 1);
      final v = current.flipY ? (1.0 - vSrc) : vSrc;
      final yMm = v * sf.lengthMm;
      final ly = yMm - halfL;
      for (int x = 0; x < nx; x++) {
        final idx = y * nx + x;
        if (sf.mask[idx] == 0) continue;
        final h = sf.heightMm[idx];
        final uSrc = x / (nx - 1);
        final u = current.mirrorX ? (1.0 - uSrc) : uSrc;
        final lx = (u - 0.5) * sf.widthMm;

        if (!foundAny || yMm < minHeelY) {
          minHeelY = yMm;
          foundAny = true;
        }

        // Favor flat plantar weight-bearing points over sloped upper sidewalls.
        final w = 1.0 / (1.0 + 0.35 * h.clamp(0.0, 25.0));
        if (v >= 0.03 && v <= 0.24) {
          hxSum += lx * w;
          hySum += ly * w;
          hW += w;
        } else if (v >= 0.58 && v <= 0.84) {
          fxSum += lx * w;
          fySum += ly * w;
          fW += w;
        }
      }
    }

    if (!foundAny || hW < 1e-4) return current;

    final hx = hxSum / hW;
    final hy = hySum / hW;
    double rotDeg = 0.0;
    if (fW > 1e-4) {
      final fx = fxSum / fW;
      final fy = fySum / fW;
      final dx = fx - hx;
      final dy = fy - hy;
      if (dy > 20.0) {
        rotDeg = (math.atan2(dx, dy) * 180.0 / math.pi).clamp(-35.0, 35.0);
      }
    }

    final rad = rotDeg * math.pi / 180.0;
    final cosR = math.cos(rad);
    final sinR = math.sin(rad);

    // Center the heel pad on targetHeelCenterXMm.
    final hxRot = hx * cosR - hy * sinR;
    final offX = (targetHeelCenterXMm - hxRot).clamp(-30.0, 30.0);

    // Seat the posterior heel boundary snugly inside the heel cup rim.
    final lyEdge = minHeelY - halfL;
    final yEdgeRot = hx * sinR + lyEdge * cosR + halfL;
    final offY = (targetHeelEdgeYMm - yEdgeRot).clamp(-30.0, 30.0);

    return LayerAlignment2D(
      rotationDeg: rotDeg,
      offsetXMm: offX,
      offsetYMm: offY,
      flipY: current.flipY,
      mirrorX: current.mirrorX,
    );
  }

  /// Automatically aligns an imported plantar pressure map onto the insole using
  /// the **heel pressure centroid** as the anatomical anchor (never length-centering,
  /// so shorter standing footprints keep natural toe allowance in front).
  static LayerAlignment2D autoAlignPressureToHeel(
    ImportedPressureMap2D imp, {
    required double insoleLengthMm,
    LayerAlignment2D current = const LayerAlignment2D(),
    double targetHeelCenterXMm = 0.0,
  }) {
    final nx = imp.nx;
    final ny = imp.ny;
    if (nx < 2 || ny < 2 || imp.lengthMm < 10.0 || imp.widthMm < 10.0) {
      return current;
    }

    final halfL = 0.5 * imp.lengthMm;
    final peak = imp.peakKpa.clamp(1.0, 5000.0);
    final thr = 0.04 * peak;

    double hxSum = 0.0, hySum = 0.0, hW = 0.0;
    double fxSum = 0.0, fySum = 0.0, fW = 0.0;

    for (int y = 0; y < ny; y++) {
      final vSrc = y / (ny - 1);
      final v = current.flipY ? (1.0 - vSrc) : vSrc;
      final ly = (v - 0.5) * imp.lengthMm;
      for (int x = 0; x < nx; x++) {
        final p = imp.pressureKpa[y * nx + x];
        if (p <= thr) continue;
        final uSrc = x / (nx - 1);
        final u = current.mirrorX ? (1.0 - uSrc) : uSrc;
        final lx = (u - 0.5) * imp.widthMm;

        if (v <= 0.30) {
          hxSum += lx * p;
          hySum += ly * p;
          hW += p;
        } else if (v >= 0.55 && v <= 0.88) {
          fxSum += lx * p;
          fySum += ly * p;
          fW += p;
        }
      }
    }

    if (hW < 1e-3) return current;

    final hx = hxSum / hW;
    final hy = hySum / hW;
    double rotDeg = 0.0;
    if (fW > 1e-3) {
      final fx = fxSum / fW;
      final fy = fySum / fW;
      final dx = fx - hx;
      final dy = fy - hy;
      if (dy > 20.0) {
        rotDeg = (math.atan2(dx, dy) * 180.0 / math.pi).clamp(-35.0, 35.0);
      }
    }

    final rad = rotDeg * math.pi / 180.0;
    final cosR = math.cos(rad);
    final sinR = math.sin(rad);

    // Center heel pressure peak horizontally on the insole heel centerline.
    final hxRot = hx * cosR - hy * sinR;
    final offX = (targetHeelCenterXMm - hxRot).clamp(-30.0, 30.0);

    // Seat the calcaneal pressure centroid at the anatomical heel-cup center
    // (~14.5% of insole length from posterior heel rim, e.g. 37 mm on a 255 mm insole).
    final targetHeelCentroidY = (0.145 * insoleLengthMm).clamp(28.0, 44.0);
    final hyWorldRot = hx * sinR + hy * cosR + halfL;
    final offY = (targetHeelCentroidY - hyWorldRot).clamp(-30.0, 30.0);

    return LayerAlignment2D(
      rotationDeg: rotDeg,
      offsetXMm: offX,
      offsetYMm: offY,
      flipY: current.flipY,
      mirrorX: current.mirrorX,
    );
  }
}

/// Patient load and pressure profile inputs.
class PatientProfile {
  const PatientProfile({
    this.bodyMassKg = 72.0,
    this.activity = ActivityLevel.walking,
    this.pressurePreset = PressurePreset.normal,
    this.importedPressure,
    this.pressureAlignment = const LayerAlignment2D(),
    this.leftPressureAlignment,
  });

  final double bodyMassKg;
  final ActivityLevel activity;
  final PressurePreset pressurePreset;
  final PressureImportOutput? importedPressure;

  /// Right-foot (and fallback) plantar pressure layer alignment.
  final LayerAlignment2D pressureAlignment;

  /// Optional independent Left-foot plantar pressure layer alignment.
  final LayerAlignment2D? leftPressureAlignment;

  LayerAlignment2D pressureAlignmentForSide(FootSide side) {
    return switch (side) {
      FootSide.right => pressureAlignment,
      FootSide.left =>
        leftPressureAlignment ?? pressureAlignment.mirroredForOppositeFoot(),
    };
  }

  PatientProfile withPressureAlignmentForSide(
    FootSide side,
    LayerAlignment2D alignment,
  ) {
    return switch (side) {
      FootSide.right => copyWith(pressureAlignment: alignment),
      FootSide.left => copyWith(leftPressureAlignment: alignment),
    };
  }

  PatientProfile copyWith({
    double? bodyMassKg,
    ActivityLevel? activity,
    PressurePreset? pressurePreset,
    PressureImportOutput? importedPressure,
    bool clearImportedPressure = false,
    LayerAlignment2D? pressureAlignment,
    LayerAlignment2D? leftPressureAlignment,
    bool clearLeftPressureAlignment = false,
  }) {
    return PatientProfile(
      bodyMassKg: bodyMassKg ?? this.bodyMassKg,
      activity: activity ?? this.activity,
      pressurePreset: pressurePreset ?? this.pressurePreset,
      importedPressure: clearImportedPressure
          ? null
          : (importedPressure ?? this.importedPressure),
      pressureAlignment: clearImportedPressure
          ? const LayerAlignment2D()
          : (pressureAlignment ?? this.pressureAlignment),
      leftPressureAlignment:
          (clearImportedPressure || clearLeftPressureAlignment)
              ? null
              : (leftPressureAlignment ?? this.leftPressureAlignment),
    );
  }
}

/// Parametric clinical shaping parameters in canonical units (mm, degrees).
class OrthoticParams {
  const OrthoticParams({
    this.footSide = FootSide.right,
    this.insoleShape = InsoleShape.sneaker,
    this.footLengthMm = 255.0,
    this.footWidthMm = 92.0,
    this.baseThicknessMm = 9.0,
    this.forefootThicknessMm = 4.0,
    this.archHeightMm = 12.0,
    this.lateralArchMm = 0.0,
    this.archApexRatio = 0.42,
    this.archUndersideReliefMm = 0.0,
    this.medialFlangeMm = 0.0,
    this.lateralFlangeMm = 0.0,
    this.heelCupDepthMm = 5.0,
    this.heelReliefDepthMm = 0.0,
    this.heelPadHeightMm = 0.0,
    this.metatarsalPadHeightMm = 0.0,
    this.rearfootPostingDeg = 0.0,
    this.forefootPostingDeg = 0.0,
    this.buildMode = BuildMode.cncSolid,
    this.customOutline,
    this.scanHeightField,
    this.scanBlend = 0.0,
    this.scanAlignment = const LayerAlignment2D(),
    this.scanMaxHeightMm = 16.0,
    this.scanSmoothness = 3.2,
  });

  final FootSide footSide;
  final InsoleShape insoleShape;
  final double footLengthMm;
  final double footWidthMm;
  final double baseThicknessMm;

  /// Forefoot / toe-zone base thickness (mm); smoothly tapers down from [baseThicknessMm].
  final double forefootThicknessMm;
  final double archHeightMm;

  /// Lateral longitudinal arch adjustment (-2 to +4 mm).
  final double lateralArchMm;

  /// Longitudinal arch apex ratio along insole length (0.34 - 0.50).
  final double archApexRatio;

  /// Optional underside cavity under the medial arch (mm) for shoes with built-in arch bumps.
  final double archUndersideReliefMm;

  /// Raised medial midfoot containment wall / flange (mm).
  final double medialFlangeMm;

  /// Raised lateral midfoot containment wall / flange (mm).
  final double lateralFlangeMm;
  final double heelCupDepthMm;

  /// Smooth plantar heel-spur unloading recess (mm).
  final double heelReliefDepthMm;

  /// Smooth teardrop calcaneal heel cushion / lift pad height (mm).
  final double heelPadHeightMm;

  /// Smooth teardrop metatarsal dome height (mm).
  final double metatarsalPadHeightMm;

  /// Rearfoot wedge angle: positive = medial/supination, negative = lateral/pronation.
  final double rearfootPostingDeg;

  /// Forefoot wedge angle: positive = medial/supination, negative = lateral/pronation.
  final double forefootPostingDeg;
  final BuildMode buildMode;

  /// Optional 1:1 real shoe insole contour extracted from an A4 sheet photo.
  final InsoleOutline2D? customOutline;

  /// Optional 3D foot scan plantar height-field (mm).
  final ScanHeightField2D? scanHeightField;

  /// Blend factor in [0, 1] between parametric arch/heel contour (0) and 3D foot scan (1).
  final double scanBlend;

  /// Rigid 2D orientation and offset aligning the 3D foot scan to the insole outline.
  final LayerAlignment2D scanAlignment;

  /// Soft elevation ceiling (mm) above plantar contact plane used when fitting the 3D scan.
  final double scanMaxHeightMm;

  /// Smoothness factor (1.0 - 6.0) controlling orthotic surface fitting over the 3D scan.
  final double scanSmoothness;

  OrthoticParams copyWith({
    FootSide? footSide,
    InsoleShape? insoleShape,
    double? footLengthMm,
    double? footWidthMm,
    double? baseThicknessMm,
    double? forefootThicknessMm,
    double? archHeightMm,
    double? lateralArchMm,
    double? archApexRatio,
    double? archUndersideReliefMm,
    double? medialFlangeMm,
    double? lateralFlangeMm,
    double? heelCupDepthMm,
    double? heelReliefDepthMm,
    double? heelPadHeightMm,
    double? metatarsalPadHeightMm,
    double? rearfootPostingDeg,
    double? forefootPostingDeg,
    BuildMode? buildMode,
    InsoleOutline2D? customOutline,
    bool clearCustomOutline = false,
    ScanHeightField2D? scanHeightField,
    bool clearScanHeightField = false,
    double? scanBlend,
    LayerAlignment2D? scanAlignment,
    double? scanMaxHeightMm,
    double? scanSmoothness,
  }) {
    return OrthoticParams(
      footSide: footSide ?? this.footSide,
      insoleShape: insoleShape ?? this.insoleShape,
      footLengthMm: footLengthMm ?? this.footLengthMm,
      footWidthMm: footWidthMm ?? this.footWidthMm,
      baseThicknessMm: baseThicknessMm ?? this.baseThicknessMm,
      forefootThicknessMm: forefootThicknessMm ?? this.forefootThicknessMm,
      archHeightMm: archHeightMm ?? this.archHeightMm,
      lateralArchMm: lateralArchMm ?? this.lateralArchMm,
      archApexRatio: archApexRatio ?? this.archApexRatio,
      archUndersideReliefMm:
          archUndersideReliefMm ?? this.archUndersideReliefMm,
      medialFlangeMm: medialFlangeMm ?? this.medialFlangeMm,
      lateralFlangeMm: lateralFlangeMm ?? this.lateralFlangeMm,
      heelCupDepthMm: heelCupDepthMm ?? this.heelCupDepthMm,
      heelReliefDepthMm: heelReliefDepthMm ?? this.heelReliefDepthMm,
      heelPadHeightMm: heelPadHeightMm ?? this.heelPadHeightMm,
      metatarsalPadHeightMm:
          metatarsalPadHeightMm ?? this.metatarsalPadHeightMm,
      rearfootPostingDeg: rearfootPostingDeg ?? this.rearfootPostingDeg,
      forefootPostingDeg: forefootPostingDeg ?? this.forefootPostingDeg,
      buildMode: buildMode ?? this.buildMode,
      customOutline:
          clearCustomOutline ? null : (customOutline ?? this.customOutline),
      scanHeightField: clearScanHeightField
          ? null
          : (scanHeightField ?? this.scanHeightField),
      scanBlend: scanBlend ?? this.scanBlend,
      scanAlignment: clearScanHeightField
          ? const LayerAlignment2D()
          : (scanAlignment ?? this.scanAlignment),
      scanMaxHeightMm: scanMaxHeightMm ?? this.scanMaxHeightMm,
      scanSmoothness: scanSmoothness ?? this.scanSmoothness,
    );
  }

  /// Returns a mirrored copy for the opposite foot (for L+R pair export).
  OrthoticParams mirroredOppositeFoot() {
    final otherSide = footSide == FootSide.right ? FootSide.left : FootSide.right;
    return copyWith(
      footSide: otherSide,
      customOutline: customOutline?.mirroredX(),
      scanHeightField: scanHeightField?.mirroredX(),
      scanAlignment: scanAlignment.mirroredForOppositeFoot(),
    );
  }
}

/// Graded TPMS lattice configuration (only active in BuildMode.gradedLattice).
class LatticeParams {
  const LatticeParams({
    this.goal = LatticeGoal.comfort,
    this.material = LatticeMaterial.tpu85A,
    this.iteration = LatticeIteration.wallCellAndHeight,
    this.voxelSizeMm = 0.6,
    this.minWallMm = 0.8,
    this.maxWallMm = 1.8,
    this.minCellMm = 5.0,
    this.maxCellMm = 10.0,
  });

  final LatticeGoal goal;
  final LatticeMaterial material;
  final LatticeIteration iteration;
  final double voxelSizeMm;
  final double minWallMm;
  final double maxWallMm;
  final double minCellMm;
  final double maxCellMm;

  LatticeParams copyWith({
    LatticeGoal? goal,
    LatticeMaterial? material,
    LatticeIteration? iteration,
    double? voxelSizeMm,
    double? minWallMm,
    double? maxWallMm,
    double? minCellMm,
    double? maxCellMm,
  }) {
    return LatticeParams(
      goal: goal ?? this.goal,
      material: material ?? this.material,
      iteration: iteration ?? this.iteration,
      voxelSizeMm: voxelSizeMm ?? this.voxelSizeMm,
      minWallMm: minWallMm ?? this.minWallMm,
      maxWallMm: maxWallMm ?? this.maxWallMm,
      minCellMm: minCellMm ?? this.minCellMm,
      maxCellMm: maxCellMm ?? this.maxCellMm,
    );
  }
}

/// Immutable 3D mesh buffer in canonical millimeters (Z-up, heel at Y = 0).
class DesignMesh {
  const DesignMesh({
    required this.verticesMm,
    required this.indices,
    required this.scalars,
    required this.volumeCm3,
    required this.triangleCount,
  });

  final Float32List verticesMm;
  final Uint32List indices;
  final Float32List scalars;
  final double volumeCm3;
  final int triangleCount;
}

/// Mechanical and geometric summary returned by the Rust compute engine.
class DesignMetrics {
  const DesignMetrics({
    required this.peakPressureKpa,
    required this.meanPressureKpa,
    required this.minCellMm,
    required this.maxCellMm,
    required this.minWallMm,
    required this.maxWallMm,
    required this.minRho,
    required this.maxRho,
    required this.minStiffnessMpa,
    required this.maxStiffnessMpa,
    required this.peakDeflectionMm,
    required this.medianDeflectionMm,
    required this.minHeightMm,
    required this.maxHeightMm,
    required this.maxUndersideReliefMm,
    required this.volumeCm3,
    required this.estTpuMassG,
    required this.triangleCount,
  });

  final double peakPressureKpa;
  final double meanPressureKpa;
  final double minCellMm;
  final double maxCellMm;
  final double minWallMm;
  final double maxWallMm;
  final double minRho;
  final double maxRho;
  final double minStiffnessMpa;
  final double maxStiffnessMpa;
  final double peakDeflectionMm;
  final double medianDeflectionMm;
  final double minHeightMm;
  final double maxHeightMm;
  final double maxUndersideReliefMm;
  final double volumeCm3;
  final double estTpuMassG;
  final int triangleCount;
}

/// 2D design maps (row-major nx x ny) for heatmap inspection.
class DesignMaps {
  const DesignMaps({
    required this.nx,
    required this.ny,
    required this.mask,
    required this.pressureKpa,
    required this.cellMm,
    required this.wallMm,
    required this.rho,
  });

  final int nx;
  final int ny;
  final Uint8List mask;
  final Float32List pressureKpa;
  final Float32List cellMm;
  final Float32List wallMm;
  final Float32List rho;
}

/// Complete output of a Rust insole design build.
class DesignBuildOutput {
  const DesignBuildOutput({
    required this.mesh,
    required this.metrics,
    required this.maps,
  });

  final DesignMesh mesh;
  final DesignMetrics metrics;
  final DesignMaps maps;
}

/// Native Rust compute engine runtime summary.
class EngineStatus {
  const EngineStatus({
    required this.crateVersion,
    required this.targetArch,
    required this.threadCount,
  });

  final String crateVersion;
  final String targetArch;
  final int threadCount;
}
