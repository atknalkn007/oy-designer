//! Plantar pressure import (dual-foot JSON mat recordings, CSV matrices, grayscale images),
//! synthetic commercially cleared templates, Gaussian smoothing, bilinear sampling, and kPa scaling.

use std::io::Cursor;

use image::{ImageFormat, Rgb, RgbImage};
use serde::Deserialize;

use crate::model::{
    ActivityLevel, FootSide, ImportedPressureMap, InsoleShape, LayerAlignment, Outline2D,
    PressureImportResult, PressurePreset,
};
use crate::orthotic::{
    anatomical_cross_section_for_side, effective_insole_length_mm, outline_cross_section_at_y,
    point_in_polygon,
};

pub const GRID_NX: usize = 27;
pub const GRID_NY: usize = 63;

/// Standard clinical dual-foot pressure mat active area (452 x 344 mm, 64 x 32 = 2048 sensors).
pub const MAT_64_AXIS_MM: f32 = 452.0;
pub const MAT_32_AXIS_MM: f32 = 344.0;

/// Returns `(pitch_x_mm, pitch_y_mm)` (mm per sensor column / row) for a sensor matrix of size `rows x cols`.
#[inline]
fn sensor_mat_pitch_mm(rows: usize, cols: usize) -> (f32, f32) {
    if rows == 32 && cols == 64 {
        // 64 columns across 452 mm width (7.0625 mm/col), 32 rows along 344 mm length (10.75 mm/row)
        (MAT_64_AXIS_MM / 64.0, MAT_32_AXIS_MM / 32.0)
    } else if rows == 64 && cols == 32 {
        (MAT_32_AXIS_MM / 32.0, MAT_64_AXIS_MM / 64.0)
    } else if cols * 10 >= rows * 13 {
        // Other dual-foot landscape mats: scale proportionally from 452 x 344 mm reference
        (MAT_64_AXIS_MM / cols.max(1) as f32, MAT_32_AXIS_MM / rows.max(1) as f32)
    } else {
        // Single-foot fallback (~90 x 240 mm)
        (90.0 / cols.max(1) as f32, 240.0 / rows.max(1) as f32)
    }
}

/// Internal 2D plantar pressure grid mapped directly to the insole bounding frame (mm).
#[derive(Debug, Clone)]
pub struct PressureGrid {
    pub nx: usize,
    pub ny: usize,
    pub origin_x_mm: f32,
    pub origin_y_mm: f32,
    pub cell_x_mm: f32,
    pub cell_y_mm: f32,
    /// Row-major (y * nx + x), pressure in kPa.
    pub pressure_kpa: Vec<f32>,
    /// Binary insole footprint mask (1 = inside insole, 0 = outside).
    pub mask: Vec<u8>,
}

// ---------------------------------------------------------------------------
// Real clinical pressure import (Dual-foot JSON mat, CSV, Grayscale image)
// ---------------------------------------------------------------------------

#[derive(Deserialize)]
struct ClinicalPressureJson {
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    measurement_type: Option<String>,
    #[serde(default)]
    rows: Option<usize>,
    #[serde(default)]
    cols: Option<usize>,
    #[serde(default)]
    frame_count: Option<u32>,
    #[serde(default)]
    duration_ms: Option<u32>,
    #[serde(default)]
    anthropometric: Option<ClinicalAnthro>,
    #[serde(default)]
    frames: Vec<ClinicalFrame>,
}

#[derive(Deserialize)]
struct ClinicalAnthro {
    #[serde(default)]
    weight_kg: Option<f32>,
}

#[derive(Deserialize)]
struct ClinicalFrame {
    matrix: Vec<Vec<f32>>,
}

/// Parses a plantar pressure recording from raw file bytes:
/// - `.json`: clinical multi-frame dual-foot sensor mat (e.g. 32 x 64 standing/walking recording)
/// - `.csv` / `.txt`: numeric kPa matrix
/// - `.png` / `.jpg` / `.jpeg` / `.bmp` / `.webp`: grayscale heatmap image (white = 400 kPa)
pub fn import_pressure_file(
    bytes: &[u8],
    file_name: &str,
    fallback_mass_kg: f32,
) -> Result<PressureImportResult, String> {
    let lower = file_name.to_lowercase();
    if lower.ends_with(".json") || bytes.iter().find(|b| !b.is_ascii_whitespace()) == Some(&b'{') {
        import_pressure_json(bytes, file_name, fallback_mass_kg)
    } else if lower.ends_with(".csv") || lower.ends_with(".txt") {
        import_pressure_csv(bytes, file_name)
    } else {
        import_pressure_image(bytes, file_name)
    }
}

