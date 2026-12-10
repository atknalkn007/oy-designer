//! 3D foot scan importer (Binary/ASCII STL, Wavefront OBJ, ASCII/Binary PLY),
//! heel-to-toe canonical registration, plantar-only normal filtering (rejects vertical side walls),
//! and smooth plantar surface height-field extraction (mm).

use std::collections::{HashMap, HashSet};
use std::io::Cursor;

use image::{ImageFormat, Rgb, RgbImage};

use crate::model::{FootSide, ScanHeightField, ScanImportResult, ScanPreviewMesh};
use crate::pressure::gaussian_blur_2d;

pub const SCAN_NX: usize = 48;
pub const SCAN_NY: usize = 96;

/// Minimum |n_z| of a triangle normal to be treated as part of the plantar / arch underside
/// (0.48 ~= max 61 deg slope from horizontal; rejects steep outer lateral/medial/toe walls).
const MIN_PLANTAR_NORMAL_Z: f32 = 0.48;

struct RawMesh {
    vertices: Vec<[f32; 3]>,
    triangles: Vec<[usize; 3]>,
}

/// Imports a 3D foot scan mesh (STL, OBJ, or PLY), aligns it to canonical mm frame
/// (heel Y = 0, plantar contact Z = 0), filters out steep outer side-wall triangles,
/// detects Left/Right foot side from medial arch elevation, rasterizes the plantar surface
/// height-field, and generates a top-down elevation preview PNG.
pub fn import_foot_scan(bytes: &[u8], file_name: &str) -> Result<ScanImportResult, String> {
    let lower = file_name.to_lowercase();
    let mut mesh = if lower.ends_with(".obj") {
        parse_obj(bytes)?
    } else if lower.ends_with(".ply") {
        parse_ply(bytes)?
    } else {
        parse_stl(bytes)?
    };

    if mesh.vertices.is_empty() {
        return Err("3D scan contains zero vertices.".to_string());
    }

    // 1. Compute bounding box & normalize units to mm
    let (mut min_x, mut max_x) = (f32::INFINITY, f32::NEG_INFINITY);
    let (mut min_y, mut max_y) = (f32::INFINITY, f32::NEG_INFINITY);
    let (mut min_z, mut max_z) = (f32::INFINITY, f32::NEG_INFINITY);

    for v in &mesh.vertices {
        if !v[0].is_finite() || !v[1].is_finite() || !v[2].is_finite() {
            continue;
        }
        min_x = min_x.min(v[0]);
        max_x = max_x.max(v[0]);
        min_y = min_y.min(v[1]);
        max_y = max_y.max(v[1]);
        min_z = min_z.min(v[2]);
        max_z = max_z.max(v[2]);
    }

    let dx = (max_x - min_x).max(1e-3);
    let dy = (max_y - min_y).max(1e-3);
    let dz = (max_z - min_z).max(1e-3);

    let unit_scale = if dx.max(dy).max(dz) < 1.0 {
        1000.0
    } else if dx.max(dy).max(dz) < 40.0 {
        10.0
    } else {
        1.0
    };

    let swap_xy = dx > dy * 1.15;

    for v in &mut mesh.vertices {
        let mut x = (v[0] - min_x) * unit_scale;
        let mut y = (v[1] - min_y) * unit_scale;
        let z = (v[2] - min_z) * unit_scale;
        if swap_xy {
            std::mem::swap(&mut x, &mut y);
        }
        *v = [x, y, z];
    }

    // Recompute bounds in canonical mm frame
    let (mut min_x, mut max_x) = (f32::INFINITY, f32::NEG_INFINITY);
    let (mut min_y, mut max_y) = (f32::INFINITY, f32::NEG_INFINITY);
    for v in &mesh.vertices {
        min_x = min_x.min(v[0]);
        max_x = max_x.max(v[0]);
        min_y = min_y.min(v[1]);
        max_y = max_y.max(v[1]);
    }
    let length_mm = (max_y - min_y).max(1.0);
    let width_mm = (max_x - min_x).max(1.0);

    // Auto-orient heel (narrower rear third) at Y = 0 and forefoot (wider front third) at Y = length_mm.
    let (mut r_x0, mut r_x1) = (f32::INFINITY, f32::NEG_INFINITY);
    let (mut f_x0, mut f_x1) = (f32::INFINITY, f32::NEG_INFINITY);
    for v in &mesh.vertices {
        let t = (v[1] - min_y) / length_mm;
        if (0.08..=0.25).contains(&t) {
            r_x0 = r_x0.min(v[0]);
            r_x1 = r_x1.max(v[0]);
        } else if (0.62..=0.80).contains(&t) {
            f_x0 = f_x0.min(v[0]);
            f_x1 = f_x1.max(v[0]);
        }
    }
    if (r_x1 - r_x0) > (f_x1 - f_x0) * 1.05 {
        for v in &mut mesh.vertices {
            v[1] = max_y - (v[1] - min_y);
            v[0] = max_x - (v[0] - min_x);
        }
    }

    // Center X around 0 and ground Y to 0.
    let cx = 0.5 * (min_x + max_x);
    for v in &mut mesh.vertices {
        v[0] -= cx;
        v[1] -= min_y;
    }

    // 2. Rasterize plantar surface (minimum Z per cell), filtering out steep vertical outer walls!
    let half_w = 0.5 * width_mm;
    let mut z_min_grid = vec![f32::INFINITY; SCAN_NX * SCAN_NY];

    if mesh.triangles.is_empty() {
        for v in &mesh.vertices {
            // Point-cloud fallback: keep only plantar zone up to 24 mm above contact plane
            if v[2] > 24.0 {
                continue;
            }
            let fx = ((v[0] + half_w) / width_mm).clamp(0.0, 1.0) * (SCAN_NX - 1) as f32;
            let fy = (v[1] / length_mm).clamp(0.0, 1.0) * (SCAN_NY - 1) as f32;
            let ix = fx.round() as usize;
            let iy = fy.round() as usize;
            let q = iy * SCAN_NX + ix;
            if v[2] < z_min_grid[q] {
                z_min_grid[q] = v[2];
            }
        }
    } else {
        // First pass: only accept gently sloped plantar triangles (|n_z| >= MIN_PLANTAR_NORMAL_Z)
        // so steep outer lateral walls and vertical toe/heel rims do NOT curl the insole edge upward.
        let mut accepted_tris = 0usize;
        for &[ia, ib, ic] in &mesh.triangles {
            let a = mesh.vertices[ia];
            let b = mesh.vertices[ib];
            let c = mesh.vertices[ic];

            let ux = b[0] - a[0];
            let uy = b[1] - a[1];
            let uz = b[2] - a[2];
            let vx = c[0] - a[0];
            let vy = c[1] - a[1];
            let vz = c[2] - a[2];
            let nx = uy * vz - uz * vy;
            let ny = uz * vx - ux * vz;
            let nz = ux * vy - uy * vx;
            let nlen = (nx * nx + ny * ny + nz * nz).sqrt();
            if nlen <= 1e-8 || (nz.abs() / nlen) < MIN_PLANTAR_NORMAL_Z {
                continue;
            }
            // Ignore upper-dorsum triangles far above the plantar arch region (> 26 mm)
            if a[2].min(b[2]).min(c[2]) > 26.0 {
                continue;
            }
            accepted_tris += 1;
            rasterize_triangle_min_z(a, b, c, half_w, width_mm, length_mm, &mut z_min_grid);
        }

        // Fallback if a non-standard mesh had degenerate normals: rasterize all low-Z triangles
        if accepted_tris < 20 {
            for &[ia, ib, ic] in &mesh.triangles {
                let a = mesh.vertices[ia];
                let b = mesh.vertices[ib];
                let c = mesh.vertices[ic];
                if a[2].min(b[2]).min(c[2]) > 26.0 {
                    continue;
                }
                rasterize_triangle_min_z(a, b, c, half_w, width_mm, length_mm, &mut z_min_grid);
            }
        }
    }

    // 3. Build plantar contact mask, fill small gaps, normalize floor to 0, and smooth gently
    let mut mask = vec![0u8; SCAN_NX * SCAN_NY];
    let mut height = vec![0.0f32; SCAN_NX * SCAN_NY];
    for q in 0..(SCAN_NX * SCAN_NY) {
        if z_min_grid[q].is_finite() {
            mask[q] = 1;
            height[q] = z_min_grid[q].clamp(0.0, 26.0);
        }
    }

    // Fill 1-2 pixel interior holes by averaging valid 4-neighbors
    for _ in 0..3 {
        let prev_m = mask.clone();
        let prev_h = height.clone();
        for y in 1..(SCAN_NY - 1) {
            for x in 1..(SCAN_NX - 1) {
                let q = y * SCAN_NX + x;
                if prev_m[q] != 0 {
                    continue;
                }
                let mut sum = 0.0f32;
                let mut cnt = 0usize;
                for nb in [q - 1, q + 1, q - SCAN_NX, q + SCAN_NX] {
                    if prev_m[nb] != 0 {
                        sum += prev_h[nb];
                        cnt += 1;
                    }
                }
                if cnt >= 2 {
                    mask[q] = 1;
                    height[q] = sum / cnt as f32;
                }
            }
        }
    }

    // Normalize floor baseline (5th percentile of active plantar cells -> 0.0 mm)
    let mut active_z: Vec<f32> = height
        .iter()
        .zip(mask.iter())
        .filter_map(|(&z, &m)| if m != 0 { Some(z) } else { None })
        .collect();
    if active_z.len() < 30 {
        return Err("3D scan plantar projection produced too few valid cells.".to_string());
    }
    active_z.sort_by(|a, b| a.total_cmp(b));
    let floor_z = active_z[(active_z.len() * 5) / 100];
    for q in 0..(SCAN_NX * SCAN_NY) {
        if mask[q] != 0 {
            height[q] = (height[q] - floor_z).clamp(0.0, 26.0);
        } else {
            height[q] = 0.0;
        }
    }

    // Baseline smooth (orthotic/mod.rs applies additional clinician-controlled orthotic surface fitting)
    let mut smoothed = gaussian_blur_2d(&height, SCAN_NX, SCAN_NY, 1.4);
    let mut max_arch = 0.0f32;
    for q in 0..(SCAN_NX * SCAN_NY) {
        if mask[q] == 0 {
            smoothed[q] = 0.0;
        } else if smoothed[q] > max_arch {
            max_arch = smoothed[q];
        }
    }

    // Auto-detect foot side from medial arch elevation in midfoot (Y = 28%..58%):
    // Top-down Z-up frame: Right foot medial arch is on X < 0 (left half), Left foot medial arch is on X > 0 (right half).
    let mut neg_sum = 0.0f32;
    let mut pos_sum = 0.0f32;
    let mut neg_cnt = 0usize;
    let mut pos_cnt = 0usize;
    let y0 = (SCAN_NY * 28) / 100;
    let y1 = (SCAN_NY * 58) / 100;
    for y in y0..y1 {
        for x in 0..SCAN_NX {
            let q = y * SCAN_NX + x;
            if mask[q] == 0 {
                continue;
            }
            if x < SCAN_NX / 2 {
                neg_sum += smoothed[q];
                neg_cnt += 1;
            } else {
                pos_sum += smoothed[q];
                pos_cnt += 1;
            }
        }
    }
    let neg_avg = if neg_cnt > 0 { neg_sum / neg_cnt as f32 } else { 0.0 };
    let pos_avg = if pos_cnt > 0 { pos_sum / pos_cnt as f32 } else { 0.0 };
    let detected_side = if (neg_avg - pos_avg).abs() > 0.4 {
        Some(if neg_avg > pos_avg {
            FootSide::Right
        } else {
            FootSide::Left
        })
    } else {
        None
    };

    let preview_png = render_scan_preview(&smoothed, &mask, max_arch.max(1.0))?;
    let ghost_mesh = build_ghost_preview_mesh(&mesh, floor_z);

    Ok(ScanImportResult {
        file_label: file_name.to_string(),
        triangle_count: mesh.triangles.len() as u32,
        detected_side,
        height_field: ScanHeightField {
            nx: SCAN_NX as u32,
            ny: SCAN_NY as u32,
            length_mm,
            width_mm,
            max_arch_height_mm: max_arch,
            height_mm: smoothed,
            mask,
        },
        ghost_mesh,
        preview_png,
    })
}

