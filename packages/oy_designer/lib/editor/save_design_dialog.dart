import 'package:flutter/material.dart';

import '../ui/oy_theme.dart';

/// Destination chosen when saving the active orthotic design.
enum SaveDesignTarget {
  libraryOnly,
  fileOnly,
  libraryAndFile,
}

class SaveDesignDialogResult {
  const SaveDesignDialogResult({
    required this.name,
    required this.notes,
    required this.target,
  });

  final String name;
  final String notes;
  final SaveDesignTarget target;
}

/// Dialog prompting for a design name, optional notes, and whether to save into
/// the Starter Library, export as a portable `.oydesign.json` file, or both.
class SaveDesignDialog extends StatefulWidget {
  const SaveDesignDialog({
    super.key,
    required this.initialName,
    this.initialNotes = '',
    this.canSaveToFile = true,
  });

  final String initialName;
  final String initialNotes;
  final bool canSaveToFile;

  @override
  State<SaveDesignDialog> createState() => _SaveDesignDialogState();
}

class _SaveDesignDialogState extends State<SaveDesignDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _notesCtrl = TextEditingController(text: widget.initialNotes);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _submit(SaveDesignTarget target) {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter a design name.');
      return;
    }
    Navigator.of(context).pop(
      SaveDesignDialogResult(
        name: name,
        notes: _notesCtrl.text.trim(),
        target: target,
      ),
    );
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
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.save_outlined, size: 20, color: OyTheme.accent),
                  SizedBox(width: 8),
                  Text(
                    'Save Insole Design',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: OyTheme.fg,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Saves all shaping parameters, active material, A4 contour, plantar pressure, 3D scan, and alignments.',
                style: TextStyle(fontSize: 12, color: OyTheme.muted),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Design Name',
                  hintText: 'e.g. Patient Ahmet — CNC EVA 80A',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Clinical / Workshop Notes (optional)',
                  hintText: 'Shoe model, arch adjustment notes, posting rationale…',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: OyTheme.accentWarm,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  if (widget.canSaveToFile)
                    OutlinedButton.icon(
                      onPressed: () => _submit(SaveDesignTarget.fileOnly),
                      icon: const Icon(Icons.file_download_outlined, size: 16),
                      label: const Text('Save File (.oydesign.json)'),
                    ),
                  FilledButton.icon(
                    onPressed: () => _submit(SaveDesignTarget.libraryOnly),
                    icon: const Icon(Icons.bookmarks_outlined, size: 16),
                    label: const Text('Save to Library'),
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