fn import_pressure_json(
    bytes: &[u8],
    file_name: &str,
    fallback_mass_kg: f32,
) -> Result<PressureImportResult, String> {
    let rec: ClinicalPressureJson = serde_json::from_slice(bytes)
        .map_err(|e| format!("Invalid pressure JSON format: {e}"))?;
    if rec.frames.is_empty() {
        return Err("Pressure JSON contains zero frames.".to_string());
    }

    let rows = rec.rows.unwrap_or(rec.frames[0].matrix.len());
    let cols = rec
        .cols
        .unwrap_or_else(|| rec.frames[0].matrix.first().map_or(0, |r| r.len()));
    if rows < 4 || cols < 4 {
        return Err(format!("Pressure matrix too small ({rows} x {cols})."));
    }

    let mtype = rec
        .measurement_type
        .as_deref()
        .unwrap_or("standing")
        .to_lowercase();
    let is_standing = mtype.contains("stand") || mtype.contains("static");
    let detected_activity = Some(if mtype.contains("run") {
        ActivityLevel::Running
    } else if mtype.contains("walk") || mtype.contains("dynam") {
        ActivityLevel::Walking
    } else {
        ActivityLevel::Standing
    });

    // Aggregate across all frames: mean for standing (denoises postural sway), peak envelope for walking/running.
    let mut agg = vec![0.0f32; rows * cols];
    let n_frames = rec.frames.len() as f32;
    for fr in &rec.frames {
        for (r, row_vals) in fr.matrix.iter().enumerate().take(rows) {
            let base = r * cols;
            for (c, &v) in row_vals.iter().enumerate().take(cols) {
                let v = v.max(0.0);
                if is_standing {
                    agg[base + c] += v / n_frames;
                } else if v > agg[base + c] {
                    agg[base + c] = v;
                }
            }
        }
    }

    let weight_kg = rec
        .anthropometric
        .as_ref()
        .and_then(|a| a.weight_kg)
        .filter(|&w| (20.0..=220.0).contains(&w));
    let eff_mass = weight_kg.unwrap_or(fallback_mass_kg).clamp(30.0, 200.0);

    let (pitch_x_mm, pitch_y_mm) = sensor_mat_pitch_mm(rows, cols);

    // Detect if this is a dual-foot mat (cols >= rows * 1.35) and split cleanly along the center valley.
    let (left_foot, right_foot) = if cols * 10 >= rows * 13 {
        let mut col_sums = vec![0.0f32; cols];
        for r in 0..rows {
            for c in 0..cols {
                col_sums[c] += agg[r * cols + c];
            }
        }
        // Search for lowest-energy valley in the central 36% of columns
        let c_lo = (cols * 32) / 100;
        let c_hi = (cols * 68) / 100;
        let split_col = (c_lo..c_hi)
            .min_by(|&a, &b| col_sums[a].total_cmp(&col_sums[b]))
            .unwrap_or(cols / 2);

        let left_raw = extract_submatrix(&agg, rows, cols, 0, split_col);
        let right_raw = extract_submatrix(&agg, rows, cols, split_col, cols);

        let left_map = crop_and_calibrate_foot(
            &left_raw,
            rows,
            split_col,
            pitch_x_mm,
            pitch_y_mm,
            eff_mass,
            is_standing,
            true, // row 0 is toes (top of mat) -> flip to heel = row 0
        );
        let right_map = crop_and_calibrate_foot(
            &right_raw,
            rows,
            cols - split_col,
            pitch_x_mm,
            pitch_y_mm,
            eff_mass,
            is_standing,
            true,
        );
        (left_map, right_map)
    } else {
        let single = crop_and_calibrate_foot(
            &agg,
            rows,
            cols,
            pitch_x_mm,
            pitch_y_mm,
            eff_mass,
            is_standing,
            true,
        );
        (single.clone(), single)
    };

    if left_foot.is_none() && right_foot.is_none() {
        return Err("No active plantar pressure footprint found in JSON recording.".to_string());
    }

    let preview_png = render_pressure_mat_preview(&agg, rows, cols)?;
    let title = rec
        .title
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| file_name.to_string());

    Ok(PressureImportResult {
        title,
        frame_count: rec.frame_count.unwrap_or(rec.frames.len() as u32),
        duration_ms: rec.duration_ms.unwrap_or(0),
        detected_weight_kg: weight_kg,
        detected_activity,
        left_foot,
        right_foot,
        preview_png,
    })
}

