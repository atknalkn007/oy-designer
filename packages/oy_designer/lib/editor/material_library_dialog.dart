import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../model/material_library.dart';
import '../ui/oy_theme.dart';

/// Result returned when the user closes the Material Library dialog.
class MaterialLibraryDialogResult {
  const MaterialLibraryDialogResult({
    required this.materials,
    required this.selectedMaterialId,
  });

  final List<MaterialSpec> materials;
  final String selectedMaterialId;
}

/// Interactive dialog to browse, select, add, and remove CNC / 3D-print materials
/// (e.g., EVA 80 Shore A, custom EVA blocks, TPU filaments, cork, carbon).
class MaterialLibraryDialog extends StatefulWidget {
  const MaterialLibraryDialog({
    super.key,
    required this.initialMaterials,
    required this.selectedMaterialId,
    required this.activeBuildMode,
  });

  final List<MaterialSpec> initialMaterials;
  final String selectedMaterialId;
  final BuildMode activeBuildMode;

  @override
  State<MaterialLibraryDialog> createState() => _MaterialLibraryDialogState();
}

class _MaterialLibraryDialogState extends State<MaterialLibraryDialog> {
  late List<MaterialSpec> _materials;
  late String _selectedId;

  final _nameCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _modulusCtrl = TextEditingController(text: '9.5');
  final _densityCtrl = TextEditingController(text: '0.28');
  MaterialFamily _family = MaterialFamily.eva;
  MaterialProcess _process = MaterialProcess.cncSolid;
  double _shoreA = 80.0;
  String? _formError;

  @override
  void initState() {
    super.initState();
    _materials = List<MaterialSpec>.of(widget.initialMaterials);
    _selectedId = widget.selectedMaterialId;
    _process = widget.activeBuildMode == BuildMode.cncSolid
        ? MaterialProcess.cncSolid
        : MaterialProcess.gradedLattice;
    _family = widget.activeBuildMode == BuildMode.cncSolid
        ? MaterialFamily.eva
        : MaterialFamily.tpu;
    _shoreA = _family == MaterialFamily.eva ? 80.0 : 85.0;
    _syncEstimatedProperties();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    _modulusCtrl.dispose();
    _densityCtrl.dispose();
    super.dispose();
  }

  void _syncEstimatedProperties() {
    final (mod, dens) = MaterialSpec.estimateProperties(_family, _shoreA);
    _modulusCtrl.text = mod.toStringAsFixed(1);
    _densityCtrl.text = dens.toStringAsFixed(2);
  }

