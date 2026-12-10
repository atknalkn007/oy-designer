import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../capture/capture_panel.dart';
import '../capture/capture_service.dart';
import '../geometry/geometry_engine.dart';
import '../lattice/lattice_panel.dart';
import '../model/design_models.dart';
import '../model/design_project.dart';
import '../model/insole_outline_spline.dart';
import '../model/insole_templates.dart';
import '../model/material_library.dart';
import '../model/prescription_input.dart';
import '../orthotic/orthotic_panel.dart';
import '../pressure/pressure_panel.dart';
import '../pressure/pressure_service.dart';
import '../scan/scan_panel.dart';
import '../scan/scan_service.dart';
import '../ui/oy_theme.dart';
import '../viewport/mesh_viewport.dart';
import '../viewport/reference_viewports.dart';
import 'material_library_dialog.dart';
import 'save_design_dialog.dart';
import 'template_library_view.dart';

/// Host callback that persists exported file bytes (STL, OBJ, or calibration PNG) and returns a saved path.
typedef FileExportHandler = Future<String?> Function(
  String suggestedFileName,
  Uint8List bytes,
);

/// Host callback that opens an image picker and returns raw image bytes (PNG/JPG/BMP/WEBP).
typedef ImagePickHandler = Future<Uint8List?> Function();

/// Host callback that opens a file picker and returns filename + raw bytes (for pressure/scan/design import).
typedef FilePickHandler = Future<PickedFileData?> Function();

/// Host callback notified whenever the user adds, removes, or resets materials in the Material Library.
typedef MaterialListChangedHandler = Future<void> Function(
  List<MaterialSpec> materials,
);

/// Host callback notified whenever the user saves or deletes a design in the Saved Designs library.
typedef DesignListChangedHandler = Future<void> Function(
  List<SavedDesignProject> designs,
);

/// Host callback notified whenever the specialist modifies any L/R clinical prescription parameter.
typedef PrescriptionChangedHandler = void Function(
  OyPrescriptionInput prescription,
);

/// Top-level orthotic designer screen combining OY Dashboard dual L+R clinical
/// prescription editing, drop-in external prescription binding, starter templates,
/// saved design projects, editable Material Library (CNC EVA & 3D Print TPU),
/// A4 capture, plantar pressure import, optional 3D foot scan blending,
/// graded lattice controls, side-by-side L+R GPU 3D viewport, and STL/OBJ export.
class OyDesignerScreen extends StatefulWidget {
  const OyDesignerScreen({
    super.key,
    this.initialPrescription,
    this.onPrescriptionChanged,
    this.onExportMesh,
    this.onPickA4Image,
    this.onSaveCalibrationSheet,
    this.onPickPressureFile,
    this.onPickScanFile,
    this.onSaveDesignFile,
    this.onOpenDesignFile,
    this.initialMaterials,
    this.onMaterialsChanged,
    this.initialSavedDesigns,
    this.onSavedDesignsChanged,
    this.initialTemplateId,
    this.startInTemplateLibrary = false,
  });

  /// Optional external L+R clinical prescription supplied by a host app (e.g. OY Dashboard).
  /// Manual editing remains fully enabled; live updates are reported via [onPrescriptionChanged].
  final OyPrescriptionInput? initialPrescription;
  final PrescriptionChangedHandler? onPrescriptionChanged;

  final FileExportHandler? onExportMesh;
  final ImagePickHandler? onPickA4Image;
  final FileExportHandler? onSaveCalibrationSheet;
  final FilePickHandler? onPickPressureFile;
  final FilePickHandler? onPickScanFile;
  final FileExportHandler? onSaveDesignFile;
  final FilePickHandler? onOpenDesignFile;
  final List<MaterialSpec>? initialMaterials;
  final MaterialListChangedHandler? onMaterialsChanged;
  final List<SavedDesignProject>? initialSavedDesigns;
  final DesignListChangedHandler? onSavedDesignsChanged;
  final String? initialTemplateId;
  final bool startInTemplateLibrary;

  @override
  State<OyDesignerScreen> createState() => _OyDesignerScreenState();
}

class _OyDesignerScreenState extends State<OyDesignerScreen> {
  final GeometryEngine _engine = GeometryEngine();
  final CaptureService _capture = CaptureService();
  final PressureService _pressure = PressureService();
  final ScanService _scan = ScanService();

  PatientProfile _patient = const PatientProfile();
  OyPrescriptionInput _prescription = const OyPrescriptionInput();
  OrthoticParams _leftOrthotic = const OrthoticParams(footSide: FootSide.left);
  OrthoticParams _rightOrthotic = const OrthoticParams(footSide: FootSide.right);
  LatticeParams _lattice = const LatticeParams();

  ViewportFootView _footView = ViewportFootView.pair;
  FootSide _focusedSide = FootSide.right;
  ExportFormat _exportFormat = ExportFormat.binaryStl;

  bool _showPressureOverlay = false;
  bool _showScanOverlay = false;
  double _scanOpacity = 0.68;
  bool _showRefInsoleOverlay = false;
  bool _showReferenceColumn = false;
  bool _editOutlineMode = false;
  List<OutlinePoint2D>? _outlineHandles;
  bool _showMediaInputs = false;

  InsoleTemplate? _activeTemplate;
  late bool _showTemplateLibrary;
  bool _hasEnteredEditor = false;

  late List<MaterialSpec> _materials;
  late String _selectedMaterialId;
  late List<SavedDesignProject> _savedDesigns;
  String? _activeDesignName;
  String _activeDesignNotes = '';

  A4CaptureOptions _captureOptions = const A4CaptureOptions();
  Uint8List? _rawA4PhotoBytes;
  A4CaptureOutput? _rawCaptureResult;
  A4CaptureOutput? _captureResult;
  ui.Image? _refInsoleUiImage;
  InsoleOutlineMeasurements? _refInsoleMeasurements;
  bool _capturing = false;
  String? _captureStatus;

  bool _importingPressure = false;
  String? _pressureStatus;

  ScanImportOutput? _leftScanResult;
  ScanImportOutput? _rightScanResult;
  bool _importingScan = false;
  String? _scanStatus;

  EngineStatus? _status;
  DesignBuildOutput? _leftOutput;
  DesignBuildOutput? _rightOutput;
  DesignMesh? _leftRefShell;
  DesignMesh? _rightRefShell;
  bool _showingFastShellPreview = false;
  String? _error;
  String? _exportMessage;

  bool _building = false;
  bool _dirtyLeft = true;
  bool _dirtyRight = true;
  bool _pendingRebuild = false;
  bool _pendingFastShell = false;
  bool _exporting = false;
  double _lastBuildMs = 0;

  Timer? _debounce;
  Timer? _latticeRefineTimer;
  Timer? _captureDebounce;

  OrthoticParams get _activeOrthotic =>
      _focusedSide == FootSide.left ? _leftOrthotic : _rightOrthotic;

  DesignBuildOutput? get _activeOutput =>
      _focusedSide == FootSide.left ? _leftOutput : _rightOutput;

  DesignMesh? get _activeRefShell =>
      _focusedSide == FootSide.left ? _leftRefShell : _rightRefShell;

  ScanImportOutput? get _activeScanResult =>
      _focusedSide == FootSide.left ? _leftScanResult : _rightScanResult;

  BuildMode get _buildMode => _rightOrthotic.buildMode;

  MaterialSpec get _activeMaterial => resolveMaterialForMode(
        _materials,
        _buildMode,
        preferredId: _selectedMaterialId,
      );

  @override
  void initState() {
    super.initState();
    _materials = (widget.initialMaterials != null &&
            widget.initialMaterials!.isNotEmpty)
        ? List<MaterialSpec>.of(widget.initialMaterials!)
        : List<MaterialSpec>.of(kDefaultMaterials);
    _savedDesigns = widget.initialSavedDesigns != null
        ? List<SavedDesignProject>.of(widget.initialSavedDesigns!)
        : <SavedDesignProject>[];
    _selectedMaterialId = resolveMaterialForMode(_materials, _buildMode).id;

    if (widget.initialTemplateId != null) {
      for (final t in kInsoleTemplates) {
        if (t.id == widget.initialTemplateId) {
          _applyTemplateInPlace(t);
          break;
        }
      }
      _showTemplateLibrary = false;
      _hasEnteredEditor = true;
    } else {
      _showTemplateLibrary = widget.startInTemplateLibrary;
      _hasEnteredEditor = !_showTemplateLibrary;
    }

    if (widget.initialPrescription != null) {
      _applyPrescriptionInPlace(
        widget.initialPrescription!,
        syncMaterial: true,
      );
      _showTemplateLibrary = false;
      _hasEnteredEditor = true;
    } else {
      _prescription = _syncPrescriptionFromOrthotics();
    }

    _loadInitial();
  }

  @override
  void didUpdateWidget(covariant OyDesignerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialPrescription != null &&
        widget.initialPrescription != oldWidget.initialPrescription) {
      setState(() {
        _applyPrescriptionInPlace(
          widget.initialPrescription!,
          syncMaterial: true,
        );
      });
      _scheduleRebuild(left: true, right: true);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _latticeRefineTimer?.cancel();
    _captureDebounce?.cancel();
    _refInsoleUiImage?.dispose();
    super.dispose();
  }

  Future<ui.Image?> _decodeUiImage(Uint8List pngBytes) async {
    if (pngBytes.isEmpty) return null;
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(pngBytes, (img) {
      if (!completer.isCompleted) completer.complete(img);
    });
    return completer.future;
  }