fn import_pressure_csv(bytes: &[u8], file_name: &str) -> Result<PressureImportResult, String> {
    let text = std::str::from_utf8(bytes).map_err(|_| "CSV file is not valid UTF-8.".to_string())?;
    let mut rows_vec: Vec<Vec<f32>> = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let vals: Vec<f32> = trimmed
            .split(|c| c == ',' || c == ';' || c == '\t')
            .filter(|tok| !tok.trim().is_empty())
            .map(|tok| tok.trim().parse::<f32>().unwrap_or(0.0).max(0.0))
            .collect();
        if !vals.is_empty() {
            rows_vec.push(vals);
        }
    }
    if rows_vec.len() < 4 || rows_vec[0].len() < 4 {
        return Err("CSV pressure matrix is too small or could not be parsed.".to_string());
    }
    let rows = rows_vec.len();
    let cols = rows_vec.iter().map(|r| r.len()).min().unwrap_or(0);
    let mut flat = vec![0.0f32; rows * cols];
    for (r, rv) in rows_vec.iter().enumerate() {
        for c in 0..cols {
            flat[r * cols + c] = rv[c];
        }
    }

    // CSV files from pressure plates (e.g. MUN104 / CAD WALK) are typically already in kPa with row 0 = heel.
    let (px_mm, py_mm) = sensor_mat_pitch_mm(rows, cols);
    let map = resample_foot_to_canonical(&flat, rows, cols, px_mm, py_mm, false, 1.0)
        .ok_or_else(|| "No active pressure cells found in CSV.".to_string())?;
    let preview_png = render_pressure_mat_preview(&flat, rows, cols)?;

    Ok(PressureImportResult {
        title: file_name.to_string(),
        frame_count: 1,
        duration_ms: 0,
        detected_weight_kg: None,
        detected_activity: None,
        left_foot: Some(map.clone()),
        right_foot: Some(map),
        preview_png,
    })
}

fn import_pressure_image(bytes: &[u8], file_name: &str) -> Result<PressureImportResult, String> {
    let img = image::load_from_memory(bytes)
        .map_err(|e| format!("Failed to decode pressure image: {e}"))?
        .to_luma8();
    let cols = img.width().min(64) as usize;
    let rows = ((img.height() as f32 * cols as f32 / img.width().max(1) as f32).round() as usize)
        .clamp(8, 128);
    let resized = image::imageops::resize(
        &img,
        cols as u32,
        rows as u32,
        image::imageops::FilterType::Triangle,
    );
    let mut flat = vec![0.0f32; rows * cols];
    for y in 0..rows {
        for x in 0..cols {
            let v = resized.get_pixel(x as u32, y as u32).0[0] as f32;
            flat[y * cols + x] = (v / 255.0) * 400.0;
        }
    }
    let (px_mm, py_mm) = sensor_mat_pitch_mm(rows, cols);
    let map = resample_foot_to_canonical(&flat, rows, cols, px_mm, py_mm, true, 1.0)
        .ok_or_else(|| "Pressure image appears empty.".to_string())?;
    let preview_png = render_pressure_mat_preview(&flat, rows, cols)?;

    Ok(PressureImportResult {
        title: file_name.to_string(),
        frame_count: 1,
        duration_ms: 0,
        detected_weight_kg: None,
        detected_activity: None,
        left_foot: Some(map.clone()),
        right_foot: Some(map),
        preview_png,
    })
}

fn extract_submatrix(mat: &[f32], rows: usize, cols: usize, c0: usize, c1: usize) -> Vec<f32> {
    let sub_c = c1.saturating_sub(c0);
    let mut out = vec![0.0f32; rows * sub_c];
    for r in 0..rows {
        for c in 0..sub_c {
            out[r * sub_c + c] = mat[r * cols + (c0 + c)];
        }
    }
    out
}

