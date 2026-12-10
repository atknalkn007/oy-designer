//! Voxel SDF evaluation (parallel via Rayon), watertight Marching Cubes,
//! union-find connected-component cleanup, Taubin smoothing, and binary STL / Wavefront OBJ export.

mod mc_table;
pub mod obj;
pub mod stl;

use std::collections::HashMap;

use rayon::prelude::*;

use crate::lattice::{
    build_phase_field_columns, compute_lattice_maps, evaluate_gyroid_voxel, BOTTOM_SKIN_MM, K_GYR,
};
use crate::model::{
    BuildMode, DesignBuildResult, DesignMapGrid, DesignMetrics, DesignParams, EngineInfo,
    ExportFormat, MeshData,
};
use crate::orthotic::{
    build_outline_sdf_2d, effective_insole_length_mm, evaluate_orthotic_surfaces_mm,
    insole_normalized_bounds, orthotic_volume_sdf, outline_cross_section_at_y,
    prepare_fitted_scan_field, TOP_EDGE_FILLET_MM,
};
use crate::pressure::{build_pressure_grid, gaussian_blur_2d, sample_bilinear};

use mc_table::MC_TRI_TABLE;

const CORNERS: [[usize; 3]; 8] = [
    [0, 0, 0],
    [1, 0, 0],
    [1, 1, 0],
    [0, 1, 0],
    [0, 0, 1],
    [1, 0, 1],
    [1, 1, 1],
    [0, 1, 1],
];

const EDGES: [[usize; 2]; 12] = [
    [0, 1],
    [1, 2],
    [2, 3],
    [3, 0],
    [4, 5],
    [5, 6],
    [6, 7],
    [7, 4],
    [0, 4],
    [1, 5],
    [2, 6],
    [3, 7],
];

pub fn engine_info() -> EngineInfo {
    let threads = std::thread::available_parallelism()
        .map(|n| n.get() as u32)
        .unwrap_or(1);
    EngineInfo {
        crate_version: env!("CARGO_PKG_VERSION").to_string(),
        target_arch: std::env::consts::ARCH.to_string(),
        thread_count: threads,
    }
}

