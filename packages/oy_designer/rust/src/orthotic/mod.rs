//! Parametric orthotic insole top & underside surfaces, 3D scan height blending, and solid SDF
//! (mm, right-handed Z-up top-down frame: heel Y = 0, toe Y = +L, base Z = 0, Right medial = -X, Left medial = +X).

use rayon::prelude::*;

use crate::model::{
    BuildMode, DesignParams, FootSide, InsoleShape, LayerAlignment, Outline2D, Point2D,
    ScanHeightField,
};
use crate::pressure::{gaussian_blur_2d, sample_bilinear};

/// Rounded top perimeter fillet radius (mm).
pub const TOP_EDGE_FILLET_MM: f32 = 1.1;
/// Constant physical wall thickness (mm) of the raised U-shaped heel cup rim.
pub const HEEL_CUP_WALL_MM: f32 = 3.0;

/// Effective physical length (mm) of the generated insole (3/4 shell ends at ~72% of foot length).
#[inline]
pub fn effective_insole_length_mm(
    foot_length_mm: f32,
    shape: InsoleShape,
    custom_outline: Option<&Outline2D>,
) -> f32 {
    if let Some(ol) = custom_outline {
        ol.length_mm.max(10.0)
    } else if shape == InsoleShape::ThreeQuarterShell {
        (foot_length_mm * 0.72).max(100.0)
    } else {
        foot_length_mm.max(100.0)
    }
}

#[inline]
fn hermite_curve(v: f32, pts: &[(f32, f32)]) -> f32 {
    if v <= pts[0].0 {
        return pts[0].1;
    }
    let last = pts.len() - 1;
    if v >= pts[last].0 {
        return pts[last].1;
    }
    for i in 0..last {
        let (v0, y0) = pts[i];
        let (v1, y1) = pts[i + 1];
        if v >= v0 && v <= v1 {
            let dv = (v1 - v0).max(1e-6);
            let t = (v - v0) / dv;
            let m0 = if i == 0 {
                0.0
            } else {
                (pts[i + 1].1 - pts[i - 1].1) / (pts[i + 1].0 - pts[i - 1].0) * dv
            };
            let m1 = if i + 1 == last {
                0.0
            } else {
                (pts[i + 2].1 - pts[i].1) / (pts[i + 2].0 - pts[i].0) * dv
            };
            let t2 = t * t;
            let t3 = t2 * t;
            return (2.0 * t3 - 3.0 * t2 + 1.0) * y0
                + (t3 - 2.0 * t2 + t) * m0
                + (-2.0 * t3 + 3.0 * t2) * y1
                + (t3 - t2) * m1;
        }
    }
    pts[last].1
}

/// Returns normalized `(x_lat, x_med)` in width fractions for a left foot (medial = +X, lateral = -X)
/// at normalized length `v in [0, 1]`. Uses true elliptical heel arcs, Hermite midfoot waist curves,
/// and C1-smooth asymmetric superellipse toe boxes so neither heel nor toe is ever pointy.
#[inline]
pub fn insole_normalized_bounds(v: f32, shape: InsoleShape) -> (f32, f32) {
    let v = v.clamp(0.0, 1.0);
    const SNEAKER_LAT: [(f32, f32); 5] = [
        (0.13, -0.340),
        (0.26, -0.345),
        (0.42, -0.375),
        (0.58, -0.450),
        (0.71, -0.475),
    ];
    const SNEAKER_MED: [(f32, f32); 5] = [
        (0.13, 0.340),
        (0.25, 0.325),
        (0.38, 0.310),
        (0.54, 0.425),
        (0.71, 0.525),
    ];
    const WIDE_LAT: [(f32, f32); 5] = [
        (0.13, -0.360),
        (0.28, -0.375),
        (0.45, -0.415),
        (0.60, -0.475),
        (0.72, -0.495),
    ];
    const WIDE_MED: [(f32, f32); 5] = [
        (0.13, 0.360),
        (0.26, 0.350),
        (0.40, 0.345),
        (0.56, 0.440),
        (0.72, 0.505),
    ];
    const DRESS_LAT: [(f32, f32); 5] = [
        (0.12, -0.310),
        (0.25, -0.315),
        (0.40, -0.335),
        (0.56, -0.425),
        (0.69, -0.470),
    ];
    const DRESS_MED: [(f32, f32); 5] = [
        (0.12, 0.310),
        (0.25, 0.290),
        (0.38, 0.260),
        (0.54, 0.395),
        (0.69, 0.530),
    ];
    const SHELL_LAT: [(f32, f32); 5] = [
        (0.16, -0.350),
        (0.34, -0.365),
        (0.52, -0.410),
        (0.68, -0.460),
        (0.80, -0.480),
    ];
    const SHELL_MED: [(f32, f32); 5] = [
        (0.16, 0.350),
        (0.34, 0.330),
        (0.50, 0.350),
        (0.66, 0.465),
        (0.80, 0.520),
    ];

    let (v_h, hw_h, v_t, x_apex, p_med, p_lat, lat_pts, med_pts): (
        f32,
        f32,
        f32,
        f32,
        f32,
        f32,
        &[(f32, f32)],
        &[(f32, f32)],
    ) = match shape {
        InsoleShape::Sneaker => (0.13, 0.34, 0.71, 0.14, 2.35, 1.85, &SNEAKER_LAT, &SNEAKER_MED),
        InsoleShape::WideComfort => (0.13, 0.36, 0.72, 0.11, 2.60, 2.15, &WIDE_LAT, &WIDE_MED),
        InsoleShape::DressSlim => (0.12, 0.31, 0.69, 0.08, 2.10, 1.75, &DRESS_LAT, &DRESS_MED),
        InsoleShape::ThreeQuarterShell => {
            (0.16, 0.35, 0.80, 0.05, 2.70, 2.40, &SHELL_LAT, &SHELL_MED)
        }
    };

    if v <= 0.0 {
        return (0.0, 0.0);
    }
    if v >= 1.0 {
        return (x_apex, x_apex);
    }
    if v < v_h {
        let s = (v_h - v) / v_h;
        let e = (1.0 - s * s).max(0.0).sqrt();
        return (-hw_h * e, hw_h * e);
    }
    if v > v_t {
        let s = ((v - v_t) / (1.0 - v_t)).clamp(0.0, 1.0);
        let e_med = (1.0 - s.powf(p_med)).max(0.0).powf(1.0 / p_med);
        let e_lat = (1.0 - s.powf(p_lat)).max(0.0).powf(1.0 / p_lat);
        let xl0 = lat_pts[lat_pts.len() - 1].1;
        let xm0 = med_pts[med_pts.len() - 1].1;
        return (
            x_apex + (xl0 - x_apex) * e_lat,
            x_apex + (xm0 - x_apex) * e_med,
        );
    }
    (hermite_curve(v, lat_pts), hermite_curve(v, med_pts))
}