  OyPrescriptionInput _syncPrescriptionFromOrthotics() {
    final heel = _rightOrthotic.heelCupDepthMm;
    return _prescription.copyWith(
      buildMode: _buildMode,
      materialId: _selectedMaterialId,
      useStandardHeelCup: (heel - 5.0).abs() < 0.05,
      heelCupHeightMm: heel,
      left: FootPrescription.fromOrthotic(_leftOrthotic),
      right: FootPrescription.fromOrthotic(_rightOrthotic),
      footLengthMm: _rightOrthotic.footLengthMm,
      footWidthMm: _rightOrthotic.footWidthMm,
      bodyMassKg: _patient.bodyMassKg,
    );
  }

  void _applyTemplateInPlace(InsoleTemplate t) {
    _activeTemplate = t;
    _leftOrthotic = t.applyToOrthotic(_leftOrthotic).copyWith(
          footSide: FootSide.left,
        );
    _rightOrthotic = t.applyToOrthotic(_rightOrthotic).copyWith(
          footSide: FootSide.right,
        );
    _lattice = t.applyToLattice(_lattice);
    _patient = t.applyToPatient(_patient);
    _selectedMaterialId = resolveMaterialForMode(
      _materials,
      _rightOrthotic.buildMode,
      preferredId: t.defaultMaterialId ?? _selectedMaterialId,
    ).id;
    _prescription = _syncPrescriptionFromOrthotics();
  }

  void _applyPrescriptionInPlace(
    OyPrescriptionInput next, {
    required bool syncMaterial,
  }) {
    final prevPref = _prescription.materialPreference;
    _prescription = next;

    final targetMode = next.buildMode ?? _buildMode;
    final len = next.footLengthMm?.clamp(200.0, 310.0);
    final wid = next.footWidthMm?.clamp(70.0, 115.0);

    _leftOrthotic = next.left
        .applyToOrthotic(
          _leftOrthotic.copyWith(
            buildMode: targetMode,
            footLengthMm: len ?? _leftOrthotic.footLengthMm,
            footWidthMm: wid ?? _leftOrthotic.footWidthMm,
          ),
          heelCupDepthMm: next.effectiveHeelCupMm,
          noPosting: next.noPostingObserved,
          noFlange: next.noFlangeObserved,
        )
        .copyWith(footSide: FootSide.left);

    _rightOrthotic = next.right
        .applyToOrthotic(
          _rightOrthotic.copyWith(
            buildMode: targetMode,
            footLengthMm: len ?? _rightOrthotic.footLengthMm,
            footWidthMm: wid ?? _rightOrthotic.footWidthMm,
          ),
          heelCupDepthMm: next.effectiveHeelCupMm,
          noPosting: next.noPostingObserved,
          noFlange: next.noFlangeObserved,
        )
        .copyWith(footSide: FootSide.right);

    if (next.bodyMassKg != null) {
      _patient = _patient.copyWith(
        bodyMassKg: next.bodyMassKg!.clamp(40.0, 135.0),
      );
    }

    if (syncMaterial || prevPref != next.materialPreference) {
      final preferredId = next.suggestedMaterialIdForMode(targetMode);
      final resolved = resolveMaterialForMode(
        _materials,
        targetMode,
        preferredId: preferredId,
      );
      _selectedMaterialId = resolved.id;
      _lattice = _lattice.copyWith(
        goal: next.suggestedLatticeGoal,
        material: resolved.toNearestLatticeEnum(),
      );
    }
  }

