use crate::model::PressureImportResult;
use crate::pressure;

/// Imports a clinical plantar pressure recording (dual-foot JSON mat, CSV matrix, or grayscale image).
pub fn import_pressure_recording(
    file_bytes: Vec<u8>,
    file_name: String,
    fallback_mass_kg: f32,
) -> Result<PressureImportResult, String> {
    pressure::import_pressure_file(&file_bytes, &file_name, fallback_mass_kg)
}