/// Decimates the full canonical 3D foot scan via spatial vertex clustering so the entire foot
/// (plantar sole, sides, toes, dorsum/ankle) renders smoothly at 60 FPS as a translucent ghost.
fn build_ghost_preview_mesh(mesh: &RawMesh, floor_z: f32) -> ScanPreviewMesh {
    if mesh.triangles.is_empty() {
        return ScanPreviewMesh {
            vertices_mm: Vec::new(),
            indices: Vec::new(),
        };
    }

    // Small meshes need no decimation; larger scans cluster onto a smooth ~2.5-5.0 mm grid.
    let n_tris = mesh.triangles.len();
    if n_tris <= 2400 {
        let mut vertices_mm = Vec::with_capacity(mesh.vertices.len() * 3);
        for v in &mesh.vertices {
            vertices_mm.push(v[0]);
            vertices_mm.push(v[1]);
            vertices_mm.push((v[2] - floor_z).max(-2.0));
        }
        let mut indices = Vec::with_capacity(n_tris * 3);
        for &[a, b, c] in &mesh.triangles {
            indices.push(a as u32);
            indices.push(b as u32);
            indices.push(c as u32);
        }
        return ScanPreviewMesh {
            vertices_mm,
            indices,
        };
    }

    let mut cell_mm = if n_tris > 60_000 {
        5.0f32
    } else if n_tris > 25_000 {
        3.6f32
    } else {
        2.6f32
    };

    for _attempt in 0..3 {
        let inv = 1.0 / cell_mm;
        let mut cell_map: HashMap<(i32, i32, i32), usize> = HashMap::new();
        let mut sums: Vec<[f64; 3]> = Vec::new();
        let mut counts: Vec<u32> = Vec::new();
        let mut v_remap = vec![0u32; mesh.vertices.len()];

        for (vi, v) in mesh.vertices.iter().enumerate() {
            let z = (v[2] - floor_z).max(-2.0);
            let key = (
                (v[0] * inv).floor() as i32,
                (v[1] * inv).floor() as i32,
                (z * inv).floor() as i32,
            );
            let cid = if let Some(&existing) = cell_map.get(&key) {
                existing
            } else {
                let id = sums.len();
                cell_map.insert(key, id);
                sums.push([0.0; 3]);
                counts.push(0);
                id
            };
            sums[cid][0] += v[0] as f64;
            sums[cid][1] += v[1] as f64;
            sums[cid][2] += z as f64;
            counts[cid] += 1;
            v_remap[vi] = cid as u32;
        }

        let mut seen_tris: HashSet<(u32, u32, u32)> = HashSet::new();
        let mut indices = Vec::new();
        for &[a, b, c] in &mesh.triangles {
            let ca = v_remap[a];
            let cb = v_remap[b];
            let cc = v_remap[c];
            if ca == cb || cb == cc || ca == cc {
                continue;
            }
            let mut key = [ca, cb, cc];
            key.sort_unstable();
            if seen_tris.insert((key[0], key[1], key[2])) {
                indices.push(ca);
                indices.push(cb);
                indices.push(cc);
            }
        }

        if indices.len() / 3 <= 4200 || _attempt == 2 {
            let mut vertices_mm = Vec::with_capacity(sums.len() * 3);
            for (s, &cnt) in sums.iter().zip(counts.iter()) {
                let inv_c = 1.0 / cnt.max(1) as f64;
                vertices_mm.push((s[0] * inv_c) as f32);
                vertices_mm.push((s[1] * inv_c) as f32);
                vertices_mm.push((s[2] * inv_c) as f32);
            }
            return ScanPreviewMesh {
                vertices_mm,
                indices,
            };
        }
        cell_mm *= 1.45;
    }

    ScanPreviewMesh {
        vertices_mm: Vec::new(),
        indices: Vec::new(),
    }
}

