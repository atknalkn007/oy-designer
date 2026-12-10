import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../model/design_project.dart';
import '../model/insole_templates.dart';
import '../ui/oy_theme.dart';

/// Full-workspace visual starter library for picking a built-in template,
/// reopening a saved design from the library, or opening a `.oydesign.json` file.
class TemplateLibraryView extends StatefulWidget {
  const TemplateLibraryView({
    super.key,
    required this.onSelectTemplate,
    required this.onStartCustom,
    this.savedDesigns = const [],
    this.onOpenSavedDesign,
    this.onDeleteSavedDesign,
    this.onOpenDesignFile,
    this.activeTemplateId,
    this.hasActiveSession = false,
    this.hasImportedData = false,
  });

  final ValueChanged<InsoleTemplate> onSelectTemplate;
  final VoidCallback onStartCustom;
  final List<SavedDesignProject> savedDesigns;
  final ValueChanged<SavedDesignProject>? onOpenSavedDesign;
  final ValueChanged<SavedDesignProject>? onDeleteSavedDesign;
  final VoidCallback? onOpenDesignFile;
  final String? activeTemplateId;
  final bool hasActiveSession;
  final bool hasImportedData;

  @override
  State<TemplateLibraryView> createState() => _TemplateLibraryViewState();
}

enum _LibraryFilter { all, saved, clinical, sports, daily }

class _TemplateLibraryViewState extends State<TemplateLibraryView> {
  _LibraryFilter _filter = _LibraryFilter.all;

  List<InsoleTemplate> get _filteredTemplates {
    return switch (_filter) {
      _LibraryFilter.saved => const [],
      _LibraryFilter.all => kInsoleTemplates,
      _LibraryFilter.clinical => kInsoleTemplates
          .where((t) => t.category == TemplateCategory.clinical)
          .toList(growable: false),
      _LibraryFilter.sports => kInsoleTemplates
          .where((t) => t.category == TemplateCategory.sports)
          .toList(growable: false),
      _LibraryFilter.daily => kInsoleTemplates
          .where((t) => t.category == TemplateCategory.daily)
          .toList(growable: false),
    };
  }

  List<SavedDesignProject> get _visibleSavedDesigns {
    if (_filter == _LibraryFilter.saved || _filter == _LibraryFilter.all) {
      return widget.savedDesigns;
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final templates = _filteredTemplates;
    final saved = _visibleSavedDesigns;
    final totalItems = saved.length + templates.length;

    return Container(
      color: OyTheme.bg,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.hasImportedData
                      ? 'Switching templates keeps your loaded A4 outline, pressure map, and 3D foot scan intact.'
                      : 'Select a starter insole template or saved design to load into the 3D Designer — add an A4 photo, pressure map, or 3D scan anytime.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: OyTheme.muted,
                  ),
                ),
              ),
              if (widget.onOpenDesignFile != null) ...[
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: widget.onOpenDesignFile,
                  icon: const Icon(Icons.folder_open_outlined, size: 16),
                  label: const Text('Open Design File'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
            // Category filter bar
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(
                    'All (${kInsoleTemplates.length + widget.savedDesigns.length})',
                  ),
                  selected: _filter == _LibraryFilter.all,
                  onSelected: (_) =>
                      setState(() => _filter = _LibraryFilter.all),
                ),
                ChoiceChip(
                  label: Text('Saved Designs (${widget.savedDesigns.length})'),
                  selected: _filter == _LibraryFilter.saved,
                  onSelected: (_) =>
                      setState(() => _filter = _LibraryFilter.saved),
                ),
                ChoiceChip(
                  label: Text(
                    'Clinical (${kInsoleTemplates.where((t) => t.category == TemplateCategory.clinical).length})',
                  ),
                  selected: _filter == _LibraryFilter.clinical,
                  onSelected: (_) =>
                      setState(() => _filter = _LibraryFilter.clinical),
                ),
                ChoiceChip(
                  label: Text(
                    'Sports (${kInsoleTemplates.where((t) => t.category == TemplateCategory.sports).length})',
                  ),
                  selected: _filter == _LibraryFilter.sports,
                  onSelected: (_) =>
                      setState(() => _filter = _LibraryFilter.sports),
                ),
                ChoiceChip(
                  label: Text(
                    'Daily & Dress (${kInsoleTemplates.where((t) => t.category == TemplateCategory.daily).length})',
                  ),
                  selected: _filter == _LibraryFilter.daily,
                  onSelected: (_) =>
                      setState(() => _filter = _LibraryFilter.daily),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // Responsive saved design + starter template card grid
            Expanded(
              child: totalItems == 0
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.bookmarks_outlined,
                              size: 40, color: OyTheme.muted),
                          const SizedBox(height: 10),
                          const Text(
                            'No saved designs yet.',
                            style: TextStyle(fontSize: 15, color: OyTheme.fg),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Use "Save Design" in the editor to store your custom designs here.',
                            style:
                                TextStyle(fontSize: 12.5, color: OyTheme.muted),
                          ),
                        ],
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final cols = constraints.maxWidth >= 1180
                            ? 4
                            : (constraints.maxWidth >= 820 ? 3 : 2);
                        return GridView.builder(
                          itemCount: totalItems,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: cols,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                            childAspectRatio: 0.94,
                          ),
                          itemBuilder: (context, index) {
                            if (index < saved.length) {
                              final proj = saved[index];
                              return _SavedDesignCard(
                                project: proj,
                                onOpen: () =>
                                    widget.onOpenSavedDesign?.call(proj),
                                onDelete: widget.onDeleteSavedDesign == null
                                    ? null
                                    : () =>
                                        widget.onDeleteSavedDesign!(proj),
                              );
                            }
                            final tpl = templates[index - saved.length];
                            return _TemplateCard(
                              template: tpl,
                              selected: tpl.id == widget.activeTemplateId,
                              onTap: () => widget.onSelectTemplate(tpl),
                            );
                          },
                        );
                      },
                    ),
          ),
        ],
      ),
    );
  }
}

