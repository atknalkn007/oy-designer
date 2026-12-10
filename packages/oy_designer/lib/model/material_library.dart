import 'dart:convert';

import 'design_models.dart';

/// Broad material chemistry / stock family for CNC milling and 3D printing.
enum MaterialFamily {
  eva('EVA'),
  tpu('TPU'),
  cork('Cork / Composite'),
  carbon('Carbon / Rigid'),
  other('Custom');

  const MaterialFamily(this.label);
  final String label;
}

/// Manufacturing process compatibility for a material in the library.
enum MaterialProcess {
  cncSolid('CNC Solid'),
  gradedLattice('3D Lattice'),
  both('CNC & 3D Print');

  const MaterialProcess(this.label);
  final String label;

  bool supports(BuildMode mode) => switch (this) {
        MaterialProcess.cncSolid => mode == BuildMode.cncSolid,
        MaterialProcess.gradedLattice => mode == BuildMode.gradedLattice,
        MaterialProcess.both => true,
      };
}

/// Editable orthotic material specification stored in the Material Library.
/// Pure immutable domain type with JSON serialization (canonical Shore A, MPa, g/cm³).
class MaterialSpec {
  const MaterialSpec({
    required this.id,
    required this.name,
    required this.family,
    required this.process,
    required this.shoreHardness,
    required this.bulkModulusMpa,
    required this.densityGCm3,
    this.notes = '',
    this.isBuiltIn = false,
  });

  final String id;
  final String name;
  final MaterialFamily family;
  final MaterialProcess process;

  /// Durometer hardness on the Shore A scale (e.g. 80 for 80 Shore A EVA).
  final double shoreHardness;

  /// Effective bulk elastic modulus in MPa (drives Gibson-Ashby lattice stiffness).
  final double bulkModulusMpa;

  /// Material bulk density in g/cm³ (e.g. ~0.28 for EVA 80A, ~1.20 for TPU).
  final double densityGCm3;
  final String notes;
  final bool isBuiltIn;

  bool supports(BuildMode mode) => process.supports(mode);

  String get shortSpec =>
      '${shoreHardness.round()}A · ${bulkModulusMpa.toStringAsFixed(1)} MPa · ${densityGCm3.toStringAsFixed(2)} g/cm³';

  /// Maps to the closest legacy enum value for Rust FFI compatibility.
  LatticeMaterial toNearestLatticeEnum() {
    if (bulkModulusMpa <= 14.5) return LatticeMaterial.tpu85A;
    if (bulkModulusMpa <= 21.5) return LatticeMaterial.tpu90A;
    return LatticeMaterial.tpu95A;
  }

  MaterialSpec copyWith({
    String? id,
    String? name,
    MaterialFamily? family,
    MaterialProcess? process,
    double? shoreHardness,
    double? bulkModulusMpa,
    double? densityGCm3,
    String? notes,
    bool? isBuiltIn,
  }) {
    return MaterialSpec(
      id: id ?? this.id,
      name: name ?? this.name,
      family: family ?? this.family,
      process: process ?? this.process,
      shoreHardness: shoreHardness ?? this.shoreHardness,
      bulkModulusMpa: bulkModulusMpa ?? this.bulkModulusMpa,
      densityGCm3: densityGCm3 ?? this.densityGCm3,
      notes: notes ?? this.notes,
      isBuiltIn: isBuiltIn ?? this.isBuiltIn,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'family': family.name,
        'process': process.name,
        'shoreHardness': shoreHardness,
        'bulkModulusMpa': bulkModulusMpa,
        'densityGCm3': densityGCm3,
        'notes': notes,
        'isBuiltIn': isBuiltIn,
      };

  factory MaterialSpec.fromJson(Map<String, dynamic> json) {
    final familyName = json['family'] as String? ?? 'other';
    final processName = json['process'] as String? ?? 'both';
    return MaterialSpec(
      id: json['id'] as String? ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: json['name'] as String? ?? 'Custom Material',
      family: MaterialFamily.values.firstWhere(
        (f) => f.name == familyName,
        orElse: () => MaterialFamily.other,
      ),
      process: MaterialProcess.values.firstWhere(
        (p) => p.name == processName,
        orElse: () => MaterialProcess.both,
      ),
      shoreHardness: (json['shoreHardness'] as num?)?.toDouble() ?? 70.0,
      bulkModulusMpa: (json['bulkModulusMpa'] as num?)?.toDouble() ?? 10.0,
      densityGCm3: (json['densityGCm3'] as num?)?.toDouble() ?? 0.30,
      notes: json['notes'] as String? ?? '',
      isBuiltIn: json['isBuiltIn'] as bool? ?? false,
    );
  }

  /// Estimates typical elastic modulus (MPa) and density (g/cm³) from family & Shore A hardness.
  static (double modulusMpa, double densityGCm3) estimateProperties(
    MaterialFamily family,
    double shoreA,
  ) {
    final s = shoreA.clamp(20.0, 100.0);
    return switch (family) {
      MaterialFamily.eva => (
          (0.6 + 0.0014 * s * s).clamp(1.0, 22.0),
          (0.08 + 0.0025 * s).clamp(0.10, 0.45),
        ),
      MaterialFamily.tpu => (
          (4.0 + (s - 70.0).clamp(0.0, 30.0) * 0.85).clamp(5.0, 45.0),
          1.20,
        ),
      MaterialFamily.cork => (16.0, 0.32),
      MaterialFamily.carbon => (180.0, 1.45),
      MaterialFamily.other => (10.0, 0.50),
    };
  }

  static String listToJsonString(List<MaterialSpec> materials) {
    return const JsonEncoder.withIndent('  ')
        .convert(materials.map((m) => m.toJson()).toList(growable: false));
  }

  static List<MaterialSpec> listFromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return List<MaterialSpec>.of(kDefaultMaterials);
    final items = decoded
        .whereType<Map<String, dynamic>>()
        .map(MaterialSpec.fromJson)
        .toList();
    return items.isEmpty ? List<MaterialSpec>.of(kDefaultMaterials) : items;
  }
}

