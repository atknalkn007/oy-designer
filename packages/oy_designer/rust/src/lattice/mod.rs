//! Gibson-Ashby mechanical density solver, conjugate-gradient continuous phase fields,
//! and distance-normalized sheet gyroid SDF.

use crate::model::{DesignParams, LatticeGoal, LatticeIteration};
use crate::pressure::{gaussian_blur_2d, sample_bilinear, PressureGrid};

/// Sheet gyroid surface-area constant: rho* ~= K_GYR * t / L_eff.
pub const K_GYR: f32 = 3.1;
/// Maximum allowable compressive strain at peak plantar pressure (anti-bottoming-out).
pub const EPS_MAX: f32 = 0.35;
/// Solid bottom plate thickness (mm).
pub const BOTTOM_SKIN_MM: f32 = 1.0;
/// Solid outer perimeter wall thickness (mm) — guaranteed continuous & gap-free in preview and export.
pub const PERIMETER_RIM_MM: f32 = 2.0;
/// Extra cushioning height under peak pressure in Iteration 3 (mm).
pub const CUSHION_HEIGHT_BOOST_MM: f32 = 3.5;

/// Computed mechanical & geometric design maps on the pressure grid.
#[derive(Debug, Clone)]
pub struct LatticeDesignMaps {
    pub nx: usize,
    pub ny: usize,
    pub mask: Vec<u8>,
    pub pressure_kpa: Vec<f32>,
    pub cell_mm: Vec<f32>,
    pub wall_mm: Vec<f32>,
    pub rho: Vec<f32>,
    pub stiffness_mpa: Vec<f32>,
    pub deflection_mm: Vec<f32>,
    pub height_boost_mm: Vec<f32>,
    pub peak_pressure_kpa: f32,
    pub mean_pressure_kpa: f32,
}

/// Solves Gibson-Ashby density, cell size, wall thickness, and optional height-boost maps
/// from a plantar pressure grid.
pub fn compute_lattice_maps(grid: &PressureGrid, p: &DesignParams) -> LatticeDesignMaps {
    let n = grid.nx * grid.ny;
    let es = if p.material_modulus_mpa > 0.5 {
        p.material_modulus_mpa.clamp(0.5, 500.0)
    } else {
        p.lattice_material.bulk_modulus_mpa()
    };
    let t_min = p.min_wall_mm.clamp(0.4, 2.5);
    let t_max = p.max_wall_mm.clamp(t_min + 0.1, 3.5);
    let l_min = p.min_cell_mm.clamp(3.0, 14.0);
    let l_max = p.max_cell_mm.clamp(l_min + 0.5, 18.0);
    let l_one = 0.5 * (l_min + l_max);
    let base_lz = (p.base_thickness_mm - BOTTOM_SKIN_MM).max(4.0);

    let mut p_max = 0.0f32;
    let mut p_sum = 0.0f32;
    let mut count = 0usize;
    for i in 0..n {
        if grid.mask[i] != 0 {
            let v = grid.pressure_kpa[i];
            if v > p_max {
                p_max = v;
            }
            p_sum += v;
            count += 1;
        }
    }
    let p_max_safe = p_max.max(1.0);
    let mean_pressure_kpa = if count > 0 {
        p_sum / count as f32
    } else {
        0.0
    };

    // Anti-bottoming-out bound: E_min = (p_max [MPa]) / EPS_MAX, rho_need = sqrt(E_min / Es)
    let e_min = (p_max_safe / 1000.0) / EPS_MAX;
    let rho_need = (e_min / es).sqrt();
    let rho_max = 0.50f32;
    let rho_min = rho_need.max(0.24).min(rho_max - 0.04);

    let mut cell_mm = vec![l_max; n];
    let mut wall_mm = vec![t_min; n];
    let mut rho = vec![rho_max; n];
    let mut stiffness_mpa = vec![es * rho_max * rho_max; n];
    let mut deflection_mm = vec![0.0f32; n];

    let l_eff = |l: f32| (l * l * base_lz).cbrt();

    for i in 0..n {
        let ph = (grid.pressure_kpa[i] / p_max_safe).clamp(0.0, 1.0);
        let target_rho = if grid.mask[i] == 0 {
            rho_max
        } else {
            match p.lattice_goal {
                LatticeGoal::Comfort => rho_max - (rho_max - rho_min) * ph,
                LatticeGoal::Support => rho_min + (rho_max - rho_min) * ph,
            }
        };

        let li = match p.lattice_iteration {
            LatticeIteration::WallOnly => l_one,
            LatticeIteration::WallAndCell | LatticeIteration::WallCellAndHeight => {
                if grid.mask[i] != 0 {
                    l_max - (l_max - l_min) * ph
                } else {
                    l_max
                }
            }
        };
        let ti = (target_rho * l_eff(li) / K_GYR).clamp(t_min, t_max);
        let rho_eff = (K_GYR * ti / l_eff(li)).min(0.60);
        let e_star = es * rho_eff * rho_eff;

        cell_mm[i] = li;
        wall_mm[i] = ti;
        rho[i] = rho_eff;
        stiffness_mpa[i] = e_star;
        deflection_mm[i] = if e_star > 1e-4 {
            (grid.pressure_kpa[i] / 1000.0) / e_star * base_lz
        } else {
            0.0
        };
    }

    // Iteration 3: extra cushioning thickness under high-pressure zones
    let mut height_boost_mm = vec![0.0f32; n];
    if p.lattice_iteration == LatticeIteration::WallCellAndHeight {
        let norm_p: Vec<f32> = grid.pressure_kpa.iter().map(|&v| v / p_max_safe).collect();
        let sm = gaussian_blur_2d(&norm_p, grid.nx, grid.ny, 2.0);
        let mut mx = 1e-6f32;
        for i in 0..n {
            if grid.mask[i] != 0 && sm[i] > mx {
                mx = sm[i];
            }
        }
        for i in 0..n {
            let boost = CUSHION_HEIGHT_BOOST_MM * (sm[i] / mx).clamp(0.0, 1.0);
            height_boost_mm[i] = boost;
            let lz = base_lz + boost;
            if stiffness_mpa[i] > 1e-4 {
                deflection_mm[i] = (grid.pressure_kpa[i] / 1000.0) / stiffness_mpa[i] * lz;
            }
        }
    }

    LatticeDesignMaps {
        nx: grid.nx,
        ny: grid.ny,
        mask: grid.mask.clone(),
        pressure_kpa: grid.pressure_kpa.clone(),
        cell_mm,
        wall_mm,
        rho,
        stiffness_mpa,
        deflection_mm,
        height_boost_mm,
        peak_pressure_kpa: p_max,
        mean_pressure_kpa,
    }
}