/// Returns half-width (mm) and X-center (mm) of the insole outline for a left foot (medial = +X).
#[inline]
pub fn anatomical_cross_section(v: f32, width_mm: f32, shape: InsoleShape) -> (f32, f32) {
    let (x_lat, x_med) = insole_normalized_bounds(v, shape);
    let half_w = 0.5 * (x_med - x_lat) * width_mm;
    let center_x = 0.5 * (x_med + x_lat) * width_mm;
    (half_w.max(1.5), center_x)
}

/// Top-down Z-up side-aware anatomical cross section (Right medial = -X, Left medial = +X).
#[inline]
pub fn anatomical_cross_section_for_side(
    v: f32,
    width_mm: f32,
    side: FootSide,
    shape: InsoleShape,
) -> (f32, f32) {
    let (half_w, cx) = anatomical_cross_section(v, width_mm, shape);
    match side {
        FootSide::Right => (half_w, -cx),
        FootSide::Left => (half_w, cx),
    }
}

/// Ray-casting point-in-polygon test in canonical millimeter space.
#[inline]
pub fn point_in_polygon(x: f32, y: f32, pts: &[Point2D]) -> bool {
    let n = pts.len();
    if n < 3 {
        return false;
    }
    let mut inside = false;
    let mut j = n - 1;
    for i in 0..n {
        let xi = pts[i].x;
        let yi = pts[i].y;
        let xj = pts[j].x;
        let yj = pts[j].y;
        let crosses = (yi > y) != (yj > y);
        if crosses {
            let x_int = (xj - xi) * (y - yi) / (yj - yi + 1e-12) + xi;
            if x < x_int {
                inside = !inside;
            }
        }
        j = i;
    }
    inside
}

/// Computes the local half-width and X-center (mm) of a captured `Outline2D` polygon at height `y_mm`.
pub fn outline_cross_section_at_y(y_mm: f32, outline: &Outline2D) -> (f32, f32) {
    let pts = &outline.points_mm;
    let n = pts.len();
    if n < 3 {
        return (0.5 * outline.width_mm.max(10.0), 0.0);
    }
    let mut poly_y_min = f32::INFINITY;
    let mut poly_y_max = f32::NEG_INFINITY;
    let mut tip_lo_x = 0.0f32;
    let mut tip_hi_x = 0.0f32;
    for pt in pts {
        if pt.y < poly_y_min {
            poly_y_min = pt.y;
            tip_lo_x = pt.x;
        }
        if pt.y > poly_y_max {
            poly_y_max = pt.y;
            tip_hi_x = pt.x;
        }
    }
    let span_y = (poly_y_max - poly_y_min).max(1.0);
    let eps = (0.002 * span_y).clamp(0.02, 0.25);
    let y = y_mm.clamp(poly_y_min + eps, poly_y_max - eps);

    let mut x_min = f32::INFINITY;
    let mut x_max = f32::NEG_INFINITY;
    let mut j = n - 1;
    for i in 0..n {
        let yi = pts[i].y;
        let yj = pts[j].y;
        if (yi <= y && yj >= y) || (yj <= y && yi >= y) {
            let denom = yj - yi;
            if denom.abs() > 1e-6 {
                let t = ((y - yi) / denom).clamp(0.0, 1.0);
                let xi = pts[i].x + t * (pts[j].x - pts[i].x);
                x_min = x_min.min(xi);
                x_max = x_max.max(xi);
            }
        }
        j = i;
    }
    if x_min.is_finite() && x_max >= x_min {
        ((0.5 * (x_max - x_min)).max(0.5), 0.5 * (x_min + x_max))
    } else {
        let tip_x = if (y_mm - poly_y_min).abs() <= (y_mm - poly_y_max).abs() {
            tip_lo_x
        } else {
            tip_hi_x
        };
        (0.5, tip_x)
    }
}

