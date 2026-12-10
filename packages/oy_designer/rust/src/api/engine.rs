use crate::geometry;
use crate::model::{DesignBuildResult, DesignParams, EngineInfo, ExportFormat};

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[flutter_rust_bridge::frb(sync)]
pub fn get_engine_info() -> EngineInfo {
    geometry::engine_info()
}

/// Builds interactive 3D preview + clinical metrics + 2D design maps.
/// `preview_vox_mm` overrides voxel spacing for fast interactive updates when provided.
pub fn build_design(params: DesignParams, preview_vox_mm: Option<f32>) -> DesignBuildResult {
    geometry::build_insole_design(&params, preview_vox_mm)
}

/// Builds the full-resolution watertight mesh at `params.voxel_size_mm` and encodes it as STL or OBJ.
pub fn export_mesh_bytes(params: DesignParams, format: ExportFormat) -> Vec<u8> {
    geometry::export_insole_mesh(&params, format)
}