/// Runs the complete design pipeline:
/// pressure synthesis -> Gibson-Ashby mechanical maps -> parallel SDF evaluation
/// (CNC solid or continuous phase-field gyroid lattice, including underside arch relief)
/// -> Marching Cubes -> connected-component cleanup -> Taubin smooth.
pub fn build_insole_design(params: &DesignParams, vox_override_mm: Option<f32>) -> DesignBuildResult {
    let vox = vox_override_mm
        .unwrap_or(params.voxel_size_mm)
        .clamp(0.35, 2.5);

    // 1. Pressure grid (imported real recording or synthetic preset) and Gibson-Ashby mechanical design maps
    let pgrid = build_pressure_grid(
        params.foot_length_mm,
        params.foot_width_mm,
        params.foot_side,
        params.insole_shape,
        params.body_mass_kg,
        params.activity,
        params.pressure_preset,
        params.custom_outline.as_ref(),
        params.custom_pressure.as_ref(),
        &params.pressure_alignment,
    );
    let lmaps = compute_lattice_maps(&pgrid, params);

    let fitted_scan = params.scan_height_field.as_ref().map(|sf| {
        prepare_fitted_scan_field(sf, params.scan_max_height_mm, params.scan_smoothness)
    });

    // Fast path for CNC Solid (and live smooth shell preview): build a direct boundary-fitted
    // structured CAD loft mesh with analytical top-rim fillet -> ZERO voxel stair-stepping,
    // 100% watertight manifold, and ~10x faster than Marching Cubes!
    if params.build_mode == BuildMode::CncSolid {
        return build_smooth_solid_insole_design(
            params,
            &lmaps,
            fitted_scan.as_deref(),
            vox_override_mm.is_some(),
        );
    }

    // 2. Voxel grid domain (mm) with safe padding around the insole contour (Graded Lattice)
    let margin = 4.0f32;
    let eff_len_mm = effective_insole_length_mm(
        params.foot_length_mm,
        params.insole_shape,
        params.custom_outline.as_ref(),
    );
    let (ox, oy, lx, ly) = if let Some(ref ol) = params.custom_outline {
        let mut x0 = f32::INFINITY;
        let mut x1 = f32::NEG_INFINITY;
        for pt in &ol.points_mm {
            x0 = x0.min(pt.x);
            x1 = x1.max(pt.x);
        }
        (
            x0 - margin,
            -margin,
            (x1 - x0) + 2.0 * margin,
            eff_len_mm + 2.0 * margin,
        )
    } else {
        (
            -0.62 * params.foot_width_mm - margin,
            -margin,
            1.24 * params.foot_width_mm + 2.0 * margin,
            eff_len_mm + 2.0 * margin,
        )
    };

    let w = (lx / vox).ceil() as usize + 3;
    let h = (ly / vox).ceil() as usize + 3;
    let x_at = |i: usize| ox + (i as f32 - 1.0) * vox;
    let y_at = |j: usize| oy + (j as f32 - 1.0) * vox;

    // 3. Smooth 2D outline signed distance field (mm, negative inside)
    let d2 = build_outline_sdf_2d(
        w,
        h,
        ox,
        oy,
        vox,
        params.foot_length_mm,
        params.foot_width_mm,
        params.foot_side,
        params.insole_shape,
        params.custom_outline.as_ref(),
    );

    // 4. Column maps: orthotic underside relief + top surface height (with smoothly fitted 3D scan) + cushioning boost + wall
    let l_blur = gaussian_blur_2d(&lmaps.cell_mm, pgrid.nx, pgrid.ny, 1.5);
    let t_blur = gaussian_blur_2d(&lmaps.wall_mm, pgrid.nx, pgrid.ny, 1.5);
    let boost_blur = gaussian_blur_2d(&lmaps.height_boost_mm, pgrid.nx, pgrid.ny, 1.0);

    let n2 = w * h;
    let mut b_xy = vec![0.0f32; n2];
    let mut h_xy = vec![0.0f32; n2];
    let mut t_xy = vec![0.0f32; n2];
    let mut h_min_in = f32::INFINITY;
    let mut h_max_in = f32::NEG_INFINITY;
    let mut max_underside_relief = 0.0f32;
    let mut h_max_all = params.base_thickness_mm;

    for j in 0..h {
        let y = y_at(j);
        let fy = (y - pgrid.origin_y_mm) / pgrid.cell_y_mm - 0.5;
        for i in 0..w {
            let x = x_at(i);
            let fx = (x - pgrid.origin_x_mm) / pgrid.cell_x_mm - 0.5;
            let q = j * w + i;

            let d_in = (-d2[q]).max(0.0);
            let (z_bot, z_top_ortho) =
                evaluate_orthotic_surfaces_mm(x, y, params, fitted_scan.as_deref(), Some(d_in));
            let boost = if params.build_mode == BuildMode::GradedLattice {
                sample_bilinear(&boost_blur, pgrid.nx, pgrid.ny, fx, fy)
            } else {
                0.0
            };
            let hq = z_top_ortho + boost;
            b_xy[q] = z_bot;
            h_xy[q] = hq;
            t_xy[q] = sample_bilinear(&t_blur, pgrid.nx, pgrid.ny, fx, fy);

            if hq > h_max_all {
                h_max_all = hq;
            }
            if d2[q] <= 0.0 {
                if hq < h_min_in {
                    h_min_in = hq;
                }
                if hq > h_max_in {
                    h_max_in = hq;
                }
                if z_bot > max_underside_relief {
                    max_underside_relief = z_bot;
                }
            }
        }
    }
    if !h_min_in.is_finite() {
        h_min_in = params.base_thickness_mm;
        h_max_in = params.base_thickness_mm;
    }

    // Surface gradients for accurate gyroid wall thickness normalization across contoured top & bottom surfaces
    let (bx, by) = finite_diff_2d(&b_xy, w, h, vox);
    let (hx, hy) = finite_diff_2d(&h_xy, w, h, vox);

    let z_dim = ((h_max_all + 2.0) / vox).ceil() as usize + 3;
    let z_at = |k: usize| -0.6 + (k as f32 - 1.0) * vox;

    // 5. Optional continuous phase fields for Graded Lattice mode
    let pf_opt = if params.build_mode == BuildMode::GradedLattice {
        Some(build_phase_field_columns(
            &l_blur, &pgrid, w, h, ox, oy, lx, ly, vox,
        ))
    } else {
        None
    };

    // 6. Parallel voxel SDF evaluation across Z slices using Rayon
    let mut field = vec![1.0f32; w * h * z_dim];
    let slice_len = w * h;
    let is_lattice = params.build_mode == BuildMode::GradedLattice;

    field
        .par_chunks_mut(slice_len)
        .enumerate()
        .for_each(|(k, slice)| {
            let zc = z_at(k);
            let border_z = k == 0 || k == z_dim - 1;
            for j in 0..h {
                let border_y = j == 0 || j == h - 1;
                let row = j * w;
                for i in 0..w {
                    let q = row + i;
                    let d2_q = d2[q];
                    let mut f = if d2_q > 2.5 {
                        d2_q
                    } else {
                        let bq = b_xy[q];
                        let hq = h_xy[q];
                        let vol = orthotic_volume_sdf(d2_q, zc, bq, hq);
                        if is_lattice {
                            let pf = pf_opt.as_ref().unwrap();
                            evaluate_gyroid_voxel(
                                pf,
                                q,
                                d2_q,
                                zc,
                                bq,
                                bx[q],
                                by[q],
                                hq,
                                hx[q],
                                hy[q],
                                0.5 * t_xy[q],
                                vol,
                                vox,
                            )
                        } else {
                            vol
                        }
                    };
                    if f == 0.0 {
                        f = 1e-6;
                    }
                    if border_z || border_y || i == 0 || i == w - 1 {
                        f = f.max(1e-3);
                    }
                    slice[q] = f;
                }
            }
        });

    // 7. Watertight Marching Cubes with shared global edge vertex table
    let mut emap = vec![-1i32; 3 * w * h * z_dim];
    let mut verts: Vec<f32> = Vec::new();
    let mut scalars: Vec<f32> = Vec::new();
    let mut tris: Vec<u32> = Vec::new();

    let node_idx = |i: usize, j: usize, k: usize| (k * h + j) * w + i;
    let z_span = (h_max_in - params.base_thickness_mm).max(1.0);

    for k in 0..(z_dim - 1) {
        for j in 0..(h - 1) {
            for i in 0..(w - 1) {
                let mut cube_idx = 0usize;
                for (n, o) in CORNERS.iter().enumerate() {
                    if field[node_idx(i + o[0], j + o[1], k + o[2])] < 0.0 {
                        cube_idx |= 1 << n;
                    }
                }
                if cube_idx == 0 || cube_idx == 255 {
                    continue;
                }
                let tri_edges = MC_TRI_TABLE[cube_idx];
                if tri_edges.is_empty() {
                    continue;
                }

                for chunk in tri_edges.chunks_exact(3) {
                    let mut v_idx = [0u32; 3];
                    for (m, &e) in chunk.iter().enumerate() {
                        let [c0, c1] = EDGES[e as usize];
                        let a = CORNERS[c0];
                        let b = CORNERS[c1];
                        let ia = i + a[0].min(b[0]);
                        let ja = j + a[1].min(b[1]);
                        let ka = k + a[2].min(b[2]);
                        let ax = if a[0] != b[0] {
                            0usize
                        } else if a[1] != b[1] {
                            1usize
                        } else {
                            2usize
                        };
                        let key = 3 * node_idx(ia, ja, ka) + ax;
                        let existing = emap[key];
                        if existing >= 0 {
                            v_idx[m] = existing as u32;
                        } else {
                            let fa = field[node_idx(ia, ja, ka)];
                            let fb = field[node_idx(
                                ia + usize::from(ax == 0),
                                ja + usize::from(ax == 1),
                                ka + usize::from(ax == 2),
                            )];
                            let t = (fa / (fa - fb)).clamp(0.0, 1.0);
                            let vx = x_at(ia) + if ax == 0 { t * vox } else { 0.0 };
                            let vy = y_at(ja) + if ax == 1 { t * vox } else { 0.0 };
                            let vz = z_at(ka) + if ax == 2 { t * vox } else { 0.0 };

                            let vid = (verts.len() / 3) as u32;
                            verts.extend_from_slice(&[vx, vy, vz]);

                            let q = ja * w + ia;
                            let sc = if let Some(ref pf) = pf_opt {
                                let lz = (h_xy[q] - b_xy[q] - BOTTOM_SKIN_MM).max(2.0);
                                let l_eff = (pf.l_achieved[q] * pf.l_achieved[q] * lz).cbrt();
                                let rho_local = (K_GYR * t_xy[q] / l_eff.max(1.0)).clamp(0.20, 0.55);
                                ((rho_local - 0.24) / (0.50 - 0.24)).clamp(0.0, 1.0)
                            } else {
                                ((vz - params.base_thickness_mm) / z_span).clamp(0.0, 1.0)
                            };
                            scalars.push(sc);
                            emap[key] = vid as i32;
                            v_idx[m] = vid;
                        }
                    }
                    tris.extend_from_slice(&v_idx);
                }
            }
        }
    }

    // 8. Keep main connected component (drop tiny disconnected specks)
    let (verts, scalars, tris) = keep_largest_component(verts, scalars, tris);

    // 9. Taubin smoothing (3 volume-preserving passes: lambda = 0.5, mu = -0.53)
    let mut verts = verts;
    taubin_smooth(&mut verts, &tris, 3);

    let volume_mm3 = signed_mesh_volume(&verts, &tris).abs();
    let volume_cm3 = volume_mm3 / 1000.0;
    let triangle_count = (tris.len() / 3) as u32;

    // 10. Assemble clinical & mechanical metrics
    let (min_cell, max_cell) = min_max_masked(&lmaps.cell_mm, &lmaps.mask);
    let (min_wall, max_wall) = min_max_masked(&lmaps.wall_mm, &lmaps.mask);
    let (min_rho, max_rho) = min_max_masked(&lmaps.rho, &lmaps.mask);
    let (min_e, max_e) = min_max_masked(&lmaps.stiffness_mpa, &lmaps.mask);
    let (peak_defl, median_defl) = peak_and_median_masked(&lmaps.deflection_mm, &lmaps.mask);

    let mesh = MeshData {
        vertices_mm: verts,
        indices: tris,
        scalars,
        volume_cm3,
        triangle_count,
    };

    let metrics = DesignMetrics {
        peak_pressure_kpa: lmaps.peak_pressure_kpa,
        mean_pressure_kpa: lmaps.mean_pressure_kpa,
        min_cell_mm: min_cell,
        max_cell_mm: max_cell,
        min_wall_mm: min_wall,
        max_wall_mm: max_wall,
        min_rho,
        max_rho,
        min_stiffness_mpa: min_e,
        max_stiffness_mpa: max_e,
        peak_deflection_mm: peak_defl,
        median_deflection_mm: median_defl,
        min_height_mm: h_min_in,
        max_height_mm: h_max_in,
        max_underside_relief_mm: max_underside_relief,
        volume_cm3,
        est_tpu_mass_g: volume_cm3
            * if params.material_density_g_cm3 > 0.02 {
                params.material_density_g_cm3
            } else {
                1.2
            },
        triangle_count,
    };

    let maps = DesignMapGrid {
        nx: lmaps.nx as u32,
        ny: lmaps.ny as u32,
        mask: lmaps.mask,
        pressure_kpa: lmaps.pressure_kpa,
        cell_mm: lmaps.cell_mm,
        wall_mm: lmaps.wall_mm,
        rho: lmaps.rho,
    };

    DesignBuildResult {
        mesh,
        metrics,
        maps,
    }
}

