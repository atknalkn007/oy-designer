import 'dart:typed_data';

import '../bridge/api/capture.dart' as rust_capture;
import '../bridge/model.dart' as rust_model;
import '../model/design_models.dart';

/// Invokes Rust A4 perspective rectification and 1:1 insole contour extraction.
/// Knows no orthotic, no lattice, no Flutter widgets.
class CaptureService {
  Future<A4CaptureOutput> extractFromA4({
    required Uint8List imageBytes,
    required A4CaptureOptions options,
  }) async {
    final res = await rust_capture.extractInsoleFromA4(
      imageBytes: imageBytes,
      options: rust_model.CaptureOptions(
        detectionMode: switch (options.detectionMode) {
          A4DetectionMode.auto => rust_model.A4DetectionMode.auto,
          A4DetectionMode.fiducialMarkers =>
            rust_model.A4DetectionMode.fiducialMarkers,
          A4DetectionMode.plainPaper => rust_model.A4DetectionMode.plainPaper,
        },
        thresholdBias: options.thresholdBias,
        flipHeelToe: options.flipHeelToe,
        mirrorX: options.mirrorX,
      ),
    );
    return A4CaptureOutput(
      outline: InsoleOutline2D(
        pointsMm: res.outline.pointsMm
            .map((p) => OutlinePoint2D(p.x, p.y))
            .toList(growable: false),
        lengthMm: res.outline.lengthMm,
        widthMm: res.outline.widthMm,
        heelWidthMm: res.outline.heelWidthMm,
        areaCm2: res.outline.areaCm2,
      ),
      detectedMethod: res.detectedMethod,
      previewPng: res.previewPng,
      alignedInsolePng: res.alignedInsolePng,
      alignedXMinMm: res.alignedXMinMm,
      alignedXMaxMm: res.alignedXMaxMm,
    );
  }

  Future<Uint8List> generateCalibrationSheetPng() =>
      rust_capture.generateCalibrationSheetPng();

  Future<Uint8List> generateSampleA4PhotoPng() =>
      rust_capture.generateSampleA4PhotoPng();
}