/// Pre-fits a raw plantar 3D scan height-field into a smooth, orthotic-ready surface:
/// 1. Softly caps elevation via `max_h * tanh(z / max_h)` so only the contact zone and arch vault drive shape.
/// 2. Applies multi-pass Gaussian smoothing (`scan_smoothness`) to remove raw scan ripples and edges.
pub fn prepare_fitted_scan_field(
    sf: &ScanHeightField,
    max_height_mm: f32,
    smoothness: f32,
) -> Vec<f32> {
    let nx = sf.nx as usize;
    let ny = sf.ny as usize;
    let cap = max_height_mm.clamp(4.0, 28.0);
    let mut capped = vec![0.0f32; nx * ny];
    for q in 0..(nx * ny) {
        if sf.mask[q] != 0 {
            let z = sf.height_mm[q].max(0.0);
            // Smooth saturation: nearly linear near contact surface (0..cap*0.6), gently levels off above cap.
            capped[q] = cap * (z / cap).tanh();
        }
    }
    let sigma = smoothness.clamp(0.8, 7.0);
    // Two Gaussian passes produce an ultra-smooth, C2-like orthotic loft rather than a noisy scan copy.
    let pass1 = gaussian_blur_2d(&capped, nx, ny, sigma);
    gaussian_blur_2d(&pass1, nx, ny, sigma * 0.7)
}

/// Smooth anatomical plantar support envelope in [0, 1]:
/// keeps full weight under the medial/central arch vault and contact bowl, while smoothly tapering to 0
/// along the outer lateral edge, forefoot/toe perimeter, and extreme rear rim so outer scan walls
/// never curl the insole perimeter upward.
#[inline]
fn plantar_scan_envelope(u_med: f32, v: f32) -> f32 {
    let smoothstep = |edge0: f32, edge1: f32, x: f32| -> f32 {
        let t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
        t * t * (3.0 - 2.0 * t)
    };

    // Lateral outer edge roll-off: u_med = -1 (outer lateral border) -> 0, u_med >= -0.25 -> 1
    let lat_w = smoothstep(-0.92, -0.22, u_med);
    // Slight roll-off at extreme medial border (u_med > 0.88) to avoid sharp vertical medial cliff
    let med_edge_w = 1.0 - 0.35 * smoothstep(0.84, 1.0, u_med);
    // Forefoot/toe roll-off: tapers smoothly past metatarsal heads (v = 0.64 -> 0.84) so toes stay flat
    let fore_w = 1.0 - smoothstep(0.62, 0.82, v);
    // Extreme rear heel edge roll-off (v = 0.02 -> 0.16) so heel cup slider stays cleanly in charge of heel rim
    let heel_w = smoothstep(0.03, 0.17, v);

    (lat_w * med_edge_w * fore_w * heel_w).clamp(0.0, 1.0)
}

/// Evaluates both the underside relief height `z_bottom_mm` and top orthotic surface height `z_top_mm`
/// at physical coordinates `(x_mm, y_mm)`, optionally blending a pre-fitted & aligned 3D foot scan surface.
/// Pass `d_in_mm` (exact physical inward distance in mm from the outer insole contour, `>= 0`) so the
/// heel cup rim maintains a true constant physical wall thickness all the way around the heel.
#[inline]
pub fn evaluate_orthotic_surfaces_mm(
    x_mm: f32,
    y_mm: f32,
    p: &DesignParams,
    fitted_scan: Option<&[f32]>,
    d_in_mm: Option<f32>,
) -> (f32, f32) {
    let (u_geom, v_shape, v_anat, width_mm, cx_insole) = if let Some(ref outline) = p.custom_outline {
        let len = outline.length_mm.max(1.0);
        let v = (y_mm / len).clamp(0.0, 1.0);
        let (half_w, cx) = outline_cross_section_at_y(y_mm, outline);
        let u = ((x_mm - cx) / half_w.max(1.0)).clamp(-1.2, 1.2);
        (u, v, v, outline.width_mm, 0.0)
    } else {
        let eff_len = effective_insole_length_mm(p.foot_length_mm, p.insole_shape, None);
        let v_shape = (y_mm / eff_len).clamp(0.0, 1.0);
        let v_anat = (y_mm / p.foot_length_mm.max(1.0)).clamp(0.0, 1.0);
        let (half_w, cx) =
            anatomical_cross_section_for_side(v_shape, p.foot_width_mm, p.foot_side, p.insole_shape);
        let u = ((x_mm - cx) / half_w.max(1.0)).clamp(-1.2, 1.2);
        (u, v_shape, v_anat, p.foot_width_mm, 0.0)
    };

    // Top-down Z-up anatomy: Right foot medial = -X, Left foot medial = +X.
    let u_med = match p.foot_side {
        FootSide::Right => -u_geom,
        FootSide::Left => u_geom,
    };

    let scan_h = match (p.scan_height_field.as_ref(), fitted_scan) {
        (Some(sf), Some(smooth_grid)) => {
            // Sample in the scan's own fixed 1:1 physical mm frame (heel Y = 0, width = sf.width_mm,
            // length = sf.length_mm) so changing insole length/width NEVER stretches or shifts the scan.
            let raw_h = sample_aligned_scan_height(
                sf,
                smooth_grid,
                x_mm - cx_insole,
                y_mm,
                p.foot_side,
                &p.scan_alignment,
            );
            // Guard the insole's outer lateral perimeter so lateral edges stay flat even under shift.
            let lat_t = ((u_med - (-0.94)) / ((-0.38) - (-0.94))).clamp(0.0, 1.0);
            let insole_lat_guard = lat_t * lat_t * (3.0 - 2.0 * lat_t);
            Some(raw_h * insole_lat_guard)
        }
        _ => None,
    };

    evaluate_surfaces_uv_mm(u_med, v_anat, v_shape, p, width_mm, scan_h, d_in_mm)
}