fn rasterize_triangle_min_z(
    a: [f32; 3],
    b: [f32; 3],
    c: [f32; 3],
    half_w: f32,
    width_mm: f32,
    length_mm: f32,
    z_min_grid: &mut [f32],
) {
    let ax = ((a[0] + half_w) / width_mm) * (SCAN_NX - 1) as f32;
    let ay = (a[1] / length_mm) * (SCAN_NY - 1) as f32;
    let bx = ((b[0] + half_w) / width_mm) * (SCAN_NX - 1) as f32;
    let by = (b[1] / length_mm) * (SCAN_NY - 1) as f32;
    let cx2 = ((c[0] + half_w) / width_mm) * (SCAN_NX - 1) as f32;
    let cy2 = (c[1] / length_mm) * (SCAN_NY - 1) as f32;

    for (gx, gy, gz) in [(ax, ay, a[2]), (bx, by, b[2]), (cx2, cy2, c[2])] {
        let ix = gx.round().clamp(0.0, (SCAN_NX - 1) as f32) as usize;
        let iy = gy.round().clamp(0.0, (SCAN_NY - 1) as f32) as usize;
        let q = iy * SCAN_NX + ix;
        if gz < z_min_grid[q] {
            z_min_grid[q] = gz;
        }
    }

    let min_ix = ax.min(bx).min(cx2).floor().max(0.0) as usize;
    let max_ix = ax.max(bx).max(cx2).ceil().min((SCAN_NX - 1) as f32) as usize;
    let min_iy = ay.min(by).min(cy2).floor().max(0.0) as usize;
    let max_iy = ay.max(by).max(cy2).ceil().min((SCAN_NY - 1) as f32) as usize;

    let denom = (by - cy2) * (ax - cx2) + (cx2 - bx) * (ay - cy2);
    if denom.abs() < 1e-6 {
        return;
    }
    let inv_d = 1.0 / denom;

    for iy in min_iy..=max_iy {
        let py = iy as f32;
        for ix in min_ix..=max_ix {
            let px = ix as f32;
            let w0 = ((by - cy2) * (px - cx2) + (cx2 - bx) * (py - cy2)) * inv_d;
            let w1 = ((cy2 - ay) * (px - cx2) + (ax - cx2) * (py - cy2)) * inv_d;
            let w2 = 1.0 - w0 - w1;
            if w0 >= -0.02 && w1 >= -0.02 && w2 >= -0.02 {
                let z = w0 * a[2] + w1 * b[2] + w2 * c[2];
                let q = iy * SCAN_NX + ix;
                if z < z_min_grid[q] {
                    z_min_grid[q] = z;
                }
            }
        }
    }
}