/// Precomputed 2D phase-field trigonometric terms and spatial derivatives per voxel column.
pub struct PhaseFieldColumns {
    pub su: Vec<f32>,
    pub cu: Vec<f32>,
    pub sv: Vec<f32>,
    pub cv: Vec<f32>,
    pub ux: Vec<f32>,
    pub uy: Vec<f32>,
    pub vx: Vec<f32>,
    pub vy: Vec<f32>,
    pub l_achieved: Vec<f32>,
}

/// Solves least-squares phase fields u, v (in cell units) on a coarse 2 mm grid via
/// Conjugate Gradient so cell size transitions smoothly with zero seams.
pub fn build_phase_field_columns(
    l_blurred: &[f32],
    grid: &PressureGrid,
    w: usize,
    h: usize,
    ox_mm: f32,
    oy_mm: f32,
    lx_mm: f32,
    ly_mm: f32,
    vox_mm: f32,
) -> PhaseFieldColumns {
    let hc = 2.0f64;
    let wc = (lx_mm as f64 / hc).ceil() as usize + 2;
    let hc_n = (ly_mm as f64 / hc).ceil() as usize + 2;
    let nc = wc * hc_n;

    let mut lc = vec![0.0f64; nc];
    let mut l_min = f64::INFINITY;
    let mut l_max = f64::NEG_INFINITY;

    for j in 0..hc_n {
        let y = oy_mm + (j as f32) * (hc as f32);
        let fy = (y - grid.origin_y_mm) / grid.cell_y_mm - 0.5;
        for i in 0..wc {
            let x = ox_mm + (i as f32) * (hc as f32);
            let fx = (x - grid.origin_x_mm) / grid.cell_x_mm - 0.5;
            let val = sample_bilinear(l_blurred, grid.nx, grid.ny, fx, fy).max(2.0) as f64;
            lc[j * wc + i] = val;
            if val < l_min {
                l_min = val;
            }
            if val > l_max {
                l_max = val;
            }
        }
    }

    let (mut u_coarse, mut v_coarse) = if (l_max - l_min) < 0.05 {
        // Constant cell size: exact analytical linear phase fields.
        let mut u = vec![0.0f64; nc];
        let mut v = vec![0.0f64; nc];
        let cx = ox_mm as f64 + 0.5 * lx_mm as f64;
        let cy = oy_mm as f64 + 0.5 * ly_mm as f64;
        for j in 0..hc_n {
            for i in 0..wc {
                u[j * wc + i] = (ox_mm as f64 + i as f64 * hc - cx) / l_min;
                v[j * wc + i] = (oy_mm as f64 + j as f64 * hc - cy) / l_min;
            }
        }
        (u, v)
    } else {
        let tgt: Vec<f64> = lc.iter().map(|&l| 1.0 / l).collect();
        let mut q = tgt.clone();
        for _ in 0..3 {
            let (u, v) = solve_cg_phase_fields(&q, wc, hc_n, hc);
            let la = achieved_cell_size(&u, &v, wc, hc_n, hc);
            let k = median_ratio(&lc, &la);
            for i in 0..nc {
                let updated = q[i] * (la[i] * k / lc[i]).sqrt();
                q[i] = updated.clamp(0.7 * tgt[i], 1.45 * tgt[i]);
            }
        }
        let (mut u, mut v) = solve_cg_phase_fields(&q, wc, hc_n, hc);
        let la = achieved_cell_size(&u, &v, wc, hc_n, hc);
        let k = median_ratio(&la, &lc);
        for i in 0..nc {
            u[i] *= k;
            v[i] *= k;
        }
        (u, v)
    };

    // Convert coarse fields and their spatial gradients to f32 for fast bilinear lookup.
    let ux_c = finite_diff_x(&u_coarse, wc, hc_n, hc);
    let uy_c = finite_diff_y(&u_coarse, wc, hc_n, hc);
    let vx_c = finite_diff_x(&v_coarse, wc, hc_n, hc);
    let vy_c = finite_diff_y(&v_coarse, wc, hc_n, hc);

    let u_f32: Vec<f32> = u_coarse.drain(..).map(|v| v as f32).collect();
    let v_f32: Vec<f32> = v_coarse.drain(..).map(|v| v as f32).collect();
    let ux_f32: Vec<f32> = ux_c.into_iter().map(|v| v as f32).collect();
    let uy_f32: Vec<f32> = uy_c.into_iter().map(|v| v as f32).collect();
    let vx_f32: Vec<f32> = vx_c.into_iter().map(|v| v as f32).collect();
    let vy_f32: Vec<f32> = vy_c.into_iter().map(|v| v as f32).collect();

    let n2 = w * h;
    let mut su = vec![0.0f32; n2];
    let mut cu = vec![0.0f32; n2];
    let mut sv = vec![0.0f32; n2];
    let mut cv = vec![0.0f32; n2];
    let mut ux = vec![0.0f32; n2];
    let mut uy = vec![0.0f32; n2];
    let mut vx = vec![0.0f32; n2];
    let mut vy = vec![0.0f32; n2];
    let mut l_achieved = vec![0.0f32; n2];

    let tp = std::f32::consts::TAU;
    let hc_f = hc as f32;
    let ux0 = ux_f32[0];

    for j in 0..h {
        let y = oy_mm + (j as f32 - 1.0) * vox_mm;
        let fy = (y - oy_mm) / hc_f;
        for i in 0..w {
            let x = ox_mm + (i as f32 - 1.0) * vox_mm;
            let fx = (x - ox_mm) / hc_f;
            let q = j * w + i;

            let u_val = sample_bilinear(&u_f32, wc, hc_n, fx, fy)
                + if fx < 0.0 { fx * hc_f * ux0 } else { 0.0 };
            let v_val = sample_bilinear(&v_f32, wc, hc_n, fx, fy);

            let (s_u, c_u) = (tp * u_val).sin_cos();
            let (s_v, c_v) = (tp * v_val).sin_cos();
            su[q] = s_u;
            cu[q] = c_u;
            sv[q] = s_v;
            cv[q] = c_v;

            let dux = sample_bilinear(&ux_f32, wc, hc_n, fx, fy);
            let duy = sample_bilinear(&uy_f32, wc, hc_n, fx, fy);
            let dvx = sample_bilinear(&vx_f32, wc, hc_n, fx, fy);
            let dvy = sample_bilinear(&vy_f32, wc, hc_n, fx, fy);
            ux[q] = dux;
            uy[q] = duy;
            vx[q] = dvx;
            vy[q] = dvy;
            let g2 = 0.5 * (dux * dux + duy * duy + dvx * dvx + dvy * dvy);
            l_achieved[q] = 1.0 / g2.max(1e-6).sqrt();
        }
    }

    PhaseFieldColumns {
        su,
        cu,
        sv,
        cv,
        ux,
        uy,
        vx,
        vy,
        l_achieved,
    }
}

