import 'dart:typed_data';

import '../bridge/api/engine.dart' as rust_api;
import '../bridge/frb_generated.dart';
import '../bridge/model.dart' as rust_model;
import '../model/design_models.dart';
import '../model/material_library.dart';

/// Orchestrates native Rust compute calls and maps bridge DTOs to pure domain models.
/// Knows no Flutter widgets.
class GeometryEngine {
  static bool _initialized = false;

  static Future<void> ensureInitialized() async {
    if (_initialized) return;
    await RustLib.init();
    _initialized = true;
  }

  EngineStatus status() {
    final info = rust_api.getEngineInfo();
    return EngineStatus(
      crateVersion: info.crateVersion,
      targetArch: info.targetArch,
      threadCount: info.threadCount,
    );
  }

  /// Builds an interactive 3D preview mesh, mechanical metrics, and 2D design maps.
  Future<DesignBuildOutput> buildDesign({
    required OrthoticParams orthotic,
    required LatticeParams lattice,
    required PatientProfile patient,
    MaterialSpec? material,
    double? previewVoxelMm,
  }) async {
    final raw = await rust_api.buildDesign(
      params: _toRustParams(orthotic, lattice, patient, material),
      previewVoxMm: previewVoxelMm,
    );
    return DesignBuildOutput(
      mesh: DesignMesh(
        verticesMm: raw.mesh.verticesMm,
        indices: raw.mesh.indices,
        scalars: raw.mesh.scalars,
        volumeCm3: raw.mesh.volumeCm3,
        triangleCount: raw.mesh.triangleCount,
      ),
      metrics: DesignMetrics(
        peakPressureKpa: raw.metrics.peakPressureKpa,
        meanPressureKpa: raw.metrics.meanPressureKpa,
        minCellMm: raw.metrics.minCellMm,
        maxCellMm: raw.metrics.maxCellMm,
        minWallMm: raw.metrics.minWallMm,
        maxWallMm: raw.metrics.maxWallMm,
        minRho: raw.metrics.minRho,
        maxRho: raw.metrics.maxRho,
        minStiffnessMpa: raw.metrics.minStiffnessMpa,
        maxStiffnessMpa: raw.metrics.maxStiffnessMpa,
        peakDeflectionMm: raw.metrics.peakDeflectionMm,
        medianDeflectionMm: raw.metrics.medianDeflectionMm,
        minHeightMm: raw.metrics.minHeightMm,
        maxHeightMm: raw.metrics.maxHeightMm,
        maxUndersideReliefMm: raw.metrics.maxUndersideReliefMm,
        volumeCm3: raw.metrics.volumeCm3,
        estTpuMassG: raw.metrics.estTpuMassG,
        triangleCount: raw.metrics.triangleCount,
      ),
      maps: DesignMaps(
        nx: raw.maps.nx,
        ny: raw.maps.ny,
        mask: raw.maps.mask,
        pressureKpa: raw.maps.pressureKpa,
        cellMm: raw.maps.cellMm,
        wallMm: raw.maps.wallMm,
        rho: raw.maps.rho,
      ),
    );
  }

  /// Builds the full-resolution watertight mesh at `lattice.voxelSizeMm` and encodes STL or OBJ bytes.
  Future<Uint8List> exportMeshBytes({
    required OrthoticParams orthotic,
    required LatticeParams lattice,
    required PatientProfile patient,
    MaterialSpec? material,
    required ExportFormat format,
  }) {
    return rust_api.exportMeshBytes(
      params: _toRustParams(orthotic, lattice, patient, material),
      format: switch (format) {
        ExportFormat.binaryStl => rust_model.ExportFormat.binaryStl,
        ExportFormat.wavefrontObj => rust_model.ExportFormat.wavefrontObj,
      },
    );
  }

