import 'design_models.dart';

/// Broad clinical or footwear category for starter insole templates.
enum TemplateCategory {
  clinical('Clinical'),
  sports('Sports'),
  daily('Daily & Dress');

  const TemplateCategory(this.label);
  final String label;
}

/// Parametric starter insole template combining orthotic shaping, lattice tuning,
/// and default synthetic load profile. Pure immutable domain data (canonical mm/deg).
class InsoleTemplate {
  const InsoleTemplate({
    required this.id,
    required this.name,
    required this.tagline,
    required this.description,
    required this.category,
    required this.tags,
    required this.buildMode,
    this.insoleShape = InsoleShape.sneaker,
    required this.baseThicknessMm,
    this.forefootThicknessMm = 4.0,
    required this.archHeightMm,
    this.archApexRatio = 0.42,
    this.archUndersideReliefMm = 0.0,
    required this.heelCupDepthMm,
    this.heelReliefDepthMm = 0.0,
    this.metatarsalPadHeightMm = 0.0,
    this.rearfootPostingDeg = 0.0,
    this.forefootPostingDeg = 0.0,
    this.defaultWidthMm = 92.0,
    this.recommendedPreset = PressurePreset.normal,
    this.recommendedActivity = ActivityLevel.walking,
    this.latticeGoal = LatticeGoal.comfort,
    this.latticeMaterial = LatticeMaterial.tpu85A,
    this.defaultMaterialId,
    this.latticeIteration = LatticeIteration.wallCellAndHeight,
    this.minWallMm = 0.8,
    this.maxWallMm = 1.8,
    this.minCellMm = 5.0,
    this.maxCellMm = 10.0,
  });

  final String id;
  final String name;
  final String tagline;
  final String description;
  final TemplateCategory category;
  final List<String> tags;

  final BuildMode buildMode;
  final InsoleShape insoleShape;
  final double baseThicknessMm;
  final double forefootThicknessMm;
  final double archHeightMm;
  final double archApexRatio;
  final double archUndersideReliefMm;
  final double heelCupDepthMm;
  final double heelReliefDepthMm;
  final double metatarsalPadHeightMm;
  final double rearfootPostingDeg;
  final double forefootPostingDeg;
  final double defaultWidthMm;

  final PressurePreset recommendedPreset;
  final ActivityLevel recommendedActivity;

  final LatticeGoal latticeGoal;
  final LatticeMaterial latticeMaterial;

  /// Preferred Material Library ID (e.g. 'eva_80a' for CNC solid, 'tpu_85a' for 3D lattice).
  final String? defaultMaterialId;
  final LatticeIteration latticeIteration;
  final double minWallMm;
  final double maxWallMm;
  final double minCellMm;
  final double maxCellMm;

  /// Applies this template's orthotic shaping onto [current], strictly preserving
  /// the user's foot side, insole length, A4 custom outline, and imported 3D foot scan.
  OrthoticParams applyToOrthotic(OrthoticParams current) {
    return current.copyWith(
      insoleShape: insoleShape,
      footWidthMm:
          current.customOutline == null ? defaultWidthMm : current.footWidthMm,
      baseThicknessMm: baseThicknessMm,
      forefootThicknessMm: forefootThicknessMm,
      archHeightMm: archHeightMm,
      archApexRatio: archApexRatio,
      archUndersideReliefMm: archUndersideReliefMm,
      heelCupDepthMm: heelCupDepthMm,
      heelReliefDepthMm: heelReliefDepthMm,
      metatarsalPadHeightMm: metatarsalPadHeightMm,
      rearfootPostingDeg: rearfootPostingDeg,
      forefootPostingDeg: forefootPostingDeg,
      buildMode: buildMode,
    );
  }

  /// Applies this template's lattice density/material settings onto [current].
  LatticeParams applyToLattice(LatticeParams current) {
    return current.copyWith(
      goal: latticeGoal,
      material: latticeMaterial,
      iteration: latticeIteration,
      minWallMm: minWallMm,
      maxWallMm: maxWallMm,
      minCellMm: minCellMm,
      maxCellMm: maxCellMm,
    );
  }

  /// Applies recommended synthetic preset & activity when no real pressure recording
  /// is loaded; preserves imported pressure data, alignment, and body mass.
  PatientProfile applyToPatient(PatientProfile current) {
    if (current.importedPressure != null) {
      return current;
    }
    return current.copyWith(
      pressurePreset: recommendedPreset,
      activity: recommendedActivity,
    );
  }

