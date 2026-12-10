/// Canonical physical units across the engine:
/// - Spatial coordinates: millimeters (mm), right-handed Z-up top-down insole frame
///   (heel Y = 0, toe Y = +L, base Z = 0; Right medial = -X, Left medial = +X)
/// - Pressures: kilopascals (kPa)

#[derive(Debug, Clone)]
pub struct EngineInfo {
    pub crate_version: String,
    pub target_arch: String,
    pub thread_count: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FootSide {
    Right,
    Left,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BuildMode {
    CncSolid,
    GradedLattice,
}

/// Footwear-matched 2D planform silhouette used when no custom A4 outline is supplied.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InsoleShape {
    /// Rounded athletic / sneaker liner with natural big-toe asymmetry.
    Sneaker,
    /// Broad anatomical toe box with extra hallux and 5th-toe room.
    WideComfort,
    /// Slimmer classic dress / loafer contour with smoothly rounded almond toe.
    DressSlim,
    /// Clinical 3/4-length orthopedic shell terminating behind the metatarsal heads.
    ThreeQuarterShell,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportFormat {
    BinaryStl,
    WavefrontObj,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LatticeGoal {
    Comfort,
    Support,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LatticeMaterial {
    Tpu85A,
    Tpu90A,
    Tpu95A,
}

impl LatticeMaterial {
    /// Bulk elastic modulus Es (MPa) for Gibson-Ashby E* = Es * (rho*)^2.
    pub fn bulk_modulus_mpa(self) -> f32 {
        match self {
            LatticeMaterial::Tpu85A => 12.0,
            LatticeMaterial::Tpu90A => 18.0,
            LatticeMaterial::Tpu95A => 25.0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ActivityLevel {
    Standing,
    Walking,
    Running,
}

impl ActivityLevel {
    pub fn pressure_scale(self) -> f32 {
        match self {
            ActivityLevel::Standing => 0.45,
            ActivityLevel::Walking => 1.0,
            ActivityLevel::Running => 1.6,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PressurePreset {
    Normal,
    FlatFoot,
    HighArch,
    HeelPain,
    ForefootHotspot,
    Supination,
    Pronation,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LatticeIteration {
    /// Fixed 8 mm cell, wall thickness follows pressure.
    WallOnly,
    /// Continuous phase-field cell size + wall thickness follow pressure.
    WallAndCell,
    /// Wall + cell size + local cushioning height boost under pressure peaks.
    WallCellAndHeight,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum A4DetectionMode {
    /// Automatically detects 4 fiducial corner markers first, falling back to plain white A4 paper.
    Auto,
    /// Requires the 4 printed corner squares of the OY Designer A4 calibration sheet.
    FiducialMarkers,
    /// Detects a plain white A4 sheet against a darker background.
    PlainPaper,
}

#[derive(Debug, Clone)]
pub struct Point2D {
    pub x: f32,
    pub y: f32,
}

/// Closed 1:1 insole contour in canonical millimeters (heel at Y = 0, toe at Y = length_mm, X centered near 0).
#[derive(Debug, Clone)]
pub struct Outline2D {
    pub points_mm: Vec<Point2D>,
    pub length_mm: f32,
    pub width_mm: f32,
    pub heel_width_mm: f32,
    pub area_cm2: f32,
}

#[derive(Debug, Clone)]
pub struct CaptureOptions {
    pub detection_mode: A4DetectionMode,
    /// Segmentation threshold bias in [-0.4, 0.4]; 0.0 uses automatic Otsu threshold.
    pub threshold_bias: f32,
    /// Flips heel/toe orientation if auto-detection picked the wrong end.
    pub flip_heel_toe: bool,
    /// Mirrors X axis (left <-> right foot).
    pub mirror_x: bool,
}

#[derive(Debug, Clone)]
pub struct A4CaptureResult {
    pub outline: Outline2D,
    /// Which A4 rectification mode succeeded ("fiducial_markers" or "plain_paper").
    pub detected_method: String,
    /// Annotated PNG preview of the rectified A4 sheet (420 x 594 px, 2 px/mm) with contour overlay.
    pub preview_png: Vec<u8>,
    /// Transparent RGBA PNG of only the extracted reference insole, PCA-aligned to canonical mm
    /// `[aligned_x_min_mm .. aligned_x_max_mm] x [0 .. outline.length_mm]` (row 0 = heel Y=0).
    pub aligned_insole_png: Vec<u8>,
    pub aligned_x_min_mm: f32,
    pub aligned_x_max_mm: f32,
}

/// Single-foot canonical plantar pressure map (kPa, row 0 = heel, row ny-1 = toe, top-down X)
/// carrying its true 1:1 physical sensor footprint dimensions (`width_mm × length_mm`).
#[derive(Debug, Clone)]
pub struct ImportedPressureMap {
    pub nx: u32,
    pub ny: u32,
    /// True physical footprint width (mm) derived from the sensor mat pitch (e.g. 452x344 mm / 64x32).
    pub width_mm: f32,
    /// True physical footprint length (mm) derived from the sensor mat pitch.
    pub length_mm: f32,
    /// Row-major (y * nx + x) plantar pressure values in kPa.
    pub pressure_kpa: Vec<f32>,
    pub peak_kpa: f32,
    pub mean_kpa: f32,
}

/// Parsed clinical plantar pressure recording (supports dual-foot JSON mats, single CSV, or heatmap image).
#[derive(Debug, Clone)]
pub struct PressureImportResult {
    pub title: String,
    pub frame_count: u32,
    pub duration_ms: u32,
    pub detected_weight_kg: Option<f32>,
    pub detected_activity: Option<ActivityLevel>,
    pub left_foot: Option<ImportedPressureMap>,
    pub right_foot: Option<ImportedPressureMap>,
    /// Annotated preview PNG showing the imported pressure map(s).
    pub preview_png: Vec<u8>,
}

/// Plantar height-field extracted from a 3D foot scan (STL / OBJ / PLY) in canonical mm.
#[derive(Debug, Clone)]
pub struct ScanHeightField {
    pub nx: u32,
    pub ny: u32,
    pub length_mm: f32,
    pub width_mm: f32,
    pub max_arch_height_mm: f32,
    /// Row-major (y * nx + x) plantar arch elevation above contact plane (mm).
    pub height_mm: Vec<f32>,
    /// Binary contact/footprint coverage mask (1 = valid scan sample, 0 = outside scan).
    pub mask: Vec<u8>,
}

/// Lightweight decimated full-foot 3D mesh (mm, heel Y = 0, plantar floor Z = 0)
/// for translucent ghosted 3D visualization in the editor viewports.
#[derive(Debug, Clone)]
pub struct ScanPreviewMesh {
    /// Flat XYZ vertex positions in canonical millimeters: [x0, y0, z0, ...].
    pub vertices_mm: Vec<f32>,
    /// Triangle index triples into `vertices_mm`.
    pub indices: Vec<u32>,
}

/// Result of importing and projecting a 3D foot scan mesh onto the plantar plane.
#[derive(Debug, Clone)]
pub struct ScanImportResult {
    pub file_label: String,
    pub triangle_count: u32,
    pub detected_side: Option<FootSide>,
    pub height_field: ScanHeightField,
    /// Full-foot decimated 3D mesh for translucent ghosted overlay and independent scan viewer.
    pub ghost_mesh: ScanPreviewMesh,
    /// Top-down elevation heatmap PNG preview of the plantar scan surface.
    pub preview_png: Vec<u8>,
}

/// 2D rigid alignment transform (rotation + mm shift + flip/mirror) for overlaying
/// imported pressure maps or 3D foot scans onto the canonical insole frame.
#[derive(Debug, Clone)]
pub struct LayerAlignment {
    /// Rotation around insole center in degrees (-45..+45, CCW positive).
    pub rotation_deg: f32,
    /// Horizontal shift in millimeters (-30..+30).
    pub offset_x_mm: f32,
    /// Longitudinal shift in millimeters (-30..+30).
    pub offset_y_mm: f32,
    pub flip_y: bool,
    pub mirror_x: bool,
}

impl Default for LayerAlignment {
    fn default() -> Self {
        Self {
            rotation_deg: 0.0,
            offset_x_mm: 0.0,
            offset_y_mm: 0.0,
            flip_y: false,
            mirror_x: false,
        }
    }
}

#[derive(Debug, Clone)]
pub struct DesignParams {
    // Orthotic geometry (mm / deg)
    pub foot_side: FootSide,
    pub insole_shape: InsoleShape,
    pub foot_length_mm: f32,
    pub foot_width_mm: f32,
    pub base_thickness_mm: f32,
    /// Forefoot / toe-zone base thickness (mm); smoothly tapers down from `base_thickness_mm`.
    pub forefoot_thickness_mm: f32,
    pub arch_height_mm: f32,
    /// Lateral longitudinal arch adjustment (-2..+4 mm, default 0.0).
    pub lateral_arch_mm: f32,
    /// Longitudinal arch apex position along insole length in [0.34, 0.50] (default 0.42).
    pub arch_apex_ratio: f32,
    /// Optional underside cavity carved beneath the medial arch (mm) for shoes with a built-in arch bump.
    pub arch_underside_relief_mm: f32,
    /// Raised medial midfoot containment wall / flange (mm, default 0.0).
    pub medial_flange_mm: f32,
    /// Raised lateral midfoot containment wall / flange (mm, default 0.0).
    pub lateral_flange_mm: f32,
    pub heel_cup_depth_mm: f32,
    /// Smooth plantar recess under medial calcaneal tubercle for heel-spur offloading (mm).
    pub heel_relief_depth_mm: f32,
    /// Smooth teardrop calcaneal cushion / lift pad height (mm, default 0.0).
    pub heel_pad_height_mm: f32,
    /// Smooth teardrop dome proximal to metatarsal heads 2-4 (mm).
    pub metatarsal_pad_height_mm: f32,
    /// Rearfoot wedge angle: positive = medial/supination, negative = lateral/pronation (degrees).
    pub rearfoot_posting_deg: f32,
    /// Forefoot wedge angle: positive = medial/supination, negative = lateral/pronation (degrees).
    pub forefoot_posting_deg: f32,
    pub build_mode: BuildMode,
    /// Optional 1:1 real insole outline captured from an A4 sheet photo.
    pub custom_outline: Option<Outline2D>,
    /// Optional imported real plantar pressure map (kPa) overriding synthetic preset.
    pub custom_pressure: Option<ImportedPressureMap>,
    /// Alignment transform applied when mapping imported pressure onto the insole.
    pub pressure_alignment: LayerAlignment,
    /// Optional imported 3D foot scan plantar height-field (mm).
    pub scan_height_field: Option<ScanHeightField>,
    /// Alignment transform applied when projecting the 3D foot scan onto the insole.
    pub scan_alignment: LayerAlignment,
    /// Blend weight in [0, 1] between parametric arch/heel contour (0) and 3D foot scan plantar surface (1).
    pub scan_blend: f32,
    /// Smooth ceiling (mm) for scan elevation above plantar contact plane so upper foot walls are ignored.
    pub scan_max_height_mm: f32,
    /// Gaussian smoothing radius (in scan grid cells, 1.0..6.0) for smooth orthotic surface fitting.
    pub scan_smoothness: f32,

    // Patient & pressure scaling
    pub body_mass_kg: f32,
    pub activity: ActivityLevel,
    pub pressure_preset: PressurePreset,

    // Graded lattice parameters (used when build_mode == GradedLattice)
    pub lattice_goal: LatticeGoal,
    pub lattice_material: LatticeMaterial,
    /// Active material elastic modulus (MPa) from the user's Material Library (> 0 overrides enum default).
    pub material_modulus_mpa: f32,
    /// Active material density (g/cm³) from the user's Material Library (> 0 overrides default 1.2 g/cm³).
    pub material_density_g_cm3: f32,
    pub lattice_iteration: LatticeIteration,
    pub voxel_size_mm: f32,
    pub min_wall_mm: f32,
    pub max_wall_mm: f32,
    pub min_cell_mm: f32,
    pub max_cell_mm: f32,
}

#[derive(Debug, Clone)]
pub struct MeshData {
    /// Flat XYZ vertex positions in millimeters: [x0, y0, z0, x1, y1, z1, ...].
    pub vertices_mm: Vec<f32>,
    /// Triangle index triples into vertices_mm.
    pub indices: Vec<u32>,
    /// Per-vertex scalar in [0, 1] (density for lattice, normalized elevation for CNC solid).
    pub scalars: Vec<f32>,
    pub volume_cm3: f32,
    pub triangle_count: u32,
}

#[derive(Debug, Clone)]
pub struct DesignMetrics {
    pub peak_pressure_kpa: f32,
    pub mean_pressure_kpa: f32,
    pub min_cell_mm: f32,
    pub max_cell_mm: f32,
    pub min_wall_mm: f32,
    pub max_wall_mm: f32,
    pub min_rho: f32,
    pub max_rho: f32,
    pub min_stiffness_mpa: f32,
    pub max_stiffness_mpa: f32,
    pub peak_deflection_mm: f32,
    pub median_deflection_mm: f32,
    pub min_height_mm: f32,
    pub max_height_mm: f32,
    pub max_underside_relief_mm: f32,
    pub volume_cm3: f32,
    pub est_tpu_mass_g: f32,
    pub triangle_count: u32,
}

#[derive(Debug, Clone)]
pub struct DesignMapGrid {
    pub nx: u32,
    pub ny: u32,
    /// Foot mask: 1 = inside insole, 0 = outside.
    pub mask: Vec<u8>,
    pub pressure_kpa: Vec<f32>,
    pub cell_mm: Vec<f32>,
    pub wall_mm: Vec<f32>,
    pub rho: Vec<f32>,
}

#[derive(Debug, Clone)]
pub struct DesignBuildResult {
    pub mesh: MeshData,
    pub metrics: DesignMetrics,
    pub maps: DesignMapGrid,
}