#[inline]
fn sample_aligned_scan_height(
    sf: &ScanHeightField,
    smooth_grid: &[f32],
    x_rel_mm: f32,
    y_mm: f32,
    foot_side: FootSide,
    align: &LayerAlignment,
) -> f32 {
    let nx = sf.nx as usize;
    let ny = sf.ny as usize;
    if nx < 2 || ny < 2 {
        return 0.0;
    }

    // Scan stays in its exact 1:1 physical millimeter dimensions, anchored at heel Y = 0.
    let scan_len_mm = sf.length_mm.max(1.0);
    let scan_wid_mm = sf.width_mm.max(1.0);

    let rad = (-align.rotation_deg.clamp(-60.0, 60.0)).to_radians();
    let (sin_r, cos_r) = rad.sin_cos();
    let dx = x_rel_mm - align.offset_x_mm;
    let dy = (y_mm - 0.5 * scan_len_mm) - align.offset_y_mm;
    let rx = dx * cos_r - dy * sin_r;
    let ry = dx * sin_r + dy * cos_r;

    let mut u_norm = 0.5 + rx / scan_wid_mm;
    let mut v_norm = 0.5 + ry / scan_len_mm;
    if align.mirror_x {
        u_norm = 1.0 - u_norm;
    }
    if align.flip_y {
        v_norm = 1.0 - v_norm;
    }
    if !(0.0..=1.0).contains(&u_norm) || !(0.0..=1.0).contains(&v_norm) {
        return 0.0;
    }

    let fx = u_norm * (nx - 1) as f32;
    let fy = v_norm * (ny - 1) as f32;
    let raw = sample_bilinear(smooth_grid, nx, ny, fx, fy).max(0.0);

    // Apply the plantar contact/arch envelope in the scan's own fixed anatomical coordinates.
    let u_scan_geom = (2.0 * rx / scan_wid_mm).clamp(-1.0, 1.0);
    let u_scan_med = match foot_side {
        FootSide::Right => -u_scan_geom,
        FootSide::Left => u_scan_geom,
    };
    let v_scan = (0.5 + ry / scan_len_mm).clamp(0.0, 1.0);
    raw * plantar_scan_envelope(u_scan_med, v_scan)
}