/// Builds a smooth, boundary-fitted, watertight CAD loft mesh for `BuildMode::CncSolid`
/// with cosine-clustered heel/toe and edge stations and a 2-ring analytical quarter-round top fillet.
/// Completely eliminates voxel Marching Cubes stair-stepping along curved borders, arches, and flanges.
fn build_smooth_solid_insole_design(
    params: &DesignParams,
    lmaps: &crate::lattice::LatticeDesignMaps,
    fitted_scan: Option<&[f32]>,
    is_preview: bool,
) -> DesignBuildResult {
    let eff_len_mm = effective_insole_length_mm(
        params.foot_length_mm,
        params.insole_shape,
        params.custom_outline.as_ref(),
    );

    let ny: usize = if is_preview { 96 } else { 164 };
    let nu: usize = if is_preview { 32 } else { 48 };
    let pi = std::f32::consts::PI;

    // For custom outlines (A4-captured, calibrated, or spline-sculpted), apply 2 passes of closed
    // Chaikin quadratic B-spline subdivision so any coarse polygon chords at the rounded heel or toe
    // turn into a C1-continuous, crease-free CNC perimeter curve!
    let smooth_custom_outline: Option<crate::model::Outline2D> =
        params.custom_outline.as_ref().map(|ol| {
            let mut pts = ol.points_mm.clone();
            if pts.len() >= 6 {
                for _ in 0..2 {
                    let n = pts.len();
                    let mut next = Vec::with_capacity(n * 2);
                    for i in 0..n {
                        let a = &pts[i];
                        let b = &pts[(i + 1) % n];
                        next.push(crate::model::Point2D {
                            x: 0.75 * a.x + 0.25 * b.x,
                            y: 0.75 * a.y + 0.25 * b.y,
                        });
                        next.push(crate::model::Point2D {
                            x: 0.25 * a.x + 0.75 * b.x,
                            y: 0.25 * a.y + 0.75 * b.y,
                        });
                    }
                    pts = next;
                }
                // Preserve exact original Y span [y0..y1] after corner-cutting subdivision
                let mut orig_y0 = f32::INFINITY;
                let mut orig_y1 = f32::NEG_INFINITY;
                for p in &ol.points_mm {
                    orig_y0 = orig_y0.min(p.y);
                    orig_y1 = orig_y1.max(p.y);
                }
                let mut sub_y0 = f32::INFINITY;
                let mut sub_y1 = f32::NEG_INFINITY;
                for p in &pts {
                    sub_y0 = sub_y0.min(p.y);
                    sub_y1 = sub_y1.max(p.y);
                }
                if orig_y0.is_finite()
                    && sub_y0.is_finite()
                    && sub_y1 > sub_y0 + 10.0
                    && orig_y1 > orig_y0 + 10.0
                {
                    let sy = (orig_y1 - orig_y0) / (sub_y1 - sub_y0);
                    for p in &mut pts {
                        p.y = orig_y0 + (p.y - sub_y0) * sy;
                    }
                }
            }
            crate::model::Outline2D {
                points_mm: pts,
                length_mm: ol.length_mm,
                width_mm: ol.width_mm,
                heel_width_mm: ol.heel_width_mm,
                area_cm2: ol.area_cm2,
            }
        });
    let active_outline = smooth_custom_outline.as_ref();

    let (y_start_mm, y_end_mm) = if let Some(ol) = active_outline {
        let mut y0 = f32::INFINITY;
        let mut y1 = f32::NEG_INFINITY;
        for pt in &ol.points_mm {
            y0 = y0.min(pt.y);
            y1 = y1.max(pt.y);
        }
        if y0.is_finite() && y1 > y0 + 10.0 {
            (y0, y1)
        } else {
            (0.0, eff_len_mm)
        }
    } else {
        (0.0, eff_len_mm)
    };
    let y_span_mm = (y_end_mm - y_start_mm).max(10.0);

    // 1. Cosine-spaced longitudinal stations (dense near rounded heel and toe caps)
    let mut y_rows = vec![0.0f32; ny];
    let mut x_left = vec![0.0f32; ny];
    let mut x_right = vec![0.0f32; ny];

    for j in 0..ny {
        let v = 0.5 * (1.0 - (pi * j as f32 / (ny - 1) as f32).cos());
        let y = y_start_mm + v * y_span_mm;
        y_rows[j] = y;
        if let Some(ol) = active_outline {
            if j > 0 && j + 1 < ny {
                let (hw, cx) = outline_cross_section_at_y(y, ol);
                x_left[j] = cx - hw;
                x_right[j] = cx + hw;
            }
        } else {
            let (xl_raw, xm_raw) = insole_normalized_bounds(v, params.insole_shape);
            let w_mm = params.foot_width_mm;
            match params.foot_side {
                crate::model::FootSide::Left => {
                    x_left[j] = xl_raw * w_mm;
                    x_right[j] = xm_raw * w_mm;
                }
                crate::model::FootSide::Right => {
                    x_left[j] = -xm_raw * w_mm;
                    x_right[j] = -xl_raw * w_mm;
                }
            }
        }
    }

    if active_outline.is_some() {
        // Gentle 2-pass smoothing along custom outline cross-sections to keep transitions silky
        for _ in 0..2 {
            let prev_l = x_left.clone();
            let prev_r = x_right.clone();
            for j in 2..(ny - 2) {
                x_left[j] = 0.25 * prev_l[j - 1] + 0.50 * prev_l[j] + 0.25 * prev_l[j + 1];
                x_right[j] = 0.25 * prev_r[j - 1] + 0.50 * prev_r[j] + 0.25 * prev_r[j + 1];
            }
        }
        x_left[0] = 0.5 * (x_left[1] + x_right[1]);
        x_right[0] = x_left[0];
        x_left[ny - 1] = 0.5 * (x_left[ny - 2] + x_right[ny - 2]);
        x_right[ny - 1] = x_left[ny - 1];
    }

    // Cosine-spaced transverse fractions u in [0, 1] (denser along medial/lateral borders & flanges)
    let mut u_fracs = vec![0.0f32; nu];
    for i in 0..nu {
        u_fracs[i] = 0.5 * (1.0 - (pi * i as f32 / (nu - 1) as f32).cos());
    }

    let mut verts: Vec<f32> = Vec::with_capacity((2 * ny * nu + 8 * ny) * 3);
    let mut scalars: Vec<f32> = Vec::with_capacity(2 * ny * nu + 8 * ny);
    let mut tris: Vec<u32> = Vec::with_capacity((4 * ny * nu + 16 * ny) * 3);

    let mut h_min_in = f32::INFINITY;
    let mut h_max_in = f32::NEG_INFINITY;
    let mut max_underside_relief = 0.0f32;

    // Build the exact outer perimeter polyline upfront so every heel vertex gets its exact physical
    // Euclidean inward distance (mm) from the outer wall -> true constant-thickness U-shaped heel cup!
    let heel_cx = 0.5 * (x_left[0] + x_right[0]);
    let toe_cx = 0.5 * (x_left[ny - 1] + x_right[ny - 1]);
    let m_rows = ny - 2; // interior rows j = 1..=ny-2
    let p_len = 2 * m_rows + 2;
    let mut outer_xy = Vec::with_capacity(p_len);
    outer_xy.push((heel_cx, y_start_mm));
    for j in 1..(ny - 1) {
        outer_xy.push((x_right[j], y_rows[j]));
    }
    outer_xy.push((toe_cx, y_end_mm));
    for j in (1..(ny - 1)).rev() {
        outer_xy.push((x_left[j], y_rows[j]));
    }

    let heel_cutoff_y = y_start_mm + 0.36 * y_span_mm;
    let dist_to_outer_mm = |x: f32, y: f32| -> Option<f32> {
        if y > heel_cutoff_y {
            return None;
        }
        let n = outer_xy.len();
        let mut min_d2 = f32::INFINITY;
        let mut prev = n - 1;
        for curr in 0..n {
            let (ax, ay) = outer_xy[prev];
            let (bx, by) = outer_xy[curr];
            // Quick skip for segments far forward in the forefoot
            if ay > heel_cutoff_y + 25.0 && by > heel_cutoff_y + 25.0 {
                prev = curr;
                continue;
            }
            let abx = bx - ax;
            let aby = by - ay;
            let ab2 = abx * abx + aby * aby;
            let t = if ab2 > 1e-12 {
                (((x - ax) * abx + (y - ay) * aby) / ab2).clamp(0.0, 1.0)
            } else {
                0.0
            };
            let dx = x - (ax + t * abx);
            let dy = y - (ay + t * aby);
            let d2 = dx * dx + dy * dy;
            if d2 < min_d2 {
                min_d2 = d2;
            }
            prev = curr;
        }
        Some(min_d2.sqrt())
    };

    let mut eval_pt = |x: f32, y: f32| -> (f32, f32) {
        let d_in = dist_to_outer_mm(x, y);
        let (zb, zt) = evaluate_orthotic_surfaces_mm(x, y, params, fitted_scan, d_in);
        if zt < h_min_in {
            h_min_in = zt;
        }
        if zt > h_max_in {
            h_max_in = zt;
        }
        if zb > max_underside_relief {
            max_underside_relief = zb;
        }
        (zb, zt)
    };

    // Helper to push a vertex and return its index (scalars finalized after z_span is known)
    let push_v = |verts: &mut Vec<f32>, scalars: &mut Vec<f32>, x: f32, y: f32, z: f32| -> u32 {
        let id = (verts.len() / 3) as u32;
        verts.extend_from_slice(&[x, y, z]);
        scalars.push(z);
        id
    };

    let mut top_grid = vec![0u32; m_rows * nu];
    let mut bot_grid = vec![0u32; m_rows * nu];

    // 2. Build inset Top surface sheet with uniform 360° fillet inset (including rear heel & toe arcs)
    let r_end = TOP_EDGE_FILLET_MM.min(0.015 * y_span_mm);
    let y_top_start = y_start_mm + r_end;
    let y_top_end = y_end_mm - r_end;
    let y_top_span = (y_top_end - y_top_start).max(1.0);

    let (_, zt_heel_in) = eval_pt(heel_cx, y_top_start);
    let top_heel_id = push_v(&mut verts, &mut scalars, heel_cx, y_top_start, zt_heel_in);

    let (_, zt_toe_in) = eval_pt(toe_cx, y_top_end);
    let top_toe_id = push_v(&mut verts, &mut scalars, toe_cx, y_top_end, zt_toe_in);

    // Precompute smooth outer perimeter tangent/inward-normal for uniform horizontal inset per row
    for j in 1..(ny - 1) {
        let v = 0.5 * (1.0 - (pi * j as f32 / (ny - 1) as f32).cos());
        let y_top = y_top_start + v * y_top_span;

        // Evaluate outer boundary at y_top so the inset top sheet stays strictly & uniformly inside the outer contour
        let (xl_at_top, xr_at_top) = if let Some(ol) = active_outline {
            let (hw, cx) = outline_cross_section_at_y(y_top, ol);
            (cx - hw, cx + hw)
        } else {
            let v_at_top = ((y_top - y_start_mm) / y_span_mm).clamp(0.0, 1.0);
            let (xl_raw, xm_raw) = insole_normalized_bounds(v_at_top, params.insole_shape);
            let w_mm = params.foot_width_mm;
            match params.foot_side {
                crate::model::FootSide::Left => (xl_raw * w_mm, xm_raw * w_mm),
                crate::model::FootSide::Right => (-xm_raw * w_mm, -xl_raw * w_mm),
            }
        };

        let span = (xr_at_top - xl_at_top).max(1.0);
        // Taper horizontal inset smoothly near the poles so the 360° bevel is round and never pinches
        let tip_weight = (pi * v).sin().powf(0.45);
        let r_xy = (TOP_EDGE_FILLET_MM * tip_weight).min(0.28 * span);
        let xl_in = xl_at_top + r_xy;
        let xr_in = xr_at_top - r_xy;
        for i in 0..nu {
            let x = xl_in + (xr_in - xl_in) * u_fracs[i];
            let (_, zt) = eval_pt(x, y_top);
            top_grid[(j - 1) * nu + i] = push_v(&mut verts, &mut scalars, x, y_top, zt);
        }
    }

    // Triangulate Top sheet (CCW viewed from +Z -> outward +Z normals)
    for i in 0..(nu - 1) {
        tris.extend_from_slice(&[top_heel_id, top_grid[i + 1], top_grid[i]]);
    }
    for r in 0..(m_rows - 1) {
        for i in 0..(nu - 1) {
            let a = top_grid[r * nu + i];
            let b = top_grid[r * nu + i + 1];
            let c = top_grid[(r + 1) * nu + i + 1];
            let d = top_grid[(r + 1) * nu + i];
            tris.extend_from_slice(&[a, b, c, a, c, d]);
        }
    }
    let last_row = (m_rows - 1) * nu;
    for i in 0..(nu - 1) {
        tris.extend_from_slice(&[top_toe_id, top_grid[last_row + i], top_grid[last_row + i + 1]]);
    }

    // 3. Build Bottom surface sheet at exact outer perimeter
    let (zb_heel, _) = eval_pt(heel_cx, y_start_mm);
    let bot_heel_id = push_v(&mut verts, &mut scalars, heel_cx, y_start_mm, zb_heel);
    let (zb_toe, _) = eval_pt(toe_cx, y_end_mm);
    let bot_toe_id = push_v(&mut verts, &mut scalars, toe_cx, y_end_mm, zb_toe);

    for j in 1..(ny - 1) {
        let y = y_rows[j];
        let xl = x_left[j];
        let xr = x_right[j];
        for i in 0..nu {
            let x = xl + (xr - xl) * u_fracs[i];
            let (zb, _) = eval_pt(x, y);
            bot_grid[(j - 1) * nu + i] = push_v(&mut verts, &mut scalars, x, y, zb);
        }
    }

    // Triangulate Bottom sheet (reversed winding -> outward -Z normals)
    for i in 0..(nu - 1) {
        tris.extend_from_slice(&[bot_heel_id, bot_grid[i], bot_grid[i + 1]]);
    }
    for r in 0..(m_rows - 1) {
        for i in 0..(nu - 1) {
            let a = bot_grid[r * nu + i];
            let b = bot_grid[r * nu + i + 1];
            let c = bot_grid[(r + 1) * nu + i + 1];
            let d = bot_grid[(r + 1) * nu + i];
            tris.extend_from_slice(&[a, c, b, a, d, c]);
        }
    }
    for i in 0..(nu - 1) {
        tris.extend_from_slice(&[bot_toe_id, bot_grid[last_row + i + 1], bot_grid[last_row + i]]);
    }

    // 4. Assemble exact CCW boundary loops R0 (top inset) and R3 (bottom outer), plus
    //    2 smooth intermediate quarter-round fillet rings R1 (45°) and R2 (90° outer wall top).
    let mut r0 = Vec::with_capacity(p_len);
    let mut r3 = Vec::with_capacity(p_len);

    // k = 0: heel tip
    r0.push(top_heel_id);
    r3.push(bot_heel_id);
    // k = 1..=m_rows: right edge (heel -> toe)
    for r in 0..m_rows {
        r0.push(top_grid[r * nu + (nu - 1)]);
        r3.push(bot_grid[r * nu + (nu - 1)]);
    }
    // k = m_rows + 1: toe tip
    r0.push(top_toe_id);
    r3.push(bot_toe_id);
    // k = m_rows + 2 .. p_len - 1: left edge (toe -> heel)
    for r in (0..m_rows).rev() {
        r0.push(top_grid[r * nu]);
        r3.push(bot_grid[r * nu]);
    }

    let mut r1 = Vec::with_capacity(p_len);
    let mut r2 = Vec::with_capacity(p_len);
    for k in 0..p_len {
        let i0 = (r0[k] as usize) * 3;
        let i3 = (r3[k] as usize) * 3;
        let (x_in, y_in, z_top) = (verts[i0], verts[i0 + 1], verts[i0 + 2]);
        let (x_out, y_out) = outer_xy[k];
        let z_bot = verts[i3 + 2];
        let r_z = TOP_EDGE_FILLET_MM.min(((z_top - z_bot) * 0.34).max(0.25));

        // 45-degree quarter-circle shoulder (sin 45° = 0.7071, 1 - cos 45° = 0.2929)
        let x1 = x_in + 0.7071 * (x_out - x_in);
        let y1 = y_in + 0.7071 * (y_out - y_in);
        let z1 = z_top - 0.2929 * r_z;
        r1.push(push_v(&mut verts, &mut scalars, x1, y1, z1));

        // Vertical side-wall top shoulder at full outer contour
        let z2 = z_top - r_z;
        r2.push(push_v(&mut verts, &mut scalars, x_out, y_out, z2));
    }

    let mut stitch_rings = |upper: &[u32], lower: &[u32]| {
        for k in 0..p_len {
            let k1 = (k + 1) % p_len;
            let u0 = upper[k];
            let u1 = upper[k1];
            let l0 = lower[k];
            let l1 = lower[k1];
            tris.extend_from_slice(&[u0, l0, u1, u1, l0, l1]);
        }
    };
    stitch_rings(&r0, &r1);
    stitch_rings(&r1, &r2);
    stitch_rings(&r2, &r3);

    // Normalize elevation color scalars into [0, 1]
    if !h_min_in.is_finite() {
        h_min_in = params.base_thickness_mm;
        h_max_in = params.base_thickness_mm;
    }
    let z_span = (h_max_in - params.base_thickness_mm).max(1.0);
    for sc in &mut scalars {
        *sc = ((*sc - params.base_thickness_mm) / z_span).clamp(0.0, 1.0);
    }

    let volume_mm3 = signed_mesh_volume(&verts, &tris).abs();
    let volume_cm3 = volume_mm3 / 1000.0;
    let triangle_count = (tris.len() / 3) as u32;

    let (min_cell, max_cell) = min_max_masked(&lmaps.cell_mm, &lmaps.mask);
    let (min_wall, max_wall) = min_max_masked(&lmaps.wall_mm, &lmaps.mask);
    let (min_rho, max_rho) = min_max_masked(&lmaps.rho, &lmaps.mask);
    let (min_e, max_e) = min_max_masked(&lmaps.stiffness_mpa, &lmaps.mask);
    let (peak_defl, median_defl) = peak_and_median_masked(&lmaps.deflection_mm, &lmaps.mask);

    let mesh = MeshData {
        vertices_mm: verts,
        indices: tris,
        scalars,
        volume_cm3,
        triangle_count,
    };

    let metrics = DesignMetrics {
        peak_pressure_kpa: lmaps.peak_pressure_kpa,
        mean_pressure_kpa: lmaps.mean_pressure_kpa,
        min_cell_mm: min_cell,
        max_cell_mm: max_cell,
        min_wall_mm: min_wall,
        max_wall_mm: max_wall,
        min_rho,
        max_rho,
        min_stiffness_mpa: min_e,
        max_stiffness_mpa: max_e,
        peak_deflection_mm: peak_defl,
        median_deflection_mm: median_defl,
        min_height_mm: h_min_in,
        max_height_mm: h_max_in,
        max_underside_relief_mm: max_underside_relief,
        volume_cm3,
        est_tpu_mass_g: volume_cm3
            * if params.material_density_g_cm3 > 0.02 {
                params.material_density_g_cm3
            } else {
                1.2
            },
        triangle_count,
    };

    let maps = DesignMapGrid {
        nx: lmaps.nx as u32,
        ny: lmaps.ny as u32,
        mask: lmaps.mask.clone(),
        pressure_kpa: lmaps.pressure_kpa.clone(),
        cell_mm: lmaps.cell_mm.clone(),
        wall_mm: lmaps.wall_mm.clone(),
        rho: lmaps.rho.clone(),
    };

    DesignBuildResult {
        mesh,
        metrics,
        maps,
    }
}

