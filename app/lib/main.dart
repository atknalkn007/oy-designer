import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:oy_designer/oy_designer.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await OyDesigner.ensureInitialized();
  final storage = LocalLibraryStore();
  final initialMaterials = await storage.loadMaterials();
  final initialSavedDesigns = await storage.loadSavedDesigns();
  runApp(
    OyDesignerStandaloneApp(
      storage: storage,
      initialMaterials: initialMaterials,
      initialSavedDesigns: initialSavedDesigns,
    ),
  );
}

/// Lightweight local JSON persistence for the standalone desktop host
/// (`%APPDATA%\OY Designer\` on Windows, `$HOME/.oy_designer/` on macOS/Linux).
class LocalLibraryStore {
  Directory _storageDir() {
    final env = Platform.environment;
    final base = Platform.isWindows
        ? (env['APPDATA'] ?? env['USERPROFILE'] ?? '.')
        : (env['HOME'] ?? '.');
    return Directory(
      Platform.isWindows
          ? '$base${Platform.pathSeparator}OY Designer'
          : '$base${Platform.pathSeparator}.oy_designer',
    );
  }

  File _file(String name) =>
      File('${_storageDir().path}${Platform.pathSeparator}$name');

  Future<List<MaterialSpec>?> loadMaterials() async {
    try {
      final f = _file('materials.json');
      if (!await f.exists()) return null;
      return MaterialSpec.listFromJsonString(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMaterials(List<MaterialSpec> materials) async {
    try {
      await _storageDir().create(recursive: true);
      await _file('materials.json').writeAsString(
        MaterialSpec.listToJsonString(materials),
        flush: true,
      );
    } catch (_) {
      // Ignore storage errors gracefully so UI never crashes.
    }
  }

  Future<List<SavedDesignProject>?> loadSavedDesigns() async {
    try {
      final f = _file('saved_designs.json');
      if (!await f.exists()) return null;
      return SavedDesignProject.listFromJsonString(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSavedDesigns(List<SavedDesignProject> designs) async {
    try {
      await _storageDir().create(recursive: true);
      await _file('saved_designs.json').writeAsString(
        SavedDesignProject.listToJsonString(designs),
        flush: true,
      );
    } catch (_) {
      // Ignore storage errors gracefully.
    }
  }
}

class OyDesignerStandaloneApp extends StatelessWidget {
  const OyDesignerStandaloneApp({
    super.key,
    required this.storage,
    this.initialMaterials,
    this.initialSavedDesigns,
  });

  final LocalLibraryStore storage;
  final List<MaterialSpec>? initialMaterials;
  final List<SavedDesignProject>? initialSavedDesigns;

  Future<Uint8List?> _pickA4PhotoDialog() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Insole A4 Photo',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        ),
      ],
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  Future<PickedFileData?> _pickPressureFileDialog() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Plantar Pressure Recording',
          extensions: ['json', 'csv', 'txt', 'png', 'jpg', 'jpeg', 'webp', 'bmp'],
        ),
      ],
    );
    if (file == null) return null;
    return PickedFileData(fileName: file.name, bytes: await file.readAsBytes());
  }

  Future<PickedFileData?> _pickScanFileDialog() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '3D Foot Scan Mesh',
          extensions: ['stl', 'obj', 'ply'],
        ),
      ],
    );
    if (file == null) return null;
    return PickedFileData(fileName: file.name, bytes: await file.readAsBytes());
  }

  Future<PickedFileData?> _pickDesignFileDialog() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'OY Designer Project',
          extensions: ['json', 'oydesign'],
        ),
      ],
    );
    if (file == null) return null;
    return PickedFileData(fileName: file.name, bytes: await file.readAsBytes());
  }

  Future<String?> _saveBytesDialog(
    String suggestedName,
    Uint8List bytes,
  ) async {
    final lower = suggestedName.toLowerCase();
    final isObj = lower.endsWith('.obj');
    final isPng = lower.endsWith('.png');
    final isJson = lower.endsWith('.json') || lower.endsWith('.oydesign');
    final ext = isObj
        ? 'obj'
        : (isPng ? 'png' : (isJson ? 'json' : 'stl'));
    final label = isObj
        ? 'Wavefront OBJ Mesh'
        : (isPng
            ? 'A4 Calibration Sheet PNG'
            : (isJson ? 'OY Designer Project (.oydesign.json)' : 'Binary STL Mesh'));

    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: [
        XTypeGroup(label: label, extensions: [ext]),
      ],
    );
    if (location == null) return null;
    final suffix = '.$ext';
    final path = location.path.toLowerCase().endsWith(suffix)
        ? location.path
        : '${location.path}$suffix';
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OY Designer',
      debugShowCheckedModeBanner: false,
      theme: OyDesigner.lightTheme(),
      home: OyDesignerScreen(
        onPickA4Image: _pickA4PhotoDialog,
        onSaveCalibrationSheet: _saveBytesDialog,
        onPickPressureFile: _pickPressureFileDialog,
        onPickScanFile: _pickScanFileDialog,
        onExportMesh: _saveBytesDialog,
        onSaveDesignFile: _saveBytesDialog,
        onOpenDesignFile: _pickDesignFileDialog,
        initialMaterials: initialMaterials,
        onMaterialsChanged: storage.saveMaterials,
        initialSavedDesigns: initialSavedDesigns,
        onSavedDesignsChanged: storage.saveSavedDesigns,
      ),
    );
  }
}
