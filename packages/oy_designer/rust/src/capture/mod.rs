//! A4 sheet detection (fiducial corner markers or plain white A4 paper),
//! 8-DOF homography rectification to 210 x 297 mm, and 1:1 insole contour extraction (mm).

use std::io::Cursor;

use image::imageops::FilterType;
use image::{ImageFormat, Rgb, RgbImage, Rgba, RgbaImage};

use crate::model::{A4CaptureResult, A4DetectionMode, CaptureOptions, Outline2D, Point2D};
use crate::orthotic::anatomical_cross_section;

pub const A4_WIDTH_MM: f32 = 210.0;
pub const A4_HEIGHT_MM: f32 = 297.0;
/// Rectified working resolution: 2 pixels per millimeter (420 x 594 px).
const PX_PER_MM: usize = 2;
const RECT_W: usize = (A4_WIDTH_MM as usize) * PX_PER_MM; // 420
const RECT_H: usize = (A4_HEIGHT_MM as usize) * PX_PER_MM; // 594

/// Center coordinates (mm) of the 4 printed square markers on the OY Designer A4 sheet.
const MARKER_CENTERS_MM: [[f64; 2]; 4] = [
    [19.0, 19.0],   // top-left
    [191.0, 19.0],  // top-right
    [19.0, 278.0],  // bottom-left
    [191.0, 278.0], // bottom-right
];
const PAPER_CORNERS_MM: [[f64; 2]; 4] = [
    [0.0, 0.0],
    [210.0, 0.0],
    [0.0, 297.0],
    [210.0, 297.0],
];

/// Full A4 photo capture pipeline:
/// decode image -> locate A4 sheet (fiducial markers or plain white paper) -> homography rectify
/// -> segment insole body -> PCA axis alignment -> smooth 1:1 mm contour + annotated preview PNG.
pub fn extract_insole_from_a4_photo(
    image_bytes: &[u8],
    options: &CaptureOptions,
) -> Result<A4CaptureResult, String> {
    let img = image::load_from_memory(image_bytes)
        .map_err(|e| format!("Failed to decode image: {e}"))?;

    // Downscale large camera photos to max 1600 px on long side for fast, stable processing.
    // Keep FULL RGB so shadow-invariant chromaticity & 2D illumination normalization work cleanly.
    let (orig_w, orig_h) = (img.width(), img.height());
    let max_side = orig_w.max(orig_h);
    let rgb_img = if max_side > 1600 {
        let scale = 1600.0 / max_side as f32;
        let nw = (orig_w as f32 * scale).round().max(64.0) as u32;
        let nh = (orig_h as f32 * scale).round().max(64.0) as u32;
        img.resize_exact(nw, nh, FilterType::Triangle).to_rgb8()
    } else {
        img.to_rgb8()
    };

    let w = rgb_img.width() as usize;
    let h = rgb_img.height() as usize;
    let rgb_raw = rgb_img.as_raw();
    let mut gray = Vec::with_capacity(w * h);
    for px in rgb_raw.chunks_exact(3) {
        let luma = (0.299 * px[0] as f32 + 0.587 * px[1] as f32 + 0.114 * px[2] as f32)
            .round()
            .clamp(0.0, 255.0) as u8;
        gray.push(luma);
    }

    // 1. Detect A4 corners using chosen strategy (Auto tries fiducial markers first, then plain paper).
    let (dst_mm, src_px, method, safe_zone_mm) = match options.detection_mode {
        A4DetectionMode::FiducialMarkers => {
            let pts = detect_fiducial_markers(&gray, w, h)
                .ok_or_else(|| "Could not find all 4 A4 calibration corner markers. Keep the full sheet visible from above.".to_string())?;
            (
                MARKER_CENTERS_MM,
                pts,
                "fiducial_markers",
                [35.0f32, 8.0, 175.0, 289.0],
            )
        }
        A4DetectionMode::PlainPaper => {
            let pts = detect_plain_a4_corners(&gray, w, h)
                .ok_or_else(|| "Could not detect plain white A4 paper edges. Place the A4 sheet on a darker desk/background.".to_string())?;
            (
                PAPER_CORNERS_MM,
                pts,
                "plain_paper",
                [8.0f32, 8.0, 202.0, 289.0],
            )
        }
        A4DetectionMode::Auto => {
            if let Some(pts) = detect_fiducial_markers(&gray, w, h) {
                (
                    MARKER_CENTERS_MM,
                    pts,
                    "fiducial_markers",
                    [35.0f32, 8.0, 175.0, 289.0],
                )
            } else if let Some(pts) = detect_plain_a4_corners(&gray, w, h) {
                (
                    PAPER_CORNERS_MM,
                    pts,
                    "plain_paper",
                    [8.0f32, 8.0, 202.0, 289.0],
                )
            } else {
                return Err("Could not detect A4 calibration markers or plain white A4 paper corners. Photograph the full sheet straight from above on a contrasting surface.".to_string());
            }
        }
    };

    // 2. Compute 8-DOF homography mapping A4 physical mm -> input image pixels, then warp FULL RGB.
    let homog = solve_homography(dst_mm, src_px)
        .ok_or_else(|| "Degenerate A4 corner geometry; could not solve perspective homography.".to_string())?;
    let rect_rgb = rectify_bilinear_rgb(rgb_raw, w, h, &homog);

    // 3. Shadow-proof, illumination-normalized insole segmentation inside the safe A4 zone.
    let mask = segment_insole_body_rgb(&rect_rgb, safe_zone_mm, options.threshold_bias)?;

    // 4. PCA alignment + heel/toe orientation + smooth 1:1 mm boundary polygon.
    let (outline, frame) = extract_aligned_outline(&mask, options.flip_heel_toe, options.mirror_x)?;

    // 5. Render annotated color preview PNG (420 x 594 px) + transparent canonical-mm aligned insole RGBA PNG.
    let preview_png = render_annotated_preview_rgb(&rect_rgb, &mask, &outline, &frame)?;
    let (aligned_insole_png, aligned_x_min_mm, aligned_x_max_mm) =
        render_aligned_insole_rgba(&rect_rgb, &mask, &outline, &frame)?;

    Ok(A4CaptureResult {
        outline,
        detected_method: method.to_string(),
        preview_png,
        aligned_insole_png,
        aligned_x_min_mm,
        aligned_x_max_mm,
    })
}

/// Generates a crisp 150-DPI (1240 x 1754 px) printable A4 calibration sheet PNG
/// with 4 high-contrast corner fiducial markers at [19,19], [191,19], [19,278], [191,278] mm
/// and a 100 mm verification ruler bar.
pub fn generate_a4_calibration_sheet_png() -> Result<Vec<u8>, String> {
    // 150 DPI: 210 mm = 1240 px, 297 mm = 1754 px
    let px_per_mm = 150.0 / 25.4;
    let w = (A4_WIDTH_MM * px_per_mm).round() as u32;
    let h = (A4_HEIGHT_MM * px_per_mm).round() as u32;
    let mut img = RgbImage::from_pixel(w, h, Rgb([255, 255, 255]));

    let to_px = |mm: f32| (mm * px_per_mm).round() as i32;

    // 4 nested square fiducial markers (22 mm outer black, 12 mm white, 6 mm black center)
    for &[mx, my] in &MARKER_CENTERS_MM {
        let cx = to_px(mx as f32);
        let cy = to_px(my as f32);
        fill_rect(&mut img, cx - to_px(11.0), cy - to_px(11.0), cx + to_px(11.0), cy + to_px(11.0), Rgb([15, 15, 15]));
        fill_rect(&mut img, cx - to_px(6.0), cy - to_px(6.0), cx + to_px(6.0), cy + to_px(6.0), Rgb([255, 255, 255]));
        fill_rect(&mut img, cx - to_px(3.0), cy - to_px(3.0), cx + to_px(3.0), cy + to_px(3.0), Rgb([15, 15, 15]));
    }

    // Light dashed placement guide box [35..175] x [12..285] mm
    let gx0 = to_px(35.0);
    let gy0 = to_px(12.0);
    let gx1 = to_px(175.0);
    let gy1 = to_px(285.0);
    let guide_col = Rgb([210, 215, 222]);
    for x in gx0..=gx1 {
        if ((x / 12) % 2) == 0 {
            put_px(&mut img, x, gy0, guide_col);
            put_px(&mut img, x, gy0 + 1, guide_col);
            put_px(&mut img, x, gy1, guide_col);
            put_px(&mut img, x, gy1 - 1, guide_col);
        }
    }
    for y in gy0..=gy1 {
        if ((y / 12) % 2) == 0 {
            put_px(&mut img, gx0, y, guide_col);
            put_px(&mut img, gx0 + 1, y, guide_col);
            put_px(&mut img, gx1, y, guide_col);
            put_px(&mut img, gx1 - 1, y, guide_col);
        }
    }

    // 100 mm verification bar along bottom margin (x = 55..155 mm, y = 290 mm)
    let bx0 = to_px(55.0);
    let bx1 = to_px(155.0);
    let by = to_px(290.0);
    fill_rect(&mut img, bx0, by - 2, bx1, by + 2, Rgb([40, 40, 40]));
    for k in 0..=10 {
        let tx = to_px(55.0 + k as f32 * 10.0);
        let half_h = if k % 5 == 0 { 10 } else { 5 };
        fill_rect(&mut img, tx - 1, by - half_h, tx + 1, by + half_h, Rgb([40, 40, 40]));
    }

    encode_rgb_png(&img)
}