/// Builds the full-resolution watertight insole mesh and encodes it as Binary STL or Wavefront OBJ.
pub fn export_insole_mesh(params: &DesignParams, format: ExportFormat) -> Vec<u8> {
    let result = build_insole_design(params, None);
    match format {
        ExportFormat::BinaryStl => stl::encode_binary_stl(&result.mesh),
        ExportFormat::WavefrontObj => obj::encode_wavefront_obj(&result.mesh),
    }
}

fn finite_diff_2d(field: &[f32], w: usize, h: usize, vox: f32) -> (Vec<f32>, Vec<f32>) {
    let mut gx = vec![0.0f32; w * h];
    let mut gy = vec![0.0f32; w * h];
    for j in 0..h {
        let j0 = j.saturating_sub(1);
        let j1 = (j + 1).min(h - 1);
        let dy = ((j1 - j0).max(1) as f32) * vox;
        for i in 0..w {
            let i0 = i.saturating_sub(1);
            let i1 = (i + 1).min(w - 1);
            let dx = ((i1 - i0).max(1) as f32) * vox;
            let q = j * w + i;
            gx[q] = (field[j * w + i1] - field[j * w + i0]) / dx;
            gy[q] = (field[j1 * w + i] - field[j0 * w + i]) / dy;
        }
    }
    (gx, gy)
}

