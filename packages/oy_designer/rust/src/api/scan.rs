use crate::model::ScanImportResult;
use crate::scan;

/// Imports a 3D foot scan (Binary/ASCII STL, Wavefront OBJ, or PLY) and projects its plantar height-field.
pub fn import_foot_scan_mesh(
    file_bytes: Vec<u8>,
    file_name: String,
) -> Result<ScanImportResult, String> {
    scan::import_foot_scan(&file_bytes, &file_name)
}