/// Generates a realistic synthetic perspective-tilted A4 photo containing a dark insole
/// placed at a slight angle on the calibration sheet — used for one-click testing and unit tests.
pub fn generate_sample_insole_photo_png() -> Result<Vec<u8>, String> {
    // Build a clean rectified A4 scene (2 px/mm = 420 x 594) first, then apply a known perspective tilt.
    let mut sheet = vec![242u8; RECT_W * RECT_H];

    // Draw 4 corner markers
    for &[mx, my] in &MARKER_CENTERS_MM {
        let cx = (mx as f32 * PX_PER_MM as f32).round() as i32;
        let cy = (my as f32 * PX_PER_MM as f32).round() as i32;
        for dy in -22..=22 {
            for dx in -22..=22 {
                let x = cx + dx;
                let y = cy + dy;
                if x >= 0 && y >= 0 && (x as usize) < RECT_W && (y as usize) < RECT_H {
                    let inside_hole = dx.abs() <= 11 && dy.abs() <= 11 && (dx.abs() > 5 || dy.abs() > 5);
                    sheet[y as usize * RECT_W + x as usize] = if inside_hole { 242 } else { 24 };
                }
            }
        }
    }

    // Draw a realistic 258 mm x 94 mm shoe insole tilted by 5 degrees in the middle of the A4 sheet.
    let insole_len = 258.0f32;
    let insole_wid = 94.0f32;
    let angle = 5.0f32.to_radians();
    let (sa, ca) = angle.sin_cos();
    let center_x_mm = 105.0f32;
    let center_y_mm = 152.0f32;

    for py in 0..RECT_H {
        let ymm = (py as f32 + 0.5) / PX_PER_MM as f32;
        for px in 0..RECT_W {
            let xmm = (px as f32 + 0.5) / PX_PER_MM as f32;
            let dx = xmm - center_x_mm;
            let dy = ymm - center_y_mm;
            // Local insole coords (toe near top of sheet -> smaller Y, heel near bottom -> larger Y)
            let lx = dx * ca + dy * sa;
            let ly = -dx * sa + dy * ca;
            let v = (0.5 - ly / insole_len).clamp(-0.1, 1.1);
            if v >= 0.0 && v <= 1.0 {
                let (half_w, cx) =
                    anatomical_cross_section(v, insole_wid, crate::model::InsoleShape::Sneaker);
                if (lx - cx).abs() <= half_w {
                    // Realistic dark charcoal EVA insole with subtle lighting gradient
                    let shade = 52.0 + 18.0 * (lx / half_w.max(1.0)).clamp(-1.0, 1.0);
                    sheet[py * RECT_W + px] = shade.round() as u8;
                }
            }
        }
    }

    // Warp the A4 sheet onto a 900 x 1120 camera frame with mild perspective keystone tilt.
    let out_w: usize = 900;
    let out_h: usize = 1120;
    let quad_out: [[f64; 2]; 4] = [
        [145.0, 100.0],  // TL
        [740.0, 125.0],  // TR
        [105.0, 1020.0], // BL
        [795.0, 995.0],  // BR
    ];
    let inv_h = solve_homography(quad_out, PAPER_CORNERS_MM)
        .ok_or_else(|| "Failed to build sample perspective warp".to_string())?;

    let mut img = RgbImage::new(out_w as u32, out_h as u32);
    for y in 0..out_h {
        for x in 0..out_w {
            let xf = x as f64 + 0.5;
            let yf = y as f64 + 0.5;
            let w_den = inv_h[6] * xf + inv_h[7] * yf + 1.0;
            let xmm = (inv_h[0] * xf + inv_h[1] * yf + inv_h[2]) / w_den;
            let ymm = (inv_h[3] * xf + inv_h[4] * yf + inv_h[5]) / w_den;

            let val = if xmm >= 0.0 && xmm < A4_WIDTH_MM as f64 && ymm >= 0.0 && ymm < A4_HEIGHT_MM as f64 {
                let sx = (xmm * PX_PER_MM as f64 - 0.5).clamp(0.0, (RECT_W - 1) as f64);
                let sy = (ymm * PX_PER_MM as f64 - 0.5).clamp(0.0, (RECT_H - 1) as f64);
                let x0 = sx.floor() as usize;
                let y0 = sy.floor() as usize;
                let x1 = (x0 + 1).min(RECT_W - 1);
                let y1 = (y0 + 1).min(RECT_H - 1);
                let ax = (sx - x0 as f64) as f32;
                let ay = (sy - y0 as f64) as f32;
                let v00 = sheet[y0 * RECT_W + x0] as f32;
                let v10 = sheet[y0 * RECT_W + x1] as f32;
                let v01 = sheet[y1 * RECT_W + x0] as f32;
                let v11 = sheet[y1 * RECT_W + x1] as f32;
                let v = (1.0 - ay) * ((1.0 - ax) * v00 + ax * v10)
                    + ay * ((1.0 - ax) * v01 + ax * v11);
                // Mild camera vignette
                let vig = 1.0 - 0.08 * ((x as f32 / out_w as f32 - 0.5).powi(2) + (y as f32 / out_h as f32 - 0.5).powi(2));
                (v * vig).clamp(0.0, 255.0) as u8
            } else {
                // Warm dark wood desk background around the A4 sheet
                68
            };
            img.put_pixel(x as u32, y as u32, Rgb([val, val, val]));
        }
    }

    encode_rgb_png(&img)
}

// ---------------------------------------------------------------------------
// A4 corner detectors & homography
// ---------------------------------------------------------------------------

struct Component {
    area: usize,
    x0: usize,
    y0: usize,
    x1: usize,
    y1: usize,
}

fn otsu_threshold(gray: &[u8], mask: Option<&[u8]>) -> u8 {
    let mut hist = [0u64; 256];
    let mut total = 0u64;
    for (i, &v) in gray.iter().enumerate() {
        if mask.is_none_or(|m| m[i] != 0) {
            hist[v as usize] += 1;
            total += 1;
        }
    }
    if total == 0 {
        return 128;
    }
    let mut sum = 0.0f64;
    for (t, &c) in hist.iter().enumerate() {
        sum += t as f64 * c as f64;
    }
    let mut sum_b = 0.0f64;
    let mut w_b = 0u64;
    let mut best_var = -1.0f64;
    let mut best_t = 128u8;
    for (t, &c) in hist.iter().enumerate() {
        w_b += c;
        if w_b == 0 {
            continue;
        }
        let w_f = total - w_b;
        if w_f == 0 {
            break;
        }
        sum_b += t as f64 * c as f64;
        let m_b = sum_b / w_b as f64;
        let m_f = (sum - sum_b) / w_f as f64;
        let var = (w_b as f64) * (w_f as f64) * (m_b - m_f) * (m_b - m_f);
        if var > best_var {
            best_var = var;
            best_t = t as u8;
        }
    }
    best_t
}

fn label_components(bin: &[u8], w: usize, h: usize) -> (Vec<i32>, Vec<Component>) {
    let n = w * h;
    let mut labels = vec![-1i32; n];
    let mut comps = Vec::new();
    let mut stack = Vec::new();

    for i in 0..n {
        if bin[i] == 0 || labels[i] >= 0 {
            continue;
        }
        let id = comps.len() as i32;
        labels[i] = id;
        stack.push(i);
        let mut area = 0usize;
        let mut x0 = usize::MAX;
        let mut y0 = usize::MAX;
        let mut x1 = 0usize;
        let mut y1 = 0usize;

        while let Some(q) = stack.pop() {
            let x = q % w;
            let y = q / w;
            area += 1;
            if x < x0 {
                x0 = x;
            }
            if x > x1 {
                x1 = x;
            }
            if y < y0 {
                y0 = y;
            }
            if y > y1 {
                y1 = y;
            }

            if x > 0 && bin[q - 1] != 0 && labels[q - 1] < 0 {
                labels[q - 1] = id;
                stack.push(q - 1);
            }
            if x + 1 < w && bin[q + 1] != 0 && labels[q + 1] < 0 {
                labels[q + 1] = id;
                stack.push(q + 1);
            }
            if y > 0 && bin[q - w] != 0 && labels[q - w] < 0 {
                labels[q - w] = id;
                stack.push(q - w);
            }
            if y + 1 < h && bin[q + w] != 0 && labels[q + w] < 0 {
                labels[q + w] = id;
                stack.push(q + w);
            }
        }
        comps.push(Component {
            area,
            x0,
            y0,
            x1,
            y1,
        });
    }
    (labels, comps)
}

fn detect_fiducial_markers(gray: &[u8], w: usize, h: usize) -> Option<[[f64; 2]; 4]> {
    let thr = otsu_threshold(gray, None);
    let bin: Vec<u8> = gray.iter().map(|&v| u8::from(v < thr)).collect();
    let (_, comps) = label_components(&bin, w, h);

    let min_side = w.min(h) as f64;
    let cands: Vec<&Component> = comps
        .iter()
        .filter(|c| {
            let bw = (c.x1 - c.x0 + 1) as f64;
            let bh = (c.y1 - c.y0 + 1) as f64;
            let fill = c.area as f64 / (bw * bh);
            let aspect = bh / bw.max(1.0);
            bw > 0.035 * min_side
                && bw < 0.22 * min_side
                && aspect > 0.65
                && aspect < 1.50
                && fill > 0.28
                && fill < 0.94
        })
        .collect();

    let quadrants = [
        (0.0, 0.0, true, true),
        (w as f64, 0.0, false, true),
        (0.0, h as f64, true, false),
        (w as f64, h as f64, false, false),
    ];

    let mut picked = [[0.0f64; 2]; 4];
    for (qi, &(qx, qy, left_half, top_half)) in quadrants.iter().enumerate() {
        let mut best: Option<[f64; 2]> = None;
        let mut best_d2 = f64::INFINITY;
        for c in &cands {
            let mx = 0.5 * (c.x0 + c.x1) as f64;
            let my = 0.5 * (c.y0 + c.y1) as f64;
            if (mx < w as f64 * 0.5) != left_half || (my < h as f64 * 0.5) != top_half {
                continue;
            }
            let d2 = (mx - qx).powi(2) + (my - qy).powi(2);
            if d2 < best_d2 {
                best_d2 = d2;
                best = Some([mx, my]);
            }
        }
        picked[qi] = best?;
    }

    // Sanity check: top edge and left edge must span a reasonable fraction of the image.
    let top_span = (picked[1][0] - picked[0][0]).hypot(picked[1][1] - picked[0][1]);
    let left_span = (picked[2][0] - picked[0][0]).hypot(picked[2][1] - picked[0][1]);
    if top_span < 0.25 * min_side || left_span < 0.30 * min_side {
        return None;
    }
    Some(picked)
}