fn keep_largest_component(
    verts: Vec<f32>,
    scalars: Vec<f32>,
    tris: Vec<u32>,
) -> (Vec<f32>, Vec<f32>, Vec<u32>) {
    let nv = verts.len() / 3;
    if nv == 0 || tris.is_empty() {
        return (verts, scalars, tris);
    }

    let mut parent: Vec<usize> = (0..nv).collect();
    fn find(parent: &mut [usize], mut a: usize) -> usize {
        while parent[a] != a {
            parent[a] = parent[parent[a]];
            a = parent[a];
        }
        a
    }

    for tri in tris.chunks_exact(3) {
        let ra = find(&mut parent, tri[0] as usize);
        let rb = find(&mut parent, tri[1] as usize);
        let rc = find(&mut parent, tri[2] as usize);
        parent[rb] = ra;
        parent[rc] = ra;
    }

    let mut counts: HashMap<usize, usize> = HashMap::new();
    for tri in tris.chunks_exact(3) {
        let r = find(&mut parent, tri[0] as usize);
        *counts.entry(r).or_insert(0) += 1;
    }

    if counts.len() <= 1 {
        return (verts, scalars, tris);
    }

    let (&best_root, _) = counts.iter().max_by_key(|(_, &c)| c).unwrap();

    let mut remap = vec![u32::MAX; nv];
    let mut new_verts = Vec::with_capacity(verts.len());
    let mut new_scalars = Vec::with_capacity(scalars.len());
    let mut new_tris = Vec::with_capacity(tris.len());

    for tri in tris.chunks_exact(3) {
        if find(&mut parent, tri[0] as usize) != best_root {
            continue;
        }
        for &old_v in tri {
            let old = old_v as usize;
            let mapped = if remap[old] == u32::MAX {
                let id = (new_verts.len() / 3) as u32;
                remap[old] = id;
                new_verts.extend_from_slice(&verts[3 * old..3 * old + 3]);
                new_scalars.push(scalars[old]);
                id
            } else {
                remap[old]
            };
            new_tris.push(mapped);
        }
    }

    (new_verts, new_scalars, new_tris)
}