/// Evaluates `(z_bottom_mm, z_top_mm)` at anatomical coordinates:
/// - `u_med` in [-1, 1] (lateral = -1, medial = +1)
/// - `v` in [0, 1] along full foot length (heel = 0, navicular ~= 0.42, met ball ~= 0.70, toe = 1)
/// - `v_shape` in [0, 1] along actual insole shell length (used for 3/4-shell distal lip bevel)
#[inline]
pub fn evaluate_surfaces_uv_mm(
    u_med: f32,
    v: f32,
    v_shape: f32,
    p: &DesignParams,
    width_mm: f32,
    scan_height_mm: Option<f32>,
    d_in_mm: Option<f32>,
) -> (f32, f32) {
    let rear_base = p.base_thickness_mm.max(2.5);
    let fore_base = p.forefoot_thickness_mm.clamp(2.0, rear_base);
    // Smooth heel/midfoot -> forefoot thickness taper (like real CNC EVA & 3D-printed insoles).
    let taper_t = ((v - 0.52) / 0.28).clamp(0.0, 1.0);
    let taper_s = taper_t * taper_t * (3.0 - 2.0 * taper_t);
    let mut base = rear_base + (fore_base - rear_base) * taper_s;

    // 3/4 orthopedic shell: smooth beveled front distal lip so the foot transitions seamlessly.
    if p.custom_outline.is_none() && p.insole_shape == InsoleShape::ThreeQuarterShell {
        let bevel_t = ((v_shape - 0.80) / 0.20).clamp(0.0, 1.0);
        let bevel_s = bevel_t * bevel_t * (3.0 - 2.0 * bevel_t);
        let min_lip = match p.build_mode {
            BuildMode::CncSolid => 2.2,
            BuildMode::GradedLattice => 3.6,
        };
        base = base + (min_lip - base) * bevel_s;
    }

    let apex = p.arch_apex_ratio.clamp(0.32, 0.52);

    // 1. Medial longitudinal arch mound
    let arch_v = (-(v - apex).powi(2) / 0.024).exp();
    let arch_u = ((u_med + 0.25) / 1.25).clamp(0.0, 1.0).powf(1.4);
    let arch = p.arch_height_mm.max(0.0) * arch_v * arch_u;

    // 2. Heel cup: constant-wall-thickness anatomical U-shaped calcaneal cup.
    // Driven by exact physical inward distance `d_in_mm` from the outer perimeter so the raised
    // heel rim has a uniform ~3.0 mm wall thickness and 100% constant height all the way around
    // the rear horseshoe (left, 7 o'clock, rear center, 5 o'clock, right), curving smoothly down
    // over a 14 mm ergonomic concave bowl wall into the flat calcaneal heel seat.
    let heel_half_w = (0.34 * width_mm).max(20.0);
    let dist_in = d_in_mm.unwrap_or_else(|| {
        let v_c = 0.13f32;
        let rear_dv = (v_c - v).max(0.0) / v_c;
        let r_bowl = (u_med * u_med + rear_dv * rear_dv).sqrt().clamp(0.0, 1.0);
        (1.0 - r_bowl) * heel_half_w
    });
    let wall_t = HEEL_CUP_WALL_MM; // constant rim wall thickness (mm)
    let bowl_outer = (wall_t + 14.5).min(heel_half_w * 0.78);
    let s_bowl = ((dist_in - wall_t) / (bowl_outer - wall_t).max(3.0)).clamp(0.0, 1.0);
    // Quintic C2-smooth transition: flat zero-slope rim plateau at s=0, smooth concave wall, flat zero-slope seat at s=1
    let smooth_s = s_bowl * s_bowl * s_bowl * (s_bowl * (s_bowl * 6.0 - 15.0) + 10.0);
    let cup_wall_profile = 1.0 - smooth_s;

    // Maintain 100% full cup height everywhere behind v <= 0.135, then C2-smoothly taper into midfoot (0.135..0.335)
    let f_t = ((v - 0.135) / 0.20).clamp(0.0, 1.0);
    let forward_fade = 1.0 - f_t * f_t * f_t * (f_t * (f_t * 6.0 - 15.0) + 10.0);
    let heel_cup = p.heel_cup_depth_mm.max(0.0) * cup_wall_profile * forward_fade;

    // Blend parametric arch + heel contour with imported 3D foot scan plantar surface if provided.
    let parametric_contour = arch + heel_cup;
    let contoured_elevation = if let Some(sh) = scan_height_mm {
        let alpha = p.scan_blend.clamp(0.0, 1.0);
        (1.0 - alpha) * parametric_contour + alpha * sh
    } else {
        parametric_contour
    };

    // 3. Lateral longitudinal arch adjustment (-2..+4 mm) and midfoot containment flanges
    let lat_arch_v = (-(v - 0.39).powi(2) / 0.022).exp();
    let lat_arch_u = ((-u_med - 0.05) / 0.95).clamp(0.0, 1.0).powf(1.4);
    let lateral_arch = p.lateral_arch_mm.clamp(-4.0, 8.0) * lat_arch_v * lat_arch_u;

    let mf_v = (-(v - 0.39).powi(2) / 0.028).exp();
    let mf_u = ((u_med - 0.58) / 0.42).clamp(0.0, 1.0).powf(2.2);
    let medial_flange = p.medial_flange_mm.clamp(0.0, 16.0) * mf_v * mf_u;

    let lf_v = (-(v - 0.38).powi(2) / 0.030).exp();
    let lf_u = ((-u_med - 0.58) / 0.42).clamp(0.0, 1.0).powf(2.2);
    let lateral_flange = p.lateral_flange_mm.clamp(0.0, 16.0) * lf_v * lf_u;

    // 4. Metatarsal pad: smooth anatomical teardrop dome proximal to metatarsal heads 2-4
    let met_dv = (v - 0.60) / 0.068;
    let met_du = (u_med - 0.05) / 0.40;
    let met_pad = p.metatarsal_pad_height_mm.max(0.0)
        * (-0.5 * (met_dv * met_dv + met_du * met_du)).exp();

    // 5. Heel pad (calcaneal cushion/lift) & heel-spur relief recess
    let hp_dv = (v - 0.13) / 0.055;
    let hp_du = u_med / 0.42;
    let heel_pad = p.heel_pad_height_mm.clamp(0.0, 12.0)
        * (-0.5 * (hp_dv * hp_dv + hp_du * hp_du)).exp();

    let hr_dv = (v - 0.14) / 0.048;
    let hr_du = (u_med - 0.08) / 0.34;
    let heel_relief = p.heel_relief_depth_mm.max(0.0)
        * (-0.5 * (hr_dv * hr_dv + hr_du * hr_du)).exp();

    // 6. Dual posting: smooth sigmoid blend between rearfoot posting (v < 0.50) and forefoot posting (v > 0.55)
    let half_w = 0.5 * width_mm;
    let blend = ((v - 0.45) / 0.18).clamp(0.0, 1.0);
    let smooth_blend = blend * blend * (3.0 - 2.0 * blend);
    let rear_w = 1.0 - smooth_blend;
    let fore_w = smooth_blend;

    let rear_rad = p.rearfoot_posting_deg.clamp(-12.0, 12.0).to_radians();
    let fore_rad = p.forefoot_posting_deg.clamp(-12.0, 12.0).to_radians();
    let posting_raw = u_med * half_w * (rear_w * rear_rad.tan() + fore_w * fore_rad.tan());
    let posting = posting_raw.max(-base * 0.45);

    let z_top = (base
        + contoured_elevation
        + lateral_arch
        + medial_flange
        + lateral_flange
        + met_pad
        + heel_pad
        + posting
        - heel_relief)
        .max(2.0);

    // 6. Optional underside arch relief cavity for shoes with a built-in arch bump.
    let z_bot = if p.arch_underside_relief_mm > 0.01 {
        let rel_v = (-(v - apex).powi(2) / 0.020).exp();
        let rel_u = ((u_med + 0.18) / 1.18).clamp(0.0, 1.0).powf(1.5);
        let raw_relief = p.arch_underside_relief_mm.clamp(0.0, 14.0) * rel_v * rel_u;
        let min_shell_mm = match p.build_mode {
            BuildMode::CncSolid => 2.5,
            BuildMode::GradedLattice => 4.5,
        };
        raw_relief.min((z_top - min_shell_mm).max(0.0))
    } else {
        0.0
    };

    (z_bot, z_top)
}