  Future<void> _loadInitial() async {
    try {
      await GeometryEngine.ensureInitialized();
      if (!mounted) return;
      setState(() => _status = _engine.status());
      if (!_showTemplateLibrary) {
        _dirtyLeft = true;
        _dirtyRight = true;
        await _rebuild();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Engine init failed: $e');
    }
  }

  void _handlePrescriptionChanged(OyPrescriptionInput next) {
    final prev = _prescription;
    final sharedChanged = prev.materialPreference != next.materialPreference ||
        prev.buildMode != next.buildMode ||
        prev.useStandardHeelCup != next.useStandardHeelCup ||
        (prev.effectiveHeelCupMm - next.effectiveHeelCupMm).abs() > 1e-4 ||
        prev.noPostingObserved != next.noPostingObserved ||
        prev.noFlangeObserved != next.noFlangeObserved ||
        prev.footLengthMm != next.footLengthMm ||
        prev.footWidthMm != next.footWidthMm;

    final leftChanged = sharedChanged || !_footRxEqual(prev.left, next.left);
    final rightChanged = sharedChanged || !_footRxEqual(prev.right, next.right);

    setState(() {
      _applyPrescriptionInPlace(
        next,
        syncMaterial: prev.materialPreference != next.materialPreference,
      );
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: leftChanged, right: rightChanged);
  }

  static bool _footRxEqual(FootPrescription a, FootPrescription b) {
    return a.medialArchMm == b.medialArchMm &&
        a.lateralArchMm == b.lateralArchMm &&
        a.pronationValgusDeg == b.pronationValgusDeg &&
        a.supinationVarusDeg == b.supinationVarusDeg &&
        a.medialFlangeMm == b.medialFlangeMm &&
        a.lateralFlangeMm == b.lateralFlangeMm &&
        a.metatarsalPadMm == b.metatarsalPadMm &&
        a.heelPadMm == b.heelPadMm &&
        a.heelReliefDepthMm == b.heelReliefDepthMm &&
        a.archUndersideReliefMm == b.archUndersideReliefMm &&
        a.forefootPostingDeg == b.forefootPostingDeg;
  }

  void _handleSharedGeometryChanged(OrthoticParams nextShared) {
    final modeChanged = nextShared.buildMode != _buildMode;
    final geomChanged = nextShared.insoleShape != _rightOrthotic.insoleShape ||
        nextShared.footLengthMm != _rightOrthotic.footLengthMm ||
        nextShared.footWidthMm != _rightOrthotic.footWidthMm;

    setState(() {
      _leftOrthotic = _leftOrthotic.copyWith(
        buildMode: nextShared.buildMode,
        insoleShape: nextShared.insoleShape,
        footLengthMm: nextShared.footLengthMm,
        footWidthMm: nextShared.footWidthMm,
        baseThicknessMm: nextShared.baseThicknessMm,
        forefootThicknessMm: nextShared.forefootThicknessMm,
        archApexRatio: nextShared.archApexRatio,
        archUndersideReliefMm: nextShared.archUndersideReliefMm,
        heelReliefDepthMm: nextShared.heelReliefDepthMm,
        forefootPostingDeg: nextShared.forefootPostingDeg,
      );
      _rightOrthotic = _rightOrthotic.copyWith(
        buildMode: nextShared.buildMode,
        insoleShape: nextShared.insoleShape,
        footLengthMm: nextShared.footLengthMm,
        footWidthMm: nextShared.footWidthMm,
        baseThicknessMm: nextShared.baseThicknessMm,
        forefootThicknessMm: nextShared.forefootThicknessMm,
        archApexRatio: nextShared.archApexRatio,
        archUndersideReliefMm: nextShared.archUndersideReliefMm,
        heelReliefDepthMm: nextShared.heelReliefDepthMm,
        forefootPostingDeg: nextShared.forefootPostingDeg,
      );
      if (geomChanged) {
        _outlineHandles = _editOutlineMode
            ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
            : null;
      }
      if (modeChanged) {
        final resolved = resolveMaterialForMode(
          _materials,
          nextShared.buildMode,
          preferredId: _prescription.suggestedMaterialIdForMode(
            nextShared.buildMode,
          ),
        );
        _selectedMaterialId = resolved.id;
        _lattice = _lattice.copyWith(
          material: resolved.toNearestLatticeEnum(),
        );
      }
      _prescription = _syncPrescriptionFromOrthotics();
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: true, right: true);
  }

  void _handleSelectTemplate(InsoleTemplate template) {
    setState(() {
      _activeDesignName = null;
      _activeDesignNotes = '';
      _applyTemplateInPlace(template);
      _showTemplateLibrary = false;
      _hasEnteredEditor = true;
      _leftRefShell = null;
      _rightRefShell = null;
      if (_activeOrthotic.customOutline == null) {
        _outlineHandles = _editOutlineMode
            ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
            : null;
      }
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _dirtyLeft = true;
    _dirtyRight = true;
    unawaited(_rebuild());
  }

  void _handleDismissTemplateLibrary() {
    setState(() {
      _showTemplateLibrary = false;
      _hasEnteredEditor = true;
      if (_activeOrthotic.customOutline == null) {
        _outlineHandles = _editOutlineMode
            ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
            : null;
      }
    });
    if (_leftOutput == null || _rightOutput == null) {
      _dirtyLeft = true;
      _dirtyRight = true;
      unawaited(_rebuild());
    }
  }

  void _handleResetActiveTemplate() {
    final tpl = _activeTemplate;
    if (tpl == null) return;
    setState(() {
      _applyTemplateInPlace(tpl);
      if (_activeOrthotic.customOutline == null) {
        _outlineHandles = _editOutlineMode
            ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
            : null;
      }
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: true, right: true);
  }

  Future<void> _handleManageMaterials() async {
    final res = await showDialog<MaterialLibraryDialogResult>(
      context: context,
      builder: (_) => MaterialLibraryDialog(
        initialMaterials: _materials,
        selectedMaterialId: _activeMaterial.id,
        activeBuildMode: _buildMode,
      ),
    );
    if (res == null || !mounted) return;
    setState(() {
      _materials = res.materials;
      _selectedMaterialId = res.selectedMaterialId;
      final picked = _materials.firstWhere(
        (m) => m.id == res.selectedMaterialId,
        orElse: () => _activeMaterial,
      );
      if (!picked.supports(_buildMode)) {
        final nextMode = picked.process == MaterialProcess.cncSolid
            ? BuildMode.cncSolid
            : BuildMode.gradedLattice;
        _leftOrthotic = _leftOrthotic.copyWith(buildMode: nextMode);
        _rightOrthotic = _rightOrthotic.copyWith(buildMode: nextMode);
      }
      _lattice =
          _lattice.copyWith(material: _activeMaterial.toNearestLatticeEnum());
      _prescription = _syncPrescriptionFromOrthotics();
    });
    unawaited(widget.onMaterialsChanged?.call(_materials));
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: true, right: true);
  }

  Future<void> _handleSaveDesign() async {
    final defaultName = _activeDesignName ??
        _prescription.patientLabel ??
        '${_activeTemplate?.name ?? 'Custom Insole'} (L+R · ${_activeMaterial.name})';
    final res = await showDialog<SaveDesignDialogResult>(
      context: context,
      builder: (_) => SaveDesignDialog(
        initialName: defaultName,
        initialNotes: _activeDesignNotes,
        canSaveToFile: widget.onSaveDesignFile != null,
      ),
    );
    if (res == null || !mounted) return;

    final project = SavedDesignProject(
      id: 'design_${DateTime.now().microsecondsSinceEpoch}',
      name: res.name,
      notes: res.notes,
      savedAtIso: DateTime.now().toIso8601String(),
      baseTemplateId: _activeTemplate?.id,
      orthotic: _rightOrthotic,
      leftOrthotic: _leftOrthotic,
      rightOrthotic: _rightOrthotic,
      lattice: _lattice,
      patient: _patient,
      material: _activeMaterial,
      scanGhostMesh: _activeScanResult?.ghostMesh,
    );

    if (res.target == SaveDesignTarget.libraryOnly ||
        res.target == SaveDesignTarget.libraryAndFile) {
      setState(() {
        _savedDesigns = [
          project,
          ..._savedDesigns.where((d) => d.name != project.name),
        ];
        _activeDesignName = project.name;
        _activeDesignNotes = project.notes;
        _exportMessage = 'Saved "${project.name}" to Design Library.';
      });
      unawaited(widget.onSavedDesignsChanged?.call(_savedDesigns));
    }

    if ((res.target == SaveDesignTarget.fileOnly ||
            res.target == SaveDesignTarget.libraryAndFile) &&
        widget.onSaveDesignFile != null) {
      final safeName = res.name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final suggested =
          '${safeName.isEmpty ? 'oy_design' : safeName}.oydesign.json';
      final savedPath =
          await widget.onSaveDesignFile!(suggested, project.toUtf8Bytes());
      if (!mounted) return;
      setState(() {
        _activeDesignName = project.name;
        _activeDesignNotes = project.notes;
        _exportMessage = savedPath == null
            ? 'Design file save cancelled.'
            : 'Saved design file: $savedPath';
      });
    }
  }

  void _applyLoadedProject(SavedDesignProject project, {String? sourceLabel}) {
    setState(() {
      if (!_materials.any((m) => m.id == project.material.id)) {
        _materials = [project.material, ..._materials];
        unawaited(widget.onMaterialsChanged?.call(_materials));
      }
      _selectedMaterialId = project.material.id;
      _leftOrthotic = (project.leftOrthotic ??
              (project.orthotic.footSide == FootSide.left
                  ? project.orthotic
                  : project.orthotic.mirroredOppositeFoot()))
          .copyWith(footSide: FootSide.left);
      _rightOrthotic = (project.rightOrthotic ??
              (project.orthotic.footSide == FootSide.right
                  ? project.orthotic
                  : project.orthotic.mirroredOppositeFoot()))
          .copyWith(footSide: FootSide.right);
      _lattice = project.lattice;
      _patient = project.patient;
      _prescription = _syncPrescriptionFromOrthotics();
      _activeDesignName = project.name;
      _activeDesignNotes = project.notes;
      _activeTemplate = project.baseTemplateId == null
          ? null
          : kInsoleTemplates.cast<InsoleTemplate?>().firstWhere(
                (t) => t?.id == project.baseTemplateId,
                orElse: () => null,
              );
      _captureResult = null;
      _rawCaptureResult = null;
      _rawA4PhotoBytes = null;
      _refInsoleUiImage?.dispose();
      _refInsoleUiImage = null;
      _refInsoleMeasurements = _rightOrthotic.customOutline?.measureKeyDimensions();
      _showRefInsoleOverlay = false;
      _leftScanResult = _leftOrthotic.scanHeightField == null
          ? null
          : ScanImportOutput(
              fileLabel: '${project.name} (L scan)',
              triangleCount: 0,
              detectedSide: FootSide.left,
              heightField: _leftOrthotic.scanHeightField!,
              ghostMesh: project.scanGhostMesh,
              previewPng: Uint8List(0),
            );
      _rightScanResult = _rightOrthotic.scanHeightField == null
          ? null
          : ScanImportOutput(
              fileLabel: '${project.name} (R scan)',
              triangleCount: 0,
              detectedSide: FootSide.right,
              heightField: _rightOrthotic.scanHeightField!,
              ghostMesh: project.scanGhostMesh,
              previewPng: Uint8List(0),
            );
      _showPressureOverlay = false;
      _showScanOverlay = false;
      _editOutlineMode = false;
      _outlineHandles = null;
      _leftRefShell = null;
      _rightRefShell = null;
      _showTemplateLibrary = false;
      _hasEnteredEditor = true;
      _exportMessage = sourceLabel ?? 'Loaded design "${project.name}".';
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _dirtyLeft = true;
    _dirtyRight = true;
    unawaited(_rebuild());
  }

  Future<void> _handleOpenDesignFile() async {
    if (widget.onOpenDesignFile == null) {
      setState(() {
        _exportMessage = 'Host app did not provide onOpenDesignFile.';
      });
      return;
    }
    final picked = await widget.onOpenDesignFile!();
    if (picked == null || picked.bytes.isEmpty || !mounted) return;
    try {
      final project = SavedDesignProject.fromUtf8Bytes(picked.bytes);
      _applyLoadedProject(
        project,
        sourceLabel: 'Opened "${project.name}" (${picked.fileName}).',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _exportMessage = 'Failed to open design file: $e');
    }
  }

  void _handleDeleteSavedDesign(SavedDesignProject project) {
    setState(() {
      _savedDesigns = _savedDesigns.where((d) => d.id != project.id).toList();
    });
    unawaited(widget.onSavedDesignsChanged?.call(_savedDesigns));
  }

  void _scheduleRebuild({
    bool left = true,
    bool right = true,
    bool latticeOnly = false,
  }) {
    if (left) _dirtyLeft = true;
    if (right) _dirtyRight = true;
    if (!_dirtyLeft && !_dirtyRight) return;

    _debounce?.cancel();
    _latticeRefineTimer?.cancel();

    // Two-stage progressive update in Graded Lattice mode:
    // 1) Instant (~15 ms) smooth outer shell while actively editing.
    // 2) Automatic crisp Graded Lattice preview 320 ms after interaction pauses.
    if (_buildMode == BuildMode.gradedLattice && !latticeOnly) {
      _debounce = Timer(
        const Duration(milliseconds: 45),
        () => _rebuild(fastShellForLattice: true),
      );
      _latticeRefineTimer = Timer(
        const Duration(milliseconds: 320),
        () {
          _dirtyLeft = _dirtyLeft || left;
          _dirtyRight = _dirtyRight || right;
          _rebuild(fastShellForLattice: false);
        },
      );
    } else {
      _debounce = Timer(
        const Duration(milliseconds: 80),
        () => _rebuild(fastShellForLattice: false),
      );
    }
  }

  Future<void> _rebuild({bool fastShellForLattice = false}) async {
    if (_building) {
      _pendingRebuild = true;
      _pendingFastShell = fastShellForLattice;
      return;
    }
    final buildLeft = _dirtyLeft || _leftOutput == null;
    final buildRight = _dirtyRight || _rightOutput == null;
    if (!buildLeft && !buildRight) return;

    _dirtyLeft = false;
    _dirtyRight = false;

    setState(() {
      _building = true;
      _error = null;
    });
    final sw = Stopwatch()..start();
    try {
      final isLatticeTarget = _buildMode == BuildMode.gradedLattice;
      final useFastShell = fastShellForLattice && isLatticeTarget;
      final previewVox =
          useFastShell ? 1.75 : (isLatticeTarget ? 1.10 : 1.40);

      Future<DesignBuildOutput> runOne(OrthoticParams o) {
        final effective =
            useFastShell ? o.copyWith(buildMode: BuildMode.cncSolid) : o;
        return _engine.buildDesign(
          orthotic: effective,
          lattice: _lattice,
          patient: _patient,
          material: _activeMaterial,
          previewVoxelMm: previewVox,
        );
      }

      DesignBuildOutput? newLeft;
      DesignBuildOutput? newRight;
      if (buildLeft) newLeft = await runOne(_leftOrthotic);
      if (buildRight) newRight = await runOne(_rightOrthotic);

      sw.stop();
      if (!mounted) return;
      setState(() {
        if (newLeft != null) {
          _leftOutput = newLeft;
          if (!isLatticeTarget || useFastShell) {
            _leftRefShell = newLeft.mesh;
          }
        }
        if (newRight != null) {
          _rightOutput = newRight;
          if (!isLatticeTarget || useFastShell) {
            _rightRefShell = newRight.mesh;
          }
        }
        _showingFastShellPreview = useFastShell;
        _lastBuildMs = sw.elapsedMicroseconds / 1000.0;
        _building = false;
      });

      // Ensure fast reference shells exist in Lattice mode for smooth reference panel orbits
      if (!useFastShell && isLatticeTarget) {
        if (_leftRefShell == null) {
          final shellOut = await _engine.buildDesign(
            orthotic: _leftOrthotic.copyWith(buildMode: BuildMode.cncSolid),
            lattice: _lattice,
            patient: _patient,
            material: _activeMaterial,
            previewVoxelMm: 1.80,
          );
          if (mounted) setState(() => _leftRefShell = shellOut.mesh);
        }
        if (_rightRefShell == null) {
          final shellOut = await _engine.buildDesign(
            orthotic: _rightOrthotic.copyWith(buildMode: BuildMode.cncSolid),
            lattice: _lattice,
            patient: _patient,
            material: _activeMaterial,
            previewVoxelMm: 1.80,
          );
          if (mounted) setState(() => _rightRefShell = shellOut.mesh);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Mesh build error: $e';
        _building = false;
      });
    }
    if (_pendingRebuild || _dirtyLeft || _dirtyRight) {
      final nextFast = _pendingFastShell;
      _pendingRebuild = false;
      _pendingFastShell = false;
      unawaited(_rebuild(fastShellForLattice: nextFast));
    }
  }

  void _handleFootViewChanged(ViewportFootView next) {
    setState(() {
      _footView = next;
      if (next == ViewportFootView.left) {
        _focusedSide = FootSide.left;
      } else if (next == ViewportFootView.right) {
        _focusedSide = FootSide.right;
      } else {
        _editOutlineMode = false;
      }
      if (_editOutlineMode) {
        _outlineHandles =
            InsoleOutlineSpline.extractControlHandles(_activeOrthotic);
      }
    });
  }

  Future<void> _handleImportA4Photo() async {
    if (widget.onPickA4Image == null) {
      setState(() {
        _captureStatus =
            'Host app did not provide onPickA4Image. Use Sample A4 to test.';
      });
      return;
    }
    final bytes = await widget.onPickA4Image!();
    if (bytes == null || bytes.isEmpty) return;
    _rawA4PhotoBytes = bytes;
    await _runA4Extraction();
  }

  Future<void> _handleTrySampleA4() async {
    setState(() {
      _capturing = true;
      _captureStatus = 'Generating tilted sample A4 photo...';
    });
    try {
      await GeometryEngine.ensureInitialized();
      final sampleBytes = await _capture.generateSampleA4PhotoPng();
      _rawA4PhotoBytes = sampleBytes;
      await _runA4Extraction();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _captureStatus = 'Sample A4 failed: $e';
      });
    }
  }

  Future<void> _runA4Extraction() async {
    final bytes = _rawA4PhotoBytes;
    if (bytes == null) return;
    setState(() {
      _capturing = true;
      _captureStatus = 'Rectifying A4 sheet & extracting 1:1 contour...';
    });
    try {
      await GeometryEngine.ensureInitialized();
      final res = await _capture.extractFromA4(
        imageBytes: bytes,
        options: _captureOptions,
      );
      final decodedRefImg = await _decodeUiImage(res.alignedInsolePng);
      if (!mounted) {
        decodedRefImg?.dispose();
        return;
      }
      final rightOutline = res.outline;
      final leftOutline = rightOutline.mirroredX();
      final dims = rightOutline.measureKeyDimensions();
      final len = rightOutline.lengthMm.clamp(200.0, 310.0);
      final wid = rightOutline.widthMm.clamp(70.0, 115.0);
      setState(() {
        _rawCaptureResult = res;
        _captureResult = res;
        _refInsoleUiImage?.dispose();
        _refInsoleUiImage = decodedRefImg;
        _refInsoleMeasurements = dims;
        _showRefInsoleOverlay = true;
        _capturing = false;
        _captureStatus = null;
        _rightOrthotic = _rightOrthotic.copyWith(
          customOutline: rightOutline,
          footLengthMm: len,
          footWidthMm: wid,
        );
        _leftOrthotic = _leftOrthotic.copyWith(
          customOutline: leftOutline,
          footLengthMm: len,
          footWidthMm: wid,
        );
        _outlineHandles = _editOutlineMode
            ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
            : null;
      });
      _scheduleRebuild(left: true, right: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _captureStatus = '$e';
      });
    }
  }

  void _handleCaptureOptionsChanged(A4CaptureOptions next) {
    setState(() => _captureOptions = next);
    if (_rawA4PhotoBytes != null) {
      _captureDebounce?.cancel();
      _captureDebounce =
          Timer(const Duration(milliseconds: 180), _runA4Extraction);
    }
  }

  void _handleEditRefDimension(String dimensionId, double targetMm) {
    final cur = _captureResult;
    if (cur == null) return;
    final editedOutline =
        cur.outline.withEditedDimension(dimensionId, targetMm);
    final dims = editedOutline.measureKeyDimensions();
    final updatedCapture = A4CaptureOutput(
      outline: editedOutline,
      detectedMethod: cur.detectedMethod,
      previewPng: cur.previewPng,
      alignedInsolePng: cur.alignedInsolePng,
      alignedXMinMm: dims.xMinMm - 1.0,
      alignedXMaxMm: dims.xMaxMm + 1.0,
    );
    final rightOutline = editedOutline;
    final leftOutline = rightOutline.mirroredX();
    setState(() {
      _captureResult = updatedCapture;
      _refInsoleMeasurements = dims;
      _rightOrthotic = _rightOrthotic.copyWith(
        customOutline: rightOutline,
        footLengthMm: rightOutline.lengthMm.clamp(200.0, 310.0),
        footWidthMm: rightOutline.widthMm.clamp(70.0, 115.0),
      );
      _leftOrthotic = _leftOrthotic.copyWith(
        customOutline: leftOutline,
        footLengthMm: leftOutline.lengthMm.clamp(200.0, 310.0),
        footWidthMm: leftOutline.widthMm.clamp(70.0, 115.0),
      );
      _outlineHandles = _editOutlineMode
          ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
          : null;
      _prescription = _syncPrescriptionFromOrthotics();
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: true, right: true);
  }

  void _handleResetRefCalibration() {
    final raw = _rawCaptureResult;
    if (raw == null) return;
    final rightOutline = raw.outline;
    final leftOutline = rightOutline.mirroredX();
    setState(() {
      _captureResult = raw;
      _refInsoleMeasurements = rightOutline.measureKeyDimensions();
      _rightOrthotic = _rightOrthotic.copyWith(
        customOutline: rightOutline,
        footLengthMm: rightOutline.lengthMm.clamp(200.0, 310.0),
        footWidthMm: rightOutline.widthMm.clamp(70.0, 115.0),
      );
      _leftOrthotic = _leftOrthotic.copyWith(
        customOutline: leftOutline,
        footLengthMm: leftOutline.lengthMm.clamp(200.0, 310.0),
        footWidthMm: leftOutline.widthMm.clamp(70.0, 115.0),
      );
      _outlineHandles = _editOutlineMode
          ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
          : null;
      _prescription = _syncPrescriptionFromOrthotics();
    });
    widget.onPrescriptionChanged?.call(_prescription);
    _scheduleRebuild(left: true, right: true);
  }

  bool get _isRefCalibrated {
    final raw = _rawCaptureResult;
    final cur = _captureResult;
    if (raw == null || cur == null) return false;
    return (raw.outline.lengthMm - cur.outline.lengthMm).abs() > 0.15 ||
        (raw.outline.widthMm - cur.outline.widthMm).abs() > 0.15 ||
        (raw.outline.heelWidthMm - cur.outline.heelWidthMm).abs() > 0.15 ||
        (raw.outline.areaCm2 - cur.outline.areaCm2).abs() > 0.5;
  }

  void _handleClearOutline() {
    setState(() {
      _rawA4PhotoBytes = null;
      _rawCaptureResult = null;
      _captureResult = null;
      _refInsoleUiImage?.dispose();
      _refInsoleUiImage = null;
      _refInsoleMeasurements = null;
      _showRefInsoleOverlay = false;
      _captureStatus = null;
      _leftOrthotic = _leftOrthotic.copyWith(clearCustomOutline: true);
      _rightOrthotic = _rightOrthotic.copyWith(clearCustomOutline: true);
      _outlineHandles = _editOutlineMode
          ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
          : null;
    });
    _scheduleRebuild(left: true, right: true);
  }

  void _handleToggleEditOutline() {
    setState(() {
      if (!_editOutlineMode) {
        if (_footView == ViewportFootView.pair) {
          _footView = _focusedSide == FootSide.left
              ? ViewportFootView.left
              : ViewportFootView.right;
        }
        _outlineHandles =
            InsoleOutlineSpline.extractControlHandles(_activeOrthotic);
        _editOutlineMode = true;
      } else {
        _editOutlineMode = false;
      }
    });
  }

  void _handleOutlineHandlesChanged(List<OutlinePoint2D> nextHandles) {
    final outline = InsoleOutlineSpline.buildOutlineFromHandles(nextHandles);
    final mirrored = outline.mirroredX();
    setState(() {
      _outlineHandles = nextHandles;
      if (_focusedSide == FootSide.left) {
        _leftOrthotic = _leftOrthotic.copyWith(customOutline: outline);
        _rightOrthotic = _rightOrthotic.copyWith(customOutline: mirrored);
      } else {
        _rightOrthotic = _rightOrthotic.copyWith(customOutline: outline);
        _leftOrthotic = _leftOrthotic.copyWith(customOutline: mirrored);
      }
    });
    _scheduleRebuild(left: true, right: true);
  }

  void _handleResetOutline() {
    setState(() {
      if (_captureResult != null) {
        final rightOutline = _focusedSide == FootSide.right
            ? _captureResult!.outline
            : _captureResult!.outline.mirroredX();
        _rightOrthotic = _rightOrthotic.copyWith(customOutline: rightOutline);
        _leftOrthotic =
            _leftOrthotic.copyWith(customOutline: rightOutline.mirroredX());
      } else {
        _leftOrthotic = _leftOrthotic.copyWith(clearCustomOutline: true);
        _rightOrthotic = _rightOrthotic.copyWith(clearCustomOutline: true);
      }
      _outlineHandles = _editOutlineMode
          ? InsoleOutlineSpline.extractControlHandles(_activeOrthotic)
          : null;
    });
    _scheduleRebuild(left: true, right: true);
  }

  double _heelCenterXFor(OrthoticParams o) {
    final custom = o.customOutline;
    if (custom == null) return 0.0;
    final dims = custom.measureKeyDimensions();
    if (dims.widths.isEmpty) return 0.0;
    final heel = dims.widths.last;
    return 0.5 * (heel.xLeftMm + heel.xRightMm);
  }

  void _handleAutoAlignPressure({FootSide? side}) {
    final imp = _patient.importedPressure;
    if (imp == null) return;
    var nextPatient = _patient;
    bool changedLeft = false;
    bool changedRight = false;

    if (side == null || side == FootSide.right) {
      final rMap = imp.mapForSide(FootSide.right);
      if (rMap != null) {
        final aligned = LayerAlignment2D.autoAlignPressureToHeel(
          rMap,
          insoleLengthMm: _displayInsoleLength(_rightOrthotic),
          current: _patient.pressureAlignmentForSide(FootSide.right),
          targetHeelCenterXMm: _heelCenterXFor(_rightOrthotic),
        );
        nextPatient =
            nextPatient.withPressureAlignmentForSide(FootSide.right, aligned);
        changedRight = true;
      }
    }
    if (side == null || side == FootSide.left) {
      final lMap = imp.mapForSide(FootSide.left);
      if (lMap != null) {
        final aligned = LayerAlignment2D.autoAlignPressureToHeel(
          lMap,
          insoleLengthMm: _displayInsoleLength(_leftOrthotic),
          current: _patient.pressureAlignmentForSide(FootSide.left),
          targetHeelCenterXMm: _heelCenterXFor(_leftOrthotic),
        );
        nextPatient =
            nextPatient.withPressureAlignmentForSide(FootSide.left, aligned);
        changedLeft = true;
      }
    }

    if (!changedLeft && !changedRight) return;
    setState(() => _patient = nextPatient);
    _scheduleRebuild(left: changedLeft, right: changedRight);
  }

  void _handleAutoAlignScan({FootSide? side}) {
    bool changedLeft = false;
    bool changedRight = false;

    setState(() {
      if ((side == null || side == FootSide.left) &&
          _leftOrthotic.scanHeightField != null) {
        final aligned = LayerAlignment2D.autoAlignScanToHeel(
          _leftOrthotic.scanHeightField!,
          current: _leftOrthotic.scanAlignment,
          targetHeelCenterXMm: _heelCenterXFor(_leftOrthotic),
        );
        _leftOrthotic = _leftOrthotic.copyWith(scanAlignment: aligned);
        changedLeft = true;
      }
      if ((side == null || side == FootSide.right) &&
          _rightOrthotic.scanHeightField != null) {
        final aligned = LayerAlignment2D.autoAlignScanToHeel(
          _rightOrthotic.scanHeightField!,
          current: _rightOrthotic.scanAlignment,
          targetHeelCenterXMm: _heelCenterXFor(_rightOrthotic),
        );
        _rightOrthotic = _rightOrthotic.copyWith(scanAlignment: aligned);
        changedRight = true;
      }
    });
    if (changedLeft || changedRight) {
      _scheduleRebuild(left: changedLeft, right: changedRight);
    }
  }

  Future<void> _handleImportPressure() async {
    if (widget.onPickPressureFile == null) {
      setState(() {
        _pressureStatus = 'Host app did not provide onPickPressureFile.';
      });
      return;
    }
    final picked = await widget.onPickPressureFile!();
    if (picked == null || picked.bytes.isEmpty) return;
    setState(() {
      _importingPressure = true;
      _pressureStatus = 'Parsing ${picked.fileName}...';
    });
    try {
      await GeometryEngine.ensureInitialized();
      final res = await _pressure.importRecording(
        fileBytes: picked.bytes,
        fileName: picked.fileName,
        fallbackMassKg: _patient.bodyMassKg,
      );
      if (!mounted) return;
      final rightMap = res.mapForSide(FootSide.right);
      final leftMap = res.mapForSide(FootSide.left);
      final rightAlign = rightMap != null
          ? LayerAlignment2D.autoAlignPressureToHeel(
              rightMap,
              insoleLengthMm: _displayInsoleLength(_rightOrthotic),
              targetHeelCenterXMm: _heelCenterXFor(_rightOrthotic),
            )
          : const LayerAlignment2D();
      final leftAlign = leftMap != null
          ? LayerAlignment2D.autoAlignPressureToHeel(
              leftMap,
              insoleLengthMm: _displayInsoleLength(_leftOrthotic),
              targetHeelCenterXMm: _heelCenterXFor(_leftOrthotic),
            )
          : null;
      setState(() {
        _importingPressure = false;
        _pressureStatus = null;
        _patient = _patient.copyWith(
          importedPressure: res,
          pressureAlignment: rightAlign,
          leftPressureAlignment: leftAlign,
          bodyMassKg:
              res.detectedWeightKg?.clamp(40.0, 135.0) ?? _patient.bodyMassKg,
          activity: res.detectedActivity ?? _patient.activity,
        );
        _showReferenceColumn = true;
        _showPressureOverlay = true;
      });
      _scheduleRebuild(left: true, right: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importingPressure = false;
        _pressureStatus = 'Pressure import failed: $e';
      });
    }
  }

  void _handleClearPressure() {
    setState(() {
      _pressureStatus = null;
      _patient = _patient.copyWith(clearImportedPressure: true);
      _showPressureOverlay = false;
    });
    _scheduleRebuild(left: true, right: true);
  }

  Future<void> _handleImportScan({FootSide? forcedSide}) async {
    if (widget.onPickScanFile == null) {
      setState(() {
        _scanStatus = 'Host app did not provide onPickScanFile.';
      });
      return;
    }
    final picked = await widget.onPickScanFile!();
    if (picked == null || picked.bytes.isEmpty) return;
    setState(() {
      _importingScan = true;
      _scanStatus = 'Projecting 3D foot scan ${picked.fileName}...';
    });
    try {
      await GeometryEngine.ensureInitialized();
      final res = await _scan.importFootScan(
        fileBytes: picked.bytes,
        fileName: picked.fileName,
      );
      if (!mounted) return;
      final targetSide = forcedSide ?? res.detectedSide ?? _focusedSide;
      final targetInsole =
          targetSide == FootSide.left ? _leftOrthotic : _rightOrthotic;
      final autoAlign = LayerAlignment2D.autoAlignScanToHeel(
        res.heightField,
        targetHeelCenterXMm: _heelCenterXFor(targetInsole),
      );
      setState(() {
        _importingScan = false;
        _scanStatus = null;
        _focusedSide = targetSide;
        if (targetSide == FootSide.left) {
          _leftScanResult = res;
          _leftOrthotic = _leftOrthotic.copyWith(
            scanHeightField: res.heightField,
            scanAlignment: autoAlign,
            scanBlend:
                _leftOrthotic.scanBlend < 0.05 ? 0.70 : _leftOrthotic.scanBlend,
          );
        } else {
          _rightScanResult = res;
          _rightOrthotic = _rightOrthotic.copyWith(
            scanHeightField: res.heightField,
            scanAlignment: autoAlign,
            scanBlend: _rightOrthotic.scanBlend < 0.05
                ? 0.70
                : _rightOrthotic.scanBlend,
          );
        }
        _showReferenceColumn = true;
        _showScanOverlay = true;
      });
      _scheduleRebuild(
        left: targetSide == FootSide.left,
        right: targetSide == FootSide.right,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importingScan = false;
        _scanStatus = '3D scan import failed: $e';
      });
    }
  }

  void _handleClearScanForSide(FootSide side) {
    final isLeft = side == FootSide.left;
    setState(() {
      _scanStatus = null;
      if (isLeft) {
        _leftScanResult = null;
        _leftOrthotic = _leftOrthotic.copyWith(
          clearScanHeightField: true,
          scanBlend: 0.0,
        );
      } else {
        _rightScanResult = null;
        _rightOrthotic = _rightOrthotic.copyWith(
          clearScanHeightField: true,
          scanBlend: 0.0,
        );
      }
      if (_leftScanResult == null && _rightScanResult == null) {
        _showScanOverlay = false;
      }
    });
    _scheduleRebuild(left: isLeft, right: !isLeft);
  }

  Future<void> _handleSaveCalibrationSheet() async {
    setState(
        () => _captureStatus = 'Generating 150-DPI A4 calibration sheet...');
    try {
      await GeometryEngine.ensureInitialized();
      final png = await _capture.generateCalibrationSheetPng();
      if (widget.onSaveCalibrationSheet != null) {
        final saved = await widget.onSaveCalibrationSheet!(
          'oy_a4_calibration_sheet_150dpi.png',
          png,
        );
        if (!mounted) return;
        setState(() {
          _captureStatus = saved == null
              ? 'Calibration sheet save cancelled.'
              : 'Saved calibration sheet (print 100% scale): $saved';
        });
      } else {
        if (!mounted) return;
        setState(() {
          _captureStatus =
              'Generated 150-DPI sheet (${(png.length / 1024).round()} KB).';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _captureStatus = 'Calibration sheet error: $e');
    }
  }

  String _suggestedFileName(OrthoticParams p) {
    final modeTag = p.buildMode == BuildMode.cncSolid
        ? 'cnc_solid'
        : 'lattice_${_lattice.goal.name}';
    final outlineTag = p.customOutline != null ? '_a4' : '';
    final sideTag = p.footSide == FootSide.right ? 'R' : 'L';
    return 'oy_insole_$sideTag${outlineTag}_${_patient.pressurePreset.name}_${modeTag}_${_patient.bodyMassKg.round()}kg.${_exportFormat.extension}';
  }

  Future<void> _handleExport({required bool pair}) async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportMessage = pair
          ? 'Sol + Sağ çift üretiliyor (${_exportFormat.label})...'
          : '${_focusedSide == FootSide.left ? 'Sol' : 'Sağ'} model üretiliyor (${_exportFormat.label})...';
    });
    final sw = Stopwatch()..start();
    try {
      // Export true individualized Left & Right prescriptions (not blind mirroring!)
      final targets =
          pair ? [_leftOrthotic, _rightOrthotic] : [_activeOrthotic];
      final savedPaths = <String>[];
      int totalBytes = 0;

      for (final target in targets) {
        final bytes = await _engine.exportMeshBytes(
          orthotic: target,
          lattice: _lattice,
          patient: _patient,
          material: _activeMaterial,
          format: _exportFormat,
        );
        totalBytes += bytes.length;
        final fileName = _suggestedFileName(target);
        if (widget.onExportMesh != null) {
          final saved = await widget.onExportMesh!(fileName, bytes);
          if (saved != null) savedPaths.add(saved);
        } else {
          savedPaths.add(fileName);
        }
      }
      sw.stop();
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportMessage = savedPaths.isEmpty
            ? 'Export iptal edildi.'
            : 'Exported ${savedPaths.join(', ')} (${(totalBytes / (1024 * 1024)).toStringAsFixed(2)} MB · ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportMessage = 'Export failed: $e';
      });
    }
  }