fn taubin_smooth(verts: &mut [f32], tris: &[u32], passes: usize) {
    let nv = verts.len() / 3;
    if nv == 0 || tris.is_empty() {
        return;
    }

    let mut neighbors: Vec<Vec<u32>> = vec![Vec::new(); nv];
    for tri in tris.chunks_exact(3) {
        let (a, b, c) = (tri[0], tri[1], tri[2]);
        neighbors[a as usize].extend_from_slice(&[b, c]);
        neighbors[b as usize].extend_from_slice(&[a, c]);
        neighbors[c as usize].extend_from_slice(&[a, b]);
    }

    let mut scratch = vec![0.0f32; verts.len()];
    let step = |v: &mut [f32], out: &mut [f32], lambda: f32| {
        for i in 0..nv {
            let nb = &neighbors[i];
            let base = 3 * i;
            if nb.is_empty() {
                out[base..base + 3].copy_from_slice(&v[base..base + 3]);
                continue;
            }
            let (mut sx, mut sy, mut sz) = (0.0f32, 0.0f32, 0.0f32);
            for &m in nb {
                let mb = 3 * (m as usize);
                sx += v[mb];
                sy += v[mb + 1];
                sz += v[mb + 2];
            }
            let inv = 1.0 / nb.len() as f32;
            out[base] = v[base] + lambda * (sx * inv - v[base]);
            out[base + 1] = v[base + 1] + lambda * (sy * inv - v[base + 1]);
            out[base + 2] = v[base + 2] + lambda * (sz * inv - v[base + 2]);
        }
        v.copy_from_slice(out);
    };

    for _ in 0..passes {
        step(verts, &mut scratch, 0.5);
        step(verts, &mut scratch, -0.53);
    }
}