/// Crops an isolated single-foot submatrix, flips vertically if row 0 = toes, resamples to 63 x 27,
/// and calibrates raw sensor readings into physical kPa normalized for walking reference (1.0x)
/// so the activity multiplier (standing 0.45x / walking 1.0x / running 1.6x) behaves consistently.
#[allow(clippy::too_many_arguments)]
fn crop_and_calibrate_foot(
    raw: &[f32],
    rows: usize,
    cols: usize,
    pitch_x_mm: f32,
    pitch_y_mm: f32,
    mass_kg: f32,
    is_standing_recording: bool,
    flip_rows: bool,
) -> Option<ImportedPressureMap> {
    let max_raw = raw.iter().copied().fold(0.0f32, f32::max);
    if max_raw <= 1e-3 {
        return None;
    }

    // Calibrate raw sensor units into canonical walking-equivalent kPa:
    // For a 70 kg person standing, physiological peak plantar pressure is ~175 kPa (walking ~360 kPa).
    // If raw sensor already looks like physical kPa (> 140), keep scale = 1.0.
    let kpa_scale = if max_raw > 140.0 {
        if is_standing_recording {
            1.0 / ActivityLevel::Standing.pressure_scale()
        } else {
            1.0
        }
    } else {
        // Sensor ADC units (e.g. 0..96 with peak ~60 for 71 kg standing):
        // Map peak to realistic walking-equivalent peak (~360 * mass/70 kPa) while preserving exact spatial ratios.
        let target_walking_peak = 360.0 * (mass_kg / 70.0).clamp(0.5, 2.2);
        target_walking_peak / max_raw
    };

    resample_foot_to_canonical(raw, rows, cols, pitch_x_mm, pitch_y_mm, flip_rows, kpa_scale)
}

fn resample_foot_to_canonical(
    raw: &[f32],
    rows: usize,
    cols: usize,
    pitch_x_mm: f32,
    pitch_y_mm: f32,
    flip_rows: bool,
    kpa_scale: f32,
) -> Option<ImportedPressureMap> {
    let max_v = raw.iter().copied().fold(0.0f32, f32::max);
    if max_v <= 1e-4 {
        return None;
    }
    let thr = 0.04 * max_v;

    let mut r0 = rows;
    let mut r1 = 0usize;
    let mut c0 = cols;
    let mut c1 = 0usize;
    for r in 0..rows {
        for c in 0..cols {
            if raw[r * cols + c] > thr {
                r0 = r0.min(r);
                r1 = r1.max(r);
                c0 = c0.min(c);
                c1 = c1.max(c);
            }
        }
    }
    if r0 > r1 || c0 > c1 {
        return None;
    }

    // True 1:1 physical footprint dimensions derived from exact sensor pitch (e.g. 452/64 x 344/32 mm)
    let width_mm = ((c1 - c0 + 1) as f32 * pitch_x_mm).clamp(35.0, 220.0);
    let length_mm = ((r1 - r0 + 1) as f32 * pitch_y_mm).clamp(60.0, 344.0);

    // Resample cropped active foot box smoothly into canonical 63 (Y: heel->toe) x 27 (X: left->right) grid.
    let mut out = vec![0.0f32; GRID_NX * GRID_NY];
    let rh = (r1 - r0) as f32;
    let cw = (c1 - c0) as f32;

    for j in 0..GRID_NY {
        let v = j as f32 / (GRID_NY - 1) as f32; // 0 = heel, 1 = toe
        let src_r = if flip_rows {
            r1 as f32 - v * rh
        } else {
            r0 as f32 + v * rh
        };
        for i in 0..GRID_NX {
            let u = i as f32 / (GRID_NX - 1) as f32;
            let src_c = c0 as f32 + u * cw;
            out[j * GRID_NX + i] = sample_bilinear(raw, cols, rows, src_c, src_r) * kpa_scale;
        }
    }

    let smoothed = gaussian_blur_2d(&out, GRID_NX, GRID_NY, 1.0);
    let mut peak = 0.0f32;
    let mut sum = 0.0f32;
    let mut cnt = 0usize;
    for &v in &smoothed {
        if v > peak {
            peak = v;
        }
        if v > 5.0 {
            sum += v;
            cnt += 1;
        }
    }

    Some(ImportedPressureMap {
        nx: GRID_NX as u32,
        ny: GRID_NY as u32,
        width_mm,
        length_mm,
        pressure_kpa: smoothed,
        peak_kpa: peak,
        mean_kpa: if cnt > 0 { sum / cnt as f32 } else { 0.0 },
    })
}

