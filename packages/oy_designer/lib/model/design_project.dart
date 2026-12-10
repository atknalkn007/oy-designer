import 'dart:convert';
import 'dart:typed_data';

import 'design_models.dart';
import 'material_library.dart';

/// Complete serializable snapshot of an orthotic insole design project
/// (orthotic parameters, lattice settings, active material, patient profile,
/// and optional embedded A4 outline, imported pressure map, and 3D foot scan).
/// Pure Dart domain model — knows no Flutter, no bridge, no filesystem.
class SavedDesignProject {
  const SavedDesignProject({
    required this.id,
    required this.name,
    required this.savedAtIso,
    required this.orthotic,
    required this.lattice,
    required this.patient,
    required this.material,
    this.notes = '',
    this.baseTemplateId,
    this.scanGhostMesh,
    this.leftOrthotic,
    this.rightOrthotic,
  });

  static const int currentSchemaVersion = 1;

  final String id;
  final String name;
  final String notes;
  final String savedAtIso;
  final String? baseTemplateId;
  final OrthoticParams orthotic;
  final LatticeParams lattice;
  final PatientProfile patient;
  final MaterialSpec material;
  final ScanGhostMesh? scanGhostMesh;

  /// Optional paired Left & Right orthotic snapshots for dual-foot designs.
  final OrthoticParams? leftOrthotic;
  final OrthoticParams? rightOrthotic;

  String toPrettyJsonString() =>
      const JsonEncoder.withIndent('  ').convert(toJson());

  Uint8List toUtf8Bytes() => Uint8List.fromList(utf8.encode(toPrettyJsonString()));

