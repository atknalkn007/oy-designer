//! Wavefront OBJ encoder (canonical millimeter coordinates with area-weighted smooth vertex normals).

use std::fmt::Write;

use crate::model::MeshData;

/// Encodes a `MeshData` triangle mesh as a UTF-8 Wavefront OBJ byte buffer suitable for CNC CAM tools.
pub fn encode_wavefront_obj(mesh: &MeshData) -> Vec<u8> {
    let v = &mesh.vertices_mm;
    let nv = v.len() / 3;
    let nt = mesh.indices.len() / 3;

    // Accumulate area-weighted smooth vertex normals.
    let mut normals = vec![0.0f32; nv * 3];
    for tri in mesh.indices.chunks_exact(3) {
        let ia = tri[0] as usize;
        let ib = tri[1] as usize;
        let ic = tri[2] as usize;
        let (a, b, c) = (ia * 3, ib * 3, ic * 3);

        let ux = v[b] - v[a];
        let uy = v[b + 1] - v[a + 1];
        let uz = v[b + 2] - v[a + 2];
        let vx = v[c] - v[a];
        let vy = v[c + 1] - v[a + 1];
        let vz = v[c + 2] - v[a + 2];

        let nx = uy * vz - uz * vy;
        let ny = uz * vx - ux * vz;
        let nz = ux * vy - uy * vx;

        for idx in [a, b, c] {
            normals[idx] += nx;
            normals[idx + 1] += ny;
            normals[idx + 2] += nz;
        }
    }

    for n in normals.chunks_exact_mut(3) {
        let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
        if len > 1e-12 {
            n[0] /= len;
            n[1] /= len;
            n[2] /= len;
        } else {
            n[0] = 0.0;
            n[1] = 0.0;
            n[2] = 1.0;
        }
    }

    let mut out = String::with_capacity(nv * 56 + nt * 28 + 128);
    let _ = writeln!(out, "# OY Designer Wavefront OBJ (units: mm, Z-up)");
    let _ = writeln!(out, "o oy_insole");

    for p in v.chunks_exact(3) {
        let _ = writeln!(out, "v {:.4} {:.4} {:.4}", p[0], p[1], p[2]);
    }
    for n in normals.chunks_exact(3) {
        let _ = writeln!(out, "vn {:.5} {:.5} {:.5}", n[0], n[1], n[2]);
    }
    for tri in mesh.indices.chunks_exact(3) {
        let a = tri[0] + 1;
        let b = tri[1] + 1;
        let c = tri[2] + 1;
        let _ = writeln!(out, "f {a}//{a} {b}//{b} {c}//{c}");
    }

    out.into_bytes()
}