fn render_pressure_mat_preview(mat: &[f32], rows: usize, cols: usize) -> Result<Vec<u8>, String> {
    let max_v = mat.iter().copied().fold(1e-4f32, f32::max);
    let scale = (220 / rows.max(cols).max(1)).clamp(2, 8);
    let w = (cols * scale) as u32;
    let h = (rows * scale) as u32;
    let mut img = RgbImage::from_pixel(w, h, Rgb([18, 22, 27]));

    for r in 0..rows {
        for c in 0..cols {
            let t = (mat[r * cols + c] / max_v).clamp(0.0, 1.0);
            if t < 0.02 {
                continue;
            }
            let col = inferno_rgb(t);
            for dy in 0..scale {
                for dx in 0..scale {
                    img.put_pixel((c * scale + dx) as u32, (r * scale + dy) as u32, col);
                }
            }
        }
    }

    let mut cursor = Cursor::new(Vec::new());
    img.write_to(&mut cursor, ImageFormat::Png)
        .map_err(|e| format!("Failed to encode pressure preview PNG: {e}"))?;
    Ok(cursor.into_inner())
}

fn inferno_rgb(t: f32) -> Rgb<u8> {
    let r = (1.6 * t).clamp(0.0, 1.0);
    let g = (1.9 * t - 0.7).clamp(0.0, 1.0);
    let b = if t < 0.5 {
        0.5 * t + 0.25 * (1.0 - 2.0 * t)
    } else {
        (1.6 * t - 0.9).clamp(0.0, 1.0)
    };
    Rgb([(r * 255.0) as u8, (g * 255.0) as u8, (b * 255.0) as u8])
}

// ---------------------------------------------------------------------------
// Pressure grid assembly (imported real map OR synthetic template)
// ---------------------------------------------------------------------------