/// Signed distance to the closed orthotic shell volume (negative inside, positive outside, mm)
/// with contoured underside `z_bot_mm` (flat 0 mm when no arch relief) and rounded top perimeter edge.
#[inline]
pub fn orthotic_volume_sdf(d2_mm: f32, z_mm: f32, z_bot_mm: f32, z_top_mm: f32) -> f32 {
    let local_thick = (z_top_mm - z_bot_mm).max(2.0);
    let r = TOP_EDGE_FILLET_MM.min(local_thick * 0.35);
    let qa = d2_mm + r;
    let qb = z_mm - (z_top_mm - r);
    let top_rounded = qa.max(0.0).hypot(qb.max(0.0)) + qa.max(qb).min(0.0) - r;
    let bottom = z_bot_mm - z_mm;
    top_rounded.max(d2_mm).max(bottom)
}

/// Two-pass chamfer distance transform on a binary mask (`1` = feature, `0` = background),
/// returning distance in cells from the nearest `0` cell.
pub fn chamfer_distance(mask: &[u8], w: usize, h: usize) -> Vec<f32> {
    const INF: f32 = 1e9;
    let mut d = vec![0.0f32; w * h];
    for i in 0..(w * h) {
        d[i] = if mask[i] != 0 { INF } else { 0.0 };
    }
    for y in 0..h {
        for x in 0..w {
            let i = y * w + x;
            if d[i] == 0.0 {
                continue;
            }
            let mut m = d[i];
            if x > 0 {
                m = m.min(d[i - 1] + 1.0);
            }
            if y > 0 {
                m = m.min(d[i - w] + 1.0);
                if x > 0 {
                    m = m.min(d[i - w - 1] + 1.4142135);
                }
                if x + 1 < w {
                    m = m.min(d[i - w + 1] + 1.4142135);
                }
            }
            d[i] = m;
        }
    }
    for y in (0..h).rev() {
        for x in (0..w).rev() {
            let i = y * w + x;
            if d[i] == 0.0 {
                continue;
            }
            let mut m = d[i];
            if x + 1 < w {
                m = m.min(d[i + 1] + 1.0);
            }
            if y + 1 < h {
                m = m.min(d[i + w] + 1.0);
                if x + 1 < w {
                    m = m.min(d[i + w + 1] + 1.4142135);
                }
                if x > 0 {
                    m = m.min(d[i + w - 1] + 1.4142135);
                }
            }
            d[i] = m;
        }
    }
    d
}