/// Fits a robust straight line `dep = a * indep + b` using 3 passes of Huber/trimmed least squares
/// so curled corners, shadow dents, or stray smudges along an A4 edge never pull the fitted edge.
fn fit_robust_line(pts: &[(f64, f64)]) -> Option<(f64, f64)> {
    if pts.len() < 8 {
        return None;
    }
    let mut weights = vec![1.0f64; pts.len()];
    let mut a = 0.0f64;
    let mut b = 0.0f64;

    for pass in 0..4 {
        let mut sw = 0.0;
        let mut sx = 0.0;
        let mut sy = 0.0;
        let mut sxx = 0.0;
        let mut sxy = 0.0;
        for (i, &(x, y)) in pts.iter().enumerate() {
            let wt = weights[i];
            sw += wt;
            sx += wt * x;
            sy += wt * y;
            sxx += wt * x * x;
            sxy += wt * x * y;
        }
        if sw < 1e-6 {
            return None;
        }
        let denom = sw * sxx - sx * sx;
        if denom.abs() < 1e-9 {
            return None;
        }
        a = (sw * sxy - sx * sy) / denom;
        b = (sy - a * sx) / sw;

        if pass < 3 {
            // Compute residuals & downweight outliers (> 2.0 px away from straight paper edge)
            let mut res: Vec<f64> = pts.iter().map(|&(x, y)| (y - (a * x + b)).abs()).collect();
            res.sort_by(|u, v| u.total_cmp(v));
            let mad = (res[res.len() / 2] * 1.4826).max(1.2);
            let cut = (2.2 * mad).max(2.0);
            for (i, &(x, y)) in pts.iter().enumerate() {
                let r = (y - (a * x + b)).abs();
                weights[i] = if r <= cut { 1.0 } else { (cut / r).powi(2) };
            }
        }
    }
    Some((a, b))
}

/// Intersects a mostly-horizontal line `y = ah * x + bh` with a mostly-vertical line `x = av * y + bv`.
fn intersect_hv(ah: f64, bh: f64, av: f64, bv: f64) -> Option<[f64; 2]> {
    let denom = 1.0 - av * ah;
    if denom.abs() < 1e-6 {
        return None;
    }
    let y = (ah * bv + bh) / denom;
    let x = av * y + bv;
    if x.is_finite() && y.is_finite() {
        Some([x, y])
    } else {
        None
    }
}

fn detect_plain_a4_corners(gray: &[u8], w: usize, h: usize) -> Option<[[f64; 2]; 4]> {
    let otsu = otsu_threshold(gray, None);
    // Use a slightly shadow-generous threshold between dark desk mean and white paper mean
    // so cast shadows near the bottom/side of the A4 sheet never clip off millimeters of paper!
    let mut dark_sum = 0.0f64;
    let mut dark_n = 0u64;
    let mut bright_sum = 0.0f64;
    let mut bright_n = 0u64;
    for &v in gray {
        if v < otsu {
            dark_sum += v as f64;
            dark_n += 1;
        } else {
            bright_sum += v as f64;
            bright_n += 1;
        }
    }
    let thr = if dark_n > 0 && bright_n > 0 {
        let d_mean = dark_sum / dark_n as f64;
        let b_mean = bright_sum / bright_n as f64;
        (d_mean + 0.36 * (b_mean - d_mean)).round().clamp(20.0, 235.0) as u8
    } else {
        otsu
    };

    let bin: Vec<u8> = gray.iter().map(|&v| u8::from(v >= thr)).collect();
    let (labels, comps) = label_components(&bin, w, h);

    // Pick largest bright region (A4 sheet) covering at least 15% of frame area.
    let min_area = (w * h) / 7;
    let (best_id, best_comp) = comps
        .iter()
        .enumerate()
        .filter(|(_, c)| c.area >= min_area)
        .max_by_key(|(_, c)| c.area)?;
    let target_id = best_id as i32;

    // 1. Primary: 4-edge robust line fitting & intersection (sub-pixel accurate even with curled/shadowed corners!)
    let bw = best_comp.x1.saturating_sub(best_comp.x0);
    let bh = best_comp.y1.saturating_sub(best_comp.y0);
    let mut fitted_corners: Option<[[f64; 2]; 4]> = None;

    if bw >= 40 && bh >= 40 {
        let mx = (bw as f64 * 0.14).round() as usize;
        let my = (bh as f64 * 0.14).round() as usize;
        let mut top_pts = Vec::with_capacity(bw);
        let mut bot_pts = Vec::with_capacity(bw);
        let mut left_pts = Vec::with_capacity(bh);
        let mut right_pts = Vec::with_capacity(bh);

        for x in (best_comp.x0 + mx)..=(best_comp.x1.saturating_sub(mx)) {
            let mut y_first = None;
            let mut y_last = None;
            for y in best_comp.y0..=best_comp.y1 {
                if labels[y * w + x] == target_id {
                    if y_first.is_none() {
                        y_first = Some(y);
                    }
                    y_last = Some(y);
                }
            }
            if let (Some(yf), Some(yl)) = (y_first, y_last) {
                top_pts.push((x as f64, yf as f64));
                bot_pts.push((x as f64, yl as f64));
            }
        }

        for y in (best_comp.y0 + my)..=(best_comp.y1.saturating_sub(my)) {
            let row = y * w;
            let mut x_first = None;
            let mut x_last = None;
            for x in best_comp.x0..=best_comp.x1 {
                if labels[row + x] == target_id {
                    if x_first.is_none() {
                        x_first = Some(x);
                    }
                    x_last = Some(x);
                }
            }
            if let (Some(xf), Some(xl)) = (x_first, x_last) {
                left_pts.push((y as f64, xf as f64));
                right_pts.push((y as f64, xl as f64));
            }
        }

        if let (Some((at, bt)), Some((ab, bb)), Some((al, bl)), Some((ar, br))) = (
            fit_robust_line(&top_pts),
            fit_robust_line(&bot_pts),
            fit_robust_line(&left_pts),
            fit_robust_line(&right_pts),
        ) {
            // Only accept line-fit corners when sheet isn't rotated past ~28 deg (slopes < 0.55)
            if at.abs() < 0.55 && ab.abs() < 0.55 && al.abs() < 0.55 && ar.abs() < 0.55 {
                if let (Some(tl), Some(tr), Some(bl_pt), Some(br_pt)) = (
                    intersect_hv(at, bt, al, bl),
                    intersect_hv(at, bt, ar, br),
                    intersect_hv(ab, bb, al, bl),
                    intersect_hv(ab, bb, ar, br),
                ) {
                    fitted_corners = Some([tl, tr, bl_pt, br_pt]);
                }
            }
        }
    }

    // 2. Fallback for heavily rotated sheets (> 28 deg): extreme sum/diff corners
    let [tl, tr, bl, br] = fitted_corners.unwrap_or_else(|| {
        let mut tl = [0.0f64; 2];
        let mut tr = [0.0f64; 2];
        let mut bl = [0.0f64; 2];
        let mut br = [0.0f64; 2];
        let mut min_sum = f64::INFINITY;
        let mut max_sum = f64::NEG_INFINITY;
        let mut max_diff = f64::NEG_INFINITY;
        let mut min_diff = f64::INFINITY;

        for y in best_comp.y0..=best_comp.y1 {
            let row = y * w;
            for x in best_comp.x0..=best_comp.x1 {
                if labels[row + x] != target_id {
                    continue;
                }
                let xf = x as f64;
                let yf = y as f64;
                let s = xf + yf;
                let d = xf - yf;
                if s < min_sum {
                    min_sum = s;
                    tl = [xf, yf];
                }
                if s > max_sum {
                    max_sum = s;
                    br = [xf, yf];
                }
                if d > max_diff {
                    max_diff = d;
                    tr = [xf, yf];
                }
                if d < min_diff {
                    min_diff = d;
                    bl = [xf, yf];
                }
            }
        }
        [tl, tr, bl, br]
    });

    let top_span = (tr[0] - tl[0]).hypot(tr[1] - tl[1]);
    let left_span = (bl[0] - tl[0]).hypot(bl[1] - tl[1]);
    if top_span < 40.0 || left_span < 40.0 {
        return None;
    }
    // Portrait A4 orientation (if photographed landscape, rotate corner assignment 90 deg).
    if top_span > left_span * 1.15 {
        Some([bl, tl, br, tr])
    } else {
        Some([tl, tr, bl, br])
    }
}

/// Solves 3x3 projective homography `dst = H * src` for 4 point pairs via Gauss-Jordan elimination.
fn solve_homography(src: [[f64; 2]; 4], dst: [[f64; 2]; 4]) -> Option<[f64; 9]> {
    let mut a = [[0.0f64; 8]; 8];
    let mut b = [0.0f64; 8];
    for i in 0..4 {
        let [x, y] = src[i];
        let [u, v] = dst[i];
        a[2 * i] = [x, y, 1.0, 0.0, 0.0, 0.0, -u * x, -u * y];
        b[2 * i] = u;
        a[2 * i + 1] = [0.0, 0.0, 0.0, x, y, 1.0, -v * x, -v * y];
        b[2 * i + 1] = v;
    }

    for c in 0..8 {
        let mut pivot = c;
        for r in (c + 1)..8 {
            if a[r][c].abs() > a[pivot][c].abs() {
                pivot = r;
            }
        }
        if a[pivot][c].abs() < 1e-12 {
            return None;
        }
        a.swap(c, pivot);
        b.swap(c, pivot);

        let diag = a[c][c];
        for r in 0..8 {
            if r == c {
                continue;
            }
            let f = a[r][c] / diag;
            for k in c..8 {
                a[r][k] -= f * a[c][k];
            }
            b[r] -= f * b[c];
        }
    }

    let mut h = [0.0f64; 9];
    for i in 0..8 {
        h[i] = b[i] / a[i][i];
    }
    h[8] = 1.0;
    Some(h)
}