/// Builds the active plantar pressure grid aligned with either a captured 1:1 `Outline2D`
/// or the parametric anatomical insole contour. Uses `custom_pressure` when supplied;
/// otherwise synthesizes a commercially cleared procedural template.
#[allow(clippy::too_many_arguments)]
pub fn build_pressure_grid(
    foot_length_mm: f32,
    foot_width_mm: f32,
    side: FootSide,
    insole_shape: InsoleShape,
    body_mass_kg: f32,
    activity: ActivityLevel,
    preset: PressurePreset,
    custom_outline: Option<&Outline2D>,
    custom_pressure: Option<&ImportedPressureMap>,
    pressure_alignment: &LayerAlignment,
) -> PressureGrid {
    let nx = GRID_NX;
    let ny = GRID_NY;

    let (eff_len, eff_wid, origin_x_mm, span_x) = if let Some(ol) = custom_outline {
        let mut x0 = f32::INFINITY;
        let mut x1 = f32::NEG_INFINITY;
        for pt in &ol.points_mm {
            x0 = x0.min(pt.x);
            x1 = x1.max(pt.x);
        }
        let pad = 6.0f32;
        let sx = ((x1 - x0) + 2.0 * pad).max(ol.width_mm * 1.15);
        (ol.length_mm.max(10.0), ol.width_mm.max(10.0), x0 - pad, sx)
    } else {
        let sx = foot_width_mm * 1.24;
        let len = effective_insole_length_mm(foot_length_mm, insole_shape, None);
        (len, foot_width_mm, -0.5 * sx, sx)
    };

    let origin_y_mm = 0.0;
    let cell_x_mm = span_x / nx as f32;
    let cell_y_mm = eff_len / ny as f32;

    if let Some(imp) = custom_pressure {
        let mut mapped = vec![0.0f32; nx * ny];
        let mut mask = vec![0u8; nx * ny];
        let act_scale = activity.pressure_scale();
        let imp_nx = imp.nx as usize;
        let imp_ny = imp.ny as usize;

        // Sample imported pressure map in its TRUE 1:1 physical millimeter dimensions anchored at heel Y = 0
        // (matching the 3D foot scan convention so resizing the insole NEVER stretches the real sensor mat).
        let p_wid_mm = if imp.width_mm > 15.0 { imp.width_mm } else { eff_wid };
        let p_len_mm = if imp.length_mm > 30.0 { imp.length_mm } else { eff_len };
        let rad = (-pressure_alignment.rotation_deg.clamp(-60.0, 60.0)).to_radians();
        let (sin_r, cos_r) = rad.sin_cos();

        for j in 0..ny {
            let y = origin_y_mm + (j as f32 + 0.5) * cell_y_mm;
            let v = (y / eff_len).clamp(0.0, 1.0);
            let (half_w, cx) = if let Some(ol) = custom_outline {
                outline_cross_section_at_y(y, ol)
            } else {
                anatomical_cross_section_for_side(v, eff_wid, side, insole_shape)
            };
            for i in 0..nx {
                let x = origin_x_mm + (i as f32 + 0.5) * cell_x_mm;
                let u_geom = (x - cx) / half_w.max(1e-3);
                let inside = if let Some(ol) = custom_outline {
                    point_in_polygon(x, y, &ol.points_mm)
                } else {
                    u_geom.abs() <= 1.0 && v >= 0.01 && v <= 0.99
                };
                let q = j * nx + i;
                if inside {
                    mask[q] = 1;
                    // Inverse rigid alignment in 1:1 physical mm anchored at heel Y = 0
                    let dx = x - pressure_alignment.offset_x_mm;
                    let dy = (y - 0.5 * p_len_mm) - pressure_alignment.offset_y_mm;
                    let rx = dx * cos_r - dy * sin_r;
                    let ry = dx * sin_r + dy * cos_r;
                    let mut u_norm = 0.5 + rx / p_wid_mm.max(1.0);
                    let mut v_norm = 0.5 + ry / p_len_mm.max(1.0);
                    if pressure_alignment.mirror_x {
                        u_norm = 1.0 - u_norm;
                    }
                    if pressure_alignment.flip_y {
                        v_norm = 1.0 - v_norm;
                    }
                    if (0.0..=1.0).contains(&u_norm) && (0.0..=1.0).contains(&v_norm) {
                        let fx = u_norm * (imp_nx - 1) as f32;
                        let fy = v_norm * (imp_ny - 1) as f32;
                        let p_kpa =
                            sample_bilinear(&imp.pressure_kpa, imp_nx, imp_ny, fx, fy) * act_scale;
                        mapped[q] = p_kpa.max(0.0);
                    }
                }
            }
        }
        let mut smoothed = gaussian_blur_2d(&mapped, nx, ny, 0.8);
        for q in 0..(nx * ny) {
            if mask[q] == 0 {
                smoothed[q] = 0.0;
            }
        }
        return PressureGrid {
            nx,
            ny,
            origin_x_mm,
            origin_y_mm,
            cell_x_mm,
            cell_y_mm,
            pressure_kpa: smoothed,
            mask,
        };
    }

    // Procedural commercially cleared pressure templates
    // Anatomical u_med in [-1, 1]: lateral = -1, medial = +1
    let (heel_w, mid_lat_w, mid_med_w, mth_med_w, mth_mid_w, mth_lat_w, hallux_w) = match preset {
        PressurePreset::Normal => (320.0, 65.0, 22.0, 290.0, 340.0, 195.0, 250.0),
        PressurePreset::FlatFoot => (295.0, 125.0, 175.0, 315.0, 305.0, 170.0, 240.0),
        PressurePreset::HighArch => (430.0, 35.0, 8.0, 375.0, 420.0, 265.0, 305.0),
        PressurePreset::HeelPain => (590.0, 60.0, 22.0, 275.0, 320.0, 185.0, 235.0),
        PressurePreset::ForefootHotspot => (310.0, 60.0, 20.0, 345.0, 560.0, 230.0, 280.0),
        PressurePreset::Supination => (335.0, 165.0, 10.0, 165.0, 245.0, 380.0, 175.0),
        PressurePreset::Pronation => (355.0, 45.0, 165.0, 460.0, 330.0, 130.0, 350.0),
    };

    let lobes: [(f32, f32, f32, f32, f32); 8] = [
        (0.02, 0.13, 0.44, 0.085, heel_w),
        (-0.46, 0.42, 0.34, 0.125, mid_lat_w),
        (0.28, 0.43, 0.38, 0.115, mid_med_w),
        (0.45, 0.70, 0.30, 0.068, mth_med_w),
        (0.02, 0.71, 0.34, 0.068, mth_mid_w),
        (-0.45, 0.67, 0.30, 0.068, mth_lat_w),
        (0.42, 0.89, 0.24, 0.052, hallux_w),
        (-0.15, 0.87, 0.36, 0.048, hallux_w * 0.42),
    ];

    let scale = (body_mass_kg / 70.0).clamp(0.4, 2.5) * activity.pressure_scale();

    let mut raw = vec![0.0f32; nx * ny];
    let mut mask = vec![0u8; nx * ny];

    for j in 0..ny {
        let y = origin_y_mm + (j as f32 + 0.5) * cell_y_mm;
        let v = (y / eff_len).clamp(0.0, 1.0);
        let v_anat = if custom_outline.is_none() && insole_shape == InsoleShape::ThreeQuarterShell {
            (y / foot_length_mm.max(1.0)).clamp(0.0, 1.0)
        } else {
            v
        };
        let (half_w, cx) = if let Some(ol) = custom_outline {
            outline_cross_section_at_y(y, ol)
        } else {
            anatomical_cross_section_for_side(v, eff_wid, side, insole_shape)
        };
        for i in 0..nx {
            let x = origin_x_mm + (i as f32 + 0.5) * cell_x_mm;
            let u_geom = (x - cx) / half_w.max(1e-3);
            // Top-down Z-up anatomy: Right foot medial = -X, Left foot medial = +X.
            let u_med = match side {
                FootSide::Right => -u_geom,
                FootSide::Left => u_geom,
            };
            let inside = if let Some(ol) = custom_outline {
                point_in_polygon(x, y, &ol.points_mm)
            } else {
                u_geom.abs() <= 1.0 && v >= 0.01 && v <= 0.99
            };
            let q = j * nx + i;
            if inside {
                mask[q] = 1;
                let mut p = 18.0f32;
                for &(uc, vc, su, sv, amp) in &lobes {
                    let du = (u_med - uc) / su;
                    let dv = (v_anat - vc) / sv;
                    p += amp * (-0.5 * (du * du + dv * dv)).exp();
                }
                let edge_fade = (1.0 - (u_geom.abs() - 0.78).max(0.0) / 0.22).clamp(0.15, 1.0);
                raw[q] = p * edge_fade * scale;
            }
        }
    }

    let mut smoothed = gaussian_blur_2d(&raw, nx, ny, 1.0);
    for q in 0..(nx * ny) {
        if mask[q] == 0 {
            smoothed[q] = 0.0;
        }
    }

    PressureGrid {
        nx,
        ny,
        origin_x_mm,
        origin_y_mm,
        cell_x_mm,
        cell_y_mm,
        pressure_kpa: smoothed,
        mask,
    }
}

