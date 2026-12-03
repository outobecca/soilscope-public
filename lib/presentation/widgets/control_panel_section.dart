import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/biophysics_utils.dart';
import '../../core/model_config.dart';
import '../../l10n/app_localizations.dart';
import '../../domain/models/soil_layer.dart';
import '../providers/simulation_provider.dart';
import '../providers/simulation_session_provider.dart';
import 'controls/slider_control.dart';
import 'diagrams/soil_texture_triangle.dart';
import 'controls/atmosphere_informatics_view.dart';

class ControlPanelSection extends ConsumerWidget {
  const ControlPanelSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watch only the layer list: plants, clock, weather and score updates no
    // longer rebuild thirty sliders five times a second. Use the displayed
    // snapshot so the sidebar agrees with the canvas while scrubbing; editing
    // a value returns the whole app to the live run.
    final layers = ref.watch(
      displayedSimulationStateProvider.select((s) => s.profile.layers),
    );
    final session = ref.watch(simulationSessionProvider);
    final selectedId = session.selectedLayerId;
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    // Provide a Material ancestor inside the sidebar's decorated container so
    // the nested ExpansionTiles can paint ink without a debug assertion.
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Layer Quick Selector Bar
          _buildLayerSelector(context, ref, layers, selectedId, l10n, theme),
          const SizedBox(height: 16),