/// Evaluates the smooth polynomial minimum `smin(a, b, k)`.
#[inline]
pub fn smin(a: f32, b: f32, k: f32) -> f32 {
    let h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
    b * (1.0 - h) + a * h - k * h * (1.0 - h)
}

/// Evaluates distance-normalized gyroid sheet SDF combined smoothly with contoured bottom plate,
/// perimeter rim, and outer orthotic volume (including optional underside arch relief).
#[inline]
#[allow(clippy::too_many_arguments)]
pub fn evaluate_gyroid_voxel(
    pf: &PhaseFieldColumns,
    q: usize,
    d2_mm: f32,
    z_mm: f32,
    bot_h_mm: f32,
    db_dx: f32,
    db_dy: f32,
    top_h_mm: f32,
    dt_dx: f32,
    dt_dy: f32,
    half_wall_mm: f32,
    orthotic_vol_sdf: f32,
    vox_mm: f32,
) -> f32 {
    // Guarantee the solid bottom skin & outer perimeter wall are always >= ~1.85 voxels thick so
    // Marching Cubes NEVER punches holes through the outer wall in preview or full-res export.
    let eff_bottom = BOTTOM_SKIN_MM.max(1.45 * vox_mm);
    let eff_rim = PERIMETER_RIM_MM.max(1.85 * vox_mm);
    let skin_top = bot_h_mm + eff_bottom;
    let lz = (top_h_mm - skin_top).max(2.0);
    let w = (z_mm - skin_top) / lz;
    let tp = std::f32::consts::TAU;
    let (sw, cw) = (tp * w).sin_cos();

    let su = pf.su[q];
    let cu = pf.cu[q];
    let sv = pf.sv[q];
    let cv = pf.cv[q];

    let g = su * cv + sv * cw + sw * cu;
    let gu = tp * (cu * cv - sw * su);
    let gv = tp * (-su * sv + cv * cw);
    let gw = tp * (-sv * sw + cw * cu);

    // Exact chain-rule derivatives of w(x,y,z) = (z - b(x,y) - SKIN) / (h(x,y) - b(x,y) - SKIN)
    let dw_dx = (-db_dx - w * (dt_dx - db_dx)) / lz;
    let dw_dy = (-db_dy - w * (dt_dy - db_dy)) / lz;
    let gx = gu * pf.ux[q] + gv * pf.vx[q] + gw * dw_dx;
    let gy = gu * pf.uy[q] + gv * pf.vy[q] + gw * dw_dy;
    let gz = gw / lz;
    let grad_norm = (gx * gx + gy * gy + gz * gz).sqrt().max(0.5);
    let dd = g / grad_norm;

    // Sheet gyroid |dd| <= half_wall_mm, smooth union with bottom skin & continuous outer perimeter wall
    let mut s = smin(dd.abs() - half_wall_mm, z_mm - skin_top, 0.7);
    s = smin(s, -d2_mm - eff_rim, 0.65);
    // Exact crisp intersection with outer orthotic volume preserves 100% solid continuous outer wall!
    s.max(orthotic_vol_sdf)
}

