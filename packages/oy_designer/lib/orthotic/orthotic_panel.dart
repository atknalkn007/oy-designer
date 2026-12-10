import 'package:flutter/material.dart';

import '../model/design_models.dart';
import '../model/material_library.dart';
import '../model/prescription_input.dart';
import '../ui/oy_theme.dart';

/// Minimal OY Dashboard clinical orthotic parameter panel with simultaneous
/// Left ("Sol") and Right ("Sağ") controls:
/// 1. Malzeme Seçimi (Konfor Yumuşak / Ortopedik Orta-Sert + Material Library)
/// 2. Kavisler (Medial Ark L/R + Lateral Ark -2..+4 mm chips L/R)
/// 3. Topuk Yüksekliği / Heel Cup (Standart 5 mm or custom mm)
/// 4. Basış Problemleri (Pronasyon/Valgus & Supinasyon/Varus L/R + Reference Table)
/// 5. Duvarlar / Ark Bölgesi (İç Duvar Medial Flange & Dış Duvar Lateral Flange L/R)
/// 6. Pedler (Metatarsal Ped & Heel Ped L/R)
/// 7. Kalıp & İleri Ayarlar (shape, dimensions, thickness, underside relief)
///
/// Knows no lattice/.
class OrthoticPanel extends StatefulWidget {
  const OrthoticPanel({
    super.key,
    required this.prescription,
    required this.onPrescriptionChanged,
    required this.sharedParams,
    required this.onSharedGeometryChanged,
    required this.materials,
    required this.selectedMaterial,
    required this.onMaterialSelected,
    required this.onManageMaterials,
    this.isA4Outline = false,
    this.onResetCustomOutline,
  });

  final OyPrescriptionInput prescription;
  final ValueChanged<OyPrescriptionInput> onPrescriptionChanged;
  final OrthoticParams sharedParams;
  final ValueChanged<OrthoticParams> onSharedGeometryChanged;
  final List<MaterialSpec> materials;
  final MaterialSpec selectedMaterial;
  final ValueChanged<MaterialSpec> onMaterialSelected;
  final VoidCallback onManageMaterials;
  final bool isA4Outline;
  final VoidCallback? onResetCustomOutline;

  @override
  State<OrthoticPanel> createState() => _OrthoticPanelState();
}

class _OrthoticPanelState extends State<OrthoticPanel> {
  static const List<double> _kLateralArchStepsMm = [-2, -1, 0, 1, 2, 3, 4];

  late final TextEditingController _heelCupCtrl;
  final FocusNode _heelCupFocus = FocusNode();
  bool _showWedgeTable = false;
  bool _showAdvancedGeometry = false;