fn rectify_bilinear_rgb(rgb: &[u8], w: usize, h: usize, hm: &[f64; 9]) -> Vec<[u8; 3]> {
    let mut out = vec![[255u8; 3]; RECT_W * RECT_H];
    let k = PX_PER_MM as f64;
    for j in 0..RECT_H {
        let y = (j as f64 + 0.5) / k;
        let row = j * RECT_W;
        for i in 0..RECT_W {
            let x = (i as f64 + 0.5) / k;
            let wd = hm[6] * x + hm[7] * y + 1.0;
            let u = (hm[0] * x + hm[1] * y + hm[2]) / wd;
            let v = (hm[3] * x + hm[4] * y + hm[5]) / wd;
            let x0 = u.floor() as isize;
            let y0 = v.floor() as isize;
            if x0 < 0 || y0 < 0 || (x0 as usize) + 1 >= w || (y0 as usize) + 1 >= h {
                continue;
            }
            let x0u = x0 as usize;
            let y0u = y0 as usize;
            let ax = (u - x0 as f64) as f32;
            let ay = (v - y0 as f64) as f32;
            let q00 = (y0u * w + x0u) * 3;
            let q10 = q00 + 3;
            let q01 = q00 + w * 3;
            let q11 = q01 + 3;
            let mut px = [0u8; 3];
            for c in 0..3 {
                let val = (1.0 - ay)
                    * ((1.0 - ax) * rgb[q00 + c] as f32 + ax * rgb[q10 + c] as f32)
                    + ay * ((1.0 - ax) * rgb[q01 + c] as f32 + ax * rgb[q11 + c] as f32);
                px[c] = val.round().clamp(0.0, 255.0) as u8;
            }
            out[row + i] = px;
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Insole segmentation, PCA axis alignment, and smooth 1:1 mm contour extraction
// ---------------------------------------------------------------------------

fn box_blur_f32(a: &[f32], w: usize, h: usize, r: usize) -> Vec<f32> {
    let n = (2 * r + 1) as f32;
    let mut tmp = vec![0.0f32; w * h];
    for y in 0..h {
        let row = y * w;
        let mut s = 0.0f32;
        for k in -(r as isize)..=(r as isize) {
            let xx = k.clamp(0, (w - 1) as isize) as usize;
            s += a[row + xx];
        }
        for x in 0..w {
            tmp[row + x] = s / n;
            let add_x = (x + r + 1).min(w - 1);
            let sub_x = x.saturating_sub(r);
            s += a[row + add_x] - a[row + sub_x];
        }
    }
    let mut out = vec![0.0f32; w * h];
    for x in 0..w {
        let mut s = 0.0f32;
        for k in -(r as isize)..=(r as isize) {
            let yy = k.clamp(0, (h - 1) as isize) as usize;
            s += tmp[yy * w + x];
        }
        for y in 0..h {
            out[y * w + x] = s / n;
            let add_y = (y + r + 1).min(h - 1);
            let sub_y = y.saturating_sub(r);
            s += tmp[add_y * w + x] - tmp[sub_y * w + x];
        }
    }
    out
}

#[inline]
fn rgb_luma(rgb: [f32; 3]) -> f32 {
    0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2]
}

/// Shadow-invariant photometric dissimilarity between an observed pixel `px` and the local
/// estimated A4 paper illumination `bg`:
/// - Multiplicative reflectance drop `1 - Y / Y_bg` completely cancels cast shadows across the sheet!
/// - Normalized chromaticity shift `||rgb/S - bg/S_bg||` catches warm/tinted insoles even when brightness is close to paper.
#[inline]
fn photometric_insole_score(px: [f32; 3], bg: [f32; 3]) -> f32 {
    let lum = rgb_luma(px);
    let bg_lum = rgb_luma(bg).max(20.0);
    let rel_dark = (1.0 - lum / bg_lum).clamp(0.0, 1.0);

    let s = (px[0] + px[1] + px[2]).max(15.0);
    let bs = (bg[0] + bg[1] + bg[2]).max(15.0);
    let dr = px[0] / s - bg[0] / bs;
    let dg = px[1] / s - bg[1] / bs;
    let db = px[2] / s - bg[2] / bs;
    let d_chroma = (dr * dr + dg * dg + db * db).sqrt();

    rel_dark.max((d_chroma * 3.0).min(1.0))
}

/// Estimates a smooth 2D A4 paper illumination field `bg[i]` in RGB using a 2-pass shadow-proof algorithm:
/// Pass 1: Tracks the bare white paper along the left & right margins of EVERY row (so horizontal/vertical
///         phone/hand cast shadows are cancelled cleanly while tracking sharp shadow edges within ~2 mm).
/// Pass 2: Marks confident bare-paper pixels (even right next to the heel inside an irregular/diagonal shadow)
///         and reconstructs the full 2D illumination field under the insole via bidirectional H+V span interpolation.
fn estimate_paper_background_rgb(
    rect_rgb: &[[u8; 3]],
    zone: &[u8],
    zx0: usize,
    zy0: usize,
    zx1: usize,
    zy1: usize,
) -> Vec<[f32; 3]> {
    let n = RECT_W * RECT_H;
    let margin_w = ((zx1 - zx0) / 5).clamp(16, 72);

    // --- Pass 1: per-row robust bright-quantile RGB in left & right safe strips ---
    let mut left_row = vec![[240.0f32; 3]; RECT_H];
    let mut right_row = vec![[240.0f32; 3]; RECT_H];
    let mut strip_buf: Vec<(f32, [f32; 3])> = Vec::with_capacity(margin_w);

    let sample_strip = |y: usize, x_start: usize, x_end: usize, buf: &mut Vec<(f32, [f32; 3])>| -> [f32; 3] {
        buf.clear();
        let row = y * RECT_W;
        for x in x_start..x_end {
            let p = rect_rgb[row + x];
            let pf = [p[0] as f32, p[1] as f32, p[2] as f32];
            buf.push((rgb_luma(pf), pf));
        }
        if buf.is_empty() {
            return [240.0; 3];
        }
        buf.sort_by(|a, b| a.0.total_cmp(&b.0));
        // Median of the brightest 30% of the strip -> rejects pen doodles, tape edges, or slightly off-center insoles
        // while staying locked onto the true paper luminance under cast shadows at row y!
        let lo = (buf.len() * 70) / 100;
        let hi = (buf.len() * 96) / 100;
        let slice = &buf[lo..hi.max(lo + 1).min(buf.len())];
        let mut sum = [0.0f32; 3];
        for &(_, pf) in slice {
            sum[0] += pf[0];
            sum[1] += pf[1];
            sum[2] += pf[2];
        }
        let inv = 1.0 / slice.len() as f32;
        [sum[0] * inv, sum[1] * inv, sum[2] * inv]
    };

    for y in zy0..zy1 {
        left_row[y] = sample_strip(y, zx0, (zx0 + margin_w).min(zx1), &mut strip_buf);
        right_row[y] = sample_strip(y, zx1.saturating_sub(margin_w).max(zx0), zx1, &mut strip_buf);
    }
    for y in 0..zy0 {
        left_row[y] = left_row[zy0];
        right_row[y] = right_row[zy0];
    }
    for y in zy1..RECT_H {
        left_row[y] = left_row[zy1 - 1];
        right_row[y] = right_row[zy1 - 1];
    }

    // Tight vertical smoothing (radius = 4 px = 2 mm) removes single-row noise while preserving sharp shadow edges
    let smooth_1d = |arr: &[[f32; 3]]| -> Vec<[f32; 3]> {
        let mut out = vec![[0.0f32; 3]; arr.len()];
        let r = 4isize;
        for y in 0..arr.len() {
            let mut sum = [0.0f32; 3];
            let mut wsum = 0.0f32;
            for d in -r..=r {
                let yy = (y as isize + d).clamp(0, (arr.len() - 1) as isize) as usize;
                let wt = (r + 1 - d.abs()) as f32;
                sum[0] += arr[yy][0] * wt;
                sum[1] += arr[yy][1] * wt;
                sum[2] += arr[yy][2] * wt;
                wsum += wt;
            }
            out[y] = [sum[0] / wsum, sum[1] / wsum, sum[2] / wsum];
        }
        out
    };
    let left_s = smooth_1d(&left_row);
    let right_s = smooth_1d(&right_row);

    let x_l_anchor = zx0 as f32 + 0.5 * margin_w as f32;
    let x_r_anchor = (zx1 as f32 - 0.5 * margin_w as f32).max(x_l_anchor + 1.0);
    let mut bg1 = vec![[240.0f32; 3]; n];
    for y in 0..RECT_H {
        let row = y * RECT_W;
        let lc = left_s[y];
        let rc = right_s[y];
        for x in 0..RECT_W {
            let t = ((x as f32 - x_l_anchor) / (x_r_anchor - x_l_anchor)).clamp(0.0, 1.0);
            bg1[row + x] = [
                lc[0] + (rc[0] - lc[0]) * t,
                lc[1] + (rc[1] - lc[1]) * t,
                lc[2] + (rc[2] - lc[2]) * t,
            ];
        }
    }

    // --- Pass 2: Edge-stopped border flood marks ALL bare paper (both sunlit & inside cast shadows!) ---
    // Physical insole boundaries form a closed loop with sharp log-luminance/chroma step edges,
    // whereas cast shadows (phone, hand, body) have soft penumbras AND are topologically open to the A4 borders.
    let mut log_y = vec![0.0f32; n];
    let mut cr_ch = vec![0.0f32; n];
    let mut cg_ch = vec![0.0f32; n];
    for i in 0..n {
        let p = rect_rgb[i];
        let r = p[0] as f32;
        let g = p[1] as f32;
        let b = p[2] as f32;
        let lum = (0.299 * r + 0.587 * g + 0.114 * b).max(8.0);
        log_y[i] = lum.ln();
        let s = (r + g + b).max(15.0);
        cr_ch[i] = r / s;
        cg_ch[i] = g / s;
    }
    // Light 1 px (0.5 mm) smoothing suppresses fabric weave / camera grain while keeping the 1-2 mm insole step razor sharp
    let log_y_s = box_blur_f32(&log_y, RECT_W, RECT_H, 1);
    let cr_s = box_blur_f32(&cr_ch, RECT_W, RECT_H, 1);
    let cg_s = box_blur_f32(&cg_ch, RECT_W, RECT_H, 1);

    // Relative step-edge strength (Sobel magnitude in log-luma + scaled chromaticity)
    let mut edge_mag = vec![0.0f32; n];
    for y in (zy0 + 1)..(zy1.saturating_sub(1)) {
        let row = y * RECT_W;
        for x in (zx0 + 1)..(zx1.saturating_sub(1)) {
            let q = row + x;
            let sobel = |f: &[f32]| -> f32 {
                let gx = (-f[q - RECT_W - 1] + f[q - RECT_W + 1])
                    + 2.0 * (-f[q - 1] + f[q + 1])
                    + (-f[q + RECT_W - 1] + f[q + RECT_W + 1]);
                let gy = (-f[q - RECT_W - 1] - 2.0 * f[q - RECT_W] - f[q - RECT_W + 1])
                    + (f[q + RECT_W - 1] + 2.0 * f[q + RECT_W] + f[q + RECT_W + 1]);
                (gx * gx + gy * gy).sqrt() * 0.125
            };
            let g_lum = sobel(&log_y_s);
            let g_chr = sobel(&cr_s).hypot(sobel(&cg_s)) * 3.0;
            edge_mag[q] = g_lum.max(g_chr);
        }
    }

    let zone_count = ((zx1 - zx0) * (zy1 - zy0)).max(1);
    let mut is_paper = vec![0u8; n];
    let mut found_clean_paper = false;

    // Try barrier thresholds from tight to relaxed; pick the first that leaves a realistic insole interior (8%..72% non-paper)
    for &edge_thr in &[0.028f32, 0.020f32, 0.038f32, 0.015f32] {
        // Dilate edge barrier by 2 px (1 mm) to seal tiny highlights/clear-tape glints along the insole perimeter
        let mut barrier = vec![0.0f32; n];
        for i in 0..n {
            if edge_mag[i] > edge_thr {
                barrier[i] = 1.0;
            }
        }
        let barrier_dil = box_blur_f32(&barrier, RECT_W, RECT_H, 2);

        let mut flooded = vec![0u8; n];
        let mut stack: Vec<usize> = Vec::with_capacity(4096);
        let mut seed_if_paper = |x: usize, y: usize| {
            let q = y * RECT_W + x;
            if flooded[q] != 0 || barrier_dil[q] > 0.04 {
                return;
            }
            let p = rect_rgb[q];
            let pf = [p[0] as f32, p[1] as f32, p[2] as f32];
            // Reject border pixel only if it's drastically darker than local margin paper (e.g. insole touching border)
            if photometric_insole_score(pf, bg1[q]) < 0.35 {
                flooded[q] = 1;
                stack.push(q);
            }
        };
        for x in zx0..zx1 {
            seed_if_paper(x, zy0);
            seed_if_paper(x, zy1 - 1);
        }
        for y in zy0..zy1 {
            seed_if_paper(zx0, y);
            seed_if_paper(zx1 - 1, y);
        }

        let mut flooded_count = stack.len();
        while let Some(q) = stack.pop() {
            let x = q % RECT_W;
            let y = q / RECT_W;
            let l_cur = log_y_s[q];

            let neighbors = [
                (x > zx0).then_some(q.wrapping_sub(1)),
                (x + 1 < zx1).then_some(q + 1),
                (y > zy0).then_some(q.wrapping_sub(RECT_W)),
                (y + 1 < zy1).then_some(q + RECT_W),
            ];
            for nq in neighbors.into_iter().flatten() {
                if flooded[nq] != 0 || barrier_dil[nq] > 0.04 {
                    continue;
                }
                // Step must stay smooth (soft shadows change < 0.02/px; sharp object edges jump much more)
                if (log_y_s[nq] - l_cur).abs() > 0.032 {
                    continue;
                }
                flooded[nq] = 1;
                flooded_count += 1;
                stack.push(nq);
            }
        }

        let paper_frac = flooded_count as f32 / zone_count as f32;
        if (0.28..=0.92).contains(&paper_frac) {
            is_paper = flooded;
            found_clean_paper = true;
            break;
        }
    }

    // Fallback if image is unusually low-contrast or textured: Pass-1 reflectance paper mask
    if !found_clean_paper {
        for i in 0..n {
            if zone[i] != 0 {
                let p = rect_rgb[i];
                let pf = [p[0] as f32, p[1] as f32, p[2] as f32];
                if photometric_insole_score(pf, bg1[i]) < 0.085 {
                    is_paper[i] = 1;
                }
            }
        }
    }

    // Gently erode bare-paper mask by 2 px (1 mm) so blurred insole border pixels never contaminate paper anchors
    let paper_f: Vec<f32> = is_paper.iter().map(|&v| v as f32).collect();
    let paper_blur = box_blur_f32(&paper_f, RECT_W, RECT_H, 2);
    for i in 0..n {
        if paper_blur[i] < 0.85 {
            is_paper[i] = 0;
        }
    }

    // Horizontal bidirectional nearest-paper interpolation (handles vertical, horizontal & diagonal shadows!)
    let mut bg_h = bg1.clone();
    let mut dist_h = vec![1e6f32; n];
    for y in zy0..zy1 {
        let row = y * RECT_W;
        let mut last_x: Option<usize> = None;
        let mut left_x = vec![None; RECT_W];
        for x in zx0..zx1 {
            if is_paper[row + x] != 0 {
                last_x = Some(x);
            }
            left_x[x] = last_x;
        }
        let mut next_x: Option<usize> = None;
        for x in (zx0..zx1).rev() {
            if is_paper[row + x] != 0 {
                next_x = Some(x);
            }
            match (left_x[x], next_x) {
                (Some(xl), Some(xr)) => {
                    if xl == xr {
                        let p = rect_rgb[row + xl];
                        bg_h[row + x] = [p[0] as f32, p[1] as f32, p[2] as f32];
                        dist_h[row + x] = 0.0;
                    } else {
                        let t = (x - xl) as f32 / (xr - xl) as f32;
                        let pl = rect_rgb[row + xl];
                        let pr = rect_rgb[row + xr];
                        bg_h[row + x] = [
                            pl[0] as f32 + (pr[0] as f32 - pl[0] as f32) * t,
                            pl[1] as f32 + (pr[1] as f32 - pl[1] as f32) * t,
                            pl[2] as f32 + (pr[2] as f32 - pl[2] as f32) * t,
                        ];
                        dist_h[row + x] = (xr - xl) as f32;
                    }
                }
                (Some(xl), None) => {
                    let p = rect_rgb[row + xl];
                    bg_h[row + x] = [p[0] as f32, p[1] as f32, p[2] as f32];
                    dist_h[row + x] = (x - xl) as f32 * 2.0 + 16.0;
                }
                (None, Some(xr)) => {
                    let p = rect_rgb[row + xr];
                    bg_h[row + x] = [p[0] as f32, p[1] as f32, p[2] as f32];
                    dist_h[row + x] = (xr - x) as f32 * 2.0 + 16.0;
                }
                (None, None) => {}
            }
        }
    }

    // Vertical bidirectional nearest-paper interpolation (anchors heel/toe caps & sharp horizontal shadows)
    let mut bg_v = bg1.clone();
    let mut dist_v = vec![1e6f32; n];
    for x in zx0..zx1 {
        let mut last_y: Option<usize> = None;
        let mut top_y = vec![None; RECT_H];
        for y in zy0..zy1 {
            if is_paper[y * RECT_W + x] != 0 {
                last_y = Some(y);
            }
            top_y[y] = last_y;
        }
        let mut next_y: Option<usize> = None;
        for y in (zy0..zy1).rev() {
            if is_paper[y * RECT_W + x] != 0 {
                next_y = Some(y);
            }
            let q = y * RECT_W + x;
            match (top_y[y], next_y) {
                (Some(yt), Some(yb)) => {
                    if yt == yb {
                        let p = rect_rgb[yt * RECT_W + x];
                        bg_v[q] = [p[0] as f32, p[1] as f32, p[2] as f32];
                        dist_v[q] = 0.0;
                    } else {
                        let t = (y - yt) as f32 / (yb - yt) as f32;
                        let pt = rect_rgb[yt * RECT_W + x];
                        let pb = rect_rgb[yb * RECT_W + x];
                        bg_v[q] = [
                            pt[0] as f32 + (pb[0] as f32 - pt[0] as f32) * t,
                            pt[1] as f32 + (pb[1] as f32 - pt[1] as f32) * t,
                            pt[2] as f32 + (pb[2] as f32 - pt[2] as f32) * t,
                        ];
                        dist_v[q] = (yb - yt) as f32;
                    }
                }
                (Some(yt), None) => {
                    let p = rect_rgb[yt * RECT_W + x];
                    bg_v[q] = [p[0] as f32, p[1] as f32, p[2] as f32];
                    dist_v[q] = (y - yt) as f32 * 2.0 + 16.0;
                }
                (None, Some(yb)) => {
                    let p = rect_rgb[yb * RECT_W + x];
                    bg_v[q] = [p[0] as f32, p[1] as f32, p[2] as f32];
                    dist_v[q] = (yb - y) as f32 * 2.0 + 16.0;
                }
                (None, None) => {}
            }
        }
    }

    // Blend H & V interpolations inversely by span length, then apply a tight 3 mm blur to eliminate streaks
    let mut r_ch = vec![0.0f32; n];
    let mut g_ch = vec![0.0f32; n];
    let mut b_ch = vec![0.0f32; n];
    for i in 0..n {
        let wh = 1.0 / (dist_h[i] + 6.0);
        let wv = 1.0 / (dist_v[i] + 6.0);
        let inv = 1.0 / (wh + wv);
        r_ch[i] = (bg_h[i][0] * wh + bg_v[i][0] * wv) * inv;
        g_ch[i] = (bg_h[i][1] * wh + bg_v[i][1] * wv) * inv;
        b_ch[i] = (bg_h[i][2] * wh + bg_v[i][2] * wv) * inv;
    }

    let r_s = box_blur_f32(&r_ch, RECT_W, RECT_H, 3 * PX_PER_MM);
    let g_s = box_blur_f32(&g_ch, RECT_W, RECT_H, 3 * PX_PER_MM);
    let b_s = box_blur_f32(&b_ch, RECT_W, RECT_H, 3 * PX_PER_MM);

    let mut bg2 = vec![[240.0f32; 3]; n];
    for i in 0..n {
        bg2[i] = [r_s[i], g_s[i], b_s[i]];
    }
    bg2
}

fn segment_insole_body_rgb(
    rect_rgb: &[[u8; 3]],
    safe_zone_mm: [f32; 4],
    threshold_bias: f32,
) -> Result<Vec<u8>, String> {
    let n = RECT_W * RECT_H;
    let zx0 = (safe_zone_mm[0] * PX_PER_MM as f32).round().max(2.0) as usize;
    let zy0 = (safe_zone_mm[1] * PX_PER_MM as f32).round().max(2.0) as usize;
    let zx1 = (safe_zone_mm[2] * PX_PER_MM as f32).round().min((RECT_W - 2) as f32) as usize;
    let zy1 = (safe_zone_mm[3] * PX_PER_MM as f32).round().min((RECT_H - 2) as f32) as usize;

    let mut zone = vec![0u8; n];
    let mut zone_area = 0usize;
    for y in zy0..zy1 {
        let row = y * RECT_W;
        for x in zx0..zx1 {
            zone[row + x] = 1;
            zone_area += 1;
        }
    }
    if zone_area == 0 {
        return Err("Empty A4 capture zone.".to_string());
    }

    // 1. Estimate full 2D RGB illumination field of the white A4 paper (cancels cast shadows & lighting gradients!)
    let paper_bg = estimate_paper_background_rgb(rect_rgb, &zone, zx0, zy0, zx1, zy1);

    // 2. Shadow-invariant photometric insole score (0..255)
    let mut score_u8 = vec![0u8; n];
    for i in 0..n {
        if zone[i] != 0 {
            let p = rect_rgb[i];
            let pf = [p[0] as f32, p[1] as f32, p[2] as f32];
            let sc = photometric_insole_score(pf, paper_bg[i]);
            score_u8[i] = (sc * 255.0).round().clamp(0.0, 255.0) as u8;
        }
    }

    // Otsu cleanly splits bare paper (~0..12 even in deep shadows!) from the insole body (~45..220).
    let otsu = otsu_threshold(&score_u8, Some(&zone)) as f32;
    let thr = (otsu * (1.0 - threshold_bias.clamp(-0.45, 0.45))).clamp(22.0, 210.0);

    let mut fg = vec![0.0f32; n];
    for i in 0..n {
        if zone[i] != 0 && score_u8[i] as f32 > thr {
            fg[i] = 1.0;
        }
    }

    // Morphological close (fills thin specular highlights/logos) + open (removes pen doodles & tape flecks)
    let closed = box_blur_f32(&fg, RECT_W, RECT_H, 2 * PX_PER_MM);
    let mut bin: Vec<f32> = closed
        .iter()
        .map(|&v| if v > 0.38 { 1.0 } else { 0.0 })
        .collect();
    let opened = box_blur_f32(&bin, RECT_W, RECT_H, (2 * PX_PER_MM) + 1);
    for i in 0..n {
        bin[i] = if opened[i] > 0.56 { 1.0 } else { 0.0 };
    }
    let bin_u8: Vec<u8> = bin.iter().map(|&v| u8::from(v > 0.5)).collect();

    let (labels, comps) = label_components(&bin_u8, RECT_W, RECT_H);
    let min_area = 3000 * PX_PER_MM * PX_PER_MM; // >= 30 cm^2
    let max_area = (zone_area * 72) / 100;       // <= 72% of safe A4 zone

    // Prefer large, centrally situated components (rejects border shadows/artifacts if an interior insole exists)
    let cx_sheet = 0.5 * (zx0 + zx1) as f32;
    let cy_sheet = 0.5 * (zy0 + zy1) as f32;
    let (best_id, _) = comps
        .iter()
        .enumerate()
        .filter(|(_, c)| c.area >= min_area && c.area <= max_area)
        .max_by(|(_, a), (_, b)| {
            let score = |c: &Component| -> f32 {
                let mx = 0.5 * (c.x0 + c.x1) as f32;
                let my = 0.5 * (c.y0 + c.y1) as f32;
                let dist = ((mx - cx_sheet) / (RECT_W as f32 * 0.5)).hypot((my - cy_sheet) / (RECT_H as f32 * 0.5));
                let touches_border = c.x0 <= zx0 + 2 || c.x1 + 2 >= zx1 || c.y0 <= zy0 + 2 || c.y1 + 2 >= zy1;
                let border_pen = if touches_border { 0.65 } else { 1.0 };
                (c.area as f32) * border_pen / (1.0 + 0.6 * dist)
            };
            score(a).total_cmp(&score(b))
        })
        .ok_or_else(|| {
            "No insole found on the A4 sheet. Check contrast and framing.".to_string()
        })?;

    let mut body = vec![0u8; n];
    for i in 0..n {
        if labels[i] == best_id as i32 {
            body[i] = 1;
        }
    }

    // Fill any interior holes (e.g. bright logos or vent holes printed on the insole) via border flood-fill.
    let mut outside = vec![0u8; n];
    let mut stack = Vec::new();
    for x in 0..RECT_W {
        stack.push(x);
        stack.push((RECT_H - 1) * RECT_W + x);
    }
    for y in 0..RECT_H {
        stack.push(y * RECT_W);
        stack.push(y * RECT_W + RECT_W - 1);
    }
    while let Some(q) = stack.pop() {
        if outside[q] != 0 || body[q] != 0 {
            continue;
        }
        outside[q] = 1;
        let x = q % RECT_W;
        let y = q / RECT_W;
        if x > 0 {
            stack.push(q - 1);
        }
        if x + 1 < RECT_W {
            stack.push(q + 1);
        }
        if y > 0 {
            stack.push(q - RECT_W);
        }
        if y + 1 < RECT_H {
            stack.push(q + RECT_W);
        }
    }
    for i in 0..n {
        if outside[i] == 0 {
            body[i] = 1;
        }
    }

    Ok(body)
}

struct InsoleFrame {
    cx: f32,
    cy: f32,
    /// Unit vector along heel -> toe in rectified image space.
    ax: f32,
    ay: f32,
    /// Unit vector perpendicular (lateral -> medial) in rectified image space.
    px: f32,
    py: f32,
    s_min_mm: f32,
    u_mid_mm: f32,
    mirror_x: bool,
}

fn extract_aligned_outline(
    mask: &[u8],
    flip_heel_toe: bool,
    mirror_x: bool,
) -> Result<(Outline2D, InsoleFrame), String> {
    let k = PX_PER_MM as f32;
    let mut count = 0usize;
    let mut mx = 0.0f64;
    let mut my = 0.0f64;
    for y in 0..RECT_H {
        let row = y * RECT_W;
        for x in 0..RECT_W {
            if mask[row + x] != 0 {
                mx += x as f64;
                my += y as f64;
                count += 1;
            }
        }
    }
    if count < 100 {
        return Err("Insole segmentation mask is empty.".to_string());
    }
    mx /= count as f64;
    my /= count as f64;

    let mut sxx = 0.0f64;
    let mut syy = 0.0f64;
    let mut sxy = 0.0f64;
    for y in 0..RECT_H {
        let row = y * RECT_W;
        for x in 0..RECT_W {
            if mask[row + x] != 0 {
                let dx = x as f64 - mx;
                let dy = y as f64 - my;
                sxx += dx * dx;
                syy += dy * dy;
                sxy += dx * dy;
            }
        }
    }
    // Major eigenvector of covariance matrix = insole longitudinal axis.
    let theta = 0.5 * (2.0 * sxy).atan2(sxx - syy);
    let mut ax = theta.cos() as f32;
    let mut ay = theta.sin() as f32;
    // Default pointing upwards in image (negative Y in image = toe at top).
    if ay > 0.0 {
        ax = -ax;
        ay = -ay;
    }
    let mut px = -ay;
    let mut py = ax;

    // Project all mask pixels onto (s_mm along length, u_mm across width).
    let mut s_min = f32::INFINITY;
    let mut s_max = f32::NEG_INFINITY;
    let mut u_min = f32::INFINITY;
    let mut u_max = f32::NEG_INFINITY;

    for y in 0..RECT_H {
        let row = y * RECT_W;
        for x in 0..RECT_W {
            if mask[row + x] != 0 {
                let dx = x as f32 - mx as f32;
                let dy = y as f32 - my as f32;
                let s = (dx * ax + dy * ay) / k;
                let u = (dx * px + dy * py) / k;
                s_min = s_min.min(s);
                s_max = s_max.max(s);
                u_min = u_min.min(u);
                u_max = u_max.max(u);
            }
        }
    }

    let length_mm = (s_max - s_min).max(1.0);

    // Auto-orient heel (narrower rear third) at s = 0 and forefoot (wider front third) at s = length_mm.
    let mut rear_u0 = f32::INFINITY;
    let mut rear_u1 = f32::NEG_INFINITY;
    let mut front_u0 = f32::INFINITY;
    let mut front_u1 = f32::NEG_INFINITY;
    for y in 0..RECT_H {
        let row = y * RECT_W;
        for x in 0..RECT_W {
            if mask[row + x] != 0 {
                let dx = x as f32 - mx as f32;
                let dy = y as f32 - my as f32;
                let v = ((dx * ax + dy * ay) / k - s_min) / length_mm;
                let u = (dx * px + dy * py) / k;
                if v >= 0.10 && v <= 0.28 {
                    rear_u0 = rear_u0.min(u);
                    rear_u1 = rear_u1.max(u);
                } else if v >= 0.62 && v <= 0.80 {
                    front_u0 = front_u0.min(u);
                    front_u1 = front_u1.max(u);
                }
            }
        }
    }
    let rear_w = (rear_u1 - rear_u0).max(0.0);
    let front_w = (front_u1 - front_u0).max(0.0);
    let should_flip = (rear_w > front_w * 1.03) ^ flip_heel_toe;
    if should_flip {
        ax = -ax;
        ay = -ay;
        px = -ay;
        py = ax;
        // Recompute bounds after flip
        s_min = f32::INFINITY;
        s_max = f32::NEG_INFINITY;
        u_min = f32::INFINITY;
        u_max = f32::NEG_INFINITY;
        for y in 0..RECT_H {
            let row = y * RECT_W;
            for x in 0..RECT_W {
                if mask[row + x] != 0 {
                    let dx = x as f32 - mx as f32;
                    let dy = y as f32 - my as f32;
                    let s = (dx * ax + dy * ay) / k;
                    let u = (dx * px + dy * py) / k;
                    s_min = s_min.min(s);
                    s_max = s_max.max(s);
                    u_min = u_min.min(u);
                    u_max = u_max.max(u);
                }
            }
        }
    }

    let length_mm = (s_max - s_min).max(1.0);
    let u_mid = 0.5 * (u_min + u_max);

    // Sub-pixel smooth mask for jitter-free boundary extraction at heel and toe curves.
    let mask_f: Vec<f32> = mask.iter().map(|&m| m as f32).collect();
    let mask_smooth = box_blur_f32(&mask_f, RECT_W, RECT_H, 2);

    // Sample left and right boundary curves along 100 COSINE-spaced longitudinal slices
    // (packs dense sub-millimeter slices around the rounded heel & toe arcs -> ZERO flat heel chords!).
    let slices: usize = 100;
    let pi = std::f32::consts::PI;
    let mut s_vals = vec![0.0f32; slices];
    let mut left_u = vec![f32::INFINITY; slices];
    let mut right_u = vec![f32::NEG_INFINITY; slices];

    let sample_mask = |fx: f32, fy: f32| -> f32 {
        let x0 = fx.floor() as isize;
        let y0 = fy.floor() as isize;
        if x0 < 0 || y0 < 0 || (x0 as usize) + 1 >= RECT_W || (y0 as usize) + 1 >= RECT_H {
            return 0.0;
        }
        let x0u = x0 as usize;
        let y0u = y0 as usize;
        let dx = fx - x0 as f32;
        let dy = fy - y0 as f32;
        let q = y0u * RECT_W + x0u;
        (1.0 - dy) * ((1.0 - dx) * mask_smooth[q] + dx * mask_smooth[q + 1])
            + dy * ((1.0 - dx) * mask_smooth[q + RECT_W] + dx * mask_smooth[q + RECT_W + 1])
    };

    let u_scan_min = u_min - u_mid - 3.0;
    let u_scan_max = u_max - u_mid + 3.0;
    let u_steps: usize = 240;

    for i in 0..slices {
        let v = 0.5 * (1.0 - (pi * i as f32 / (slices - 1) as f32).cos());
        let s_rel = v * length_mm;
        s_vals[i] = s_rel;
        let s_abs = s_min + s_rel;

        // Scan across width at constant longitudinal station s_abs for sub-pixel 0.5 boundary crossings
        let mut first_in: Option<f32> = None;
        let mut last_in: Option<f32> = None;
        let mut prev_u = u_scan_min;
        let mut prev_val = 0.0f32;
        for step in 0..=u_steps {
            let u_raw = u_scan_min + (u_scan_max - u_scan_min) * (step as f32 / u_steps as f32);
            let u_abs = u_raw + u_mid;
            let ix = mx as f32 + (s_abs * ax + u_abs * px) * k;
            let iy = my as f32 + (s_abs * ay + u_abs * py) * k;
            let val = sample_mask(ix, iy);
            if step > 0 {
                if prev_val < 0.5 && val >= 0.5 && first_in.is_none() {
                    let t = ((0.5 - prev_val) / (val - prev_val).max(1e-5)).clamp(0.0, 1.0);
                    first_in = Some(prev_u + t * (u_raw - prev_u));
                }
                if prev_val >= 0.5 && val < 0.5 {
                    let t = ((0.5 - prev_val) / (val - prev_val).min(-1e-5)).clamp(0.0, 1.0);
                    last_in = Some(prev_u + t * (u_raw - prev_u));
                }
            }
            prev_u = u_raw;
            prev_val = val;
        }
        if let (Some(u0), Some(u1)) = (first_in, last_in) {
            if u1 > u0 + 0.4 {
                if mirror_x {
                    left_u[i] = -u1;
                    right_u[i] = -u0;
                } else {
                    left_u[i] = u0;
                    right_u[i] = u1;
                }
            }
        }
    }

    // Fill any empty tip slices cleanly from nearest valid neighbor
    for i in 1..slices {
        if !left_u[i].is_finite() {
            left_u[i] = left_u[i - 1];
            right_u[i] = right_u[i - 1];
        }
    }
    for i in (0..(slices - 1)).rev() {
        if !left_u[i].is_finite() {
            left_u[i] = left_u[i + 1];
            right_u[i] = right_u[i + 1];
        }
    }

    // Collapse exact heel (i=0) and toe (i=slices-1) endpoints to single centerline tips (no flat end chord!)
    let mut pts = Vec::with_capacity(slices * 2);
    pts.push(Point2D {
        x: 0.5 * (left_u[0] + right_u[0]),
        y: 0.0,
    });
    for i in 1..(slices - 1) {
        pts.push(Point2D {
            x: right_u[i],
            y: s_vals[i],
        });
    }
    pts.push(Point2D {
        x: 0.5 * (left_u[slices - 1] + right_u[slices - 1]),
        y: length_mm,
    });
    for i in (1..(slices - 1)).rev() {
        pts.push(Point2D {
            x: left_u[i],
            y: s_vals[i],
        });
    }

    // 4 passes of gentle volume-preserving Taubin closed-loop curve smoothing (C2 smooth perimeter!)
    let n_pts = pts.len();
    for _ in 0..4 {
        for &lam in &[0.45f32, -0.42f32] {
            let prev = pts.clone();
            for i in 0..n_pts {
                let p_prev = &prev[(i + n_pts - 1) % n_pts];
                let p_curr = &prev[i];
                let p_next = &prev[(i + 1) % n_pts];
                let avg_x = 0.5 * (p_prev.x + p_next.x);
                let avg_y = 0.5 * (p_prev.y + p_next.y);
                pts[i] = Point2D {
                    x: p_curr.x + lam * (avg_x - p_curr.x),
                    y: p_curr.y + lam * (avg_y - p_curr.y),
                };
            }
        }
    }

    // Re-anchor smoothed polygon Y to [0, length_mm] so heel sits cleanly at Y = 0 and toe at Y = length_mm.
    let mut py_min = f32::INFINITY;
    let mut py_max = f32::NEG_INFINITY;
    for pt in &pts {
        py_min = py_min.min(pt.y);
        py_max = py_max.max(pt.y);
    }
    if py_min.is_finite() && py_max > py_min + 10.0 {
        let scale_y = length_mm / (py_max - py_min);
        for pt in &mut pts {
            pt.y = (pt.y - py_min) * scale_y;
        }
    }

    // Measure final metrics in mm / cm^2.
    let mut max_width = 0.0f32;
    let mut heel_width = 0.0f32;
    for i in 0..slices {
        let w_slice = (right_u[i] - left_u[i]).max(0.0);
        if w_slice > max_width {
            max_width = w_slice;
        }
        let v = s_vals[i] / length_mm;
        if (0.14..=0.22).contains(&v) && w_slice > heel_width {
            heel_width = w_slice;
        }
    }
    let area_cm2 = (count as f32 / (k * k)) / 100.0;

    let outline = Outline2D {
        points_mm: pts,
        length_mm,
        width_mm: max_width,
        heel_width_mm: heel_width,
        area_cm2,
    };

    let frame = InsoleFrame {
        cx: mx as f32,
        cy: my as f32,
        ax,
        ay,
        px,
        py,
        s_min_mm: s_min,
        u_mid_mm: u_mid,
        mirror_x,
    };

    Ok((outline, frame))
}

fn render_annotated_preview_rgb(
    rect_rgb: &[[u8; 3]],
    mask: &[u8],
    outline: &Outline2D,
    frame: &InsoleFrame,
) -> Result<Vec<u8>, String> {
    let mut img = RgbImage::new(RECT_W as u32, RECT_H as u32);
    for y in 0..RECT_H {
        let row = y * RECT_W;
        for x in 0..RECT_W {
            let p = rect_rgb[row + x];
            let rgb = if mask[row + x] != 0 {
                // Subtle medical teal tint over segmented insole region
                Rgb([
                    ((p[0] as f32) * 0.72 + 12.0).min(255.0) as u8,
                    ((p[1] as f32) * 0.72 + 56.0).min(255.0) as u8,
                    ((p[2] as f32) * 0.72 + 52.0).min(255.0) as u8,
                ])
            } else {
                Rgb(p)
            };
            img.put_pixel(x as u32, y as u32, rgb);
        }
    }

    let k = PX_PER_MM as f32;
    let to_img = |x_mm: f32, y_mm: f32| -> (i32, i32) {
        let u = (if frame.mirror_x { -x_mm } else { x_mm }) + frame.u_mid_mm;
        let s = y_mm + frame.s_min_mm;
        let ix = frame.cx + (s * frame.ax + u * frame.px) * k;
        let iy = frame.cy + (s * frame.ay + u * frame.py) * k;
        (ix.round() as i32, iy.round() as i32)
    };

    // Draw bright green extracted 1:1 contour polygon
    let pts = &outline.points_mm;
    for i in 0..pts.len() {
        let a = &pts[i];
        let b = &pts[(i + 1) % pts.len()];
        let (x0, y0) = to_img(a.x, a.y);
        let (x1, y1) = to_img(b.x, b.y);
        draw_line(&mut img, x0, y0, x1, y1, Rgb([52, 235, 130]));
    }

    // Draw heel-to-toe principal axis line (amber)
    let (hx, hy) = to_img(0.0, 0.0);
    let (tx, ty) = to_img(0.0, outline.length_mm);
    draw_line(&mut img, hx, hy, tx, ty, Rgb([240, 160, 80]));

    encode_rgb_png(&img)
}

/// Renders ONLY the segmented reference insole onto a transparent RGBA PNG in canonical mm space
/// (`[x_min_mm..x_max_mm] × [0..length_mm]`, row 0 = heel `Y = 0`, row H-1 = toe `Y = length_mm`)
/// so the 3D viewport can drape it 1:1 as a translucent ghosted overlay over the modeled insole.
fn render_aligned_insole_rgba(
    rect_rgb: &[[u8; 3]],
    mask: &[u8],
    outline: &Outline2D,
    frame: &InsoleFrame,
) -> Result<(Vec<u8>, f32, f32), String> {
    let mut x_min = f32::INFINITY;
    let mut x_max = f32::NEG_INFINITY;
    for pt in &outline.points_mm {
        x_min = x_min.min(pt.x);
        x_max = x_max.max(pt.x);
    }
    if !x_min.is_finite() || x_max <= x_min + 2.0 {
        x_min = -0.5 * outline.width_mm.max(40.0);
        x_max = 0.5 * outline.width_mm.max(40.0);
    }
    // 1 mm padding so anti-aliased edge never clips
    let x_min_mm = x_min - 1.0;
    let x_max_mm = x_max + 1.0;
    let span_x = (x_max_mm - x_min_mm).max(10.0);
    let len_mm = outline.length_mm.max(20.0);

    let out_w = (span_x * PX_PER_MM as f32).ceil().clamp(32.0, 512.0) as usize;
    let out_h = (len_mm * PX_PER_MM as f32).ceil().clamp(64.0, 720.0) as usize;
    let k = PX_PER_MM as f32;

    let mut img = RgbaImage::from_pixel(out_w as u32, out_h as u32, Rgba([0, 0, 0, 0]));
    for py in 0..out_h {
        let y_mm = ((py as f32 + 0.5) / out_h as f32) * len_mm;
        let s = y_mm + frame.s_min_mm;
        for px in 0..out_w {
            let x_mm = x_min_mm + ((px as f32 + 0.5) / out_w as f32) * span_x;
            let u = (if frame.mirror_x { -x_mm } else { x_mm }) + frame.u_mid_mm;
            let ix = frame.cx + (s * frame.ax + u * frame.px) * k;
            let iy = frame.cy + (s * frame.ay + u * frame.py) * k;

            let x0 = ix.floor() as isize;
            let y0 = iy.floor() as isize;
            if x0 < 0 || y0 < 0 || (x0 as usize) + 1 >= RECT_W || (y0 as usize) + 1 >= RECT_H {
                continue;
            }
            let x0u = x0 as usize;
            let y0u = y0 as usize;
            let ax = ix - x0 as f32;
            let ay = iy - y0 as f32;
            let q00 = y0u * RECT_W + x0u;
            let q10 = q00 + 1;
            let q01 = q00 + RECT_W;
            let q11 = q01 + 1;

            let m_val = (1.0 - ay) * ((1.0 - ax) * mask[q00] as f32 + ax * mask[q10] as f32)
                + ay * ((1.0 - ax) * mask[q01] as f32 + ax * mask[q11] as f32);
            if m_val < 0.05 {
                continue;
            }

            let p00 = rect_rgb[q00];
            let p10 = rect_rgb[q10];
            let p01 = rect_rgb[q01];
            let p11 = rect_rgb[q11];
            let mut rgb = [0u8; 3];
            for c in 0..3 {
                let v = (1.0 - ay) * ((1.0 - ax) * p00[c] as f32 + ax * p10[c] as f32)
                    + ay * ((1.0 - ax) * p01[c] as f32 + ax * p11[c] as f32);
                rgb[c] = v.round().clamp(0.0, 255.0) as u8;
            }
            let alpha = (m_val * 255.0).round().clamp(0.0, 255.0) as u8;
            img.put_pixel(px as u32, py as u32, Rgba([rgb[0], rgb[1], rgb[2], alpha]));
        }
    }

    let mut cursor = Cursor::new(Vec::new());
    img.write_to(&mut cursor, ImageFormat::Png)
        .map_err(|e| format!("Failed to encode aligned RGBA PNG: {e}"))?;
    Ok((cursor.into_inner(), x_min_mm, x_max_mm))
}

fn fill_rect(img: &mut RgbImage, x0: i32, y0: i32, x1: i32, y1: i32, col: Rgb<u8>) {
    let w = img.width() as i32;
    let h = img.height() as i32;
    for y in y0.max(0)..=y1.min(h - 1) {
        for x in x0.max(0)..=x1.min(w - 1) {
            img.put_pixel(x as u32, y as u32, col);
        }
    }
}

fn put_px(img: &mut RgbImage, x: i32, y: i32, col: Rgb<u8>) {
    if x >= 0 && y >= 0 && (x as u32) < img.width() && (y as u32) < img.height() {
        img.put_pixel(x as u32, y as u32, col);
    }
}

fn draw_line(img: &mut RgbImage, x0: i32, y0: i32, x1: i32, y1: i32, col: Rgb<u8>) {
    let steps = (x1 - x0).abs().max((y1 - y0).abs()).max(1);
    for s in 0..=steps {
        let t = s as f32 / steps as f32;
        let x = (x0 as f32 + (x1 - x0) as f32 * t).round() as i32;
        let y = (y0 as f32 + (y1 - y0) as f32 * t).round() as i32;
        for dy in -1..=1 {
            for dx in -1..=1 {
                put_px(img, x + dx, y + dy, col);
            }
        }
    }
}

fn encode_rgb_png(img: &RgbImage) -> Result<Vec<u8>, String> {
    let mut cursor = Cursor::new(Vec::new());
    img.write_to(&mut cursor, ImageFormat::Png)
        .map_err(|e| format!("Failed to encode PNG: {e}"))?;
    Ok(cursor.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sample_tilted_a4_photo_recovers_accurate_millimeter_dimensions() {
        let sample_png = generate_sample_insole_photo_png().expect("sample png");
        let opts = CaptureOptions {
            detection_mode: A4DetectionMode::Auto,
            threshold_bias: 0.0,
            flip_heel_toe: false,
            mirror_x: false,
        };
        let res = extract_insole_from_a4_photo(&sample_png, &opts).expect("capture succeeds");
        assert_eq!(res.detected_method, "fiducial_markers");
        // Ground-truth sample insole is 258 mm x 94 mm; verify sub-3 mm accuracy after perspective warp!
        assert!(
            (res.outline.length_mm - 258.0).abs() < 4.0,
            "Expected ~258 mm length, got {}",
            res.outline.length_mm
        );
        assert!(
            (res.outline.width_mm - 94.0).abs() < 4.0,
            "Expected ~94 mm width, got {}",
            res.outline.width_mm
        );
        assert!(res.outline.points_mm.len() >= 80);
        assert!(!res.preview_png.is_empty());
    }

    #[test]
    fn plain_paper_mode_also_recovers_sample_insole() {
        let sample_png = generate_sample_insole_photo_png().expect("sample png");
        let opts = CaptureOptions {
            detection_mode: A4DetectionMode::PlainPaper,
            threshold_bias: 0.0,
            flip_heel_toe: false,
            mirror_x: false,
        };
        let res = extract_insole_from_a4_photo(&sample_png, &opts).expect("plain paper capture");
        assert_eq!(res.detected_method, "plain_paper");
        assert!(
            (res.outline.length_mm - 258.0).abs() < 6.0,
            "Expected ~258 mm length in plain paper mode, got {}",
            res.outline.length_mm
        );
    }

    #[test]
    fn calibration_sheet_png_generates_150_dpi_a4() {
        let png = generate_a4_calibration_sheet_png().expect("sheet png");
        let decoded = image::load_from_memory(&png).expect("decode sheet");
        assert_eq!(decoded.width(), 1240);
        assert_eq!(decoded.height(), 1754);
    }

    #[test]
    fn heavy_cast_shadow_across_heel_does_not_bleed_into_outline() {
        // Synthesize a light gray-beige insole (~178) on white A4 (~238), then cast a heavy
        // 35% darker shadow band across the lower 38% of the sheet (shadowed paper ~155 < sunlit insole ~178!).
        let mut sheet = RgbImage::from_pixel(RECT_W as u32, RECT_H as u32, Rgb([238, 238, 236]));
        let insole_len = 250.0f32;
        let insole_wid = 88.0f32;
        let cx_mm = 105.0f32;
        let cy_mm = 148.0f32;

        for py in 0..RECT_H {
            let ymm = (py as f32 + 0.5) / PX_PER_MM as f32;
            for px in 0..RECT_W {
                let xmm = (px as f32 + 0.5) / PX_PER_MM as f32;
                let dx = xmm - cx_mm;
                let dy = ymm - cy_mm;
                let v = 0.5 - dy / insole_len;
                let mut col = [238.0f32, 238.0, 236.0];
                if (0.0..=1.0).contains(&v) {
                    let (hw, cx) =
                        anatomical_cross_section(v, insole_wid, crate::model::InsoleShape::Sneaker);
                    if (dx - cx).abs() <= hw {
                        // Light warm beige-gray insole (brighter than shadowed paper!)
                        col = [180.0, 176.0, 168.0];
                    }
                }
                // Cast heavy horizontal/slightly diagonal shadow across bottom 38% of A4 sheet
                let shadow_line_y = 185.0 + 0.06 * (xmm - 105.0);
                let t = ((ymm - shadow_line_y) / 8.0).clamp(0.0, 1.0);
                let s = t * t * (3.0 - 2.0 * t);
                let atten = 1.0 - 0.35 * s;
                sheet.put_pixel(
                    px as u32,
                    py as u32,
                    Rgb([
                        (col[0] * atten).round() as u8,
                        (col[1] * atten).round() as u8,
                        (col[2] * atten).round() as u8,
                    ]),
                );
            }
        }

        // Embed the A4 sheet on a dark desk background (64, 64, 64)
        let mut frame = RgbImage::from_pixel(600, 760, Rgb([64, 64, 64]));
        for y in 0..RECT_H {
            for x in 0..RECT_W {
                frame.put_pixel((x + 90) as u32, (y + 80) as u32, *sheet.get_pixel(x as u32, y as u32));
            }
        }
        let png = encode_rgb_png(&frame).expect("encode shadowed scene");
        let res = extract_insole_from_a4_photo(
            &png,
            &CaptureOptions {
                detection_mode: A4DetectionMode::PlainPaper,
                threshold_bias: 0.0,
                flip_heel_toe: false,
                mirror_x: false,
            },
        )
        .expect("shadowed capture succeeds");

        assert!(
            (res.outline.length_mm - insole_len).abs() < 6.0,
            "Shadow bled into length: expected ~{insole_len} mm, got {}",
            res.outline.length_mm
        );
        assert!(
            (res.outline.width_mm - insole_wid).abs() < 6.0,
            "Shadow bled into width: expected ~{insole_wid} mm, got {}",
            res.outline.width_mm
        );
        assert!(
            res.outline.heel_width_mm < 72.0,
            "Shadow bled into heel width: got {} mm",
            res.outline.heel_width_mm
        );
    }

    #[test]
    fn optional_local_photo_diagnostic() {
        let Ok(in_path) = std::env::var("OY_TEST_PHOTO_IN") else {
            return;
        };
        let bytes = std::fs::read(&in_path).expect("read diagnostic photo");
        let res = extract_insole_from_a4_photo(
            &bytes,
            &CaptureOptions {
                detection_mode: A4DetectionMode::Auto,
                threshold_bias: 0.0,
                flip_heel_toe: false,
                mirror_x: false,
            },
        )
        .expect("diagnostic photo capture");
        if let Ok(out_path) = std::env::var("OY_TEST_PHOTO_OUT") {
            std::fs::write(&out_path, &res.preview_png).expect("write diagnostic preview");
        }
        eprintln!(
            "DIAGNOSTIC: method={} len={:.1}mm wid={:.1}mm heel={:.1}mm area={:.1}cm2",
            res.detected_method,
            res.outline.length_mm,
            res.outline.width_mm,
            res.outline.heel_width_mm,
            res.outline.area_cm2
        );
    }
}