/// Built-in default orthotic materials (CNC EVA 80/55/35 Shore A + 3D-print TPU 85A/90A/95A).
const List<MaterialSpec> kDefaultMaterials = [
  MaterialSpec(
    id: 'eva_80a',
    name: 'EVA 80 Shore A',
    family: MaterialFamily.eva,
    process: MaterialProcess.cncSolid,
    shoreHardness: 80.0,
    bulkModulusMpa: 9.5,
    densityGCm3: 0.28,
    notes: 'Firm orthotic CNC milling EVA block (80 Shore A).',
    isBuiltIn: true,
  ),
  MaterialSpec(
    id: 'eva_55a',
    name: 'EVA 55 Shore A',
    family: MaterialFamily.eva,
    process: MaterialProcess.cncSolid,
    shoreHardness: 55.0,
    bulkModulusMpa: 3.8,
    densityGCm3: 0.19,
    notes: 'Medium-density cushioning CNC EVA.',
    isBuiltIn: true,
  ),
  MaterialSpec(
    id: 'eva_35a',
    name: 'EVA 35 Shore A',
    family: MaterialFamily.eva,
    process: MaterialProcess.cncSolid,
    shoreHardness: 35.0,
    bulkModulusMpa: 1.8,
    densityGCm3: 0.13,
    notes: 'Soft accommodative CNC EVA for sensitive feet.',
    isBuiltIn: true,
  ),
  MaterialSpec(
    id: 'tpu_85a',
    name: 'TPU 85A',
    family: MaterialFamily.tpu,
    process: MaterialProcess.gradedLattice,
    shoreHardness: 85.0,
    bulkModulusMpa: 12.0,
    densityGCm3: 1.20,
    notes: 'Soft elastomeric filament for comfort graded lattice.',
    isBuiltIn: true,
  ),
  MaterialSpec(
    id: 'tpu_90a',
    name: 'TPU 90A',
    family: MaterialFamily.tpu,
    process: MaterialProcess.gradedLattice,
    shoreHardness: 90.0,
    bulkModulusMpa: 18.0,
    densityGCm3: 1.20,
    notes: 'Balanced supportive 3D-print TPU filament.',
    isBuiltIn: true,
  ),
  MaterialSpec(
    id: 'tpu_95a',
    name: 'TPU 95A',
    family: MaterialFamily.tpu,
    process: MaterialProcess.gradedLattice,
    shoreHardness: 95.0,
    bulkModulusMpa: 25.0,
    densityGCm3: 1.20,
    notes: 'Firm corrective 3D-print TPU filament.',
    isBuiltIn: true,
  ),
];

/// Returns the best matching material from [library] for [mode], preferring [preferredId].
MaterialSpec resolveMaterialForMode(
  List<MaterialSpec> library,
  BuildMode mode, {
  String? preferredId,
}) {
  final source = library.isEmpty ? kDefaultMaterials : library;
  if (preferredId != null) {
    for (final m in source) {
      if (m.id == preferredId && m.supports(mode)) return m;
    }
  }
  for (final m in source) {
    if (m.supports(mode)) return m;
  }
  return source.first;
}