  String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.04) return v.round().toString();
    return v.toStringAsFixed(1);
  }

  @override
  void initState() {
    super.initState();
    _heelCupCtrl = TextEditingController(
      text: _fmtNum(widget.prescription.heelCupHeightMm),
    );
  }

  @override
  void didUpdateWidget(covariant OrthoticPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_heelCupFocus.hasFocus &&
        (oldWidget.prescription.heelCupHeightMm -
                    widget.prescription.heelCupHeightMm)
                .abs() >
            1e-3) {
      _heelCupCtrl.text = _fmtNum(widget.prescription.heelCupHeightMm);
    }
  }

  @override
  void dispose() {
    _heelCupCtrl.dispose();
    _heelCupFocus.dispose();
    super.dispose();
  }

  OyPrescriptionInput get _rx => widget.prescription;
  OrthoticParams get _shared => widget.sharedParams;

  void _emit(OyPrescriptionInput next) => widget.onPrescriptionChanged(next);

  @override
  Widget build(BuildContext context) {
    final compatible = widget.materials
        .where((m) => m.supports(_shared.buildMode))
        .toList();
    final dropdownItems =
        compatible.isNotEmpty ? compatible : widget.materials;
    final activeInList =
        dropdownItems.any((m) => m.id == widget.selectedMaterial.id)
            ? widget.selectedMaterial.id
            : dropdownItems.first.id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. MALZEME SEÇİMİ
        OySectionCard(
          title: 'Malzeme Seçimi',
          subtitle: 'Üretim tipi ve malzeme sertlik karakterini seçin.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<BuildMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: BuildMode.cncSolid,
                    label: Text('CNC Solid'),
                  ),
                  ButtonSegment(
                    value: BuildMode.gradedLattice,
                    label: Text('3D Lattice'),
                  ),
                ],
                selected: {_shared.buildMode},
                onSelectionChanged: (s) {
                  widget.onSharedGeometryChanged(
                    _shared.copyWith(buildMode: s.first),
                  );
                },
              ),
              const SizedBox(height: 10),
              _MaterialPreferenceCard(
                pref: MaterialPreference.comfortSoft,
                icon: Icons.spa_outlined,
                selected:
                    _rx.materialPreference == MaterialPreference.comfortSoft,
                onTap: () => _emit(
                  _rx.copyWith(
                    materialPreference: MaterialPreference.comfortSoft,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _MaterialPreferenceCard(
                pref: MaterialPreference.orthopedicSupport,
                icon: Icons.shield_outlined,
                selected: _rx.materialPreference ==
                    MaterialPreference.orthopedicSupport,
                onTap: () => _emit(
                  _rx.copyWith(
                    materialPreference: MaterialPreference.orthopedicSupport,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('${_shared.buildMode.name}_$activeInList'),
                      initialValue: activeInList,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: _shared.buildMode == BuildMode.cncSolid
                            ? 'CNC Malzeme'
                            : '3D Baskı Malzeme',
                      ),
                      items: dropdownItems
                          .map(
                            (m) => DropdownMenuItem(
                              value: m.id,
                              child: Text(
                                '${m.name} (${m.shoreHardness.round()}A)',
                                style: const TextStyle(fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (id) {
                        if (id == null) return;
                        final found = dropdownItems.firstWhere(
                          (m) => m.id == id,
                          orElse: () => widget.selectedMaterial,
                        );
                        widget.onMaterialSelected(found);
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    tooltip: 'Malzeme Kütüphanesi (EVA / TPU Ekle-Çıkar)',
                    onPressed: widget.onManageMaterials,
                    icon: const Icon(Icons.science_outlined, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                widget.selectedMaterial.shortSpec,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'Consolas',
                  color: OyTheme.muted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 2. KAVİSLER
        OySectionCard(
          title: 'Kavisler',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OyDualNumericField(
                label: 'Medial Ark',
                hint: 'İç kavis yüksekliğini milimetre cinsinden giriniz.',
                leftValue: _rx.left.medialArchMm,
                rightValue: _rx.right.medialArchMm,
                unit: 'mm',
                min: 0.0,
                max: 28.0,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(medialArchMm: v)),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(medialArchMm: v)),
                ),
              ),
              const Divider(height: 18),
              const Text(
                'Lateral Ark',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: OyTheme.fg,
                ),
              ),
              const SizedBox(height: 1),
              const Text(
                'Dış kavisi yükseltmek ya da kısaltmak için değer seçiniz.',
                style: TextStyle(fontSize: 10.5, color: OyTheme.muted),
              ),
              const SizedBox(height: 8),
              _LateralArchChipRow(
                sideLabel: 'Sol',
                valueMm: _rx.left.lateralArchMm,
                steps: _kLateralArchStepsMm,
                onSelected: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(lateralArchMm: v)),
                ),
              ),
              const SizedBox(height: 6),
              _LateralArchChipRow(
                sideLabel: 'Sağ',
                valueMm: _rx.right.lateralArchMm,
                steps: _kLateralArchStepsMm,
                onSelected: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(lateralArchMm: v)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 3. TOPUK YÜKSEKLİĞİ (HEEL CUP)
        OySectionCard(
          title: 'Topuk Yüksekliği (Heel Cup)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ClinicalCheckTile(
                title: 'Standart 5 mm kullan',
                subtitle: 'Topukta bir sorun gözlenmemiştir.',
                value: _rx.useStandardHeelCup,
                onChanged: (v) => _emit(
                  _rx.copyWith(useStandardHeelCup: v),
                ),
              ),
              if (!_rx.useStandardHeelCup) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _heelCupCtrl,
                  focusNode: _heelCupFocus,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 12.5, color: OyTheme.fg),
                  decoration: const InputDecoration(
                    labelText: 'Özel Topuk Yüksekliği',
                    suffixText: 'mm',
                  ),
                  onChanged: (raw) {
                    final parsed =
                        double.tryParse(raw.trim().replaceAll(',', '.'));
                    if (parsed != null) {
                      _emit(
                        _rx.copyWith(heelCupHeightMm: parsed.clamp(0.0, 18.0)),
                      );
                    }
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 4. BASIŞ PROBLEMLERİ
        OySectionCard(
          title: 'Basış Problemleri',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ClinicalCheckTile(
                title: 'İçe ya da dışa basma (Valgus/Varus) gözlemlenmemiştir.',
                value: _rx.noPostingObserved,
                onChanged: (v) => _emit(_rx.copyWith(noPostingObserved: v)),
              ),
              const SizedBox(height: 10),
              OyDualNumericField(
                label: 'İçe Basma / Pronasyon (Valgus)',
                hint: 'Gerekli topuk kamasını derece cinsinden giriniz.',
                leftValue: _rx.left.pronationValgusDeg,
                rightValue: _rx.right.pronationValgusDeg,
                unit: '°',
                min: 0.0,
                max: 8.0,
                enabled: !_rx.noPostingObserved,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(
                    left: _rx.left.copyWith(
                      pronationValgusDeg: v,
                      supinationVarusDeg:
                          v > 0.01 ? 0.0 : _rx.left.supinationVarusDeg,
                    ),
                  ),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(
                    right: _rx.right.copyWith(
                      pronationValgusDeg: v,
                      supinationVarusDeg:
                          v > 0.01 ? 0.0 : _rx.right.supinationVarusDeg,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              OyDualNumericField(
                label: 'Dışa Basma / Supinasyon (Varus)',
                hint: 'Gerekli topuk kamasını derece cinsinden giriniz.',
                leftValue: _rx.left.supinationVarusDeg,
                rightValue: _rx.right.supinationVarusDeg,
                unit: '°',
                min: 0.0,
                max: 8.0,
                enabled: !_rx.noPostingObserved,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(
                    left: _rx.left.copyWith(
                      supinationVarusDeg: v,
                      pronationValgusDeg:
                          v > 0.01 ? 0.0 : _rx.left.pronationValgusDeg,
                    ),
                  ),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(
                    right: _rx.right.copyWith(
                      supinationVarusDeg: v,
                      pronationValgusDeg:
                          v > 0.01 ? 0.0 : _rx.right.pronationValgusDeg,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Collapsible Kama Açısı Referans Tablosu
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () =>
                    setState(() => _showWedgeTable = !_showWedgeTable),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: OyTheme.bg,
                    border: Border.all(color: OyTheme.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.straighten_rounded,
                        size: 14,
                        color: OyTheme.accent,
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'Kama Açısı Referans Tablosu',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: OyTheme.fg,
                          ),
                        ),
                      ),
                      Icon(
                        _showWedgeTable
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: OyTheme.muted,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showWedgeTable) ...[
                const SizedBox(height: 6),
                const _WedgeReferenceTable(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 5. DUVARLAR (ARK BÖLGESİ)
        OySectionCard(
          title: 'Duvarlar (Ark Bölgesi)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ClinicalCheckTile(
                title: 'İçe ya da dış kama gereksinimi gözlemlenmemiştir.',
                value: _rx.noFlangeObserved,
                onChanged: (v) => _emit(_rx.copyWith(noFlangeObserved: v)),
              ),
              const SizedBox(height: 10),
              OyDualNumericField(
                label: 'İç Duvar (Medial Flange)',
                hint: 'Gerekli kamayı milimetre cinsinden giriniz.',
                leftValue: _rx.left.medialFlangeMm,
                rightValue: _rx.right.medialFlangeMm,
                unit: 'mm',
                min: 0.0,
                max: 14.0,
                enabled: !_rx.noFlangeObserved,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(medialFlangeMm: v)),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(medialFlangeMm: v)),
                ),
              ),
              const SizedBox(height: 10),
              OyDualNumericField(
                label: 'Dış Duvar (Lateral Flange)',
                hint: 'Gerekli kamayı milimetre cinsinden giriniz.',
                leftValue: _rx.left.lateralFlangeMm,
                rightValue: _rx.right.lateralFlangeMm,
                unit: 'mm',
                min: 0.0,
                max: 14.0,
                enabled: !_rx.noFlangeObserved,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(lateralFlangeMm: v)),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(lateralFlangeMm: v)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 6. PEDLER
        OySectionCard(
          title: 'Pedler',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OyDualNumericField(
                label: 'Tarak Kemiği Yastığı (Metatarsal Ped)',
                hint: 'Gerekli yükseltiyi milimetre cinsinden giriniz.',
                leftValue: _rx.left.metatarsalPadMm,
                rightValue: _rx.right.metatarsalPadMm,
                unit: 'mm',
                min: 0.0,
                max: 10.0,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(metatarsalPadMm: v)),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(metatarsalPadMm: v)),
                ),
              ),
              const SizedBox(height: 10),
              OyDualNumericField(
                label: 'Topuk Yastığı (Heel Ped)',
                hint: 'Gerekli yükseltiyi milimetre cinsinden giriniz.',
                leftValue: _rx.left.heelPadMm,
                rightValue: _rx.right.heelPadMm,
                unit: 'mm',
                min: 0.0,
                max: 10.0,
                onLeftChanged: (v) => _emit(
                  _rx.copyWith(left: _rx.left.copyWith(heelPadMm: v)),
                ),
                onRightChanged: (v) => _emit(
                  _rx.copyWith(right: _rx.right.copyWith(heelPadMm: v)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 7. KALIP & İLERİ AYARLAR (Collapsible)
        Container(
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
                onTap: () => setState(
                  () => _showAdvancedGeometry = !_showAdvancedGeometry,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Kalıp Ölçüleri & İleri Ayarlar',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: OyTheme.fg,
                          ),
                        ),
                      ),
                      Text(
                        '${_shared.footLengthMm.round()}×${_shared.footWidthMm.round()} mm',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'Consolas',
                          color: OyTheme.muted,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _showAdvancedGeometry
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: OyTheme.muted,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAdvancedGeometry) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_shared.customOutline == null) ...[
                        SegmentedButton<InsoleShape>(
                          showSelectedIcon: false,
                          style: SegmentedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            textStyle: const TextStyle(fontSize: 11),
                          ),
                          segments: InsoleShape.values
                              .map(
                                (s) => ButtonSegment(
                                  value: s,
                                  label: Text(s.label),
                                ),
                              )
                              .toList(),
                          selected: {_shared.insoleShape},
                          onSelectionChanged: (s) =>
                              widget.onSharedGeometryChanged(
                            _shared.copyWith(insoleShape: s.first),
                          ),
                        ),
                        const SizedBox(height: 8),
                        OySlider(
                          label: _shared.insoleShape ==
                                  InsoleShape.threeQuarterShell
                              ? 'Kalıp boyu (3/4)'
                              : 'İç taban uzunluğu',
                          valueText: _shared.insoleShape ==
                                  InsoleShape.threeQuarterShell
                              ? '${(_shared.footLengthMm * 0.72).round()} / ${_shared.footLengthMm.round()} mm'
                              : '${_shared.footLengthMm.round()} mm',
                          value: _shared.footLengthMm,
                          min: 200,
                          max: 310,
                          onChanged: (v) => widget.onSharedGeometryChanged(
                            _shared.copyWith(footLengthMm: v),
                          ),
                        ),
                        OySlider(
                          label: 'İç taban genişliği',
                          valueText: '${_shared.footWidthMm.round()} mm',
                          value: _shared.footWidthMm,
                          min: 70,
                          max: 115,
                          onChanged: (v) => widget.onSharedGeometryChanged(
                            _shared.copyWith(footWidthMm: v),
                          ),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${widget.isA4Outline ? '1:1 A4 kontur' : 'Özel kontur'} (${_shared.customOutline!.lengthMm.toStringAsFixed(1)} × ${_shared.customOutline!.widthMm.toStringAsFixed(1)} mm)',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: OyTheme.accentDark,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (widget.onResetCustomOutline != null)
                              TextButton(
                                onPressed: widget.onResetCustomOutline,
                                child: const Text('Sıfırla',
                                    style: TextStyle(fontSize: 11)),
                              ),
                          ],
                        ),
                      ],
                      const Divider(height: 14),
                      OySlider(
                        label: 'Taban kalınlığı (topuk / orta)',
                        valueText:
                            '${_shared.baseThicknessMm.toStringAsFixed(1)} mm',
                        value: _shared.baseThicknessMm,
                        min: 4.0,
                        max: 14.0,
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(
                            baseThicknessMm: v,
                            forefootThicknessMm:
                                _shared.forefootThicknessMm > v
                                    ? v
                                    : _shared.forefootThicknessMm,
                          ),
                        ),
                      ),
                      OySlider(
                        label: 'Ön ayak kalınlığı (incelme)',
                        valueText:
                            '${_shared.forefootThicknessMm.toStringAsFixed(1)} mm',
                        value: _shared.forefootThicknessMm
                            .clamp(2.0, _shared.baseThicknessMm),
                        min: 2.0,
                        max: _shared.baseThicknessMm.clamp(2.5, 14.0),
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(forefootThicknessMm: v),
                        ),
                      ),
                      OySlider(
                        label: 'Ark tepe noktası',
                        valueText: '${(_shared.archApexRatio * 100).round()}%',
                        value: _shared.archApexRatio,
                        min: 0.34,
                        max: 0.50,
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(archApexRatio: v),
                        ),
                      ),
                      OySlider(
                        label: 'Ark altı boşaltma (ayakkabı çıkıntısı)',
                        valueText:
                            '${_shared.archUndersideReliefMm.toStringAsFixed(1)} mm',
                        value: _shared.archUndersideReliefMm,
                        min: 0.0,
                        max: 12.0,
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(archUndersideReliefMm: v),
                        ),
                      ),
                      OySlider(
                        label: 'Topuk dikeni boşaltma (Heel relief)',
                        valueText:
                            '${_shared.heelReliefDepthMm.toStringAsFixed(1)} mm',
                        value: _shared.heelReliefDepthMm,
                        min: 0.0,
                        max: 6.0,
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(heelReliefDepthMm: v),
                        ),
                      ),
                      OySlider(
                        label: 'Ön ayak kaması (Forefoot posting)',
                        valueText:
                            '${_shared.forefootPostingDeg >= 0 ? '+' : ''}${_shared.forefootPostingDeg.toStringAsFixed(1)}°',
                        value: _shared.forefootPostingDeg,
                        min: -8.0,
                        max: 8.0,
                        onChanged: (v) => widget.onSharedGeometryChanged(
                          _shared.copyWith(forefootPostingDeg: v),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _MaterialPreferenceCard extends StatelessWidget {
  const _MaterialPreferenceCard({
    required this.pref,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final MaterialPreference pref;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? OyTheme.accentSoft.withValues(alpha: 0.65) : OyTheme.bg,
          border: Border.all(
            color: selected ? OyTheme.accent : OyTheme.border,
            width: selected ? 1.5 : 1.0,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 18,
              color: selected ? OyTheme.accent : OyTheme.muted,
            ),
            const SizedBox(width: 8),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: selected ? OyTheme.accentSoft : OyTheme.panel,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 15,
                color: selected ? OyTheme.accentDark : OyTheme.muted,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pref.title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? OyTheme.accentDark : OyTheme.fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pref.description,
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      color: OyTheme.muted,
                    ),
                  ),
                  if (selected) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: OyTheme.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Seçili malzeme',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: OyTheme.accentDark,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LateralArchChipRow extends StatelessWidget {
  const _LateralArchChipRow({
    required this.sideLabel,
    required this.valueMm,
    required this.steps,
    required this.onSelected,
  });

  final String sideLabel;
  final double valueMm;
  final List<double> steps;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 28,
          child: Text(
            sideLabel,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: OyTheme.fg,
            ),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final step in steps)
                _LateralStepChip(
                  stepMm: step,
                  selected: (valueMm - step).abs() < 0.25,
                  onTap: () => onSelected(step),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LateralStepChip extends StatelessWidget {
  const _LateralStepChip({
    required this.stepMm,
    required this.selected,
    required this.onTap,
  });

  final double stepMm;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final i = stepMm.round();
    final label = i > 0 ? '+$i' : '$i';
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? OyTheme.accent : OyTheme.panel,
          border: Border.all(
            color: selected ? OyTheme.accent : OyTheme.border,
          ),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              const Icon(Icons.check_rounded, size: 11, color: Colors.white),
              const SizedBox(width: 2),
            ],
            Text(
              '$label mm',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : OyTheme.fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClinicalCheckTile extends StatelessWidget {
  const _ClinicalCheckTile({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: value ? OyTheme.accentSoft.withValues(alpha: 0.45) : OyTheme.bg,
          border: Border.all(
            color: value ? OyTheme.accent.withValues(alpha: 0.45) : OyTheme.border,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: OyTheme.fg,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: OyTheme.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WedgeReferenceTable extends StatelessWidget {
  const _WedgeReferenceTable();

  static const _rows = [
    ['1°', '0.9 mm', '1.0 mm', '1.2 mm'],
    ['2°', '1.7 mm', '2.1 mm', '2.4 mm'],
    ['3°', '2.6 mm', '3.1 mm', '3.7 mm'],
    ['4°', '3.5 mm', '4.2 mm', '4.9 mm'],
  ];

  @override
  Widget build(BuildContext context) {
    const headerStyle = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      color: OyTheme.accentDark,
    );
    const cellStyle = TextStyle(
      fontSize: 10.5,
      fontFamily: 'Consolas',
      color: OyTheme.fg,
    );

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: OyTheme.panel,
        border: Border.all(color: OyTheme.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(0.75),
          1: FlexColumnWidth(1.0),
          2: FlexColumnWidth(1.0),
          3: FlexColumnWidth(1.0),
        },
        children: [
          const TableRow(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: OyTheme.border)),
            ),
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: 5),
                child: Text('Açı', style: headerStyle),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: 5),
                child: Text('Dar (50)', style: headerStyle),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: 5),
                child: Text('Ort (60)', style: headerStyle),
              ),
              Padding(
                padding: EdgeInsets.only(bottom: 5),
                child: Text('Geniş', style: headerStyle),
              ),
            ],
          ),
          for (final r in _rows)
            TableRow(
              children: [
                for (final cell in r)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(cell, style: cellStyle),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
