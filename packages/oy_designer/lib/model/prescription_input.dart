import 'dart:convert';

import 'design_models.dart';

/// Clinical material character selected by specialists in the OY Dashboard form.
enum MaterialPreference {
  comfortSoft(
    'Konfor Odaklı Yumuşak Malzeme',
    'Daha yumuşak temas hissi sağlar. Günlük kullanımda konforu artırmak ve basınç noktalarını yumuşatmak için tercih edilir.',
  ),
  orthopedicSupport(
    'Ortopedik Destek Odaklı Orta-Sert Malzeme',
    'Ayağı daha iyi sabitleyen, kavis desteğini net taşıyan ve ortopedik yönlendirme sağlayan daha kontrollü bir malzemedir.',
  );

  const MaterialPreference(this.title, this.description);
  final String title;
  final String description;
}

/// Per-foot clinical prescription parameters matching the OY Dashboard specialist form.
/// Pure immutable Dart model in canonical millimeters & degrees.
class FootPrescription {
  const FootPrescription({
    this.medialArchMm = 12.0,
    this.lateralArchMm = 0.0,
    this.pronationValgusDeg = 0.0,
    this.supinationVarusDeg = 0.0,
    this.medialFlangeMm = 0.0,
    this.lateralFlangeMm = 0.0,
    this.metatarsalPadMm = 0.0,
    this.heelPadMm = 0.0,
    this.heelReliefDepthMm = 0.0,
    this.archUndersideReliefMm = 0.0,
    this.forefootPostingDeg = 0.0,
  });

  /// Medial longitudinal arch height (mm).
  final double medialArchMm;

  /// Lateral longitudinal arch adjustment (-2..+4 mm).
  final double lateralArchMm;

  /// İçe Basma / Pronasyon (Valgus) rearfoot wedge angle (degrees >= 0; raises medial heel).
  final double pronationValgusDeg;

  /// Dışa Basma / Supinasyon (Varus) rearfoot wedge angle (degrees >= 0; raises lateral heel).
  final double supinationVarusDeg;

  /// İç Duvar / Medial Flange height along medial arch rim (mm >= 0).
  final double medialFlangeMm;

  /// Dış Duvar / Lateral Flange height along lateral arch rim (mm >= 0).
  final double lateralFlangeMm;

  /// Tarak Kemiği Yastığı / Metatarsal Ped height (mm >= 0).
  final double metatarsalPadMm;

  /// Topuk Yastığı / Heel Ped height (mm >= 0).
  final double heelPadMm;

  /// Optional heel-spur offloading recess (mm >= 0).
  final double heelReliefDepthMm;

  /// Optional underside arch cavity for shoes with built-in arch bump (mm >= 0).
  final double archUndersideReliefMm;

  /// Optional forefoot posting angle (degrees; + medial / - lateral).
  final double forefootPostingDeg;

  /// Signed rearfoot posting angle for the geometry engine (+ = medial/valgus, - = lateral/varus).
  double get signedRearfootPostingDeg =>
      (pronationValgusDeg.clamp(0.0, 12.0) -
              supinationVarusDeg.clamp(0.0, 12.0))
          .clamp(-12.0, 12.0);

  FootPrescription copyWith({
    double? medialArchMm,
    double? lateralArchMm,
    double? pronationValgusDeg,
    double? supinationVarusDeg,
    double? medialFlangeMm,
    double? lateralFlangeMm,
    double? metatarsalPadMm,
    double? heelPadMm,
    double? heelReliefDepthMm,
    double? archUndersideReliefMm,
    double? forefootPostingDeg,
  }) {
    return FootPrescription(
      medialArchMm: medialArchMm ?? this.medialArchMm,
      lateralArchMm: lateralArchMm ?? this.lateralArchMm,
      pronationValgusDeg: pronationValgusDeg ?? this.pronationValgusDeg,
      supinationVarusDeg: supinationVarusDeg ?? this.supinationVarusDeg,
      medialFlangeMm: medialFlangeMm ?? this.medialFlangeMm,
      lateralFlangeMm: lateralFlangeMm ?? this.lateralFlangeMm,
      metatarsalPadMm: metatarsalPadMm ?? this.metatarsalPadMm,
      heelPadMm: heelPadMm ?? this.heelPadMm,
      heelReliefDepthMm: heelReliefDepthMm ?? this.heelReliefDepthMm,
      archUndersideReliefMm:
          archUndersideReliefMm ?? this.archUndersideReliefMm,
      forefootPostingDeg: forefootPostingDeg ?? this.forefootPostingDeg,
    );
  }