  static SavedDesignProject fromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid OY Design file (expected JSON object).');
    }
    return SavedDesignProject.fromJson(decoded);
  }

  static SavedDesignProject fromUtf8Bytes(Uint8List bytes) =>
      fromJsonString(utf8.decode(bytes));

  static String listToJsonString(List<SavedDesignProject> projects) =>
      const JsonEncoder.withIndent('  ')
          .convert(projects.map((p) => p.toJson()).toList(growable: false));

  static List<SavedDesignProject> listFromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <SavedDesignProject>[];
    for (final item in decoded) {
      if (item is Map<String, dynamic>) {
        try {
          out.add(SavedDesignProject.fromJson(item));
        } catch (_) {
          // Skip corrupted legacy entry rather than losing the entire library.
        }
      }
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': currentSchemaVersion,
        'id': id,
        'name': name,
        'notes': notes,
        'savedAtIso': savedAtIso,
        'baseTemplateId': baseTemplateId,
        'material': material.toJson(),
        'orthotic': _orthoticToJson(orthotic),
        if (leftOrthotic != null) 'leftOrthotic': _orthoticToJson(leftOrthotic!),
        if (rightOrthotic != null)
          'rightOrthotic': _orthoticToJson(rightOrthotic!),
        'lattice': _latticeToJson(lattice),
        'patient': _patientToJson(patient),
        if (scanGhostMesh != null && !scanGhostMesh!.isEmpty)
          'scanGhostMesh': {
            'verticesMmB64': _f32ToBase64(scanGhostMesh!.verticesMm),
            'indicesB64': _u32ToBase64(scanGhostMesh!.indices),
          },
      };

  factory SavedDesignProject.fromJson(Map<String, dynamic> json) {
    final orthJson = json['orthotic'] as Map<String, dynamic>? ?? const {};
    final latJson = json['lattice'] as Map<String, dynamic>? ?? const {};
    final patJson = json['patient'] as Map<String, dynamic>? ?? const {};
    final matJson = json['material'] as Map<String, dynamic>?;

    final orthotic = _orthoticFromJson(orthJson);
    final leftOrthotic = json['leftOrthotic'] is Map<String, dynamic>
        ? _orthoticFromJson(json['leftOrthotic'] as Map<String, dynamic>)
        : null;
    final rightOrthotic = json['rightOrthotic'] is Map<String, dynamic>
        ? _orthoticFromJson(json['rightOrthotic'] as Map<String, dynamic>)
        : null;
    final lattice = _latticeFromJson(latJson);
    final patient = _patientFromJson(patJson);
    final material = matJson != null
        ? MaterialSpec.fromJson(matJson)
        : resolveMaterialForMode(kDefaultMaterials, orthotic.buildMode);

    ScanGhostMesh? ghostMesh;
    final gmJson = json['scanGhostMesh'] as Map<String, dynamic>?;
    if (gmJson != null &&
        gmJson['verticesMmB64'] is String &&
        gmJson['indicesB64'] is String) {
      final verts = _base64ToF32(gmJson['verticesMmB64'] as String);
      final idx = _base64ToU32(gmJson['indicesB64'] as String);
      if (verts.length >= 9 && idx.length >= 3) {
        ghostMesh = ScanGhostMesh(verticesMm: verts, indices: idx);
      }
    }

    return SavedDesignProject(
      id: json['id'] as String? ?? 'design_${DateTime.now().millisecondsSinceEpoch}',
      name: json['name'] as String? ?? 'Untitled Design',
      notes: json['notes'] as String? ?? '',
      savedAtIso: json['savedAtIso'] as String? ?? DateTime.now().toIso8601String(),
      baseTemplateId: json['baseTemplateId'] as String?,
      orthotic: orthotic,
      lattice: lattice,
      patient: patient,
      material: material,
      scanGhostMesh: ghostMesh,
      leftOrthotic: leftOrthotic,
      rightOrthotic: rightOrthotic,
    );
  }

  static Map<String, dynamic> _alignmentToJson(LayerAlignment2D a) => {
        'rotationDeg': a.rotationDeg,
        'offsetXMm': a.offsetXMm,
        'offsetYMm': a.offsetYMm,
        'flipY': a.flipY,
        'mirrorX': a.mirrorX,
      };

  static LayerAlignment2D _alignmentFromJson(Map<String, dynamic>? json) {
    if (json == null) return const LayerAlignment2D();
    return LayerAlignment2D(
      rotationDeg: (json['rotationDeg'] as num?)?.toDouble() ?? 0.0,
      offsetXMm: (json['offsetXMm'] as num?)?.toDouble() ?? 0.0,
      offsetYMm: (json['offsetYMm'] as num?)?.toDouble() ?? 0.0,
      flipY: json['flipY'] as bool? ?? false,
      mirrorX: json['mirrorX'] as bool? ?? false,
    );
  }

  static String _f32ToBase64(Float32List data) => base64Encode(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );

  static Float32List _base64ToF32(String b64) {
    final raw = base64Decode(b64);
    final copy = Uint8List.fromList(raw);
    return copy.buffer.asFloat32List();
  }

  static String _u32ToBase64(Uint32List data) => base64Encode(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );

  static Uint32List _base64ToU32(String b64) {
    final raw = base64Decode(b64);
    final copy = Uint8List.fromList(raw);
    return copy.buffer.asUint32List();
  }

  static Map<String, dynamic> _orthoticToJson(OrthoticParams o) => {
        'footSide': o.footSide.name,
        'insoleShape': o.insoleShape.name,
        'footLengthMm': o.footLengthMm,
        'footWidthMm': o.footWidthMm,
        'baseThicknessMm': o.baseThicknessMm,
        'forefootThicknessMm': o.forefootThicknessMm,
        'archHeightMm': o.archHeightMm,
        'lateralArchMm': o.lateralArchMm,
        'archApexRatio': o.archApexRatio,
        'archUndersideReliefMm': o.archUndersideReliefMm,
        'medialFlangeMm': o.medialFlangeMm,
        'lateralFlangeMm': o.lateralFlangeMm,
        'heelCupDepthMm': o.heelCupDepthMm,
        'heelReliefDepthMm': o.heelReliefDepthMm,
        'heelPadHeightMm': o.heelPadHeightMm,
        'metatarsalPadHeightMm': o.metatarsalPadHeightMm,
        'rearfootPostingDeg': o.rearfootPostingDeg,
        'forefootPostingDeg': o.forefootPostingDeg,
        'buildMode': o.buildMode.name,
        'scanBlend': o.scanBlend,
        'scanMaxHeightMm': o.scanMaxHeightMm,
        'scanSmoothness': o.scanSmoothness,
        'scanAlignment': _alignmentToJson(o.scanAlignment),
        if (o.customOutline != null)
          'customOutline': {
            'lengthMm': o.customOutline!.lengthMm,
            'widthMm': o.customOutline!.widthMm,
            'heelWidthMm': o.customOutline!.heelWidthMm,
            'areaCm2': o.customOutline!.areaCm2,
            'pointsMm': o.customOutline!.pointsMm
                .map((p) => [p.xMm, p.yMm])
                .toList(growable: false),
          },
        if (o.scanHeightField != null)
          'scanHeightField': {
            'nx': o.scanHeightField!.nx,
            'ny': o.scanHeightField!.ny,
            'lengthMm': o.scanHeightField!.lengthMm,
            'widthMm': o.scanHeightField!.widthMm,
            'maxArchHeightMm': o.scanHeightField!.maxArchHeightMm,
            'heightMmB64': _f32ToBase64(o.scanHeightField!.heightMm),
            'maskB64': base64Encode(o.scanHeightField!.mask),
          },
      };

  static OrthoticParams _orthoticFromJson(Map<String, dynamic> json) {
    InsoleOutline2D? outline;
    final olJson = json['customOutline'] as Map<String, dynamic>?;
    if (olJson != null) {
      final rawPts = olJson['pointsMm'] as List? ?? const [];
      final pts = <OutlinePoint2D>[];
      for (final p in rawPts) {
        if (p is List && p.length >= 2) {
          pts.add(OutlinePoint2D((p[0] as num).toDouble(), (p[1] as num).toDouble()));
        }
      }
      if (pts.length >= 3) {
        outline = InsoleOutline2D(
          pointsMm: pts,
          lengthMm: (olJson['lengthMm'] as num?)?.toDouble() ?? 255.0,
          widthMm: (olJson['widthMm'] as num?)?.toDouble() ?? 92.0,
          heelWidthMm: (olJson['heelWidthMm'] as num?)?.toDouble() ?? 60.0,
          areaCm2: (olJson['areaCm2'] as num?)?.toDouble() ?? 180.0,
        );
      }
    }

    ScanHeightField2D? scanField;
    final sfJson = json['scanHeightField'] as Map<String, dynamic>?;
    if (sfJson != null &&
        sfJson['heightMmB64'] is String &&
        sfJson['maskB64'] is String) {
      final nx = (sfJson['nx'] as num?)?.toInt() ?? 0;
      final ny = (sfJson['ny'] as num?)?.toInt() ?? 0;
      final heights = _base64ToF32(sfJson['heightMmB64'] as String);
      final mask = base64Decode(sfJson['maskB64'] as String);
      if (nx > 1 && ny > 1 && heights.length == nx * ny && mask.length == nx * ny) {
        scanField = ScanHeightField2D(
          nx: nx,
          ny: ny,
          lengthMm: (sfJson['lengthMm'] as num?)?.toDouble() ?? 230.0,
          widthMm: (sfJson['widthMm'] as num?)?.toDouble() ?? 85.0,
          maxArchHeightMm: (sfJson['maxArchHeightMm'] as num?)?.toDouble() ?? 15.0,
          heightMm: heights,
          mask: mask,
        );
      }
    }

    final sideName = json['footSide'] as String? ?? 'right';
    final shapeName = json['insoleShape'] as String? ?? 'sneaker';
    final modeName = json['buildMode'] as String? ?? 'gradedLattice';

    return OrthoticParams(
      footSide: FootSide.values.firstWhere(
        (s) => s.name == sideName,
        orElse: () => FootSide.right,
      ),
      insoleShape: InsoleShape.values.firstWhere(
        (s) => s.name == shapeName,
        orElse: () => InsoleShape.sneaker,
      ),
      footLengthMm: (json['footLengthMm'] as num?)?.toDouble() ?? 255.0,
      footWidthMm: (json['footWidthMm'] as num?)?.toDouble() ?? 92.0,
      baseThicknessMm: (json['baseThicknessMm'] as num?)?.toDouble() ?? 9.0,
      forefootThicknessMm:
          (json['forefootThicknessMm'] as num?)?.toDouble() ?? 4.0,
      archHeightMm: (json['archHeightMm'] as num?)?.toDouble() ?? 12.0,
      lateralArchMm: (json['lateralArchMm'] as num?)?.toDouble() ?? 0.0,
      archApexRatio: (json['archApexRatio'] as num?)?.toDouble() ?? 0.42,
      archUndersideReliefMm:
          (json['archUndersideReliefMm'] as num?)?.toDouble() ?? 0.0,
      medialFlangeMm: (json['medialFlangeMm'] as num?)?.toDouble() ?? 0.0,
      lateralFlangeMm: (json['lateralFlangeMm'] as num?)?.toDouble() ?? 0.0,
      heelCupDepthMm: (json['heelCupDepthMm'] as num?)?.toDouble() ?? 5.0,
      heelReliefDepthMm: (json['heelReliefDepthMm'] as num?)?.toDouble() ?? 0.0,
      heelPadHeightMm: (json['heelPadHeightMm'] as num?)?.toDouble() ?? 0.0,
      metatarsalPadHeightMm:
          (json['metatarsalPadHeightMm'] as num?)?.toDouble() ?? 0.0,
      rearfootPostingDeg:
          (json['rearfootPostingDeg'] as num?)?.toDouble() ?? 0.0,
      forefootPostingDeg:
          (json['forefootPostingDeg'] as num?)?.toDouble() ?? 0.0,
      buildMode: BuildMode.values.firstWhere(
        (m) => m.name == modeName,
        orElse: () => BuildMode.gradedLattice,
      ),
      customOutline: outline,
      scanHeightField: scanField,
      scanBlend: (json['scanBlend'] as num?)?.toDouble() ?? 0.0,
      scanMaxHeightMm: (json['scanMaxHeightMm'] as num?)?.toDouble() ?? 16.0,
      scanSmoothness: (json['scanSmoothness'] as num?)?.toDouble() ?? 3.2,
      scanAlignment:
          _alignmentFromJson(json['scanAlignment'] as Map<String, dynamic>?),
    );
  }

  static Map<String, dynamic> _latticeToJson(LatticeParams l) => {
        'goal': l.goal.name,
        'material': l.material.name,
        'iteration': l.iteration.name,
        'voxelSizeMm': l.voxelSizeMm,
        'minWallMm': l.minWallMm,
        'maxWallMm': l.maxWallMm,
        'minCellMm': l.minCellMm,
        'maxCellMm': l.maxCellMm,
      };

  static LatticeParams _latticeFromJson(Map<String, dynamic> json) {
    final goalName = json['goal'] as String? ?? 'comfort';
    final matName = json['material'] as String? ?? 'tpu85A';
    final itName = json['iteration'] as String? ?? 'wallCellAndHeight';
    return LatticeParams(
      goal: LatticeGoal.values.firstWhere(
        (g) => g.name == goalName,
        orElse: () => LatticeGoal.comfort,
      ),
      material: LatticeMaterial.values.firstWhere(
        (m) => m.name == matName,
        orElse: () => LatticeMaterial.tpu85A,
      ),
      iteration: LatticeIteration.values.firstWhere(
        (i) => i.name == itName,
        orElse: () => LatticeIteration.wallCellAndHeight,
      ),
      voxelSizeMm: (json['voxelSizeMm'] as num?)?.toDouble() ?? 0.6,
      minWallMm: (json['minWallMm'] as num?)?.toDouble() ?? 0.8,
      maxWallMm: (json['maxWallMm'] as num?)?.toDouble() ?? 1.8,
      minCellMm: (json['minCellMm'] as num?)?.toDouble() ?? 5.0,
      maxCellMm: (json['maxCellMm'] as num?)?.toDouble() ?? 10.0,
    );
  }

  static Map<String, dynamic> _pressureMapToJson(ImportedPressureMap2D m) => {
        'nx': m.nx,
        'ny': m.ny,
        'widthMm': m.widthMm,
        'lengthMm': m.lengthMm,
        'peakKpa': m.peakKpa,
        'meanKpa': m.meanKpa,
        'pressureKpaB64': _f32ToBase64(m.pressureKpa),
      };

  static ImportedPressureMap2D? _pressureMapFromJson(Map<String, dynamic>? json) {
    if (json == null || json['pressureKpaB64'] is! String) return null;
    final nx = (json['nx'] as num?)?.toInt() ?? 0;
    final ny = (json['ny'] as num?)?.toInt() ?? 0;
    final vals = _base64ToF32(json['pressureKpaB64'] as String);
    if (nx < 2 || ny < 2 || vals.length != nx * ny) return null;
    return ImportedPressureMap2D(
      nx: nx,
      ny: ny,
      widthMm: (json['widthMm'] as num?)?.toDouble() ?? 90.0,
      lengthMm: (json['lengthMm'] as num?)?.toDouble() ?? 240.0,
      pressureKpa: vals,
      peakKpa: (json['peakKpa'] as num?)?.toDouble() ?? 200.0,
      meanKpa: (json['meanKpa'] as num?)?.toDouble() ?? 60.0,
    );
  }

  static Map<String, dynamic> _patientToJson(PatientProfile p) => {
        'bodyMassKg': p.bodyMassKg,
        'activity': p.activity.name,
        'pressurePreset': p.pressurePreset.name,
        'pressureAlignment': _alignmentToJson(p.pressureAlignment),
        if (p.leftPressureAlignment != null)
          'leftPressureAlignment': _alignmentToJson(p.leftPressureAlignment!),
        if (p.importedPressure != null)
          'importedPressure': {
            'title': p.importedPressure!.title,
            'frameCount': p.importedPressure!.frameCount,
            'durationMs': p.importedPressure!.durationMs,
            'detectedWeightKg': p.importedPressure!.detectedWeightKg,
            'detectedActivity': p.importedPressure!.detectedActivity?.name,
            if (p.importedPressure!.leftFoot != null)
              'leftFoot': _pressureMapToJson(p.importedPressure!.leftFoot!),
            if (p.importedPressure!.rightFoot != null)
              'rightFoot': _pressureMapToJson(p.importedPressure!.rightFoot!),
            'previewPngB64': base64Encode(p.importedPressure!.previewPng),
          },
      };

  static PatientProfile _patientFromJson(Map<String, dynamic> json) {
    final actName = json['activity'] as String? ?? 'walking';
    final presetName = json['pressurePreset'] as String? ?? 'normal';

    PressureImportOutput? imported;
    final impJson = json['importedPressure'] as Map<String, dynamic>?;
    if (impJson != null) {
      final left = _pressureMapFromJson(impJson['leftFoot'] as Map<String, dynamic>?);
      final right =
          _pressureMapFromJson(impJson['rightFoot'] as Map<String, dynamic>?);
      if (left != null || right != null) {
        final detActName = impJson['detectedActivity'] as String?;
        imported = PressureImportOutput(
          title: impJson['title'] as String? ?? 'Saved Pressure Map',
          frameCount: (impJson['frameCount'] as num?)?.toInt() ?? 1,
          durationMs: (impJson['durationMs'] as num?)?.toInt() ?? 0,
          detectedWeightKg: (impJson['detectedWeightKg'] as num?)?.toDouble(),
          detectedActivity: detActName == null
              ? null
              : ActivityLevel.values.firstWhere(
                  (a) => a.name == detActName,
                  orElse: () => ActivityLevel.walking,
                ),
          leftFoot: left,
          rightFoot: right,
          previewPng: impJson['previewPngB64'] is String
              ? base64Decode(impJson['previewPngB64'] as String)
              : Uint8List(0),
        );
      }
    }

    return PatientProfile(
      bodyMassKg: (json['bodyMassKg'] as num?)?.toDouble() ?? 72.0,
      activity: ActivityLevel.values.firstWhere(
        (a) => a.name == actName,
        orElse: () => ActivityLevel.walking,
      ),
      pressurePreset: PressurePreset.values.firstWhere(
        (p) => p.name == presetName,
        orElse: () => PressurePreset.normal,
      ),
      importedPressure: imported,
      pressureAlignment: _alignmentFromJson(
        json['pressureAlignment'] as Map<String, dynamic>?,
      ),
      leftPressureAlignment: json['leftPressureAlignment'] is Map<String, dynamic>
          ? _alignmentFromJson(
              json['leftPressureAlignment'] as Map<String, dynamic>,
            )
          : null,
    );
  }
}