class _SavedDesignCard extends StatefulWidget {
  const _SavedDesignCard({
    required this.project,
    required this.onOpen,
    this.onDelete,
  });

  final SavedDesignProject project;
  final VoidCallback onOpen;
  final VoidCallback? onDelete;

  @override
  State<_SavedDesignCard> createState() => _SavedDesignCardState();
}

class _SavedDesignCardState extends State<_SavedDesignCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.project;
    final o = p.orthotic;
    final isLattice = o.buildMode == BuildMode.gradedLattice;
    final accent = isLattice ? OyTheme.accent : OyTheme.accentWarm;
    final previewTpl = InsoleTemplate(
      id: p.id,
      name: p.name,
      tagline: '',
      description: '',
      category: TemplateCategory.clinical,
      tags: const [],
      buildMode: o.buildMode,
      insoleShape: o.insoleShape,
      baseThicknessMm: o.baseThicknessMm,
      forefootThicknessMm: o.forefootThicknessMm,
      archHeightMm: o.archHeightMm,
      archApexRatio: o.archApexRatio,
      archUndersideReliefMm: o.archUndersideReliefMm,
      heelCupDepthMm: o.heelCupDepthMm,
      heelReliefDepthMm: o.heelReliefDepthMm,
      metatarsalPadHeightMm: o.metatarsalPadHeightMm,
      rearfootPostingDeg: o.rearfootPostingDeg,
      forefootPostingDeg: o.forefootPostingDeg,
    );

    final badges = <String>[
      p.material.name,
      o.footSide.label,
      if (o.customOutline != null) 'A4 1:1',
      if (p.patient.importedPressure != null) 'Pressure',
      if (o.scanHeightField != null) '3D Scan',
    ];

    final dateLabel = p.savedAtIso.length >= 10
        ? p.savedAtIso.substring(0, 10)
        : p.savedAtIso;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onOpen,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: OyTheme.panel,
            border: Border.all(
              color: _hovered ? accent : OyTheme.border,
              width: _hovered ? 1.5 : 1.0,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.bookmark_rounded,
                      size: 13, color: OyTheme.accentWarm),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'SAVED · $dateLabel',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.9,
                        color: OyTheme.accentWarm,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.onDelete != null)
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: widget.onDelete,
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.delete_outline,
                            size: 16, color: OyTheme.muted),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                height: 76,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                decoration: BoxDecoration(
                  color: OyTheme.bg,
                  border: Border.all(color: OyTheme.border),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: CustomPaint(
                  painter: _TemplateProfilePainter(
                    template: previewTpl,
                    accent: accent,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                p.name,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: OyTheme.fg,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                '${isLattice ? '3D Lattice' : 'CNC Solid'} · ${p.material.name}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: accent,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Text(
                  p.notes.isNotEmpty
                      ? p.notes
                      : '${o.footLengthMm.round()} × ${o.footWidthMm.round()} mm · Arch ${o.archHeightMm.toStringAsFixed(1)} mm · Cup ${o.heelCupDepthMm.toStringAsFixed(1)} mm',
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: OyTheme.muted,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final tag in badges)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: OyTheme.bg,
                        border: Border.all(color: OyTheme.border),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        tag,
                        style: const TextStyle(
                            fontSize: 10, color: OyTheme.muted),
                      ),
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

class _TemplateCard extends StatefulWidget {
  const _TemplateCard({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final InsoleTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TemplateCard> createState() => _TemplateCardState();
}

class _TemplateCardState extends State<_TemplateCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.template;
    final isLattice = t.buildMode == BuildMode.gradedLattice;
    final accent = isLattice ? OyTheme.accent : OyTheme.accentWarm;
    final borderColor = widget.selected
        ? accent
        : (_hovered ? accent.withValues(alpha: 0.7) : OyTheme.border);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: OyTheme.panel,
            border: Border.all(
              color: borderColor,
              width: widget.selected ? 1.8 : 1.0,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Category & mode badge row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    t.category.label.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
                      color: OyTheme.muted,
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isLattice ? '3D Lattice' : 'CNC Solid',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Longitudinal cross-section silhouette preview
              Container(
                height: 76,
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                decoration: BoxDecoration(
                  color: OyTheme.bg,
                  border: Border.all(color: OyTheme.border),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: CustomPaint(
                  painter: _TemplateProfilePainter(
                    template: t,
                    accent: accent,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                t.name,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: OyTheme.fg,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                t.tagline,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: accent,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Text(
                  t.description,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.35,
                    color: OyTheme.muted,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 8),
              // Quick specs strip
              Text(
                _specsSummary(t),
                style: const TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'Consolas',
                  color: OyTheme.fg,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  for (final tag in t.tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: OyTheme.bg,
                        border: Border.all(color: OyTheme.border),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        tag,
                        style: const TextStyle(
                          fontSize: 10,
                          color: OyTheme.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _specsSummary(InsoleTemplate t) {
    final parts = <String>[
      'Base ${t.baseThicknessMm.toStringAsFixed(1)}mm',
      'Arch ${t.archHeightMm.toStringAsFixed(0)}mm',
      'Cup ${t.heelCupDepthMm.toStringAsFixed(0)}mm',
    ];
    if (t.rearfootPostingDeg.abs() >= 0.5) {
      final s = t.rearfootPostingDeg > 0 ? '+' : '';
      parts.add('Post $s${t.rearfootPostingDeg.toStringAsFixed(1)}°');
    } else if (t.heelReliefDepthMm >= 0.5) {
      parts.add('Heel -${t.heelReliefDepthMm.toStringAsFixed(1)}mm');
    } else if (t.metatarsalPadHeightMm >= 0.5) {
      parts.add('Met +${t.metatarsalPadHeightMm.toStringAsFixed(1)}mm');
    }
    return parts.join(' · ');
  }
}

/// Renders a dual preview for each template card:
/// - Left: authentic top-down asymmetric insole planform (Sneaker, Wide, Dress, or 3/4 Shell)
/// - Right: longitudinal side cross-section showing heel-to-forefoot thickness taper, arch,
///   heel cup, heel relief, met pad, and underside arch relief.
class _TemplateProfilePainter extends CustomPainter {
  _TemplateProfilePainter({
    required this.template,
    required this.accent,
  });

  final InsoleTemplate template;
  final Color accent;

  static double _hermite(double v, List<(double, double)> pts) {
    if (v <= pts.first.$1) return pts.first.$2;
    if (v >= pts.last.$1) return pts.last.$2;
    for (int i = 0; i < pts.length - 1; i++) {
      final (v0, y0) = pts[i];
      final (v1, y1) = pts[i + 1];
      if (v >= v0 && v <= v1) {
        final dv = v1 - v0;
        final t = (v - v0) / dv;
        final m0 = i == 0
            ? 0.0
            : (pts[i + 1].$2 - pts[i - 1].$2) /
                (pts[i + 1].$1 - pts[i - 1].$1) *
                dv;
        final m1 = i + 1 == pts.length - 1
            ? 0.0
            : (pts[i + 2].$2 - pts[i].$2) /
                (pts[i + 2].$1 - pts[i].$1) *
                dv;
        final t2 = t * t;
        final t3 = t2 * t;
        return (2 * t3 - 3 * t2 + 1) * y0 +
            (t3 - 2 * t2 + t) * m0 +
            (-2 * t3 + 3 * t2) * y1 +
            (t3 - t2) * m1;
      }
    }
    return pts.last.$2;
  }

  static (double, double) _bounds(double v, InsoleShape shape) {
    const sneakerLat = [
      (0.13, -0.340), (0.26, -0.345), (0.42, -0.375), (0.58, -0.450), (0.71, -0.475),
    ];
    const sneakerMed = [
      (0.13, 0.340), (0.25, 0.325), (0.38, 0.310), (0.54, 0.425), (0.71, 0.525),
    ];
    const wideLat = [
      (0.13, -0.360), (0.28, -0.375), (0.45, -0.415), (0.60, -0.475), (0.72, -0.495),
    ];
    const wideMed = [
      (0.13, 0.360), (0.26, 0.350), (0.40, 0.345), (0.56, 0.440), (0.72, 0.505),
    ];
    const dressLat = [
      (0.12, -0.310), (0.25, -0.315), (0.40, -0.335), (0.56, -0.425), (0.69, -0.470),
    ];
    const dressMed = [
      (0.12, 0.310), (0.25, 0.290), (0.38, 0.260), (0.54, 0.395), (0.69, 0.530),
    ];
    const shellLat = [
      (0.16, -0.350), (0.34, -0.365), (0.52, -0.410), (0.68, -0.460), (0.80, -0.480),
    ];
    const shellMed = [
      (0.16, 0.350), (0.34, 0.330), (0.50, 0.350), (0.66, 0.465), (0.80, 0.520),
    ];

    final (vh, hwh, vt, xApex, pMed, pLat, latPts, medPts) = switch (shape) {
      InsoleShape.sneaker => (0.13, 0.34, 0.71, 0.14, 2.35, 1.85, sneakerLat, sneakerMed),
      InsoleShape.wideComfort => (0.13, 0.36, 0.72, 0.11, 2.60, 2.15, wideLat, wideMed),
      InsoleShape.dressSlim => (0.12, 0.31, 0.69, 0.08, 2.10, 1.75, dressLat, dressMed),
      InsoleShape.threeQuarterShell => (0.16, 0.35, 0.80, 0.05, 2.70, 2.40, shellLat, shellMed),
    };

    if (v <= 0.0) return (0.0, 0.0);
    if (v >= 1.0) return (xApex, xApex);
    if (v < vh) {
      final s = (vh - v) / vh;
      final e = math.sqrt(math.max(0.0, 1.0 - s * s));
      return (-hwh * e, hwh * e);
    }
    if (v > vt) {
      final s = ((v - vt) / (1.0 - vt)).clamp(0.0, 1.0);
      final eMed = math.pow(math.max(0.0, 1.0 - math.pow(s, pMed)), 1.0 / pMed).toDouble();
      final eLat = math.pow(math.max(0.0, 1.0 - math.pow(s, pLat)), 1.0 / pLat).toDouble();
      return (
        xApex + (latPts.last.$2 - xApex) * eLat,
        xApex + (medPts.last.$2 - xApex) * eMed,
      );
    }
    return (_hermite(v, latPts), _hermite(v, medPts));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = template;
    final planW = (size.height * 0.44).clamp(28.0, 44.0);
    final gap = 10.0;

    // 1. Left: Top-down real asymmetric insole silhouette (Right foot: medial on left)
    _paintPlanform(canvas, Rect.fromLTWH(2, 0, planW, size.height), t);

    // 2. Right: Side longitudinal cross-section profile
    final sideRect = Rect.fromLTWH(
      planW + gap,
      0,
      math.max(40.0, size.width - planW - gap),
      size.height,
    );
    _paintSideProfile(canvas, sideRect, t);
  }

  void _paintPlanform(Canvas canvas, Rect rect, InsoleTemplate t) {
    final is34 = t.insoleShape == InsoleShape.threeQuarterShell;
    final lenPx = rect.height * (is34 ? 0.74 : 0.96);
    final widPx = rect.width * 0.88;
    final cx = rect.center.dx;
    final heelY = rect.bottom - 1.0;

    const steps = 40;
    final leftPts = <Offset>[];
    final rightPts = <Offset>[];
    for (int i = 0; i <= steps; i++) {
      final v = i / steps;
      final (xl, xm) = _bounds(v, t.insoleShape);
      final y = heelY - v * lenPx;
      // Right foot top-down: medial = -X (left), lateral = +X (right)
      leftPts.add(Offset(cx - xm * widPx, y));
      rightPts.add(Offset(cx - xl * widPx, y));
    }

    final path = Path()..moveTo(leftPts.first.dx, leftPts.first.dy);
    for (final p in leftPts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    for (final p in rightPts.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..color = accent.withValues(alpha: 0.20)
        ..style = PaintingStyle.fill,
    );

    // Highlight key clinical zones inside the planform (arch, heel relief, met pad)
    canvas.save();
    canvas.clipPath(path);
    final archY = heelY - (is34 ? t.archApexRatio / 0.72 : t.archApexRatio) * lenPx;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx - widPx * 0.24, archY),
        width: widPx * 0.50,
        height: lenPx * 0.26,
      ),
      Paint()..color = accent.withValues(alpha: 0.28),
    );
    if (t.heelReliefDepthMm > 0.5) {
      canvas.drawCircle(
        Offset(cx, heelY - lenPx * (is34 ? 0.20 : 0.14)),
        widPx * 0.16,
        Paint()..color = OyTheme.accentWarm.withValues(alpha: 0.55),
      );
    }
    if (t.metatarsalPadHeightMm > 0.5 && !is34) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, heelY - lenPx * 0.61),
          width: widPx * 0.36,
          height: lenPx * 0.12,
        ),
        Paint()..color = OyTheme.accentWarm.withValues(alpha: 0.50),
      );
    }
    canvas.restore();

    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..strokeWidth = 1.4
        ..style = PaintingStyle.stroke,
    );
  }

  void _paintSideProfile(Canvas canvas, Rect rect, InsoleTemplate t) {
    const samples = 64;
    const maxDisplayMm = 32.0;
    final is34 = t.insoleShape == InsoleShape.threeQuarterShell;
    final drawW = rect.width * (is34 ? 0.74 : 1.0);

    final topPts = <Offset>[];
    final botPts = <Offset>[];

    for (int i = 0; i <= samples; i++) {
      final vShape = i / samples;
      final v = is34 ? vShape * 0.72 : vShape;
      final x = rect.left + vShape * drawW;

      final taperT = ((v - 0.52) / 0.28).clamp(0.0, 1.0);
      final taperS = taperT * taperT * (3.0 - 2.0 * taperT);
      var base = t.baseThicknessMm +
          (t.forefootThicknessMm - t.baseThicknessMm) * taperS;

      if (is34) {
        final bevT = ((vShape - 0.80) / 0.20).clamp(0.0, 1.0);
        final bevS = bevT * bevT * (3.0 - 2.0 * bevT);
        base = base + (2.2 - base) * bevS;
      }

      final arch = t.archHeightMm *
          math.exp(-math.pow(v - t.archApexRatio, 2) / 0.024) *
          0.78;
      final heelRim = t.heelCupDepthMm *
          math.exp(-math.pow(v - 0.08, 2) / 0.012) *
          (v < 0.14 ? 0.85 : 0.25);
      final heelRelief = t.heelReliefDepthMm *
          math.exp(-0.5 * math.pow((v - 0.15) / 0.048, 2));
      final metPad = t.metatarsalPadHeightMm *
          math.exp(-0.5 * math.pow((v - 0.62) / 0.068, 2));

      final zTop = (base + arch + heelRim + metPad - heelRelief)
          .clamp(2.0, maxDisplayMm);
      final zBot = t.archUndersideReliefMm > 0.1
          ? (t.archUndersideReliefMm *
                  math.exp(-math.pow(v - t.archApexRatio, 2) / 0.020) *
                  0.8)
              .clamp(0.0, zTop - 2.2)
          : 0.0;

      final yTop = rect.bottom - (zTop / maxDisplayMm) * (rect.height - 4);
      final yBot = rect.bottom - (zBot / maxDisplayMm) * (rect.height - 4);
      topPts.add(Offset(x, yTop));
      botPts.add(Offset(x, yBot));
    }

    canvas.drawLine(
      Offset(rect.left, rect.bottom),
      Offset(rect.right, rect.bottom),
      Paint()
        ..color = OyTheme.border
        ..strokeWidth = 1.0,
    );

    final path = Path()..moveTo(topPts.first.dx, topPts.first.dy);
    for (final p in topPts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    for (final p in botPts.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();

    canvas.drawPath(
      path,
      Paint()
        ..color = accent.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill,
    );

    if (t.buildMode == BuildMode.gradedLattice) {
      canvas.save();
      canvas.clipPath(path);
      final hatchPaint = Paint()
        ..color = accent.withValues(alpha: 0.28)
        ..strokeWidth = 0.8;
      for (double x = rect.left - rect.height;
          x < rect.right + rect.height;
          x += 9) {
        canvas.drawLine(
          Offset(x, rect.bottom),
          Offset(x + rect.height * 0.65, rect.top),
          hatchPaint,
        );
        canvas.drawLine(
          Offset(x + rect.height * 0.65, rect.bottom),
          Offset(x, rect.top),
          hatchPaint,
        );
      }
      canvas.restore();
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = accent
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _TemplateProfilePainter oldDelegate) {
    return oldDelegate.template.id != template.id ||
        oldDelegate.template.insoleShape != template.insoleShape;
  }
}
