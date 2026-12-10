import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oy_designer/oy_designer.dart';

void main() {
  test('OrthoticParams defaults use canonical millimeter units', () {
    const params = OrthoticParams();
    expect(params.footSide, FootSide.right);
    expect(params.footLengthMm, 255.0);
    expect(params.archHeightMm, 12.0);
    expect(params.archUndersideReliefMm, 0.0);
    expect(params.heelCupDepthMm, 5.0);
    expect(params.lateralArchMm, 0.0);
    expect(params.medialFlangeMm, 0.0);
    expect(params.lateralFlangeMm, 0.0);
    expect(params.heelPadHeightMm, 0.0);
    expect(params.buildMode, BuildMode.cncSolid);
  });

  test('OrthoticParams copyWith updates clinical reliefs and dual posting', () {
    const base = OrthoticParams();
    final updated = base.copyWith(
      archUndersideReliefMm: 6.5,
      metatarsalPadHeightMm: 4.0,
      heelReliefDepthMm: 3.0,
      rearfootPostingDeg: 4.5,
      forefootPostingDeg: -2.0,
      buildMode: BuildMode.cncSolid,
    );
    expect(base.archUndersideReliefMm, 0.0);
    expect(updated.archUndersideReliefMm, 6.5);
    expect(updated.metatarsalPadHeightMm, 4.0);
    expect(updated.heelReliefDepthMm, 3.0);
    expect(updated.rearfootPostingDeg, 4.5);
    expect(updated.forefootPostingDeg, -2.0);
    expect(updated.buildMode, BuildMode.cncSolid);
  });

  test('OrthoticParams mirroredOppositeFoot flips foot side and outline X', () {
    const outline = InsoleOutline2D(
      pointsMm: [OutlinePoint2D(20.0, 100.0), OutlinePoint2D(-15.0, 200.0)],
      lengthMm: 255.0,
      widthMm: 92.0,
      heelWidthMm: 62.0,
      areaCm2: 185.0,
    );
    const right = OrthoticParams(
      footSide: FootSide.right,
      customOutline: outline,
    );
    final left = right.mirroredOppositeFoot();
    expect(left.footSide, FootSide.left);
    expect(left.customOutline!.pointsMm.first.xMm, -20.0);
    expect(left.customOutline!.pointsMm.last.xMm, 15.0);
  });

  test('LayerAlignment2D defaults, copyWith, and opposite-foot mirroring', () {
    const id = LayerAlignment2D();
    expect(id.isIdentity, isTrue);

    final shifted = id.copyWith(
      rotationDeg: 6.5,
      offsetXMm: 4.0,
      offsetYMm: -5.0,
      flipY: true,
    );
    expect(shifted.isIdentity, isFalse);

    final mirrored = shifted.mirroredForOppositeFoot();
    expect(mirrored.rotationDeg, -6.5);
    expect(mirrored.offsetXMm, -4.0);
    expect(mirrored.offsetYMm, -5.0);
    expect(mirrored.flipY, isTrue);
    expect(mirrored.mirrorX, isFalse);
  });

  test('kInsoleTemplates catalog covers categories and preserves user data on apply', () {
    expect(kInsoleTemplates.length, greaterThanOrEqualTo(6));
    expect(kInsoleTemplates.map((t) => t.id).toSet().length, kInsoleTemplates.length);

    const outline = InsoleOutline2D(
      pointsMm: [OutlinePoint2D(20.0, 100.0), OutlinePoint2D(-15.0, 200.0)],
      lengthMm: 262.0,
      widthMm: 94.0,
      heelWidthMm: 61.0,
      areaCm2: 190.0,
    );
    const baseOrthotic = OrthoticParams(
      footSide: FootSide.left,
      footLengthMm: 262.0,
      footWidthMm: 94.0,
      customOutline: outline,
      scanBlend: 0.65,
    );
    const baseLattice = LatticeParams();
    const basePatient = PatientProfile(bodyMassKg: 86.0);

    final flatFoot = kInsoleTemplates.firstWhere((t) => t.id == 'flat_foot_support');
    final nextOrthotic = flatFoot.applyToOrthotic(baseOrthotic);
    final nextLattice = flatFoot.applyToLattice(baseLattice);
    final nextPatient = flatFoot.applyToPatient(basePatient);

    // User's foot side, A4 outline, scan blend, and body mass stay intact
    expect(nextOrthotic.footSide, FootSide.left);
    expect(nextOrthotic.customOutline, same(outline));
    expect(nextOrthotic.footLengthMm, 262.0);
    expect(nextOrthotic.footWidthMm, 94.0);
    expect(nextOrthotic.scanBlend, 0.65);
    expect(nextPatient.bodyMassKg, 86.0);

    // Template shaping & lattice settings are applied
    expect(nextOrthotic.archHeightMm, flatFoot.archHeightMm);
    expect(nextOrthotic.rearfootPostingDeg, flatFoot.rearfootPostingDeg);
    expect(nextLattice.goal, LatticeGoal.support);
    expect(flatFoot.matchesCurrent(nextOrthotic, nextLattice), isTrue);

    // Editing a parameter marks template as modified
    final edited = nextOrthotic.copyWith(archHeightMm: 20.0);
    expect(flatFoot.matchesCurrent(edited, nextLattice), isFalse);
  });

  test('Material library defaults to EVA 80 Shore A for CNC and round-trips JSON', () {
    final cncDefault = resolveMaterialForMode(kDefaultMaterials, BuildMode.cncSolid);
    expect(cncDefault.id, 'eva_80a');
    expect(cncDefault.family, MaterialFamily.eva);
    expect(cncDefault.shoreHardness, 80.0);

    final latticeDefault =
        resolveMaterialForMode(kDefaultMaterials, BuildMode.gradedLattice);
    expect(latticeDefault.family, MaterialFamily.tpu);

    const custom = MaterialSpec(
      id: 'eva_65_blue',
      name: 'EVA 65 Shore A (Blue)',
      family: MaterialFamily.eva,
      process: MaterialProcess.cncSolid,
      shoreHardness: 65.0,
      bulkModulusMpa: 5.5,
      densityGCm3: 0.22,
      notes: 'Workshop test block',
    );
    final jsonStr = MaterialSpec.listToJsonString([custom, ...kDefaultMaterials]);
    final restored = MaterialSpec.listFromJsonString(jsonStr);
    expect(restored.first.id, 'eva_65_blue');
    expect(restored.first.shoreHardness, 65.0);
    expect(restored.first.densityGCm3, 0.22);
    expect(restored.length, kDefaultMaterials.length + 1);
  });

  test('SavedDesignProject round-trips full design, EVA material, outline, scan, and pressure', () {
    final eva80 = resolveMaterialForMode(kDefaultMaterials, BuildMode.cncSolid);
    final scan = ScanHeightField2D(
      nx: 2,
      ny: 2,
      lengthMm: 225.0,
      widthMm: 80.0,
      maxArchHeightMm: 14.0,
      heightMm: Float32List.fromList([0.0, 4.5, 14.0, 1.2]),
      mask: Uint8List.fromList([1, 1, 1, 1]),
    );
    final pMap = ImportedPressureMap2D(
      nx: 2,
      ny: 2,
      pressureKpa: Float32List.fromList([120.0, 80.0, 210.0, 45.0]),
      peakKpa: 210.0,
      meanKpa: 113.75,
    );
    final project = SavedDesignProject(
      id: 'test_proj_1',
      name: 'Patient CNC EVA 80A',
      notes: '20 mm block milling',
      savedAtIso: '2026-12-04T19:45:00Z',
      baseTemplateId: 'rigid_cnc_corrective',
      material: eva80,
      orthotic: OrthoticParams(
        footSide: FootSide.left,
        footLengthMm: 264.0,
        footWidthMm: 95.0,
        baseThicknessMm: 8.5,
        archHeightMm: 15.5,
        archUndersideReliefMm: 3.0,
        rearfootPostingDeg: 3.5,
        buildMode: BuildMode.cncSolid,
        customOutline: const InsoleOutline2D(
          pointsMm: [
            OutlinePoint2D(-30.0, 0.0),
            OutlinePoint2D(30.0, 0.0),
            OutlinePoint2D(35.0, 264.0),
          ],
          lengthMm: 264.0,
          widthMm: 95.0,
          heelWidthMm: 62.0,
          areaCm2: 192.0,
        ),
        scanHeightField: scan,
        scanBlend: 0.6,
        scanAlignment: const LayerAlignment2D(rotationDeg: -4.0, offsetYMm: 6.0),
      ),
      lattice: const LatticeParams(goal: LatticeGoal.support),
      patient: PatientProfile(
        bodyMassKg: 78.0,
        importedPressure: PressureImportOutput(
          title: 'Standing Test',
          frameCount: 100,
          durationMs: 8000,
          detectedWeightKg: 78.0,
          detectedActivity: ActivityLevel.standing,
          leftFoot: pMap,
          rightFoot: null,
          previewPng: Uint8List.fromList([1, 2, 3, 4]),
        ),
        pressureAlignment: const LayerAlignment2D(rotationDeg: 2.5, offsetXMm: -3.0),
      ),
    );

    final encoded = project.toUtf8Bytes();
    final decoded = SavedDesignProject.fromUtf8Bytes(encoded);
    expect(decoded.name, 'Patient CNC EVA 80A');
    expect(decoded.material.id, 'eva_80a');
    expect(decoded.orthotic.footSide, FootSide.left);
    expect(decoded.orthotic.archUndersideReliefMm, 3.0);
    expect(decoded.orthotic.customOutline!.pointsMm.length, 3);
    expect(decoded.orthotic.scanHeightField!.heightMm[2], closeTo(14.0, 1e-4));
    expect(decoded.orthotic.scanAlignment.rotationDeg, -4.0);
    expect(decoded.patient.importedPressure!.leftFoot!.peakKpa, 210.0);
    expect(decoded.patient.pressureAlignment.offsetXMm, -3.0);
  });

  test('InsoleOutlineSpline produces smooth curved deformation on handle drag', () {
    const params = OrthoticParams(
      footSide: FootSide.right,
      insoleShape: InsoleShape.sneaker,
      footLengthMm: 255.0,
      footWidthMm: 92.0,
    );
    final handles = InsoleOutlineSpline.extractControlHandles(params);
    expect(handles.length, 24);

    final baseOutline = InsoleOutlineSpline.buildOutlineFromHandles(handles);
    expect(baseOutline.pointsMm.length, handles.length * 12);
    expect(baseOutline.lengthMm, closeTo(255.0, 4.0));
    expect(baseOutline.widthMm, closeTo(92.0, 4.0));

    // Drag a side handle outward by -10 mm with physical-mm Gaussian curve pull
    final pulled = InsoleOutlineSpline.dragHandle(
      handles,
      8,
      -10.0,
      0.0,
      falloffSigmaMm: 36.0,
    );
    expect(pulled[8].xMm - handles[8].xMm, closeTo(-10.0, 1e-4));
    // Immediate neighbors smoothly carried by Gaussian falloff (strictly between 0 and -10 mm)
    final dPrev = pulled[7].xMm - handles[7].xMm;
    final dNext = pulled[9].xMm - handles[9].xMm;
    expect(dPrev, lessThan(-3.0));
    expect(dPrev, greaterThan(-9.5));
    expect(dNext, lessThan(-3.0));
    expect(dNext, greaterThan(-9.5));

    // Resampling handles 24 -> 32 preserves sculpted outline dimensions
    final dense = InsoleOutlineSpline.resampleHandles(pulled, 32);
    expect(dense.length, 32);
    final denseOutline = InsoleOutlineSpline.buildOutlineFromHandles(dense);
    expect(denseOutline.widthMm, greaterThan(baseOutline.widthMm + 6.0));
    // All points stay strictly in canonical Y >= 0 frame
    for (final pt in denseOutline.pointsMm) {
      expect(pt.yMm, greaterThanOrEqualTo(0.0));
    }
  });

  test('OyPrescriptionInput JSON round-trip and independent L+R clinical mapping', () {
    const rx = OyPrescriptionInput(
      materialPreference: MaterialPreference.orthopedicSupport,
      buildMode: BuildMode.cncSolid,
      useStandardHeelCup: false,
      heelCupHeightMm: 9.0,
      noPostingObserved: false,
      noFlangeObserved: false,
      footLengthMm: 268.0,
      footWidthMm: 96.0,
      bodyMassKg: 82.0,
      patientLabel: 'Hasta #1042',
      left: FootPrescription(
        medialArchMm: 16.0,
        lateralArchMm: 2.0,
        pronationValgusDeg: 3.0,
        medialFlangeMm: 5.0,
        lateralFlangeMm: 1.5,
        metatarsalPadMm: 4.0,
        heelPadMm: 3.0,
      ),
      right: FootPrescription(
        medialArchMm: 11.0,
        lateralArchMm: -1.0,
        supinationVarusDeg: 2.5,
        medialFlangeMm: 0.0,
        lateralFlangeMm: 4.0,
        metatarsalPadMm: 2.0,
        heelPadMm: 0.0,
      ),
    );

    final decoded = OyPrescriptionInput.fromJsonString(rx.toPrettyJsonString());
    expect(decoded.materialPreference, MaterialPreference.orthopedicSupport);
    expect(decoded.effectiveHeelCupMm, 9.0);
    expect(decoded.patientLabel, 'Hasta #1042');
    expect(decoded.suggestedMaterialIdForMode(BuildMode.cncSolid), 'eva_80a');
    expect(decoded.suggestedLatticeGoal, LatticeGoal.support);

    final leftOrthotic = decoded.left.applyToOrthotic(
      const OrthoticParams(footSide: FootSide.left),
      heelCupDepthMm: decoded.effectiveHeelCupMm,
      noPosting: decoded.noPostingObserved,
      noFlange: decoded.noFlangeObserved,
    );
    final rightOrthotic = decoded.right.applyToOrthotic(
      const OrthoticParams(footSide: FootSide.right),
      heelCupDepthMm: decoded.effectiveHeelCupMm,
      noPosting: decoded.noPostingObserved,
      noFlange: decoded.noFlangeObserved,
    );

    expect(leftOrthotic.archHeightMm, 16.0);
    expect(leftOrthotic.lateralArchMm, 2.0);
    expect(leftOrthotic.rearfootPostingDeg, 3.0); // Valgus = + medial wedge
    expect(leftOrthotic.medialFlangeMm, 5.0);
    expect(leftOrthotic.heelPadHeightMm, 3.0);

    expect(rightOrthotic.archHeightMm, 11.0);
    expect(rightOrthotic.lateralArchMm, -1.0);
    expect(rightOrthotic.rearfootPostingDeg, -2.5); // Varus = - lateral wedge
    expect(rightOrthotic.lateralFlangeMm, 4.0);
    expect(rightOrthotic.metatarsalPadHeightMm, 2.0);

    // Toggling clinical "not observed" flags zeroes posting and flanges
    final suppressed = decoded.left.applyToOrthotic(
      leftOrthotic,
      heelCupDepthMm: 5.0,
      noPosting: true,
      noFlange: true,
    );
    expect(suppressed.heelCupDepthMm, 5.0);
    expect(suppressed.rearfootPostingDeg, 0.0);
    expect(suppressed.medialFlangeMm, 0.0);
    expect(suppressed.lateralFlangeMm, 0.0);
  });

  test('InsoleOutline2D.measureKeyDimensions extracts length and key horizontal widths', () {
    const params = OrthoticParams(
      footSide: FootSide.right,
      insoleShape: InsoleShape.sneaker,
      footLengthMm: 255.0,
      footWidthMm: 92.0,
    );
    final outline = InsoleOutlineSpline.buildOutlineFromHandles(
      InsoleOutlineSpline.extractControlHandles(params),
    );
    final dims = outline.measureKeyDimensions();
    expect(dims.lengthMm, closeTo(255.0, 4.0));
    expect(dims.widths.length, 4);
    final fore = dims.widths.firstWhere((w) => w.label == 'Ön Ayak');
    final waist = dims.widths.firstWhere((w) => w.label == 'Ark Beli');
    final heel = dims.widths.firstWhere((w) => w.label == 'Topuk');
    expect(fore.widthMm, closeTo(92.0, 5.0));
    expect(waist.widthMm, lessThan(fore.widthMm - 10.0));
    expect(heel.widthMm, greaterThan(45.0));
    expect(heel.widthMm, lessThan(fore.widthMm));

    // Ruler calibration scales length independently without disturbing horizontal width
    final cal = outline.withEditedDimension('length', 235.0);
    expect(cal.lengthMm, closeTo(235.0, 0.05));
    expect(cal.widthMm, closeTo(outline.widthMm, 0.05));
    final calDims = cal.measureKeyDimensions();
    expect(calDims.lengthMm, closeTo(235.0, 0.05));
    expect(
      calDims.widths.firstWhere((w) => w.label == 'Ön Ayak').widthMm,
      closeTo(fore.widthMm, 0.2),
    );

    // Editing a single horizontal station (Topuk) hits target smoothly without disturbing Ön Ayak
    final heelEdited = cal.withEditedDimension('Topuk', 52.0);
    final heelDims = heelEdited.measureKeyDimensions();
    expect(
      heelDims.widths.firstWhere((w) => w.label == 'Topuk').widthMm,
      closeTo(52.0, 0.8),
    );
    expect(
      heelDims.widths.firstWhere((w) => w.label == 'Ön Ayak').widthMm,
      closeTo(fore.widthMm, 0.4),
    );
    expect(heelDims.lengthMm, closeTo(235.0, 0.05));
  });

  test('LayerAlignment2D auto-aligns 3D scan and pressure maps using heel anchor', () {
    // 1. Rotated & off-center 3D foot scan height-field (heel at x=-6 mm, forefoot at x=+10 mm)
    const nx = 21;
    const ny = 41;
    final h = Float32List(nx * ny);
    final mask = Uint8List(nx * ny);
    for (int y = 0; y < ny; y++) {
      final v = y / (ny - 1);
      final cx = -6.0 + 16.0 * v; // leans right (+X) toward toes -> needs positive rotation
      for (int x = 0; x < nx; x++) {
        final u = x / (nx - 1);
        final lx = (u - 0.5) * 90.0;
        if ((lx - cx).abs() <= 18.0 && v >= 0.02 && v <= 0.96) {
          mask[y * nx + x] = 1;
          h[y * nx + x] = 1.0;
        }
      }
    }
    final sf = ScanHeightField2D(
      nx: nx,
      ny: ny,
      lengthMm: 235.0,
      widthMm: 90.0,
      maxArchHeightMm: 12.0,
      heightMm: h,
      mask: mask,
    );
    final scanAlign = LayerAlignment2D.autoAlignScanToHeel(sf);
    expect(scanAlign.rotationDeg, greaterThan(2.0));
    expect(scanAlign.rotationDeg, lessThan(10.0));
    // Posterior heel edge (v=0.02 -> ~4.7 mm) is seated snugly at ~3.5 mm inside heel cup
    expect(scanAlign.offsetYMm.abs(), lessThan(12.0));

    // 2. Short standing plantar pressure footprint (205 mm) on a 255 mm insole:
    // Heel peak must seat near anatomical heel-cup center (~37 mm), NOT midpoint-centered!
    const pnx = 27;
    const pny = 63;
    final pGrid = Float32List(pnx * pny);
    for (int y = 0; y < pny; y++) {
      final v = y / (pny - 1);
      for (int x = 0; x < pnx; x++) {
        final u = x / (pnx - 1);
        final lx = (u - 0.5) * 85.0;
        // Heel pressure patch centered around v=0.12 (y ~ 24.6 mm), x=-4 mm
        if (v >= 0.04 && v <= 0.22 && (lx + 4.0).abs() < 16.0) {
          pGrid[y * pnx + x] = 280.0;
        }
        // Forefoot pressure patch centered around v=0.75 (y ~ 153.75 mm), x=+6 mm
        if (v >= 0.65 && v <= 0.85 && (lx - 6.0).abs() < 22.0) {
          pGrid[y * pnx + x] = 240.0;
        }
      }
    }
    final imp = ImportedPressureMap2D(
      nx: pnx,
      ny: pny,
      widthMm: 85.0,
      lengthMm: 205.0,
      pressureKpa: pGrid,
      peakKpa: 280.0,
      meanKpa: 120.0,
    );
    final pAlign = LayerAlignment2D.autoAlignPressureToHeel(
      imp,
      insoleLengthMm: 255.0,
    );
    expect(pAlign.rotationDeg, greaterThan(2.0));
    // Target heel centroid is 0.145 * 255 = 37.0 mm; local heel centroid is ~26.6 mm -> offsetY ~ +10 mm
    expect(pAlign.offsetYMm, greaterThan(5.0));
    expect(pAlign.offsetYMm, lessThan(18.0));
  });
}