fn render_scan_preview(height: &[f32], mask: &[u8], max_h: f32) -> Result<Vec<u8>, String> {
    let scale = 2usize;
    let w = (SCAN_NX * scale) as u32;
    let h = (SCAN_NY * scale) as u32;
    let mut img = RgbImage::from_pixel(w, h, Rgb([18, 22, 27]));

    for y in 0..SCAN_NY {
        let py_base = (SCAN_NY - 1 - y) * scale;
        for x in 0..SCAN_NX {
            let q = y * SCAN_NX + x;
            if mask[q] == 0 {
                continue;
            }
            let t = (height[q] / max_h).clamp(0.0, 1.0);
            let r = (24.0 + 225.0 * t.powf(1.2)).clamp(0.0, 255.0) as u8;
            let g = (60.0 + 165.0 * (t * std::f32::consts::PI * 0.85).sin().max(0.0))
                .clamp(0.0, 255.0) as u8;
            let b = (110.0 + 110.0 * (1.0 - t * 0.7)).clamp(0.0, 255.0) as u8;
            let col = Rgb([r, g, b]);
            for dy in 0..scale {
                for dx in 0..scale {
                    img.put_pixel((x * scale + dx) as u32, (py_base + dy) as u32, col);
                }
            }
        }
    }

    let mut cursor = Cursor::new(Vec::new());
    img.write_to(&mut cursor, ImageFormat::Png)
        .map_err(|e| format!("Failed to encode scan preview PNG: {e}"))?;
    Ok(cursor.into_inner())
}