  /// Returns true if [orthotic] and [lattice] match this template's shaping parameters.
  bool matchesCurrent(OrthoticParams orthotic, LatticeParams lattice) {
    bool near(double a, double b) => (a - b).abs() < 0.05;
    if (orthotic.buildMode != buildMode) return false;
    if (orthotic.customOutline == null && orthotic.insoleShape != insoleShape) {
      return false;
    }
    if (!near(orthotic.baseThicknessMm, baseThicknessMm) ||
        !near(orthotic.forefootThicknessMm, forefootThicknessMm) ||
        !near(orthotic.archHeightMm, archHeightMm) ||
        !near(orthotic.archApexRatio, archApexRatio) ||
        !near(orthotic.archUndersideReliefMm, archUndersideReliefMm) ||
        !near(orthotic.heelCupDepthMm, heelCupDepthMm) ||
        !near(orthotic.heelReliefDepthMm, heelReliefDepthMm) ||
        !near(orthotic.metatarsalPadHeightMm, metatarsalPadHeightMm) ||
        !near(orthotic.rearfootPostingDeg, rearfootPostingDeg) ||
        !near(orthotic.forefootPostingDeg, forefootPostingDeg)) {
      return false;
    }
    if (buildMode == BuildMode.gradedLattice) {
      if (lattice.goal != latticeGoal ||
          lattice.material != latticeMaterial ||
          lattice.iteration != latticeIteration ||
          !near(lattice.minWallMm, minWallMm) ||
          !near(lattice.maxWallMm, maxWallMm) ||
          !near(lattice.minCellMm, minCellMm) ||
          !near(lattice.maxCellMm, maxCellMm)) {
        return false;
      }
    }
    return true;
  }
}

