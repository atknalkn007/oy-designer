use crate::capture;
use crate::model::{A4CaptureResult, CaptureOptions};

/// Rectifies an A4 insole photo and extracts its 1:1 millimeter outline + annotated preview PNG.
pub fn extract_insole_from_a4(
    image_bytes: Vec<u8>,
    options: CaptureOptions,
) -> Result<A4CaptureResult, String> {
    capture::extract_insole_from_a4_photo(&image_bytes, &options)
}

/// Generates a 150-DPI printable A4 calibration sheet PNG (210 x 297 mm with 4 corner markers).
pub fn generate_calibration_sheet_png() -> Result<Vec<u8>, String> {
    capture::generate_a4_calibration_sheet_png()
}

/// Generates a synthetic perspective-tilted A4 photo for testing the capture pipeline end-to-end.
pub fn generate_sample_a4_photo_png() -> Result<Vec<u8>, String> {
    capture::generate_sample_insole_photo_png()
}