fn solve_cg_phase_fields(q: &[f64], w: usize, h: usize, step: f64) -> (Vec<f64>, Vec<f64>) {
    let n = w * h;
    let inv_h2 = 1.0 / (step * step);

    let apply = |x: &[f64], out: &mut [f64]| {
        out.fill(0.0);
        for j in 0..h {
            let row = j * w;
            for i in 0..(w - 1) {
                let a = row + i;
                let b = a + 1;
                let d = (x[b] - x[a]) * inv_h2;
                out[a] -= d;
                out[b] += d;
            }
        }
        for j in 0..(h - 1) {
            let row = j * w;
            for i in 0..w {
                let a = row + i;
                let b = a + w;
                let d = (x[b] - x[a]) * inv_h2;
                out[a] -= d;
                out[b] += d;
            }
        }
        out[0] += x[0];
    };

    let solve = |rhs: &[f64]| -> Vec<f64> {
        let mut x = vec![0.0f64; n];
        let mut r = rhs.to_vec();
        let mut p = rhs.to_vec();
        let mut ap = vec![0.0f64; n];
        let mut rr: f64 = r.iter().map(|&v| v * v).sum();
        let r0 = rr;
        if r0 <= 1e-24 {
            return x;
        }
        for _ in 0..1500 {
            if rr <= 1e-14 * r0 {
                break;
            }
            apply(&p, &mut ap);
            let mut pap = 0.0f64;
            for i in 0..n {
                pap += p[i] * ap[i];
            }
            if pap.abs() <= 1e-30 {
                break;
            }
            let alpha = rr / pap;
            let mut rn = 0.0f64;
            for i in 0..n {
                x[i] += alpha * p[i];
                r[i] -= alpha * ap[i];
                rn += r[i] * r[i];
            }
            let beta = rn / rr;
            rr = rn;
            for i in 0..n {
                p[i] = r[i] + beta * p[i];
            }
        }
        x
    };

    let mut rhs_u = vec![0.0f64; n];
    let mut rhs_v = vec![0.0f64; n];
    for j in 0..h {
        let row = j * w;
        for i in 0..(w - 1) {
            let a = row + i;
            let b = a + 1;
            let g = 0.5 * (q[a] + q[b]) / step;
            rhs_u[a] -= g;
            rhs_u[b] += g;
        }
    }
    for j in 0..(h - 1) {
        let row = j * w;
        for i in 0..w {
            let a = row + i;
            let b = a + w;
            let g = 0.5 * (q[a] + q[b]) / step;
            rhs_v[a] -= g;
            rhs_v[b] += g;
        }
    }
    rhs_u[0] = 0.0;
    rhs_v[0] = 0.0;
    (solve(&rhs_u), solve(&rhs_v))
}