fn signed_mesh_volume(v: &[f32], idx: &[u32]) -> f32 {
    let mut vol = 0.0f64;
    for tri in idx.chunks_exact(3) {
        let a = (tri[0] as usize) * 3;
        let b = (tri[1] as usize) * 3;
        let c = (tri[2] as usize) * 3;
        let (ax, ay, az) = (v[a] as f64, v[a + 1] as f64, v[a + 2] as f64);
        let (bx, by, bz) = (v[b] as f64, v[b + 1] as f64, v[b + 2] as f64);
        let (cx, cy, cz) = (v[c] as f64, v[c + 1] as f64, v[c + 2] as f64);
        vol += (ax * (by * cz - bz * cy) - ay * (bx * cz - bz * cx) + az * (bx * cy - by * cx))
            / 6.0;
    }
    vol as f32
}

fn min_max_masked(values: &[f32], mask: &[u8]) -> (f32, f32) {
    let mut lo = f32::INFINITY;
    let mut hi = f32::NEG_INFINITY;
    for (&v, &m) in values.iter().zip(mask.iter()) {
        if m != 0 {
            if v < lo {
                lo = v;
            }
            if v > hi {
                hi = v;
            }
        }
    }
    if lo.is_finite() {
        (lo, hi)
    } else {
        (0.0, 0.0)
    }
}