  static rust_model.DesignParams _toRustParams(
    OrthoticParams orthotic,
    LatticeParams lattice,
    PatientProfile patient,
    MaterialSpec? material,
  ) {
    final footPressure = patient.importedPressure?.mapForSide(orthotic.footSide);
    final scanField = orthotic.scanHeightField;
    final activeModulus =
        material?.bulkModulusMpa ?? lattice.material.bulkModulusMpa;
    final activeDensity = material?.densityGCm3 ?? 1.20;
    final rustLatticeMat = switch (material?.toNearestLatticeEnum() ?? lattice.material) {
      LatticeMaterial.tpu85A => rust_model.LatticeMaterial.tpu85A,
      LatticeMaterial.tpu90A => rust_model.LatticeMaterial.tpu90A,
      LatticeMaterial.tpu95A => rust_model.LatticeMaterial.tpu95A,
    };

    return rust_model.DesignParams(
      footSide: switch (orthotic.footSide) {
        FootSide.right => rust_model.FootSide.right,
        FootSide.left => rust_model.FootSide.left,
      },
      insoleShape: switch (orthotic.insoleShape) {
        InsoleShape.sneaker => rust_model.InsoleShape.sneaker,
        InsoleShape.wideComfort => rust_model.InsoleShape.wideComfort,
        InsoleShape.dressSlim => rust_model.InsoleShape.dressSlim,
        InsoleShape.threeQuarterShell =>
          rust_model.InsoleShape.threeQuarterShell,
      },
      footLengthMm: orthotic.footLengthMm,
      footWidthMm: orthotic.footWidthMm,
      baseThicknessMm: orthotic.baseThicknessMm,
      forefootThicknessMm: orthotic.forefootThicknessMm,
      archHeightMm: orthotic.archHeightMm,
      lateralArchMm: orthotic.lateralArchMm,
      archApexRatio: orthotic.archApexRatio,
      archUndersideReliefMm: orthotic.archUndersideReliefMm,
      medialFlangeMm: orthotic.medialFlangeMm,
      lateralFlangeMm: orthotic.lateralFlangeMm,
      heelCupDepthMm: orthotic.heelCupDepthMm,
      heelReliefDepthMm: orthotic.heelReliefDepthMm,
      heelPadHeightMm: orthotic.heelPadHeightMm,
      metatarsalPadHeightMm: orthotic.metatarsalPadHeightMm,
      rearfootPostingDeg: orthotic.rearfootPostingDeg,
      forefootPostingDeg: orthotic.forefootPostingDeg,
      buildMode: switch (orthotic.buildMode) {
        BuildMode.cncSolid => rust_model.BuildMode.cncSolid,
        BuildMode.gradedLattice => rust_model.BuildMode.gradedLattice,
      },
      customOutline: orthotic.customOutline == null
          ? null
          : rust_model.Outline2D(
              pointsMm: orthotic.customOutline!.pointsMm
                  .map((p) => rust_model.Point2D(x: p.xMm, y: p.yMm))
                  .toList(growable: false),
              lengthMm: orthotic.customOutline!.lengthMm,
              widthMm: orthotic.customOutline!.widthMm,
              heelWidthMm: orthotic.customOutline!.heelWidthMm,
              areaCm2: orthotic.customOutline!.areaCm2,
            ),
      customPressure: footPressure == null
          ? null
          : rust_model.ImportedPressureMap(
              nx: footPressure.nx,
              ny: footPressure.ny,
              widthMm: footPressure.widthMm,
              lengthMm: footPressure.lengthMm,
              pressureKpa: footPressure.pressureKpa,
              peakKpa: footPressure.peakKpa,
              meanKpa: footPressure.meanKpa,
            ),
      pressureAlignment:
          _toRustAlignment(patient.pressureAlignmentForSide(orthotic.footSide)),
      scanHeightField: scanField == null
          ? null
          : rust_model.ScanHeightField(
              nx: scanField.nx,
              ny: scanField.ny,
              lengthMm: scanField.lengthMm,
              widthMm: scanField.widthMm,
              maxArchHeightMm: scanField.maxArchHeightMm,
              heightMm: scanField.heightMm,
              mask: scanField.mask,
            ),
      scanAlignment: _toRustAlignment(orthotic.scanAlignment),
      scanBlend: orthotic.scanBlend,
      scanMaxHeightMm: orthotic.scanMaxHeightMm,
      scanSmoothness: orthotic.scanSmoothness,
      bodyMassKg: patient.bodyMassKg,
      activity: switch (patient.activity) {
        ActivityLevel.standing => rust_model.ActivityLevel.standing,
        ActivityLevel.walking => rust_model.ActivityLevel.walking,
        ActivityLevel.running => rust_model.ActivityLevel.running,
      },
      pressurePreset: switch (patient.pressurePreset) {
        PressurePreset.normal => rust_model.PressurePreset.normal,
        PressurePreset.flatFoot => rust_model.PressurePreset.flatFoot,
        PressurePreset.highArch => rust_model.PressurePreset.highArch,
        PressurePreset.heelPain => rust_model.PressurePreset.heelPain,
        PressurePreset.forefootHotspot => rust_model.PressurePreset.forefootHotspot,
        PressurePreset.supination => rust_model.PressurePreset.supination,
        PressurePreset.pronation => rust_model.PressurePreset.pronation,
      },
      latticeGoal: switch (lattice.goal) {
        LatticeGoal.comfort => rust_model.LatticeGoal.comfort,
        LatticeGoal.support => rust_model.LatticeGoal.support,
      },
      latticeMaterial: rustLatticeMat,
      materialModulusMpa: activeModulus,
      materialDensityGCm3: activeDensity,
      latticeIteration: switch (lattice.iteration) {
        LatticeIteration.wallOnly => rust_model.LatticeIteration.wallOnly,
        LatticeIteration.wallAndCell => rust_model.LatticeIteration.wallAndCell,
        LatticeIteration.wallCellAndHeight =>
          rust_model.LatticeIteration.wallCellAndHeight,
      },
      voxelSizeMm: lattice.voxelSizeMm,
      minWallMm: lattice.minWallMm,
      maxWallMm: lattice.maxWallMm,
      minCellMm: lattice.minCellMm,
      maxCellMm: lattice.maxCellMm,
    );
  }

  static rust_model.LayerAlignment _toRustAlignment(LayerAlignment2D a) {
    return rust_model.LayerAlignment(
      rotationDeg: a.rotationDeg,
      offsetXMm: a.offsetXMm,
      offsetYMm: a.offsetYMm,
      flipY: a.flipY,
      mirrorX: a.mirrorX,
    );
  }
}