// ---------------------------------------------------------------------------
// Mesh parsers: Binary/ASCII STL, Wavefront OBJ, ASCII/Binary PLY
// ---------------------------------------------------------------------------

fn parse_stl(bytes: &[u8]) -> Result<RawMesh, String> {
    if bytes.len() >= 84 {
        let n_tri = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]) as usize;
        if bytes.len() == 84 + n_tri * 50 && n_tri > 0 {
            let mut vertices = Vec::with_capacity(n_tri * 3);
            let mut triangles = Vec::with_capacity(n_tri);
            for t in 0..n_tri {
                let mut o = 84 + t * 50 + 12;
                let base = vertices.len();
                for _ in 0..3 {
                    let x = f32::from_le_bytes([bytes[o], bytes[o + 1], bytes[o + 2], bytes[o + 3]]);
                    let y = f32::from_le_bytes([bytes[o + 4], bytes[o + 5], bytes[o + 6], bytes[o + 7]]);
                    let z = f32::from_le_bytes([bytes[o + 8], bytes[o + 9], bytes[o + 10], bytes[o + 11]]);
                    o += 12;
                    vertices.push([x, y, z]);
                }
                triangles.push([base, base + 1, base + 2]);
            }
            return Ok(RawMesh { vertices, triangles });
        }
    }

    let text = std::str::from_utf8(bytes)
        .map_err(|_| "Unrecognized STL file (neither valid binary size nor ASCII text).".to_string())?;
    let mut vertices = Vec::new();
    let mut triangles = Vec::new();
    let mut tri_buf = Vec::with_capacity(3);
    for line in text.lines() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("vertex ") {
            let nums: Vec<f32> = rest
                .split_whitespace()
                .filter_map(|s| s.parse::<f32>().ok())
                .collect();
            if nums.len() >= 3 {
                let idx = vertices.len();
                vertices.push([nums[0], nums[1], nums[2]]);
                tri_buf.push(idx);
                if tri_buf.len() == 3 {
                    triangles.push([tri_buf[0], tri_buf[1], tri_buf[2]]);
                    tri_buf.clear();
                }
            }
        }
    }
    if triangles.is_empty() {
        return Err("No triangles found in STL file.".to_string());
    }
    Ok(RawMesh { vertices, triangles })
}