  void _handleAddMaterial() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _formError = 'Enter a material name (e.g. EVA 70 Shore A).');
      return;
    }
    final modulus = double.tryParse(_modulusCtrl.text.trim().replaceAll(',', '.'));
    final density = double.tryParse(_densityCtrl.text.trim().replaceAll(',', '.'));
    if (modulus == null || modulus < 0.5 || modulus > 500.0) {
      setState(() => _formError = 'Modulus must be between 0.5 and 500 MPa.');
      return;
    }
    if (density == null || density < 0.05 || density > 5.0) {
      setState(() => _formError = 'Density must be between 0.05 and 5.0 g/cm³.');
      return;
    }

    final id = 'mat_${DateTime.now().microsecondsSinceEpoch}';
    final created = MaterialSpec(
      id: id,
      name: name,
      family: _family,
      process: _process,
      shoreHardness: _shoreA,
      bulkModulusMpa: modulus,
      densityGCm3: density,
      notes: _notesCtrl.text.trim(),
      isBuiltIn: false,
    );

    setState(() {
      _materials.insert(0, created);
      if (created.supports(widget.activeBuildMode)) {
        _selectedId = created.id;
      }
      _nameCtrl.clear();
      _notesCtrl.clear();
      _formError = null;
    });
  }

  void _handleRemove(MaterialSpec item) {
    if (_materials.length <= 1) return;
    setState(() {
      _materials.removeWhere((m) => m.id == item.id);
      if (_selectedId == item.id) {
        _selectedId =
            resolveMaterialForMode(_materials, widget.activeBuildMode).id;
      }
    });
  }

  void _handleRestoreDefaults() {
    setState(() {
      _materials = List<MaterialSpec>.of(kDefaultMaterials);
      _selectedId =
          resolveMaterialForMode(_materials, widget.activeBuildMode).id;
      _formError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: OyTheme.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: OyTheme.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.science_outlined,
                      size: 20, color: OyTheme.accent),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Material Library (CNC EVA & 3D Print TPU)',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: OyTheme.fg,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _handleRestoreDefaults,
                    icon: const Icon(Icons.restart_alt_rounded, size: 15),
                    label: const Text('Restore Defaults'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left: Existing material library list
                    Expanded(
                      flex: 6,
                      child: Container(
                        decoration: BoxDecoration(
                          color: OyTheme.bg,
                          border: Border.all(color: OyTheme.border),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(8),
                          itemCount: _materials.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, idx) {
                            final m = _materials[idx];
                            final isSelected = m.id == _selectedId;
                            final compatible = m.supports(widget.activeBuildMode);
                            final badgeColor = m.process == MaterialProcess.cncSolid
                                ? OyTheme.accentWarm
                                : OyTheme.accent;

                            return InkWell(
                              borderRadius: BorderRadius.circular(7),
                              onTap: () => setState(() => _selectedId = m.id),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? badgeColor.withValues(alpha: 0.14)
                                      : OyTheme.panel,
                                  border: Border.all(
                                    color: isSelected ? badgeColor : OyTheme.border,
                                  ),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  m.name,
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w600,
                                                    color: OyTheme.fg,
                                                  ),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 5, vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: badgeColor.withValues(
                                                      alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  m.process.label,
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: badgeColor,
                                                  ),
                                                ),
                                              ),
                                              if (!compatible) ...[
                                                const SizedBox(width: 5),
                                                const Text(
                                                  '(other mode)',
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    color: OyTheme.muted,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            m.shortSpec,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontFamily: 'Consolas',
                                              color: OyTheme.muted,
                                            ),
                                          ),
                                          if (m.notes.isNotEmpty)
                                            Text(
                                              m.notes,
                                              style: const TextStyle(
                                                fontSize: 10.5,
                                                color: OyTheme.muted,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (isSelected)
                                      Icon(Icons.check_circle_rounded,
                                          size: 18, color: badgeColor),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: _materials.length <= 1
                                          ? 'Keep at least 1 material'
                                          : 'Remove material',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: _materials.length <= 1
                                          ? null
                                          : () => _handleRemove(m),
                                      icon: const Icon(Icons.delete_outline,
                                          size: 17, color: OyTheme.muted),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    // Right: Add new material form
                    Expanded(
                      flex: 5,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: OyTheme.bg,
                          border: Border.all(color: OyTheme.border),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'ADD NEW MATERIAL',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.0,
                                  color: OyTheme.muted,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Material Name',
                                  hintText: 'e.g. EVA 70 Shore A (Blue)',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: DropdownButtonFormField<MaterialFamily>(
                                      initialValue: _family,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Family',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      items: MaterialFamily.values
                                          .map((f) => DropdownMenuItem(
                                                value: f,
                                                child: Text(f.label,
                                                    overflow:
                                                        TextOverflow.ellipsis),
                                              ))
                                          .toList(),
                                      onChanged: (f) {
                                        if (f == null) return;
                                        setState(() {
                                          _family = f;
                                          _syncEstimatedProperties();
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: DropdownButtonFormField<MaterialProcess>(
                                      initialValue: _process,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Process',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      items: MaterialProcess.values
                                          .map((p) => DropdownMenuItem(
                                                value: p,
                                                child: Text(p.label,
                                                    overflow:
                                                        TextOverflow.ellipsis),
                                              ))
                                          .toList(),
                                      onChanged: (p) {
                                        if (p != null) {
                                          setState(() => _process = p);
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              OySlider(
                                label: 'Hardness (Shore A)',
                                valueText: '${_shoreA.round()}A',
                                value: _shoreA,
                                min: 20,
                                max: 100,
                                divisions: 80,
                                onChanged: (v) => setState(() {
                                  _shoreA = v;
                                  _syncEstimatedProperties();
                                }),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _modulusCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                              decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: 'Modulus (MPa)',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: _densityCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                              decimal: true),
                                      decoration: const InputDecoration(
                                        labelText: 'Density (g/cm³)',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _notesCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Notes (optional)',
                                  hintText: 'Supplier, block thickness, color…',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                              if (_formError != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _formError!,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: OyTheme.accentWarm,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: _handleAddMaterial,
                                icon: const Icon(Icons.add_rounded, size: 17),
                                label: const Text('Add to Library'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(
                      MaterialLibraryDialogResult(
                        materials: _materials,
                        selectedMaterialId: _selectedId,
                      ),
                    ),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
