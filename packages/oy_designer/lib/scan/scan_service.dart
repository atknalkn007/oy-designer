import 'dart:typed_data';

import '../bridge/api/scan.dart' as rust_scan;
import '../bridge/model.dart' as rust_model;
import '../model/design_models.dart';

/// Invokes Rust 3D foot scan mesh import (STL / OBJ / PLY) and plantar height-field projection.
/// Knows no Flutter widgets, no lattice.
class ScanService {
  Future<ScanImportOutput> importFootScan({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    final res = await rust_scan.importFootScanMesh(
      fileBytes: fileBytes,
      fileName: fileName,
    );
    return ScanImportOutput(
      fileLabel: res.fileLabel,
      triangleCount: res.triangleCount,
      detectedSide: res.detectedSide == null
          ? null
          : switch (res.detectedSide!) {
              rust_model.FootSide.right => FootSide.right,
              rust_model.FootSide.left => FootSide.left,
            },
      heightField: ScanHeightField2D(
        nx: res.heightField.nx,
        ny: res.heightField.ny,
        lengthMm: res.heightField.lengthMm,
        widthMm: res.heightField.widthMm,
        maxArchHeightMm: res.heightField.maxArchHeightMm,
        heightMm: res.heightField.heightMm,
        mask: res.heightField.mask,
      ),
      ghostMesh: res.ghostMesh.indices.isEmpty
          ? null
          : ScanGhostMesh(
              verticesMm: res.ghostMesh.verticesMm,
              indices: res.ghostMesh.indices,
            ),
      previewPng: res.previewPng,
    );
  }
}