  /// Applies this foot's clinical prescription onto [base] while preserving outline,
  /// scan, dimensions, and build mode.
  OrthoticParams applyToOrthotic(
    OrthoticParams base, {
    required double heelCupDepthMm,
    required bool noPosting,
    required bool noFlange,
  }) {
    return base.copyWith(
      archHeightMm: medialArchMm.clamp(0.0, 32.0),
      lateralArchMm: lateralArchMm.clamp(-4.0, 8.0),
      heelCupDepthMm: heelCupDepthMm.clamp(0.0, 20.0),
      rearfootPostingDeg: noPosting ? 0.0 : signedRearfootPostingDeg,
      forefootPostingDeg: noPosting ? 0.0 : forefootPostingDeg.clamp(-12.0, 12.0),
      medialFlangeMm: noFlange ? 0.0 : medialFlangeMm.clamp(0.0, 16.0),
      lateralFlangeMm: noFlange ? 0.0 : lateralFlangeMm.clamp(0.0, 16.0),
      metatarsalPadHeightMm: metatarsalPadMm.clamp(0.0, 12.0),
      heelPadHeightMm: heelPadMm.clamp(0.0, 12.0),
      heelReliefDepthMm: heelReliefDepthMm.clamp(0.0, 8.0),
      archUndersideReliefMm: archUndersideReliefMm.clamp(0.0, 14.0),
    );
  }

  factory FootPrescription.fromOrthotic(OrthoticParams o) {
    final post = o.rearfootPostingDeg;
    return FootPrescription(
      medialArchMm: o.archHeightMm,
      lateralArchMm: o.lateralArchMm,
      pronationValgusDeg: post > 0 ? post : 0.0,
      supinationVarusDeg: post < 0 ? -post : 0.0,
      medialFlangeMm: o.medialFlangeMm,
      lateralFlangeMm: o.lateralFlangeMm,
      metatarsalPadMm: o.metatarsalPadHeightMm,
      heelPadMm: o.heelPadHeightMm,
      heelReliefDepthMm: o.heelReliefDepthMm,
      archUndersideReliefMm: o.archUndersideReliefMm,
      forefootPostingDeg: o.forefootPostingDeg,
    );
  }

  Map<String, dynamic> toJson() => {
        'medialArchMm': medialArchMm,
        'lateralArchMm': lateralArchMm,
        'pronationValgusDeg': pronationValgusDeg,
        'supinationVarusDeg': supinationVarusDeg,
        'medialFlangeMm': medialFlangeMm,
        'lateralFlangeMm': lateralFlangeMm,
        'metatarsalPadMm': metatarsalPadMm,
        'heelPadMm': heelPadMm,
        'heelReliefDepthMm': heelReliefDepthMm,
        'archUndersideReliefMm': archUndersideReliefMm,
        'forefootPostingDeg': forefootPostingDeg,
      };