/// Curated library of clinically & commercially cleared starter insole templates.
const List<InsoleTemplate> kInsoleTemplates = [
  InsoleTemplate(
    id: 'daily_comfort',
    name: 'Daily Comfort',
    tagline: 'All-day balanced cushioning',
    description:
        'Soft graded TPU 85A lattice with gentle medial arch support and neutral alignment for everyday walking and standing.',
    category: TemplateCategory.daily,
    tags: ['Sneaker', 'TPU 85A', '4 mm Toe'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.sneaker,
    baseThicknessMm: 8.0,
    forefootThicknessMm: 4.0,
    archHeightMm: 11.0,
    archApexRatio: 0.42,
    heelCupDepthMm: 5.5,
    recommendedPreset: PressurePreset.normal,
    recommendedActivity: ActivityLevel.walking,
    latticeGoal: LatticeGoal.comfort,
    latticeMaterial: LatticeMaterial.tpu85A,
    latticeIteration: LatticeIteration.wallCellAndHeight,
  ),
  InsoleTemplate(
    id: 'flat_foot_support',
    name: 'Flat Foot Support',
    tagline: 'Pes planus · medial arch control',
    description:
        'Firm medial arch vault paired with +3.5° medial rearfoot posting and supportive TPU 90A lattice to limit overpronation.',
    category: TemplateCategory.clinical,
    tags: ['Sneaker', '+3.5° Post', 'Support'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.sneaker,
    baseThicknessMm: 9.0,
    forefootThicknessMm: 4.0,
    archHeightMm: 16.5,
    archApexRatio: 0.43,
    heelCupDepthMm: 8.0,
    rearfootPostingDeg: 3.5,
    forefootPostingDeg: 1.0,
    recommendedPreset: PressurePreset.pronation,
    recommendedActivity: ActivityLevel.walking,
    latticeGoal: LatticeGoal.support,
    latticeMaterial: LatticeMaterial.tpu90A,
    latticeIteration: LatticeIteration.wallAndCell,
    minWallMm: 0.9,
    maxWallMm: 1.9,
  ),
  InsoleTemplate(
    id: 'plantar_fasciitis',
    name: 'Heel Spur & Fasciitis',
    tagline: 'Targeted calcaneal unloading',
    description:
        'Deep 10 mm heel cradle with a 4.5 mm plantar heel-spur relief recess and arch lift to offload plantar fascia strain.',
    category: TemplateCategory.clinical,
    tags: ['Wide Toe', 'Heel Relief 4.5 mm', 'Deep Cup'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.wideComfort,
    baseThicknessMm: 10.5,
    forefootThicknessMm: 4.5,
    archHeightMm: 14.0,
    archApexRatio: 0.41,
    heelCupDepthMm: 10.0,
    heelReliefDepthMm: 4.5,
    rearfootPostingDeg: 1.5,
    recommendedPreset: PressurePreset.heelPain,
    recommendedActivity: ActivityLevel.walking,
    latticeGoal: LatticeGoal.comfort,
    latticeMaterial: LatticeMaterial.tpu85A,
    latticeIteration: LatticeIteration.wallCellAndHeight,
  ),
  InsoleTemplate(
    id: 'high_arch_cushion',
    name: 'High Arch Cushion',
    tagline: 'Pes cavus · shock absorption',
    description:
        'Tall 19.5 mm arch contact dome with soft shock-absorbing lattice and gentle lateral stabilization (-2.0°) for supinated feet.',
    category: TemplateCategory.clinical,
    tags: ['Wide Toe', 'Arch 19.5 mm', 'Soft TPU'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.wideComfort,
    baseThicknessMm: 9.5,
    forefootThicknessMm: 4.5,
    archHeightMm: 19.5,
    archApexRatio: 0.44,
    heelCupDepthMm: 7.5,
    metatarsalPadHeightMm: 2.5,
    rearfootPostingDeg: -2.0,
    forefootPostingDeg: -1.5,
    recommendedPreset: PressurePreset.highArch,
    recommendedActivity: ActivityLevel.walking,
    latticeGoal: LatticeGoal.comfort,
    latticeMaterial: LatticeMaterial.tpu85A,
    latticeIteration: LatticeIteration.wallCellAndHeight,
  ),
  InsoleTemplate(
    id: 'metatarsalgia_relief',
    name: 'Metatarsal Relief',
    tagline: 'Forefoot hotspot unloading',
    description:
        'Contoured 5.5 mm teardrop metatarsal dome proximal to heads 2–4 to spread forefoot peak load across soft graded zones.',
    category: TemplateCategory.clinical,
    tags: ['Wide Toe', 'Met Pad 5.5 mm', 'Forefoot'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.wideComfort,
    baseThicknessMm: 9.0,
    forefootThicknessMm: 4.5,
    archHeightMm: 12.0,
    archApexRatio: 0.42,
    heelCupDepthMm: 6.0,
    metatarsalPadHeightMm: 5.5,
    recommendedPreset: PressurePreset.forefootHotspot,
    recommendedActivity: ActivityLevel.walking,
    latticeGoal: LatticeGoal.comfort,
    latticeMaterial: LatticeMaterial.tpu85A,
    latticeIteration: LatticeIteration.wallCellAndHeight,
  ),
  InsoleTemplate(
    id: 'running_performance',
    name: 'Running & Sport',
    tagline: 'High-impact dynamic stability',
    description:
        'Responsive TPU 90A running lattice with deep 9 mm heel stabilization, forefoot rebound, and underside relief for contoured athletic shoes.',
    category: TemplateCategory.sports,
    tags: ['Sneaker', 'Running', 'TPU 90A'],
    buildMode: BuildMode.gradedLattice,
    insoleShape: InsoleShape.sneaker,
    baseThicknessMm: 9.0,
    forefootThicknessMm: 4.5,
    archHeightMm: 12.5,
    archApexRatio: 0.42,
    archUndersideReliefMm: 2.5,
    heelCupDepthMm: 9.0,
    metatarsalPadHeightMm: 1.5,
    recommendedPreset: PressurePreset.normal,
    recommendedActivity: ActivityLevel.running,
    latticeGoal: LatticeGoal.comfort,
    latticeMaterial: LatticeMaterial.tpu90A,
    latticeIteration: LatticeIteration.wallCellAndHeight,
    minWallMm: 0.85,
    maxWallMm: 1.85,
  ),
  InsoleTemplate(
    id: 'slim_dress_shoe',
    name: 'Slim Dress / Casual',
    tagline: 'Low-volume CNC shell',
    description:
        'Ultra-thin 5.5 mm solid CNC profile with subtle arch contour and underside cavity so it fits tight dress shoes and loafers.',
    category: TemplateCategory.daily,
    tags: ['Dress', 'EVA 80A', '2.5 mm Toe'],
    buildMode: BuildMode.cncSolid,
    insoleShape: InsoleShape.dressSlim,
    defaultMaterialId: 'eva_80a',
    baseThicknessMm: 5.5,
    forefootThicknessMm: 2.5,
    archHeightMm: 9.5,
    archApexRatio: 0.42,
    archUndersideReliefMm: 2.0,
    heelCupDepthMm: 4.0,
    defaultWidthMm: 84.0,
    recommendedPreset: PressurePreset.normal,
    recommendedActivity: ActivityLevel.standing,
  ),
  InsoleTemplate(
    id: 'rigid_cnc_corrective',
    name: '3/4 Orthopedic CNC Shell',
    tagline: 'Clinical 3/4 EVA shell · behind met heads',
    description:
        'Classic clinical 3/4-length CNC EVA 80A shell with 17 mm medial arch, 11 mm deep heel cup, +4.0° rearfoot posting, and beveled front lip.',
    category: TemplateCategory.clinical,
    tags: ['3/4 Shell', 'EVA 80A', '+4.0° Post'],
    buildMode: BuildMode.cncSolid,
    insoleShape: InsoleShape.threeQuarterShell,
    defaultMaterialId: 'eva_80a',
    baseThicknessMm: 8.5,
    forefootThicknessMm: 3.5,
    archHeightMm: 17.0,
    archApexRatio: 0.42,
    archUndersideReliefMm: 3.5,
    heelCupDepthMm: 11.0,
    rearfootPostingDeg: 4.0,
    forefootPostingDeg: 1.5,
    recommendedPreset: PressurePreset.flatFoot,
    recommendedActivity: ActivityLevel.walking,
  ),
];