fn parse_obj(bytes: &[u8]) -> Result<RawMesh, String> {
    let text = std::str::from_utf8(bytes).map_err(|_| "OBJ file is not valid UTF-8.".to_string())?;
    let mut vertices = Vec::new();
    let mut triangles = Vec::new();

    for line in text.lines() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("v ") {
            let nums: Vec<f32> = rest
                .split_whitespace()
                .filter_map(|s| s.parse::<f32>().ok())
                .collect();
            if nums.len() >= 3 {
                vertices.push([nums[0], nums[1], nums[2]]);
            }
        } else if let Some(rest) = t.strip_prefix("f ") {
            let mut face_idx = Vec::new();
            for tok in rest.split_whitespace() {
                if let Some(v_part) = tok.split('/').next() {
                    if let Ok(raw_i) = v_part.parse::<isize>() {
                        let resolved = if raw_i > 0 {
                            (raw_i - 1) as usize
                        } else {
                            (vertices.len() as isize + raw_i).max(0) as usize
                        };
                        if resolved < vertices.len() {
                            face_idx.push(resolved);
                        }
                    }
                }
            }
            for k in 1..face_idx.len().saturating_sub(1) {
                triangles.push([face_idx[0], face_idx[k], face_idx[k + 1]]);
            }
        }
    }
    if vertices.is_empty() {
        return Err("OBJ file contains no vertices.".to_string());
    }
    Ok(RawMesh { vertices, triangles })
}

