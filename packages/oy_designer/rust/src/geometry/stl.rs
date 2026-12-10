//! Binary STL encoder (canonical millimeter coordinates, unit outward face normals).

use crate::model::MeshData;

/// Encodes a `MeshData` triangle mesh as a standard little-endian binary STL byte buffer.
pub fn encode_binary_stl(mesh: &MeshData) -> Vec<u8> {
    let tri_count = mesh.indices.len() / 3;
    let mut buf = Vec::with_capacity(84 + 50 * tri_count);

    // 80-byte ASCII header
    let mut header = [0u8; 80];
    let tag = b"OY Designer Binary STL (units: mm)";
    header[..tag.len()].copy_from_slice(tag);
    buf.extend_from_slice(&header);

    // 4-byte triangle count
    buf.extend_from_slice(&(tri_count as u32).to_le_bytes());

    let v = &mesh.vertices_mm;
    for tri in mesh.indices.chunks_exact(3) {
        let a = (tri[0] as usize) * 3;
        let b = (tri[1] as usize) * 3;
        let c = (tri[2] as usize) * 3;

        let (ax, ay, az) = (v[a], v[a + 1], v[a + 2]);
        let (bx, by, bz) = (v[b], v[b + 1], v[b + 2]);
        let (cx, cy, cz) = (v[c], v[c + 1], v[c + 2]);

        let ux = bx - ax;
        let uy = by - ay;
        let uz = bz - az;
        let vx = cx - ax;
        let vy = cy - ay;
        let vz = cz - az;

        let mut nx = uy * vz - uz * vy;
        let mut ny = uz * vx - ux * vz;
        let mut nz = ux * vy - uy * vx;
        let len = (nx * nx + ny * ny + nz * nz).sqrt();
        if len > 1e-12 {
            nx /= len;
            ny /= len;
            nz /= len;
        } else {
            nx = 0.0;
            ny = 0.0;
            nz = 1.0;
        }

        for val in [nx, ny, nz, ax, ay, az, bx, by, bz, cx, cy, cz] {
            buf.extend_from_slice(&val.to_le_bytes());
        }
        buf.extend_from_slice(&0u16.to_le_bytes());
    }

    buf
}