/// Separable 2D Gaussian blur with clamped edges.
pub fn gaussian_blur_2d(data: &[f32], nx: usize, ny: usize, sigma: f32) -> Vec<f32> {
    if sigma <= 1e-4 {
        return data.to_vec();
    }
    let r = (3.0 * sigma).ceil() as isize;
    let k_len = (2 * r + 1) as usize;
    let mut kernel = vec![0.0f32; k_len];
    let mut sum = 0.0f32;
    for i in -r..=r {
        let w = (-(i * i) as f32 / (2.0 * sigma * sigma)).exp();
        kernel[(i + r) as usize] = w;
        sum += w;
    }
    for w in &mut kernel {
        *w /= sum;
    }

    let mut tmp = vec![0.0f32; nx * ny];
    for y in 0..ny {
        let row = y * nx;
        for x in 0..nx {
            let mut acc = 0.0f32;
            for i in -r..=r {
                let xx = (x as isize + i).clamp(0, (nx - 1) as isize) as usize;
                acc += kernel[(i + r) as usize] * data[row + xx];
            }
            tmp[row + x] = acc;
        }
    }

    let mut out = vec![0.0f32; nx * ny];
    for y in 0..ny {
        for x in 0..nx {
            let mut acc = 0.0f32;
            for i in -r..=r {
                let yy = (y as isize + i).clamp(0, (ny - 1) as isize) as usize;
                acc += kernel[(i + r) as usize] * tmp[yy * nx + x];
            }
            out[y * nx + x] = acc;
        }
    }
    out
}