fn peak_and_median_masked(values: &[f32], mask: &[u8]) -> (f32, f32) {
    let mut vals: Vec<f32> = values
        .iter()
        .zip(mask.iter())
        .filter_map(|(&v, &m)| if m != 0 { Some(v) } else { None })
        .collect();
    if vals.is_empty() {
        return (0.0, 0.0);
    }
    vals.sort_by(|a, b| a.total_cmp(b));
    (*vals.last().unwrap(), vals[vals.len() / 2])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{
        ActivityLevel, FootSide, LatticeGoal, LatticeIteration, LatticeMaterial, PressurePreset,
    };

    fn sample_params(mode: BuildMode) -> DesignParams {
        DesignParams {
            foot_side: FootSide::Right,
            insole_shape: crate::model::InsoleShape::Sneaker,
            foot_length_mm: 255.0,
            foot_width_mm: 92.0,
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
            rearfoot_posting_deg: 2.0,
            forefoot_posting_deg: 0.0,
            build_mode: mode,
            custom_outline: None,
            custom_pressure: None,
            pressure_alignment: crate::model::LayerAlignment::default(),
            scan_height_field: None,
            scan_alignment: crate::model::LayerAlignment::default(),
            scan_blend: 0.0,
            scan_max_height_mm: 16.0,
            scan_smoothness: 3.2,
            body_mass_kg: 72.0,
            activity: ActivityLevel::Walking,
            pressure_preset: PressurePreset::Normal,
            lattice_goal: LatticeGoal::Comfort,
            lattice_material: LatticeMaterial::Tpu85A,
            material_modulus_mpa: 12.0,
            material_density_g_cm3: 1.2,
            lattice_iteration: LatticeIteration::WallCellAndHeight,
            voxel_size_mm: 1.6,
            min_wall_mm: 0.8,
            max_wall_mm: 1.8,
            min_cell_mm: 5.0,
            max_cell_mm: 10.0,
        }
    }

    fn assert_watertight_manifold(indices: &[u32]) {
        let mut edge_counts: HashMap<(u32, u32), i32> = HashMap::new();
        for tri in indices.chunks_exact(3) {
            for &(u, v) in &[(tri[0], tri[1]), (tri[1], tri[2]), (tri[2], tri[0])] {
                if u < v {
                    *edge_counts.entry((u, v)).or_insert(0) += 1;
                } else {
                    *edge_counts.entry((v, u)).or_insert(0) -= 1;
                }
            }
        }
        let open_edges = edge_counts.values().filter(|&&c| c != 0).count();
        assert_eq!(open_edges, 0, "Mesh has {open_edges} non-watertight boundary edges");
    }

    #[test]
    fn cnc_solid_is_watertight_and_encodes_valid_stl_and_obj() {
        let p = sample_params(BuildMode::CncSolid);
        let res = build_insole_design(&p, Some(2.0));
        assert!(res.mesh.triangle_count > 1000);
        assert!(res.mesh.volume_cm3 > 80.0 && res.mesh.volume_cm3 < 500.0);
        assert_watertight_manifold(&res.mesh.indices);

        let stl_bytes = stl::encode_binary_stl(&res.mesh);
        assert_eq!(stl_bytes.len(), 84 + 50 * res.mesh.triangle_count as usize);

        let obj_bytes = obj::encode_wavefront_obj(&res.mesh);
        let obj_str = String::from_utf8(obj_bytes).expect("valid utf8 obj");
        assert!(obj_str.contains("o oy_insole"));
        assert!(obj_str.contains("\nv "));
        assert!(obj_str.contains("\nvn "));
        assert!(obj_str.contains("\nf "));
    }

    #[test]
    fn graded_lattice_is_watertight_and_lighter_than_solid() {
        let solid = build_insole_design(&sample_params(BuildMode::CncSolid), Some(1.6));
        let lattice = build_insole_design(&sample_params(BuildMode::GradedLattice), Some(1.6));
        assert!(lattice.mesh.triangle_count > solid.mesh.triangle_count);
        assert!(
            lattice.mesh.volume_cm3 < solid.mesh.volume_cm3,
            "Lattice volume ({}) should be lower than solid volume ({})",
            lattice.mesh.volume_cm3,
            solid.mesh.volume_cm3
        );
        assert_watertight_manifold(&lattice.mesh.indices);
        assert!(lattice.metrics.peak_pressure_kpa > 200.0);
        assert!(lattice.metrics.min_wall_mm >= 0.79);
    }

    #[test]
    fn underside_arch_relief_carves_vaulted_cavity_and_stays_watertight() {
        let flat = build_insole_design(&sample_params(BuildMode::CncSolid), Some(1.8));
        let mut p_rel = sample_params(BuildMode::CncSolid);
        p_rel.arch_height_mm = 16.0;
        p_rel.arch_underside_relief_mm = 7.0;
        p_rel.metatarsal_pad_height_mm = 4.0;
        p_rel.heel_relief_depth_mm = 3.0;
        p_rel.forefoot_posting_deg = -2.5;
        p_rel.foot_side = FootSide::Left;

        let relieved_solid = build_insole_design(&p_rel, Some(1.8));
        assert!(relieved_solid.metrics.max_underside_relief_mm > 5.0);
        assert!(relieved_solid.mesh.volume_cm3 < flat.mesh.volume_cm3 + 15.0);
        assert_watertight_manifold(&relieved_solid.mesh.indices);

        // Verify underside relief also stays 100% watertight in Graded Lattice mode!
        p_rel.build_mode = BuildMode::GradedLattice;
        let relieved_lattice = build_insole_design(&p_rel, Some(1.8));
        assert!(relieved_lattice.metrics.max_underside_relief_mm > 5.0);
        assert_watertight_manifold(&relieved_lattice.mesh.indices);
    }

    #[test]
    fn captured_a4_outline_builds_watertight_graded_lattice() {
        let sample_png = crate::capture::generate_sample_insole_photo_png().unwrap();
        let cap = crate::capture::extract_insole_from_a4_photo(
            &sample_png,
            &crate::model::CaptureOptions {
                detection_mode: crate::model::A4DetectionMode::Auto,
                threshold_bias: 0.0,
                flip_heel_toe: false,
                mirror_x: false,
            },
        )
        .unwrap();
        // Verify CNC Solid with captured A4 outline has clean rounded heel & toe tips (no flaring ears)
        let mut p_solid = sample_params(BuildMode::CncSolid);
        p_solid.custom_outline = Some(cap.outline.clone());
        let solid_res = build_insole_design(&p_solid, Some(1.6));
        assert_watertight_manifold(&solid_res.mesh.indices);
        let verts = &solid_res.mesh.vertices_mm;
        let mut heel_tip_x_min = f32::INFINITY;
        let mut heel_tip_x_max = f32::NEG_INFINITY;
        let mut toe_tip_x_min = f32::INFINITY;
        let mut toe_tip_x_max = f32::NEG_INFINITY;
        for v in verts.chunks_exact(3) {
            if v[1] < 2.0 {
                heel_tip_x_min = heel_tip_x_min.min(v[0]);
                heel_tip_x_max = heel_tip_x_max.max(v[0]);
            }
            if v[1] > cap.outline.length_mm - 2.0 {
                toe_tip_x_min = toe_tip_x_min.min(v[0]);
                toe_tip_x_max = toe_tip_x_max.max(v[0]);
            }
        }
        assert!(
            heel_tip_x_max - heel_tip_x_min < 40.0,
            "Heel tip flared unexpectedly: {} mm",
            heel_tip_x_max - heel_tip_x_min
        );
        assert!(
            toe_tip_x_max - toe_tip_x_min < 45.0,
            "Toe tip flared unexpectedly: {} mm",
            toe_tip_x_max - toe_tip_x_min
        );

        let mut p = sample_params(BuildMode::GradedLattice);
        p.custom_outline = Some(cap.outline);
        let res = build_insole_design(&p, Some(1.8));
        assert!(res.mesh.triangle_count > 3000);
        assert_watertight_manifold(&res.mesh.indices);
    }

    #[test]
    fn imported_pressure_and_3d_scan_blend_builds_watertight_insole() {
        // Synthetic imported pressure map + synthetic 3D scan height field
        let nx = 27usize;
        let ny = 63usize;
        let p_kpa: Vec<f32> = (0..(nx * ny))
            .map(|q| {
                let y = q / nx;
                if y < 16 || y > 40 { 320.0 } else { 70.0 }
            })
            .collect();
        let imp_p = crate::model::ImportedPressureMap {
            nx: nx as u32,
            ny: ny as u32,
            width_mm: 90.0,
            length_mm: 240.0,
            pressure_kpa: p_kpa,
            peak_kpa: 320.0,
            mean_kpa: 180.0,
        };
        let snx = 24usize;
        let sny = 48usize;
        let sh: Vec<f32> = (0..(snx * sny))
            .map(|q| {
                let x = (q % snx) as f32 / (snx - 1) as f32;
                let y = (q / snx) as f32 / (sny - 1) as f32;
                15.0 * (-(y - 0.42).powi(2) / 0.03).exp() * (1.0 - x).powf(1.5)
            })
            .collect();
        let scan_hf = crate::model::ScanHeightField {
            nx: snx as u32,
            ny: sny as u32,
            length_mm: 255.0,
            width_mm: 92.0,
            max_arch_height_mm: 15.0,
            height_mm: sh,
            mask: vec![1u8; snx * sny],
        };

        let mut p = sample_params(BuildMode::GradedLattice);
        p.custom_pressure = Some(imp_p);
        p.pressure_alignment.rotation_deg = 8.0;
        p.scan_height_field = Some(scan_hf);
        p.scan_alignment.rotation_deg = -5.0;
        p.scan_blend = 0.85;
        p.heel_cup_depth_mm = 0.0;
        p.rearfoot_posting_deg = 0.0;
        let fitted = prepare_fitted_scan_field(
            p.scan_height_field.as_ref().unwrap(),
            p.scan_max_height_mm,
            p.scan_smoothness,
        );
        // Verify outer lateral border (+X on Right foot) stays flat near base thickness (no upward curl!)
        let (_, z_lat) = evaluate_orthotic_surfaces_mm(40.0, 110.0, &p, Some(&fitted), None);
        let (_, z_med) = evaluate_orthotic_surfaces_mm(-28.0, 110.0, &p, Some(&fitted), None);
        assert!(
            z_lat < p.base_thickness_mm + 2.0,
            "Lateral edge rose too high: {z_lat} mm"
        );
        assert!(
            z_med > z_lat + 2.0,
            "Medial arch ({z_med} mm) should smoothly rise above lateral border ({z_lat} mm)"
        );

        let res = build_insole_design(&p, Some(1.8));
        assert!(res.mesh.triangle_count > 3000);
        assert_watertight_manifold(&res.mesh.indices);
    }
}