  factory FootPrescription.fromJson(Map<String, dynamic> json) {
    return FootPrescription(
      medialArchMm: (json['medialArchMm'] as num?)?.toDouble() ?? 12.0,
      lateralArchMm: (json['lateralArchMm'] as num?)?.toDouble() ?? 0.0,
      pronationValgusDeg:
          (json['pronationValgusDeg'] as num?)?.toDouble() ?? 0.0,
      supinationVarusDeg:
          (json['supinationVarusDeg'] as num?)?.toDouble() ?? 0.0,
      medialFlangeMm: (json['medialFlangeMm'] as num?)?.toDouble() ?? 0.0,
      lateralFlangeMm: (json['lateralFlangeMm'] as num?)?.toDouble() ?? 0.0,
      metatarsalPadMm: (json['metatarsalPadMm'] as num?)?.toDouble() ?? 0.0,
      heelPadMm: (json['heelPadMm'] as num?)?.toDouble() ?? 0.0,
      heelReliefDepthMm:
          (json['heelReliefDepthMm'] as num?)?.toDouble() ?? 0.0,
      archUndersideReliefMm:
          (json['archUndersideReliefMm'] as num?)?.toDouble() ?? 0.0,
      forefootPostingDeg:
          (json['forefootPostingDeg'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Drop-in external clinical prescription contract for integrating OY Designer
/// directly into OY Dashboard (or importing/exporting structured L+R prescriptions).
class OyPrescriptionInput {
  const OyPrescriptionInput({
    this.materialPreference = MaterialPreference.comfortSoft,
    this.materialId,
    this.buildMode,
    this.useStandardHeelCup = true,
    this.heelCupHeightMm = 5.0,
    this.noPostingObserved = false,
    this.noFlangeObserved = false,
    this.left = const FootPrescription(),
    this.right = const FootPrescription(),
    this.footLengthMm,
    this.footWidthMm,
    this.bodyMassKg,
    this.patientLabel,
  });

  final MaterialPreference materialPreference;

  /// Optional exact material ID from the Material Library (e.g. 'eva_80a', 'tpu_85a').
  final String? materialId;

  /// Optional preferred manufacturing mode (`cncSolid` or `gradedLattice`).
  final BuildMode? buildMode;

  /// When true, applies standard 5 mm heel cup height to both feet.
  final bool useStandardHeelCup;

  /// Custom heel cup height (mm) used when [useStandardHeelCup] is false.
  final double heelCupHeightMm;

  /// When true, zeros pronation/supination posting on both feet.
  final bool noPostingObserved;

  /// When true, zeros medial/lateral flanges on both feet.
  final bool noFlangeObserved;

  /// Left foot ("Sol") clinical parameters.
  final FootPrescription left;

  /// Right foot ("Sağ") clinical parameters.
  final FootPrescription right;

  /// Optional canonical insole length (mm) supplied by host app.
  final double? footLengthMm;

  /// Optional canonical insole width (mm) supplied by host app.
  final double? footWidthMm;

  /// Optional patient body weight (kg) for plantar pressure scaling.
  final double? bodyMassKg;

  /// Optional patient / order identifier displayed in the designer header.
  final String? patientLabel;

  double get effectiveHeelCupMm => useStandardHeelCup ? 5.0 : heelCupHeightMm;

  OyPrescriptionInput copyWith({
    MaterialPreference? materialPreference,
    String? materialId,
    BuildMode? buildMode,
    bool? useStandardHeelCup,
    double? heelCupHeightMm,
    bool? noPostingObserved,
    bool? noFlangeObserved,
    FootPrescription? left,
    FootPrescription? right,
    double? footLengthMm,
    double? footWidthMm,
    double? bodyMassKg,
    String? patientLabel,
  }) {
    return OyPrescriptionInput(
      materialPreference: materialPreference ?? this.materialPreference,
      materialId: materialId ?? this.materialId,
      buildMode: buildMode ?? this.buildMode,
      useStandardHeelCup: useStandardHeelCup ?? this.useStandardHeelCup,
      heelCupHeightMm: heelCupHeightMm ?? this.heelCupHeightMm,
      noPostingObserved: noPostingObserved ?? this.noPostingObserved,
      noFlangeObserved: noFlangeObserved ?? this.noFlangeObserved,
      left: left ?? this.left,
      right: right ?? this.right,
      footLengthMm: footLengthMm ?? this.footLengthMm,
      footWidthMm: footWidthMm ?? this.footWidthMm,
      bodyMassKg: bodyMassKg ?? this.bodyMassKg,
      patientLabel: patientLabel ?? this.patientLabel,
    );
  }

  /// Suggested default material ID for [mode] given [materialPreference].
  String suggestedMaterialIdForMode(BuildMode mode) {
    if (materialId != null) return materialId!;
    if (mode == BuildMode.cncSolid) {
      return materialPreference == MaterialPreference.comfortSoft
          ? 'eva_55a'
          : 'eva_80a';
    }
    return materialPreference == MaterialPreference.comfortSoft
        ? 'tpu_85a'
        : 'tpu_90a';
  }

  LatticeGoal get suggestedLatticeGoal =>
      materialPreference == MaterialPreference.comfortSoft
          ? LatticeGoal.comfort
          : LatticeGoal.support;

  Map<String, dynamic> toJson() => {
        'materialPreference': materialPreference.name,
        if (materialId != null) 'materialId': materialId,
        if (buildMode != null) 'buildMode': buildMode!.name,
        'useStandardHeelCup': useStandardHeelCup,
        'heelCupHeightMm': heelCupHeightMm,
        'noPostingObserved': noPostingObserved,
        'noFlangeObserved': noFlangeObserved,
        'left': left.toJson(),
        'right': right.toJson(),
        if (footLengthMm != null) 'footLengthMm': footLengthMm,
        if (footWidthMm != null) 'footWidthMm': footWidthMm,
        if (bodyMassKg != null) 'bodyMassKg': bodyMassKg,
        if (patientLabel != null) 'patientLabel': patientLabel,
      };

  String toPrettyJsonString() =>
      const JsonEncoder.withIndent('  ').convert(toJson());

  factory OyPrescriptionInput.fromJson(Map<String, dynamic> json) {
    final prefName = json['materialPreference'] as String? ?? 'comfortSoft';
    final modeName = json['buildMode'] as String?;
    return OyPrescriptionInput(
      materialPreference: MaterialPreference.values.firstWhere(
        (m) => m.name == prefName,
        orElse: () => MaterialPreference.comfortSoft,
      ),
      materialId: json['materialId'] as String?,
      buildMode: modeName == null
          ? null
          : BuildMode.values.firstWhere(
              (b) => b.name == modeName,
              orElse: () => BuildMode.cncSolid,
            ),
      useStandardHeelCup: json['useStandardHeelCup'] as bool? ?? true,
      heelCupHeightMm: (json['heelCupHeightMm'] as num?)?.toDouble() ?? 5.0,
      noPostingObserved: json['noPostingObserved'] as bool? ?? false,
      noFlangeObserved: json['noFlangeObserved'] as bool? ?? false,
      left: json['left'] is Map<String, dynamic>
          ? FootPrescription.fromJson(json['left'] as Map<String, dynamic>)
          : const FootPrescription(),
      right: json['right'] is Map<String, dynamic>
          ? FootPrescription.fromJson(json['right'] as Map<String, dynamic>)
          : const FootPrescription(),
      footLengthMm: (json['footLengthMm'] as num?)?.toDouble(),
      footWidthMm: (json['footWidthMm'] as num?)?.toDouble(),
      bodyMassKg: (json['bodyMassKg'] as num?)?.toDouble(),
      patientLabel: json['patientLabel'] as String?,
    );
  }

  static OyPrescriptionInput fromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object for OyPrescriptionInput.');
    }
    return OyPrescriptionInput.fromJson(decoded);
  }
}
