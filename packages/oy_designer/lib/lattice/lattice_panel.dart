import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../ui/oy_theme.dart';

/// Graded lattice parameter controls. Knows no capture, scan, or orthotic.
class LatticePanel extends StatelessWidget {
  const LatticePanel({
    super.key,
    required this.params,
    required this.onChanged,
  });

  final LatticeParams params;
  final ValueChanged<LatticeParams> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OySectionHeader('3 · Graded Lattice (3D Print)'),
        SegmentedButton<LatticeGoal>(
          segments: const [
            ButtonSegment(value: LatticeGoal.comfort, label: Text('Comfort')),
            ButtonSegment(value: LatticeGoal.support, label: Text('Support')),
          ],
          selected: {params.goal},
          onSelectionChanged: (s) => onChanged(params.copyWith(goal: s.first)),
        ),
        const SizedBox(height: 8),
        SegmentedButton<LatticeIteration>(
          segments: LatticeIteration.values
              .map((it) => ButtonSegment(value: it, label: Text(it.label)))
              .toList(),
          selected: {params.iteration},
          onSelectionChanged: (s) => onChanged(params.copyWith(iteration: s.first)),
        ),
        const SizedBox(height: 8),
        OySlider(
          label: 'Export STL resolution',
          valueText: '${params.voxelSizeMm.toStringAsFixed(2)} mm',
          value: params.voxelSizeMm,
          min: 0.4,
          max: 1.0,
          divisions: 12,
          onChanged: (v) => onChanged(params.copyWith(voxelSizeMm: v)),
        ),
        const Text(
          '0.45–0.60 mm recommended for watertight TPU printing.',
          style: TextStyle(fontSize: 11, color: OyTheme.muted),
        ),
      ],
    );
  }
}