          // 2. Section Content
          if (selectedId == "atmosphere")
            _buildAtmosphereSection(context, l10n)
          else if (selectedId != null)
            _buildLayerProperties(context, ref, layers, selectedId, theme, l10n)
          else
            _buildEmptyState(context, ref, layers, theme, l10n),
        ],
      ),
    );
  }

  Widget _buildLayerSelector(
    BuildContext context,
    WidgetRef ref,
    List<SoilLayer> layers,
    String? selectedId,
    AppLocalizations l10n,
    ThemeData theme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.layerControls.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.bold,
            letterSpacing: 1.2,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: Text(l10n.atmosphere),
                avatar: const Icon(Icons.cloud_outlined, size: 16),
                selected: selectedId == 'atmosphere',
                onSelected: (selected) {
                  ref
                      .read(simulationSessionProvider.notifier)
                      .selectLayer(selected ? 'atmosphere' : null);
                },
                visualDensity: VisualDensity.compact,
              ),
              const SizedBox(width: 6),
              ...layers.map((l) {
                final isSel = selectedId == l.id;
                return Padding(
                  padding: const EdgeInsets.only(right: 6.0),
                  child: ChoiceChip(
                    label: Text(l.name.isNotEmpty ? l.name : '${l10n.layerLabel} ${l.id}'),
                    avatar: Icon(
                      Icons.layers_rounded,
                      size: 16,
                      color: Color(l.colorValue),
                    ),
                    selected: isSel,
                    onSelected: (selected) {
                      ref
                          .read(simulationSessionProvider.notifier)
                          .selectLayer(selected ? l.id : null);
                    },
                    visualDensity: VisualDensity.compact,
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAtmosphereSection(BuildContext context, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.cloud_outlined, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.atmosphere,
                style: Theme.of(context).textTheme.titleMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const AtmosphereInformaticsView(),
        const SizedBox(height: 16),
      ],
    );
  }

  SoilLayer _applyTextureUpdate(
    SoilLayer l,
    double sand,
    double silt,
    double clay,
  ) {
    final texture = BiophysicsUtils.getSoilTextureClass(sand, silt, clay);
    final vg = BiophysicsUtils.getVGParams(texture);
    final nextPorosity = vg.thetaS.clamp(0.25, 0.65);
    final nextThetaR = vg.thetaR.clamp(0.01, nextPorosity - 0.02);
    final nextCec = (clay * 45.0 + l.organicCarbon * 0.4).clamp(2.0, 50.0);
    final next = l.copyWith(
      sandFraction: sand,
      siltFraction: silt,
      clayFraction: clay,
      porosity: nextPorosity,
      thetaR: nextThetaR,
      vgAlpha: vg.alpha,
      vgN: vg.n,
      kSat: vg.kSat,
      cec: nextCec,
      waterContent: l.waterContent.clamp(nextThetaR + 0.001, nextPorosity),
    );
    return next.copyWith(ec: next.calculatedEC);
  }

  SoilLayer _applyBulkDensityUpdate(SoilLayer l, double bulkDensity) {
    final nextBd = bulkDensity.clamp(800.0, 2000.0);
    final double nextPorosity = (1.0 - nextBd / 2650.0)
        .clamp(math.max(0.2, l.thetaR + 0.02), 0.7)
        .toDouble();
    final double oldPorosity = l.porosity.clamp(0.15, 0.75).toDouble();
    // Kozeny-Carman porosity scaling for saturated hydraulic conductivity.
    final kcRatio =
        (math.pow(nextPorosity / oldPorosity, 3.0) *
                math.pow((1.0 - oldPorosity) / (1.0 - nextPorosity), 2.0))
            .toDouble();
    final double nextKSat = (l.kSat * kcRatio).clamp(1e-10, 1e-2).toDouble();
    return l.copyWith(
      bulkDensity: nextBd,
      porosity: nextPorosity,
      kSat: nextKSat,
      waterContent: l.waterContent
          .clamp(l.thetaR + 0.001, nextPorosity)
          .toDouble(),
    );
  }

  SoilLayer _applyPhUpdate(SoilLayer l, double ph) {
    final targetPh = ph.clamp(3.5, 9.0);
    // Align exchangeable base saturation with ChemistrySolver's equilibrium
    // (pH ≈ 4.0 + 3.5 * BS) so the user's chosen pH persists across ticks.
    final targetBS = ((targetPh - 4.0) / 3.5).clamp(0.05, 0.99);
    final cec = l.cec.clamp(1.0, 50.0);
    final baseMeq = cec * targetBS;
    final kMeq = l.exchangeablePotassium / 391.0;
    final caMgMeq = math.max(0.1, baseMeq - kMeq);
    final newExCa = (caMgMeq * 0.78 * 200.4).clamp(10.0, 8000.0);
    final newExMg = (caMgMeq * 0.22 * 121.5).clamp(5.0, 2500.0);
    final newExAl = targetPh < 5.5
        ? ((5.5 - targetPh) * cec * 18.0).clamp(0.0, 500.0)
        : 0.0;
    return l.copyWith(
      ph: targetPh,
      exchangeableCalcium: newExCa,
      exchangeableMagnesium: newExMg,
      exchangeableAluminium: newExAl,
    );
  }

  Widget _buildLayerProperties(
    BuildContext context,
    WidgetRef ref,
    List<SoilLayer> layers,
    String selectedId,
    ThemeData theme,
    AppLocalizations l10n,
  ) {
    final layer = layers.firstWhere(
      (l) => l.id == selectedId,
      orElse: () => layers.first,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.layers, size: 20, color: Color(layer.colorValue)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                layer.name.isNotEmpty ? layer.name : '${l10n.layerLabel} ${layer.id}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // 1. PHYSICAL PROPERTIES
        ExpansionTile(
          title: Text(
            l10n.physical.toUpperCase(),
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: Colors.blueAccent,
            ),
          ),
          initiallyExpanded: false,
          tilePadding: EdgeInsets.zero,
          children: [
            SliderControl(
              label: l10n.bulkDensity,
              value: layer.bulkDensity,
              min: 800.0,
              max: 2000.0,
              unit: " kg/m³",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => _applyBulkDensityUpdate(l, v)),
            ),
            SliderControl(
              label: l10n.stability,
              value: layer.aggregateStability,
              min: 0.0,
              max: 1.0,
              unit: " (0-1)",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(aggregateStability: v)),
            ),
            const Divider(),
            Text(
              l10n.soilTexture.toUpperCase(),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: Colors.grey,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 180,
              child: SoilTextureTriangle(
                sand: layer.sandFraction,
                silt: layer.siltFraction,
                clay: layer.clayFraction,
                onProbe: (sa, si, cl) {
                  ref.read(simulationProvider.notifier).updateLayer(
                        layer.id,
                        (l) => _applyTextureUpdate(l, sa, si, cl),
                      );
                },
              ),
            ),
            _buildTextureSliders(context, ref, layer, l10n),
          ],
        ),

        // 2. CHEMICAL PROPERTIES
        ExpansionTile(
          title: Text(
            l10n.chemical.toUpperCase(),
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: Colors.purpleAccent,
            ),
          ),
          initiallyExpanded: true,
          tilePadding: EdgeInsets.zero,
          children: [
            SliderControl(
              label: l10n.ph,
              value: layer.ph.clamp(3.5, 9.0),
              min: 3.5,
              max: 9.0,
              unit: "",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => _applyPhUpdate(l, v)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 4.0,
                horizontal: 4.0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    l10n.ec.toUpperCase(),
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: Colors.grey.shade400),
                  ),
                  Text(
                    "${layer.calculatedEC.toStringAsFixed(2)} dS/m",
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          color: Colors.purpleAccent.shade100,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SliderControl(
              label: l10n.nitrateN,
              value: layer.nitrateContent.clamp(0.0, 200.0),
              min: 0.0,
              max: 200.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) {
                    final next = l.copyWith(
                      nitrateContent: v,
                      nitrogenContent: v + l.ammoniumContent,
                    );
                    return next.copyWith(ec: next.calculatedEC);
                  }),
            ),
            SliderControl(
              label: l10n.ammonium,
              value: layer.ammoniumContent.clamp(0.0, 200.0),
              min: 0.0,
              max: 200.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) {
                    final next = l.copyWith(
                      ammoniumContent: v,
                      nitrogenContent: l.nitrateContent + v,
                    );
                    return next.copyWith(ec: next.calculatedEC);
                  }),
            ),
            SliderControl(
              label: l10n.phosphateP,
              value: layer.phosphateContent,
              min: 0.0,
              max: 100.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(phosphateContent: v)),
            ),
            SliderControl(
              label: l10n.potassiumK,
              value: layer.potassiumContent,
              min: 0.0,
              max: 100.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(potassiumContent: v)),
            ),
            SliderControl(
              label: l10n.calciumCa,
              value: layer.solutionCalcium,
              min: 0.0,
              max: 1000.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(solutionCalcium: v)),
            ),
            SliderControl(
              label: l10n.magnesiumMg,
              value: layer.solutionMagnesium,
              min: 0.0,
              max: 500.0,
              unit: " mg/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(solutionMagnesium: v)),
            ),
            SliderControl(
              label: "CEC",
              value: layer.cec,
              min: 1.0,
              max: 50.0,
              unit: " cmol/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(cec: v)),
            ),
          ],
        ),

        // 3. BIOLOGICAL & GAS PROPERTIES
        ExpansionTile(
          title: Text(
            l10n.biological.toUpperCase(),
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: Colors.greenAccent,
            ),
          ),
          initiallyExpanded: false,
          tilePadding: EdgeInsets.zero,
          children: [
            SliderControl(
              label: l10n.labileC,
              value: layer.particulateOrganicMatter,
              min: 0.0,
              max: 200.0,
              unit: " kg/m³",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(
                    layer.id,
                    (l) => l.copyWith(
                      labileCarbon: v,
                      particulateOrganicMatter: v,
                      organicCarbon: v + l.mineralAssociatedOrganicMatter,
                    ),
                  ),
            ),
            SliderControl(
              label: l10n.stableC,
              value: layer.mineralAssociatedOrganicMatter,
              min: 0.0,
              max: 500.0,
              unit: " kg/m³",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(
                    layer.id,
                    (l) => l.copyWith(
                      stableCarbon: v,
                      mineralAssociatedOrganicMatter: v,
                      organicCarbon: l.particulateOrganicMatter + v,
                    ),
                  ),
            ),
            SliderControl(
              label: l10n.microbialBiomass,
              value: layer.microbialBiomass,
              min: ModelConfig.of('microbialBiomassMin'),
              max: ModelConfig.of('microbialBiomassMax'),
              unit: " mg C/kg",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(microbialBiomass: v)),
            ),
            SliderControl(
              label: l10n.oxygen,
              value: layer.oxygenContent,
              min: 0.0,
              max: 10.0,
              unit: " mol/m³",
              onChanged: (v) => ref
                  .read(simulationProvider.notifier)
                  .updateLayer(layer.id, (l) => l.copyWith(oxygenContent: v)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    WidgetRef ref,
    List<SoilLayer> layers,
    ThemeData theme,
    AppLocalizations l10n,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.touch_app_outlined,
              size: 40,
              color: theme.colorScheme.primary.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.selectLayerToView,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: layers
                  .map(
                    (l) => ActionChip(
                      avatar: Icon(
                        Icons.layers_rounded,
                        size: 16,
                        color: Color(l.colorValue),
                      ),
                      label: Text(l.name.isNotEmpty ? l.name : '${l10n.layerLabel} ${l.id}'),
                      onPressed: () {
                        ref
                            .read(simulationSessionProvider.notifier)
                            .selectLayer(l.id);
                      },
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextureSliders(
    BuildContext context,
    WidgetRef ref,
    SoilLayer layer,
    AppLocalizations l10n,
  ) {
    void handleTextureChange(String primary, double newValue) {
      double sand = layer.sandFraction;
      double silt = layer.siltFraction;
      double clay = layer.clayFraction;

      double oldPrimary = 0.0;
      if (primary == 'sand') oldPrimary = sand;
      if (primary == 'silt') oldPrimary = silt;
      if (primary == 'clay') oldPrimary = clay;

      double remainOld = 1.0 - oldPrimary;
      double remainNew = 1.0 - newValue;

      if (remainOld <= 0.0001) {
        if (primary == 'sand') {
          silt = remainNew / 2;
          clay = remainNew / 2;
        }
        if (primary == 'silt') {
          sand = remainNew / 2;
          clay = remainNew / 2;
        }
        if (primary == 'clay') {
          sand = remainNew / 2;
          silt = remainNew / 2;
        }
      } else {
        double scale = remainNew / remainOld;
        if (primary == 'sand') {
          silt *= scale;
          clay *= scale;
        }
        if (primary == 'silt') {
          sand *= scale;
          clay *= scale;
        }
        if (primary == 'clay') {
          sand *= scale;
          silt *= scale;
        }
      }

      if (primary == 'sand') sand = newValue;
      if (primary == 'silt') silt = newValue;
      if (primary == 'clay') clay = newValue;

      double total = sand + silt + clay;
      if (total > 0) {
        sand /= total;
        silt /= total;
        clay /= total;
      }

      ref.read(simulationProvider.notifier).updateLayer(
            layer.id,
            (l) => _applyTextureUpdate(l, sand, silt, clay),
          );
    }

    return Column(
      children: [
        SliderControl(
          label: l10n.sand,
          value: layer.sandFraction * 100,
          min: 0.0,
          max: 100.0,
          unit: "%",
          onChanged: (v) => handleTextureChange('sand', v / 100.0),
        ),
        SliderControl(
          label: l10n.silt,
          value: layer.siltFraction * 100,
          min: 0.0,
          max: 100.0,
          unit: "%",
          onChanged: (v) => handleTextureChange('silt', v / 100.0),
        ),
        SliderControl(
          label: l10n.clay,
          value: layer.clayFraction * 100,
          min: 0.0,
          max: 100.0,
          unit: "%",
          onChanged: (v) => handleTextureChange('clay', v / 100.0),
        ),
      ],
    );
  }
}