fn parse_ply(bytes: &[u8]) -> Result<RawMesh, String> {
    let end_tag = b"end_header";
    let header_pos = bytes
        .windows(end_tag.len())
        .position(|w| w == end_tag)
        .ok_or_else(|| "Invalid PLY file (missing end_header).".to_string())?;
    let mut body_start = header_pos + end_tag.len();
    while body_start < bytes.len() && (bytes[body_start] == b'\r' || bytes[body_start] == b'\n') {
        body_start += 1;
    }
    let header = std::str::from_utf8(&bytes[..header_pos])
        .map_err(|_| "PLY header is not valid UTF-8.".to_string())?;

    let mut is_binary_le = false;
    let mut n_verts = 0usize;
    let mut n_faces = 0usize;
    let mut in_vertex = false;
    let mut x_off: Option<(usize, bool)> = None;
    let mut y_off: Option<(usize, bool)> = None;
    let mut z_off: Option<(usize, bool)> = None;
    let mut cur_off = 0usize;

    for line in header.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.is_empty() {
            continue;
        }
        match parts[0] {
            "format" if parts.len() >= 2 => {
                is_binary_le = parts[1].contains("binary_little_endian");
            }
            "element" if parts.len() >= 3 => {
                in_vertex = parts[1] == "vertex";
                if parts[1] == "vertex" {
                    n_verts = parts[2].parse().unwrap_or(0);
                } else if parts[1] == "face" {
                    n_faces = parts[2].parse().unwrap_or(0);
                }
            }
            "property" if in_vertex && parts.len() >= 3 && parts[1] != "list" => {
                let sz = match parts[1] {
                    "char" | "uchar" | "int8" | "uint8" => 1,
                    "short" | "ushort" | "int16" | "uint16" => 2,
                    "int" | "uint" | "float" | "int32" | "uint32" | "float32" => 4,
                    "double" | "float64" => 8,
                    _ => 4,
                };
                let is_f64 = sz == 8;
                match parts[2] {
                    "x" => x_off = Some((cur_off, is_f64)),
                    "y" => y_off = Some((cur_off, is_f64)),
                    "z" => z_off = Some((cur_off, is_f64)),
                    _ => {}
                }
                cur_off += sz;
            }
            _ => {}
        }
    }

    if n_verts == 0 {
        return Err("PLY file contains zero vertices.".to_string());
    }

    let mut vertices = Vec::with_capacity(n_verts);
    let mut triangles = Vec::new();

    if is_binary_le {
        let stride = cur_off;
        let (xo, xd) = x_off.ok_or_else(|| "PLY missing x property.".to_string())?;
        let (yo, yd) = y_off.ok_or_else(|| "PLY missing y property.".to_string())?;
        let (zo, zd) = z_off.ok_or_else(|| "PLY missing z property.".to_string())?;
        let read_coord = |slice: &[u8], off: usize, is_f64: bool| -> f32 {
            if is_f64 {
                f64::from_le_bytes(slice[off..off + 8].try_into().unwrap()) as f32
            } else {
                f32::from_le_bytes(slice[off..off + 4].try_into().unwrap())
            }
        };
        let mut cursor = body_start;
        for _ in 0..n_verts {
            if cursor + stride > bytes.len() {
                break;
            }
            let row = &bytes[cursor..cursor + stride];
            vertices.push([
                read_coord(row, xo, xd),
                read_coord(row, yo, yd),
                read_coord(row, zo, zd),
            ]);
            cursor += stride;
        }
    } else {
        let body = std::str::from_utf8(&bytes[body_start..])
            .map_err(|_| "ASCII PLY body is not valid UTF-8.".to_string())?;
        let mut lines = body.lines().filter(|l| !l.trim().is_empty());
        for _ in 0..n_verts {
            if let Some(line) = lines.next() {
                let nums: Vec<f32> = line
                    .split_whitespace()
                    .filter_map(|s| s.parse::<f32>().ok())
                    .collect();
                if nums.len() >= 3 {
                    vertices.push([nums[0], nums[1], nums[2]]);
                }
            }
        }
        for _ in 0..n_faces {
            if let Some(line) = lines.next() {
                let idxs: Vec<usize> = line
                    .split_whitespace()
                    .filter_map(|s| s.parse::<usize>().ok())
                    .collect();
                if idxs.len() >= 4 {
                    let count = idxs[0].min(idxs.len() - 1);
                    for k in 1..count.saturating_sub(1) {
                        triangles.push([idxs[1], idxs[1 + k], idxs[1 + k + 1]]);
                    }
                }
            }
        }
    }

    Ok(RawMesh { vertices, triangles })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn binary_stl_plantar_scan_filters_steep_outer_walls_and_detects_foot_side() {
        // Synthesize a right-foot plantar shell with steep vertical side walls on the lateral edge
        let mut verts = Vec::new();
        let mut indices = Vec::new();
        let nu = 18usize;
        let nv = 32usize;
        for j in 0..nv {
            let v = j as f32 / (nv - 1) as f32;
            let y = v * 260.0;
            let half_w = 30.0 + 18.0 * v;
            for i in 0..nu {
                let u = -1.0 + 2.0 * (i as f32 / (nu - 1) as f32);
                let x = u * half_w;
                let arch_v = (-(v - 0.42).powi(2) / 0.025).exp();
                let arch_u = ((-u + 0.2).clamp(0.0, 1.2) / 1.2).powf(1.4);
                // Add a steep 22 mm vertical outer wall on the outermost lateral column (i == nu-1)
                let z = if i == nu - 1 {
                    22.0
                } else {
                    16.0 * arch_v * arch_u
                };
                verts.push([x, y, z]);
            }
        }
        for j in 0..(nv - 1) {
            for i in 0..(nu - 1) {
                let a = j * nu + i;
                indices.push([a, a + 1, a + nu + 1]);
                indices.push([a, a + nu + 1, a + nu]);
            }
        }
        let mut stl = vec![0u8; 84 + indices.len() * 50];
        stl[80..84].copy_from_slice(&(indices.len() as u32).to_le_bytes());
        for (t, &[a, b, c]) in indices.iter().enumerate() {
            let mut o = 84 + t * 50 + 12;
            for v in [verts[a], verts[b], verts[c]] {
                for coord in v {
                    stl[o..o + 4].copy_from_slice(&coord.to_le_bytes());
                    o += 4;
                }
            }
        }

        let res = import_foot_scan(&stl, "test_R.stl").expect("scan import");
        assert_eq!(res.detected_side, Some(FootSide::Right));
        assert!((res.height_field.length_mm - 260.0).abs() < 2.0);
        // Lateral edge at midfoot must stay low (< 3 mm), NOT 22 mm!
        let mid_y = SCAN_NY / 2;
        let lat_z = res.height_field.height_mm[mid_y * SCAN_NX + (SCAN_NX - 2)];
        assert!(lat_z < 4.0, "Lateral wall leaked into plantar field: {lat_z} mm");
        // Full ghost mesh retains the entire 3D foot geometry (including upper lateral wall).
        assert!(res.ghost_mesh.indices.len() >= 300);
        let max_ghost_z = res
            .ghost_mesh
            .vertices_mm
            .chunks_exact(3)
            .map(|v| v[2])
            .fold(0.0f32, f32::max);
        assert!(max_ghost_z > 18.0, "Ghost mesh should keep full 3D height: {max_ghost_z}");
    }
}