/// Computes an exact sub-millimeter Euclidean 2D signed distance field (mm, negative inside,
/// positive outside) on a voxel column grid (`w × h`) for either a captured 1:1 `Outline2D`
/// or the analytical anatomical outline. Eliminates binary-grid chamfer stair-stepping completely.
#[allow(clippy::too_many_arguments)]
pub fn build_outline_sdf_2d(
    w: usize,
    h: usize,
    ox_mm: f32,
    oy_mm: f32,
    vox_mm: f32,
    foot_length_mm: f32,
    foot_width_mm: f32,
    side: FootSide,
    shape: InsoleShape,
    custom_outline: Option<&Outline2D>,
) -> Vec<f32> {
    // Build a smooth closed 2D contour polyline (mm) for exact continuous point-to-segment distance.
    let owned_poly: Vec<Point2D>;
    let poly: &[Point2D] = if let Some(outline) = custom_outline {
        &outline.points_mm
    } else {
        let eff_len = effective_insole_length_mm(foot_length_mm, shape, None);
        let m: usize = 64;
        let pi = std::f32::consts::PI;
        let mut pts = Vec::with_capacity(2 * m - 2);
        let mut left_x = vec![0.0f32; m];
        let mut right_x = vec![0.0f32; m];
        let mut ys = vec![0.0f32; m];
        for j in 0..m {
            let v = 0.5 * (1.0 - (pi * j as f32 / (m - 1) as f32).cos());
            ys[j] = v * eff_len;
            let (xl_raw, xm_raw) = insole_normalized_bounds(v, shape);
            match side {
                FootSide::Left => {
                    left_x[j] = xl_raw * foot_width_mm;
                    right_x[j] = xm_raw * foot_width_mm;
                }
                FootSide::Right => {
                    left_x[j] = -xm_raw * foot_width_mm;
                    right_x[j] = -xl_raw * foot_width_mm;
                }
            }
        }
        // CCW closed loop: heel -> right edge -> toe -> left edge
        pts.push(Point2D {
            x: 0.5 * (left_x[0] + right_x[0]),
            y: 0.0,
        });
        for j in 1..(m - 1) {
            pts.push(Point2D {
                x: right_x[j],
                y: ys[j],
            });
        }
        pts.push(Point2D {
            x: 0.5 * (left_x[m - 1] + right_x[m - 1]),
            y: eff_len,
        });
        for j in (1..(m - 1)).rev() {
            pts.push(Point2D {
                x: left_x[j],
                y: ys[j],
            });
        }
        owned_poly = pts;
        &owned_poly
    };

    let n = poly.len();
    if n < 3 {
        return vec![10.0; w * h];
    }

    let mut sdf = vec![0.0f32; w * h];
    sdf.par_chunks_mut(w).enumerate().for_each(|(j, row)| {
        let y = oy_mm + (j as f32 - 1.0) * vox_mm;
        for (i, cell) in row.iter_mut().enumerate() {
            let x = ox_mm + (i as f32 - 1.0) * vox_mm;
            let mut min_d2 = f32::INFINITY;
            let mut inside = false;
            let mut prev = n - 1;
            for curr in 0..n {
                let ax = poly[prev].x;
                let ay = poly[prev].y;
                let bx = poly[curr].x;
                let by = poly[curr].y;

                // Exact point-to-segment squared distance
                let abx = bx - ax;
                let aby = by - ay;
                let ab_len2 = abx * abx + aby * aby;
                let t = if ab_len2 > 1e-12 {
                    (((x - ax) * abx + (y - ay) * aby) / ab_len2).clamp(0.0, 1.0)
                } else {
                    0.0
                };
                let dx = x - (ax + t * abx);
                let dy = y - (ay + t * aby);
                let d2 = dx * dx + dy * dy;
                if d2 < min_d2 {
                    min_d2 = d2;
                }

                // Ray-casting parity in the same pass
                if (ay > y) != (by > y) {
                    let x_int = (bx - ax) * (y - ay) / (by - ay + 1e-12) + ax;
                    if x < x_int {
                        inside = !inside;
                    }
                }
                prev = curr;
            }
            let d = min_d2.sqrt();
            *cell = if inside { -d } else { d };
        }
    });

    sdf
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scan_stays_fixed_physical_mm_when_insole_size_changes() {
        let nx = 32usize;
        let ny = 64usize;
        let mut height = vec![0.0f32; nx * ny];
        let mask = vec![1u8; nx * ny];
        // Synthetic medial arch peak for Right foot (medial = -X, centered at Y = 90 mm of a 210 mm scan)
        for y in 0..ny {
            let v = y as f32 / (ny - 1) as f32;
            let y_mm = v * 210.0;
            for x in 0..nx {
                let u = -1.0 + 2.0 * (x as f32 / (nx - 1) as f32);
                let x_mm = u * 40.0;
                let dv = (y_mm - 90.0) / 28.0;
                let du = (x_mm + 24.0) / 18.0;
                height[y * nx + x] = 15.0 * (-0.5 * (dv * dv + du * du)).exp();
            }
        }
        let sf = ScanHeightField {
            nx: nx as u32,
            ny: ny as u32,
            length_mm: 210.0,
            width_mm: 80.0,
            max_arch_height_mm: 15.0,
            height_mm: height,
            mask,
        };
        let fitted = prepare_fitted_scan_field(&sf, 16.0, 2.5);

        let p_small = DesignParams {
            foot_side: FootSide::Right,
            insole_shape: InsoleShape::Sneaker,
            foot_length_mm: 230.0,
            foot_width_mm: 84.0,
            base_thickness_mm: 10.0,
            forefoot_thickness_mm: 4.0,
            arch_height_mm: 12.0,
            lateral_arch_mm: 0.0,
            arch_apex_ratio: 0.42,
            arch_underside_relief_mm: 0.0,
            medial_flange_mm: 0.0,
            lateral_flange_mm: 0.0,
            heel_cup_depth_mm: 6.0,
            heel_relief_depth_mm: 0.0,
            heel_pad_height_mm: 0.0,
            metatarsal_pad_height_mm: 0.0,
            rearfoot_posting_deg: 0.0,
            forefoot_posting_deg: 0.0,
            build_mode: BuildMode::CncSolid,
            custom_outline: None,
            custom_pressure: None,
            pressure_alignment: LayerAlignment::default(),
            scan_height_field: Some(sf),
            scan_alignment: LayerAlignment::default(),
            scan_blend: 1.0,
            scan_max_height_mm: 16.0,
            scan_smoothness: 2.5,
            body_mass_kg: 72.0,
            activity: crate::model::ActivityLevel::Walking,
            pressure_preset: crate::model::PressurePreset::Normal,
            lattice_goal: crate::model::LatticeGoal::Comfort,
            lattice_material: crate::model::LatticeMaterial::Tpu85A,
            material_modulus_mpa: 12.0,
            material_density_g_cm3: 1.2,
            lattice_iteration: crate::model::LatticeIteration::WallCellAndHeight,
            voxel_size_mm: 1.0,
            min_wall_mm: 0.8,
            max_wall_mm: 1.8,
            min_cell_mm: 5.0,
            max_cell_mm: 10.0,
        };

        let mut p_large = p_small.clone();
        p_large.foot_length_mm = 295.0;
        p_large.foot_width_mm = 110.0;

        // At the physical arch peak (-20 mm, 90 mm), sampled height must be identical regardless of insole size.
        let (_, z_small) = evaluate_orthotic_surfaces_mm(-20.0, 90.0, &p_small, Some(&fitted), None);
        let (_, z_large) = evaluate_orthotic_surfaces_mm(-20.0, 90.0, &p_large, Some(&fitted), None);
        assert!(
            (z_small - z_large).abs() < 1e-4,
            "Scan shifted/stretched when insole size changed: small={z_small}, large={z_large}"
        );
    }

    #[test]
    fn insole_shapes_have_rounded_heel_and_toe_not_pointy() {
        for shape in [
            InsoleShape::Sneaker,
            InsoleShape::WideComfort,
            InsoleShape::DressSlim,
            InsoleShape::ThreeQuarterShell,
        ] {
            let (hw_heel, _) = anatomical_cross_section(0.04, 92.0, shape);
            let (hw_toe, cx_toe) = anatomical_cross_section(0.96, 92.0, shape);
            assert!(
                2.0 * hw_heel >= 40.0,
                "{shape:?} heel too pointy at v=0.04: width={}",
                2.0 * hw_heel
            );
            assert!(
                2.0 * hw_toe >= 40.0,
                "{shape:?} toe too pointy at v=0.96: width={}",
                2.0 * hw_toe
            );
            // Left foot hallux apex must sit medially (+X)
            assert!(cx_toe > 0.0, "{shape:?} toe apex should lean medial (+X): {cx_toe}");
        }
    }

    #[test]
    fn lateral_arch_flanges_and_heel_pad_shape_target_zones() {
        let mut p_base = DesignParams {
            foot_side: FootSide::Left,
            insole_shape: InsoleShape::Sneaker,
            foot_length_mm: 255.0,
            foot_width_mm: 92.0,
            base_thickness_mm: 8.0,
            forefoot_thickness_mm: 4.0,
            arch_height_mm: 12.0,
            lateral_arch_mm: 0.0,
            arch_apex_ratio: 0.42,
            arch_underside_relief_mm: 0.0,
            medial_flange_mm: 0.0,
            lateral_flange_mm: 0.0,
            heel_cup_depth_mm: 5.0,
            heel_relief_depth_mm: 0.0,
            heel_pad_height_mm: 0.0,
            metatarsal_pad_height_mm: 0.0,
            rearfoot_posting_deg: 0.0,
            forefoot_posting_deg: 0.0,
            build_mode: BuildMode::CncSolid,
            custom_outline: None,
            custom_pressure: None,
            pressure_alignment: LayerAlignment::default(),
            scan_height_field: None,
            scan_alignment: LayerAlignment::default(),
            scan_blend: 0.0,
            scan_max_height_mm: 16.0,
            scan_smoothness: 3.2,
            body_mass_kg: 72.0,
            activity: crate::model::ActivityLevel::Walking,
            pressure_preset: crate::model::PressurePreset::Normal,
            lattice_goal: crate::model::LatticeGoal::Comfort,
            lattice_material: crate::model::LatticeMaterial::Tpu85A,
            material_modulus_mpa: 9.5,
            material_density_g_cm3: 0.28,
            lattice_iteration: crate::model::LatticeIteration::WallCellAndHeight,
            voxel_size_mm: 1.0,
            min_wall_mm: 0.8,
            max_wall_mm: 1.8,
            min_cell_mm: 5.0,
            max_cell_mm: 10.0,
        };
        let (_, z_med_edge_base) =
            evaluate_surfaces_uv_mm(0.95, 0.39, 0.39, &p_base, 92.0, None, None);
        let (_, z_lat_mid_base) =
            evaluate_surfaces_uv_mm(-0.85, 0.39, 0.39, &p_base, 92.0, None, None);
        let (_, z_heel_base) =
            evaluate_surfaces_uv_mm(0.0, 0.13, 0.13, &p_base, 92.0, None, Some(28.0));

        p_base.lateral_arch_mm = 4.0;
        p_base.medial_flange_mm = 6.0;
        p_base.lateral_flange_mm = 5.0;
        p_base.heel_pad_height_mm = 4.0;

        let (_, z_med_edge_up) =
            evaluate_surfaces_uv_mm(0.95, 0.39, 0.39, &p_base, 92.0, None, None);
        let (_, z_lat_mid_up) =
            evaluate_surfaces_uv_mm(-0.85, 0.39, 0.39, &p_base, 92.0, None, None);
        let (_, z_heel_up) =
            evaluate_surfaces_uv_mm(0.0, 0.13, 0.13, &p_base, 92.0, None, Some(28.0));

        assert!(z_med_edge_up > z_med_edge_base + 4.0);
        assert!(z_lat_mid_up > z_lat_mid_base + 4.5);
        assert!(z_heel_up > z_heel_base + 3.5);

        // Constant-wall-thickness heel cup check:
        // At 0..3.0 mm inward from the outer heel wall (rear center, 45° corner, OR sides), height must stay
        // 100% uniform, then drop smoothly to the flat calcaneal seat at d_in >= 18 mm.
        let mut p_cup = p_base.clone();
        p_cup.arch_height_mm = 0.0;
        p_cup.lateral_arch_mm = 0.0;
        p_cup.medial_flange_mm = 0.0;
        p_cup.lateral_flange_mm = 0.0;
        p_cup.heel_pad_height_mm = 0.0;
        p_cup.heel_cup_depth_mm = 12.0;
        let (_, z_seat) = evaluate_surfaces_uv_mm(0.0, 0.12, 0.12, &p_cup, 92.0, None, Some(22.0));
        let (_, z_rear_outer) =
            evaluate_surfaces_uv_mm(0.0, 0.0, 0.0, &p_cup, 92.0, None, Some(0.0));
        let (_, z_rear_wall) =
            evaluate_surfaces_uv_mm(0.0, 0.01, 0.01, &p_cup, 92.0, None, Some(HEEL_CUP_WALL_MM));
        let (_, z_side_wall) =
            evaluate_surfaces_uv_mm(0.9, 0.12, 0.12, &p_cup, 92.0, None, Some(HEEL_CUP_WALL_MM));
        assert!(
            (z_rear_outer - z_rear_wall).abs() < 0.01,
            "Wall thickness plateau not flat: outer={z_rear_outer}, inner_wall={z_rear_wall}"
        );
        assert!(
            (z_rear_wall - z_side_wall).abs() < 0.01,
            "Heel cup wall differs between rear and side: rear={z_rear_wall}, side={z_side_wall}"
        );
        assert!(
            z_rear_wall - z_seat > 11.9,
            "Heel cup rim too low above seat: rim={z_rear_wall}, seat={z_seat}"
        );
    }
}