fn finite_diff_x(a: &[f64], w: usize, h: usize, step: f64) -> Vec<f64> {
    let mut g = vec![0.0f64; w * h];
    for j in 0..h {
        let row = j * w;
        for i in 0..w {
            let i0 = i.saturating_sub(1);
            let i1 = (i + 1).min(w - 1);
            g[row + i] = (a[row + i1] - a[row + i0]) / ((i1 - i0).max(1) as f64 * step);
        }
    }
    g
}

fn finite_diff_y(a: &[f64], w: usize, h: usize, step: f64) -> Vec<f64> {
    let mut g = vec![0.0f64; w * h];
    for j in 0..h {
        let j0 = j.saturating_sub(1);
        let j1 = (j + 1).min(h - 1);
        let denom = (j1 - j0).max(1) as f64 * step;
        for i in 0..w {
            g[j * w + i] = (a[j1 * w + i] - a[j0 * w + i]) / denom;
        }
    }
    g
}

fn achieved_cell_size(u: &[f64], v: &[f64], w: usize, h: usize, step: f64) -> Vec<f64> {
    let ux = finite_diff_x(u, w, h, step);
    let uy = finite_diff_y(u, w, h, step);
    let vx = finite_diff_x(v, w, h, step);
    let vy = finite_diff_y(v, w, h, step);
    (0..(w * h))
        .map(|i| {
            let g2 = 0.5 * (ux[i] * ux[i] + uy[i] * uy[i] + vx[i] * vx[i] + vy[i] * vy[i]);
            1.0 / g2.max(1e-12).sqrt()
        })
        .collect()
}

fn median_ratio(num: &[f64], den: &[f64]) -> f64 {
    let mut ratios: Vec<f64> = num
        .iter()
        .zip(den.iter())
        .map(|(&a, &b)| a / b.max(1e-9))
        .collect();
    ratios.sort_by(|a, b| a.total_cmp(b));
    ratios[ratios.len() / 2]
}
