# OY Designer

Desktop orthotic insole CAD application (Windows / macOS) built as a self-contained Flutter FFI package (`packages/oy_designer`) with a thin standalone desktop host (`app/`), designed for future drop-in integration into an external Flutter application (e.g. OY Dashboard).

**Stack:** Flutter (UI, 3D viewport, clinical prescription workflow) + Rust FFI via `flutter_rust_bridge` 2.13.0 (A4 photo homography & contour extraction, plantar pressure calibration, 3D foot scan height-field projection, parametric CNC loft & SDF shaping, Gibson-Ashby graded gyroid lattice, Marching Cubes, binary STL/OBJ export).

**Pipeline:** A4 insole photo (1:1 outline) + plantar pressure map (`452 × 344 mm`, `64 × 32` mat or CSV) + optional dual L+R 3D foot scans (`STL/OBJ/PLY`) → independent Left & Right clinical orthotic shaping → CNC solid mesh or 3D-printable graded lattice STL/OBJ export.

---

## For AI Coding Agents & Collaborators

Before exploring or editing code, read [`ARCHITECTURE.md`](ARCHITECTURE.md).
Both [`AGENTS.md`](AGENTS.md) (Antigravity / Codex / Cursor) and [`CLAUDE.md`](CLAUDE.md) (Claude Code) inline `ARCHITECTURE.md` automatically into every new chat session.

Key non-negotiable rules:
1. **Drop-in package boundary:** `packages/oy_designer` must compile and run standalone without `app/` (no `dart:io` file pickers inside the package; host injects callbacks).
2. **Compute in Rust, UI in Dart:** Heavy geometry, image rectification, SDF, lattice, Marching Cubes, and STL/OBJ I/O live in `packages/oy_designer/rust/src/`.
3. **One-way feature dependencies:** No circular imports between feature folders.
4. **Canonical units:** All spatial coordinates are millimeters (`mm`, Z-up, heel at `Y = 0`, bottom plate at `Z = 0`); pressures are kilopascals (`kPa`).
5. **Generated bridge is read-only:** Never hand-edit `packages/oy_designer/lib/bridge/` or `packages/oy_designer/rust/src/frb_generated.rs`. Only change `rust/src/api/` or `rust/src/model/` and re-run bridge codegen.
6. **Clean licensing boundary:** Keep `reference/` out of shipping assets (ignored in `.gitignore`).

---

## Prerequisites

Install the following before running locally:

- **Flutter SDK** (Dart SDK `^3.12.2`, Windows or macOS desktop enabled)
- **Rust toolchain** (`stable`, via [rustup](https://rustup.rs/))
- **Platform C/C++ build tools:**
  - **Windows:** Visual Studio 2022 (or Build Tools) with *"Desktop development with C++"* workload
  - **macOS:** Xcode + Command Line Tools (`xcode-select --install`) and CocoaPods
- **Optional — Bridge Codegen** (only required when you modify Rust FFI signatures in `rust/src/api/` or `rust/src/model/`):
  ```bash
  cargo install flutter_rust_bridge_codegen --version 2.13.0
  ```

---

## Quick Start

```bash
# 1. Install Dart/Flutter dependencies
cd packages/oy_designer && flutter pub get
cd ../../app && flutter pub get

# 2. Run the standalone desktop app (first build compiles the Rust crate via Cargokit)
flutter run -d windows   # or: flutter run -d macos
```

> **Note:** Hot reload (`r`) updates Dart UI changes immediately. Whenever you edit Rust files under `packages/oy_designer/rust/`, stop the app and re-run `flutter run -d windows` (or `macos`) so the native library rebuilds.

---

## Testing & Verification

Run all three checks before opening a PR or pushing to `main`:

```bash
# 1. Rust unit tests (geometry, A4 capture, 452x344 pressure calibration, 3D scan, lattice)
cargo test --manifest-path packages/oy_designer/rust/Cargo.toml

# 2. Flutter static analysis (package + standalone host app)
flutter analyze packages/oy_designer app

# 3. Flutter / Dart unit tests
cd packages/oy_designer && flutter test
```

---

## Regenerating the Rust ↔ Dart FFI Bridge

Only needed when adding/editing exported functions or structs in `packages/oy_designer/rust/src/api/` or `packages/oy_designer/rust/src/model/`:

```bash
cd packages/oy_designer
flutter_rust_bridge_codegen generate
```

---

## Repository Map

```text
OY Designer/
  ARCHITECTURE.md               # Architectural laws & feature ownership map
  AGENTS.md / CLAUDE.md         # Auto-loaded agent instructions
  README.md                     # Setup & developer workflow (this file)
  app/                          # Thin standalone Windows/macOS host runner
    lib/main.dart               # Window setup, native file dialogs, local persistence
  packages/oy_designer/         # Embeddable Flutter FFI package
    lib/
      oy_designer.dart          # Sole public package entrypoint
      model/                    # Pure Dart immutable models, templates, materials, OyPrescriptionInput
      bridge/                   # Generated flutter_rust_bridge bindings (read-only)
      capture/                  # A4 photo capture -> 1:1 insole contour (mm)
      pressure/                 # Plantar pressure import (452x344 64x32 JSON, CSV, PNG)
      scan/                     # Dual L+R 3D foot scan import (STL/OBJ/PLY)
      orthotic/                 # Clinical L+R shaping panel & parameters
      lattice/                  # Graded gyroid/TPMS lattice controls
      geometry/                 # Async Rust FFI orchestration & export
      viewport/                 # GPU-batched 3D viewport (Single & L+R Pair, overlays, spline edit)
      editor/                   # Top-level OyDesignerScreen & dialogs
      ui/                       # Shared clinical light theme, sliders, alignment controls
    rust/src/                   # Native compute crate mirroring Dart features
```

---

## Embedding in Another Flutter App

Import only the package entrypoint:

```dart
import 'package:oy_designer/oy_designer.dart';
```

Mount `OyDesignerScreen` and optionally bind external L+R clinical parameters via `initialPrescription` / `onPrescriptionChanged` (`OyPrescriptionInput`) plus host file picker/save callbacks.

---

## Collaboration Tips

- Work on short-lived feature branches (`git checkout -b feat/my-feature`) and merge via Pull Request.
- If a branch modifies Rust FFI signatures, run `flutter_rust_bridge_codegen generate` and commit the regenerated `lib/bridge/` + `rust/src/frb_generated.rs` in the same commit.
- Never commit `reference/` datasets, `build/`, or `rust/target/`.