  double _displayInsoleLength(OrthoticParams o) =>
      o.customOutline?.lengthMm ??
      (o.insoleShape == InsoleShape.threeQuarterShell
          ? o.footLengthMm * 0.72
          : o.footLengthMm);

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final activeOut = _activeOutput;
    final leftMesh = _leftOutput?.mesh;
    final rightMesh = _rightOutput?.mesh;
    final mainPrimaryMesh = _footView == ViewportFootView.pair
        ? leftMesh
        : (_footView == ViewportFootView.left ? leftMesh : rightMesh);
    final mainSecondaryMesh =
        _footView == ViewportFootView.pair ? rightMesh : null;

    final m = activeOut?.metrics;
    final mat = _activeMaterial;
    final isLattice = _buildMode == BuildMode.gradedLattice;
    final triCount = _footView == ViewportFootView.pair
        ? (leftMesh?.triangleCount ?? 0) + (rightMesh?.triangleCount ?? 0)
        : (mainPrimaryMesh?.triangleCount ?? 0);

    final statusSuffix = _showingFastShellPreview
        ? ' · canlı kabuk'
        : (_building ? ' · güncelleniyor…' : '');
    final hudText = _error ??
        (mainPrimaryMesh == null
            ? 'Rust motoru başlatılıyor...'
            : '${mat.name} · $triCount tris · ${_lastBuildMs.toStringAsFixed(0)} ms · ${status?.threadCount ?? 1}T$statusSuffix');

