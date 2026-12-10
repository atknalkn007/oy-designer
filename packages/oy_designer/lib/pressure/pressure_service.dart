import 'dart:typed_data';

import '../bridge/api/pressure.dart' as rust_pressure;
import '../bridge/model.dart' as rust_model;
import '../model/design_models.dart';

/// Invokes Rust plantar pressure recording import (dual-foot JSON mat, CSV, or image).
/// Knows no Flutter widgets, no mesh, no viewport.
class PressureService {
  Future<PressureImportOutput> importRecording({
    required Uint8List fileBytes,
    required String fileName,
    required double fallbackMassKg,
  }) async {
    final res = await rust_pressure.importPressureRecording(
      fileBytes: fileBytes,
      fileName: fileName,
      fallbackMassKg: fallbackMassKg,
    );
    return PressureImportOutput(
      title: res.title,
      frameCount: res.frameCount,
      durationMs: res.durationMs,
      detectedWeightKg: res.detectedWeightKg,
      detectedActivity: res.detectedActivity == null
          ? null
          : switch (res.detectedActivity!) {
              rust_model.ActivityLevel.standing => ActivityLevel.standing,
              rust_model.ActivityLevel.walking => ActivityLevel.walking,
              rust_model.ActivityLevel.running => ActivityLevel.running,
            },
      leftFoot: _mapFoot(res.leftFoot),
      rightFoot: _mapFoot(res.rightFoot),
      previewPng: res.previewPng,
    );
  }

  static ImportedPressureMap2D? _mapFoot(rust_model.ImportedPressureMap? m) {
    if (m == null) return null;
    return ImportedPressureMap2D(
      nx: m.nx,
      ny: m.ny,
      widthMm: m.widthMm,
      lengthMm: m.lengthMm,
      pressureKpa: m.pressureKpa,
      peakKpa: m.peakKpa,
      meanKpa: m.meanKpa,
    );
  }
}