/// Bilinear sampler on a row-major `nx × ny` grid, clamped at boundaries.
#[inline]
pub fn sample_bilinear(grid: &[f32], nx: usize, ny: usize, fx: f32, fy: f32) -> f32 {
    let fx = fx.clamp(0.0, (nx - 1) as f32);
    let fy = fy.clamp(0.0, (ny - 1) as f32);
    let x0 = fx.floor() as usize;
    let y0 = fy.floor() as usize;
    let x1 = (x0 + 1).min(nx - 1);
    let y1 = (y0 + 1).min(ny - 1);
    let ax = fx - x0 as f32;
    let ay = fy - y0 as f32;

    let v00 = grid[y0 * nx + x0];
    let v10 = grid[y0 * nx + x1];
    let v01 = grid[y1 * nx + x0];
    let v11 = grid[y1 * nx + x1];

    (1.0 - ay) * ((1.0 - ax) * v00 + ax * v10) + ay * ((1.0 - ax) * v01 + ax * v11)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dual_foot_clinical_json_splits_left_and_right_and_calibrates_kpa() {
        // Synthetic minimal 12x24 dual-foot standing JSON matching clinical hardware schema
        let mut mat = vec![vec![0.0f32; 24]; 12];
        for r in 2..10 {
            for c in 3..9 {
                mat[r][c] = if r >= 7 { 58.0 } else { 42.0 }; // left foot
            }
            for c in 15..21 {
                mat[r][c] = if r >= 7 { 60.0 } else { 36.0 }; // right foot
            }
        }
        let json = serde_json::json!({
            "title": "Static Test",
            "measurement_type": "standing",
            "rows": 12,
            "cols": 24,
            "frame_count": 2,
            "duration_ms": 1000,
            "anthropometric": { "weight_kg": 71.0 },
            "frames": [
                { "matrix": mat },
                { "matrix": mat }
            ]
        });
        let bytes = serde_json::to_vec(&json).unwrap();
        let res = import_pressure_file(&bytes, "test.json", 70.0).expect("json import");
        assert_eq!(res.frame_count, 2);
        assert_eq!(res.detected_weight_kg, Some(71.0));
        assert_eq!(res.detected_activity, Some(ActivityLevel::Standing));
        let left = res.left_foot.expect("left foot extracted");
        let right = res.right_foot.expect("right foot extracted");
        assert!(left.peak_kpa > 200.0 && left.peak_kpa < 500.0);
        assert!(right.peak_kpa > 200.0 && right.peak_kpa < 500.0);
        assert!(!res.preview_png.is_empty());
    }

    #[test]
    fn pressure_mat_64x32_uses_exact_452x344_mm_physical_sensor_pitch() {
        // Exact hardware sensor pad: 2048 sensors (32 rows x 64 cols) over 344 x 452 mm.
        let mut mat = vec![vec![0.0f32; 64]; 32];
        // Place a 20-row (215.0 mm) x 12-col (84.75 mm) left footprint and right footprint
        for r in 6..26 {
            for c in 8..20 {
                mat[r][c] = if r >= 20 { 65.0 } else { 40.0 };
            }
            for c in 42..54 {
                mat[r][c] = if r >= 20 { 65.0 } else { 40.0 };
            }
        }
        let json = serde_json::json!({
            "title": "452x344 Pad Test",
            "measurement_type": "standing",
            "rows": 32,
            "cols": 64,
            "frame_count": 1,
            "duration_ms": 500,
            "frames": [{ "matrix": mat }]
        });
        let bytes = serde_json::to_vec(&json).unwrap();
        let res = import_pressure_file(&bytes, "pad64x32.json", 70.0).expect("64x32 import");
        let left = res.left_foot.expect("left");
        let right = res.right_foot.expect("right");
        let expected_w = 12.0 * (452.0 / 64.0); // 84.75 mm
        let expected_l = 20.0 * (344.0 / 32.0); // 215.00 mm
        assert!((left.width_mm - expected_w).abs() < 0.05);
        assert!((left.length_mm - expected_l).abs() < 0.05);
        assert!((right.width_mm - expected_w).abs() < 0.05);
        assert!((right.length_mm - expected_l).abs() < 0.05);
    }
}