    final activeTitle = _prescription.patientLabel ??
        _activeDesignName ??
        _activeTemplate?.name ??
        'Özel Tasarım';
    final isTemplateEdited = _activeDesignName == null &&
        _activeTemplate != null &&
        !_activeTemplate!.matchesCurrent(_rightOrthotic, _lattice);

    final activeInsole = _activeOrthotic;
    final activeScan = _activeScanResult;

    return Scaffold(
      backgroundColor: OyTheme.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TopMenuBar(
            showingLibrary: _showTemplateLibrary,
            showingRefViews: _showReferenceColumn,
            libraryCount: kInsoleTemplates.length + _savedDesigns.length,
            activeTitle: activeTitle,
            isEdited: isTemplateEdited,
            activeMaterialName: mat.name,
            onSelectDesignerTab: _handleDismissTemplateLibrary,
            onSelectLibraryTab: () =>
                setState(() => _showTemplateLibrary = true),
            onToggleRefViews: () =>
                setState(() => _showReferenceColumn = !_showReferenceColumn),
            onResetTemplate:
                isTemplateEdited ? _handleResetActiveTemplate : null,
            onManageMaterials: _handleManageMaterials,
            onSaveDesign: _handleSaveDesign,
            onOpenDesignFile:
                widget.onOpenDesignFile != null ? _handleOpenDesignFile : null,
          ),
          Expanded(
            child: _showTemplateLibrary
                ? TemplateLibraryView(
                    activeTemplateId: _activeTemplate?.id,
                    hasActiveSession: _hasEnteredEditor,
                    hasImportedData: _rightOrthotic.customOutline != null ||
                        _patient.importedPressure != null ||
                        _leftOrthotic.scanHeightField != null ||
                        _rightOrthotic.scanHeightField != null,
                    savedDesigns: _savedDesigns,
                    onSelectTemplate: _handleSelectTemplate,
                    onOpenSavedDesign: (proj) => _applyLoadedProject(proj),
                    onDeleteSavedDesign: _handleDeleteSavedDesign,
                    onOpenDesignFile: widget.onOpenDesignFile != null
                        ? _handleOpenDesignFile
                        : null,
                    onStartCustom: _handleDismissTemplateLibrary,
                  )
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Left OY Dashboard clinical form rail + docked export footer
                        SizedBox(
                          width: 348,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      OrthoticPanel(
                                        prescription: _prescription,
                                        onPrescriptionChanged:
                                            _handlePrescriptionChanged,
                                        sharedParams: _rightOrthotic,
                                        onSharedGeometryChanged:
                                            _handleSharedGeometryChanged,
                                        materials: _materials,
                                        selectedMaterial: mat,
                                        isA4Outline: _captureResult != null,
                                        onResetCustomOutline:
                                            _handleResetOutline,
                                        onMaterialSelected: (picked) {
                                          setState(() {
                                            _selectedMaterialId = picked.id;
                                            _lattice = _lattice.copyWith(
                                              material: picked
                                                  .toNearestLatticeEnum(),
                                            );
                                            _prescription =
                                                _syncPrescriptionFromOrthotics();
                                          });
                                          widget.onPrescriptionChanged
                                              ?.call(_prescription);
                                          _scheduleRebuild(
                                              left: true, right: true);
                                        },
                                        onManageMaterials:
                                            _handleManageMaterials,
                                      ),
                                      if (isLattice) ...[
                                        const SizedBox(height: 10),
                                        OySectionCard(
                                          title: '3D Lattice Ayarları',
                                          child: LatticePanel(
                                            params: _lattice,
                                            onChanged: (next) {
                                              setState(() => _lattice = next);
                                              _scheduleRebuild(
                                                left: true,
                                                right: true,
                                                latticeOnly: true,
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      // Collapsible A4 / Plantar Pressure / 3D Scan input card
                                      _CollapsibleInputsCard(
                                        expanded: _showMediaInputs,
                                        onToggle: () => setState(() =>
                                            _showMediaInputs =
                                                !_showMediaInputs),
                                        hasA4: _captureResult != null,
                                        hasPressure:
                                            _patient.importedPressure != null,
                                        hasScan:
                                            _leftOrthotic.scanHeightField !=
                                                    null ||
                                                _rightOrthotic
                                                        .scanHeightField !=
                                                    null,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            CapturePanel(
                                              options: _captureOptions,
                                              captureResult: _captureResult,
                                              busy: _capturing,
                                              statusText: _captureStatus,
                                              previewOnModel:
                                                  _showRefInsoleOverlay,
                                              onTogglePreviewOnModel: () =>
                                                  setState(() {
                                                _showRefInsoleOverlay =
                                                    !_showRefInsoleOverlay;
                                              }),
                                              onResetDimensions:
                                                  _isRefCalibrated
                                                      ? _handleResetRefCalibration
                                                      : null,
                                              onOptionsChanged:
                                                  _handleCaptureOptionsChanged,
                                              onImportPhoto:
                                                  _handleImportA4Photo,
                                              onTrySamplePhoto:
                                                  _handleTrySampleA4,
                                              onSaveCalibrationSheet:
                                                  _handleSaveCalibrationSheet,
                                              onClearOutline:
                                                  _handleClearOutline,
                                            ),
                                            const Divider(height: 18),
                                            PressurePanel(
                                              profile: _patient,
                                              activeSide: _focusedSide,
                                              onActiveSideChanged: (side) =>
                                                  setState(() {
                                                _focusedSide = side;
                                                if (_footView !=
                                                    ViewportFootView.pair) {
                                                  _footView =
                                                      side == FootSide.left
                                                          ? ViewportFootView
                                                              .left
                                                          : ViewportFootView
                                                              .right;
                                                }
                                              }),
                                              onAutoAlignHeel: () =>
                                                  _handleAutoAlignPressure(
                                                side: _focusedSide,
                                              ),
                                              importBusy: _importingPressure,
                                              importStatus: _pressureStatus,
                                              previewOnModel:
                                                  _showPressureOverlay,
                                              onTogglePreviewOnModel: () =>
                                                  setState(() {
                                                _showPressureOverlay =
                                                    !_showPressureOverlay;
                                              }),
                                              onImportPressure:
                                                  _handleImportPressure,
                                              onClearPressure:
                                                  _handleClearPressure,
                                              onChanged: (next) {
                                                setState(() => _patient = next);
                                                _scheduleRebuild(
                                                    left: true, right: true);
                                              },
                                            ),
                                            const Divider(height: 18),
                                            ScanPanel(
                                              activeSide: _focusedSide,
                                              onActiveSideChanged: (side) =>
                                                  setState(() {
                                                _focusedSide = side;
                                                if (_footView !=
                                                    ViewportFootView.pair) {
                                                  _footView =
                                                      side == FootSide.left
                                                          ? ViewportFootView
                                                              .left
                                                          : ViewportFootView
                                                              .right;
                                                }
                                              }),
                                              leftScanResult: _leftScanResult,
                                              rightScanResult: _rightScanResult,
                                              scanBlend: activeInsole.scanBlend,
                                              scanMaxHeightMm:
                                                  activeInsole.scanMaxHeightMm,
                                              scanSmoothness:
                                                  activeInsole.scanSmoothness,
                                              scanAlignment:
                                                  activeInsole.scanAlignment,
                                              scanOpacity: _scanOpacity,
                                              onScanOpacityChanged: (v) =>
                                                  setState(
                                                      () => _scanOpacity = v),
                                              busy: _importingScan,
                                              statusText: _scanStatus,
                                              previewOnModel: _showScanOverlay,
                                              onTogglePreviewOnModel: () =>
                                                  setState(() {
                                                _showScanOverlay =
                                                    !_showScanOverlay;
                                              }),
                                              onImportLeftScan: () =>
                                                  _handleImportScan(
                                                forcedSide: FootSide.left,
                                              ),
                                              onImportRightScan: () =>
                                                  _handleImportScan(
                                                forcedSide: FootSide.right,
                                              ),
                                              onClearLeftScan: () =>
                                                  _handleClearScanForSide(
                                                FootSide.left,
                                              ),
                                              onClearRightScan: () =>
                                                  _handleClearScanForSide(
                                                FootSide.right,
                                              ),
                                              onAutoAlignHeel: () =>
                                                  _handleAutoAlignScan(
                                                side: _focusedSide,
                                              ),
                                              onBlendChanged: (v) {
                                                setState(() {
                                                  if (_focusedSide ==
                                                      FootSide.left) {
                                                    _leftOrthotic =
                                                        _leftOrthotic.copyWith(
                                                            scanBlend: v);
                                                  } else {
                                                    _rightOrthotic =
                                                        _rightOrthotic.copyWith(
                                                            scanBlend: v);
                                                  }
                                                });
                                                _scheduleRebuild(
                                                  left: _focusedSide ==
                                                      FootSide.left,
                                                  right: _focusedSide ==
                                                      FootSide.right,
                                                );
                                              },
                                              onMaxHeightChanged: (v) {
                                                setState(() {
                                                  if (_focusedSide ==
                                                      FootSide.left) {
                                                    _leftOrthotic =
                                                        _leftOrthotic.copyWith(
                                                            scanMaxHeightMm: v);
                                                  } else {
                                                    _rightOrthotic =
                                                        _rightOrthotic.copyWith(
                                                            scanMaxHeightMm: v);
                                                  }
                                                });
                                                _scheduleRebuild(
                                                  left: _focusedSide ==
                                                      FootSide.left,
                                                  right: _focusedSide ==
                                                      FootSide.right,
                                                );
                                              },
                                              onSmoothnessChanged: (v) {
                                                setState(() {
                                                  if (_focusedSide ==
                                                      FootSide.left) {
                                                    _leftOrthotic =
                                                        _leftOrthotic.copyWith(
                                                            scanSmoothness: v);
                                                  } else {
                                                    _rightOrthotic =
                                                        _rightOrthotic.copyWith(
                                                            scanSmoothness: v);
                                                  }
                                                });
                                                _scheduleRebuild(
                                                  left: _focusedSide ==
                                                      FootSide.left,
                                                  right: _focusedSide ==
                                                      FootSide.right,
                                                );
                                              },
                                              onAlignmentChanged: (next) {
                                                setState(() {
                                                  if (_focusedSide ==
                                                      FootSide.left) {
                                                    _leftOrthotic =
                                                        _leftOrthotic.copyWith(
                                                            scanAlignment:
                                                                next);
                                                  } else {
                                                    _rightOrthotic =
                                                        _rightOrthotic.copyWith(
                                                            scanAlignment:
                                                                next);
                                                  }
                                                });
                                                _scheduleRebuild(
                                                  left: _focusedSide ==
                                                      FootSide.left,
                                                  right: _focusedSide ==
                                                      FootSide.right,
                                                );
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              // Docked export & compact metrics footer card
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: OyTheme.panel,
                                  border: Border.all(color: OyTheme.border),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          flex: 3,
                                          child: FilledButton.icon(
                                            onPressed: _exporting
                                                ? null
                                                : () =>
                                                    _handleExport(pair: true),
                                            icon: _exporting
                                                ? const SizedBox(
                                                    width: 14,
                                                    height: 14,
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : const Icon(
                                                    Icons.download_rounded,
                                                    size: 16,
                                                  ),
                                            label: Text(
                                              _exporting
                                                  ? 'Üretiliyor…'
                                                  : 'L + R Export (${_exportFormat.extension.toUpperCase()})',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        OutlinedButton(
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10),
                                          ),
                                          onPressed: _exporting
                                              ? null
                                              : () =>
                                                  _handleExport(pair: false),
                                          child: Text(
                                            _focusedSide == FootSide.left
                                                ? 'Tek Sol'
                                                : 'Tek Sağ',
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        InkWell(
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          onTap: () => setState(() {
                                            _exportFormat = _exportFormat ==
                                                    ExportFormat.binaryStl
                                                ? ExportFormat.wavefrontObj
                                                : ExportFormat.binaryStl;
                                          }),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 7, vertical: 8),
                                            decoration: BoxDecoration(
                                              color: OyTheme.bg,
                                              border: Border.all(
                                                  color: OyTheme.border),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              _exportFormat.extension
                                                  .toUpperCase(),
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: OyTheme.muted,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (_exportMessage != null) ...[
                                      const SizedBox(height: 5),
                                      Text(
                                        _exportMessage!,
                                        style: const TextStyle(
                                            fontSize: 10.5,
                                            color: OyTheme.muted),
                                      ),
                                    ],
                                    const SizedBox(height: 7),
                                    _CompactMetricsBox(
                                      metrics: m,
                                      isLattice: isLattice,
                                      materialFamilyLabel: mat.family.label,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_showReferenceColumn) ...[
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 248,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: RepaintBoundary(
                                    child: ScanReferenceViewport(
                                      mesh: _activeRefShell ?? activeOut?.mesh,
                                      insoleLengthMm:
                                          _displayInsoleLength(activeInsole),
                                      insoleWidthMm:
                                          activeInsole.customOutline?.widthMm ??
                                              activeInsole.footWidthMm,
                                      baseThicknessMm:
                                          activeInsole.baseThicknessMm,
                                      scanHeightField:
                                          activeInsole.scanHeightField,
                                      scanGhostMesh: activeScan?.ghostMesh,
                                      scanAlignment: activeInsole.scanAlignment,
                                      scanOpacity: _scanOpacity,
                                      onImportScan: () => _handleImportScan(
                                        forcedSide: _focusedSide,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  child: RepaintBoundary(
                                    child: PressureReferenceViewport(
                                      mesh: _activeRefShell ?? activeOut?.mesh,
                                      maps: activeOut?.maps,
                                      insoleLengthMm:
                                          _displayInsoleLength(activeInsole),
                                      insoleWidthMm:
                                          activeInsole.customOutline?.widthMm ??
                                              activeInsole.footWidthMm,
                                      baseThicknessMm:
                                          activeInsole.baseThicknessMm,
                                      importedPressure: _patient
                                          .importedPressure
                                          ?.mapForSide(_focusedSide),
                                      pressureAlignment: _patient
                                          .pressureAlignmentForSide(
                                        _focusedSide,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(width: 12),
                        // Main interactive L+R / Sol / Sağ 3D viewport
                        Expanded(
                          child: RepaintBoundary(
                            child: MeshViewport(
                              mesh: mainPrimaryMesh,
                              secondaryMesh: mainSecondaryMesh,
                              footView: _footView,
                              onFootViewChanged: _handleFootViewChanged,
                              maps: activeOut?.maps,
                              hudText: hudText,
                              isLatticeLegend: isLattice,
                              showPressureOverlay: _showPressureOverlay,
                              onTogglePressureOverlay: () => setState(() {
                                _showPressureOverlay = !_showPressureOverlay;
                              }),
                              showScanOverlay: _showScanOverlay,
                              onToggleScanOverlay: () => setState(() {
                                _showScanOverlay = !_showScanOverlay;
                              }),
                              showRefInsoleOverlay: _showRefInsoleOverlay,
                              onToggleRefInsoleOverlay: () => setState(() {
                                _showRefInsoleOverlay = !_showRefInsoleOverlay;
                              }),
                              refInsoleImage: _refInsoleUiImage,
                              refInsoleXMinMm:
                                  _captureResult?.alignedXMinMm ?? -46.0,
                              refInsoleXMaxMm:
                                  _captureResult?.alignedXMaxMm ?? 46.0,
                              refInsoleLengthMm:
                                  _captureResult?.outline.lengthMm ??
                                      _displayInsoleLength(activeInsole),
                              refInsoleMirrorPrimary:
                                  _footView == ViewportFootView.left,
                              refInsoleMeasurements: _refInsoleMeasurements,
                              onEditRefDimension: _captureResult != null
                                  ? _handleEditRefDimension
                                  : null,
                              editOutlineMode: _editOutlineMode,
                              onToggleEditOutline: _handleToggleEditOutline,
                              outlineHandles: _outlineHandles,
                              onOutlineHandlesChanged:
                                  _handleOutlineHandlesChanged,
                              onResetOutline: _handleResetOutline,
                              insoleLengthMm:
                                  _displayInsoleLength(activeInsole),
                              insoleWidthMm:
                                  activeInsole.customOutline?.widthMm ??
                                      activeInsole.footWidthMm,
                              baseThicknessMm: activeInsole.baseThicknessMm,
                              importedPressure:
                                  _footView == ViewportFootView.pair
                                      ? _patient.importedPressure?.leftFoot
                                      : _patient.importedPressure
                                          ?.mapForSide(_focusedSide),
                              pressureAlignment:
                                  _footView == ViewportFootView.pair
                                      ? _patient.pressureAlignmentForSide(
                                          FootSide.left,
                                        )
                                      : _patient.pressureAlignmentForSide(
                                          _focusedSide,
                                        ),
                              secondaryImportedPressure:
                                  _footView == ViewportFootView.pair
                                      ? _patient.importedPressure?.rightFoot
                                      : null,
                              secondaryPressureAlignment:
                                  _patient.pressureAlignmentForSide(
                                FootSide.right,
                              ),
                              onPressureAlignmentChanged: (next) {
                                setState(() {
                                  _patient =
                                      _patient.withPressureAlignmentForSide(
                                    _focusedSide,
                                    next,
                                  );
                                });
                                _scheduleRebuild(
                                  left: _focusedSide == FootSide.left,
                                  right: _focusedSide == FootSide.right,
                                );
                              },
                              onAutoAlignPressure: () =>
                                  _handleAutoAlignPressure(
                                side: _footView == ViewportFootView.pair
                                    ? null
                                    : _focusedSide,
                              ),
                              scanHeightField:
                                  _footView == ViewportFootView.pair
                                      ? _leftOrthotic.scanHeightField
                                      : activeInsole.scanHeightField,
                              scanGhostMesh: _footView == ViewportFootView.pair
                                  ? _leftScanResult?.ghostMesh
                                  : activeScan?.ghostMesh,
                              scanAlignment: _footView == ViewportFootView.pair
                                  ? _leftOrthotic.scanAlignment
                                  : activeInsole.scanAlignment,
                              secondaryScanHeightField:
                                  _footView == ViewportFootView.pair
                                      ? _rightOrthotic.scanHeightField
                                      : null,
                              secondaryScanGhostMesh:
                                  _footView == ViewportFootView.pair
                                      ? _rightScanResult?.ghostMesh
                                      : null,
                              secondaryScanAlignment:
                                  _rightOrthotic.scanAlignment,
                              scanOpacity: _scanOpacity,
                              onScanOpacityChanged: (v) =>
                                  setState(() => _scanOpacity = v),
                              onAutoAlignScan: () => _handleAutoAlignScan(
                                side: _footView == ViewportFootView.pair
                                    ? null
                                    : _focusedSide,
                              ),
                              onScanAlignmentChanged: (next) {
                                setState(() {
                                  if (_focusedSide == FootSide.left) {
                                    _leftOrthotic = _leftOrthotic.copyWith(
                                        scanAlignment: next);
                                  } else {
                                    _rightOrthotic = _rightOrthotic.copyWith(
                                        scanAlignment: next);
                                  }
                                });
                                _scheduleRebuild(
                                  left: _focusedSide == FootSide.left,
                                  right: _focusedSide == FootSide.right,
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _CollapsibleInputsCard extends StatelessWidget {
  const _CollapsibleInputsCard({
    required this.expanded,
    required this.onToggle,
    required this.hasA4,
    required this.hasPressure,
    required this.hasScan,
    required this.child,
  });

  final bool expanded;
  final VoidCallback onToggle;
  final bool hasA4;
  final bool hasPressure;
  final bool hasScan;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final activeCount = (hasA4 ? 1 : 0) + (hasPressure ? 1 : 0) + (hasScan ? 1 : 0);
    return Container(
      decoration: BoxDecoration(
        color: OyTheme.panel,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.layers_outlined,
                      size: 15, color: OyTheme.accent),
                  const SizedBox(width: 7),
                  const Expanded(
                    child: Text(
                      'A4 Kontur · Basınç · 3D Tarama',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: OyTheme.fg,
                      ),
                    ),
                  ),
                  if (activeCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: OyTheme.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$activeCount yüklü',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: OyTheme.accentDark,
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: OyTheme.muted,
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: child,
            ),
          ],
        ],
      ),
    );
  }
}

class _TopMenuBar extends StatelessWidget {
  const _TopMenuBar({
    required this.showingLibrary,
    required this.showingRefViews,
    required this.libraryCount,
    required this.activeTitle,
    required this.isEdited,
    required this.activeMaterialName,
    required this.onSelectDesignerTab,
    required this.onSelectLibraryTab,
    required this.onToggleRefViews,
    required this.onManageMaterials,
    required this.onSaveDesign,
    this.onResetTemplate,
    this.onOpenDesignFile,
  });

  final bool showingLibrary;
  final bool showingRefViews;
  final int libraryCount;
  final String activeTitle;
  final bool isEdited;
  final String activeMaterialName;
  final VoidCallback onSelectDesignerTab;
  final VoidCallback onSelectLibraryTab;
  final VoidCallback onToggleRefViews;
  final VoidCallback onManageMaterials;
  final VoidCallback onSaveDesign;
  final VoidCallback? onResetTemplate;
  final VoidCallback? onOpenDesignFile;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: OyTheme.panel,
        border: Border(bottom: BorderSide(color: OyTheme.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: OyTheme.accentSoft,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(
              Icons.architecture_rounded,
              size: 15,
              color: OyTheme.accentDark,
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'OY Designer',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: OyTheme.fg,
              letterSpacing: 0.1,
            ),
          ),
          const SizedBox(width: 14),
          Container(width: 1, height: 20, color: OyTheme.border),
          const SizedBox(width: 10),
          _TopTabButton(
            icon: Icons.view_in_ar_rounded,
            label: '3D Designer',
            selected: !showingLibrary,
            onTap: onSelectDesignerTab,
          ),
          const SizedBox(width: 4),
          _TopTabButton(
            icon: Icons.layers_outlined,
            label: 'Kütüphane ($libraryCount)',
            selected: showingLibrary,
            onTap: onSelectLibraryTab,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: OyTheme.bg,
                      border: Border.all(color: OyTheme.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            activeTitle,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: OyTheme.fg,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (isEdited) ...[
                          const SizedBox(width: 6),
                          const Text(
                            'Düzenlendi',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: OyTheme.accentWarm,
                            ),
                          ),
                        ],
                        if (onResetTemplate != null) ...[
                          const SizedBox(width: 4),
                          Tooltip(
                            message: 'Şablon varsayılanlarına dön',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(4),
                              onTap: onResetTemplate,
                              child: const Icon(
                                Icons.restart_alt_rounded,
                                size: 15,
                                color: OyTheme.muted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!showingLibrary) ...[
            _TopTabButton(
              icon: Icons.view_sidebar_outlined,
              label: 'Ref Views',
              selected: showingRefViews,
              onTap: onToggleRefViews,
            ),
            const SizedBox(width: 6),
          ],
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: OyTheme.fg,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: onManageMaterials,
            icon: const Icon(Icons.science_outlined,
                size: 15, color: OyTheme.accent),
            label: Text(
              activeMaterialName,
              style: const TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 4),
          if (onOpenDesignFile != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: OyTheme.muted,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              onPressed: onOpenDesignFile,
              icon: const Icon(Icons.folder_open_outlined, size: 15),
              label: const Text('Aç', style: TextStyle(fontSize: 12)),
            ),
          const SizedBox(width: 4),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 32),
            ),
            onPressed: onSaveDesign,
            icon: const Icon(Icons.save_outlined, size: 15),
            label: const Text('Kaydet', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class _TopTabButton extends StatelessWidget {
  const _TopTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? OyTheme.accentDark : OyTheme.muted;
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? OyTheme.accentSoft : Colors.transparent,
          border: Border.all(
            color: selected
                ? OyTheme.accent.withValues(alpha: 0.40)
                : Colors.transparent,
          ),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? OyTheme.accentDark : OyTheme.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact summary card docked at the bottom-left of the control rail.
class _CompactMetricsBox extends StatelessWidget {
  const _CompactMetricsBox({
    required this.metrics,
    required this.isLattice,
    required this.materialFamilyLabel,
  });

  final DesignMetrics? metrics;
  final bool isLattice;
  final String materialFamilyLabel;

  @override
  Widget build(BuildContext context) {
    final m = metrics;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: OyTheme.bg,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _kv('Peak', m == null ? '—' : '${m.peakPressureKpa.round()} kPa'),
              _kv(
                'Height',
                m == null
                    ? '—'
                    : '${m.minHeightMm.toStringAsFixed(1)}–${m.maxHeightMm.toStringAsFixed(1)} mm',
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              _kv('Vol', m == null ? '—' : '${m.volumeCm3.toStringAsFixed(1)} cm³'),
              _kv(
                'Est. $materialFamilyLabel',
                m == null ? '—' : '${m.estTpuMassG.round()} g',
              ),
            ],
          ),
          if (isLattice && m != null) ...[
            const SizedBox(height: 3),
            Row(
              children: [
                _kv(
                  'Cell',
                  '${m.minCellMm.toStringAsFixed(1)}–${m.maxCellMm.toStringAsFixed(1)} mm',
                ),
                _kv(
                  'Wall',
                  '${m.minWallMm.toStringAsFixed(2)}–${m.maxWallMm.toStringAsFixed(2)} mm',
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static Widget _kv(String label, String value) {
    return Expanded(
      child: Row(
        children: [
          Text(
            '$label ',
            style: const TextStyle(fontSize: 10, color: OyTheme.muted),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 10.5,
                fontFamily: 'Consolas',
                color: OyTheme.fg,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
