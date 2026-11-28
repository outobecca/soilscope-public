import 'package:material_ui/material_ui.dart';
import '../../../../domain/models/biophysical_state.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../providers/ui_state_provider.dart';
import '../components/process_magnifier_component.dart';

/// Provides localized, pedagogically rich biophysical telemetry and educational insights
/// for each high-fidelity microscope (Nanovision) target.
class MicroscopeInfoHelper {
  static MagnifierType? parseType(String? typeName) {
    if (typeName == null || typeName.isEmpty) return null;
    return MagnifierType.values.where((t) => t.name == typeName).firstOrNull;
  }

  static String getMagnificationLevel(MagnifierType type) {
    return switch (type) {
      MagnifierType.leaf => '400x',
      MagnifierType.stem => '200x',
      MagnifierType.root => '400x',
      MagnifierType.rhizosphere => '600x',
      MagnifierType.microbe => '1200x',
      MagnifierType.soilStructure => '250x',
      MagnifierType.apicalMeristem => '800x',
    };
  }

  static IconData getIcon(MagnifierType type) {
    return switch (type) {
      MagnifierType.leaf => Icons.eco_rounded,
      MagnifierType.stem => Icons.straighten_rounded,
      MagnifierType.root => Icons.account_tree_rounded,
      MagnifierType.rhizosphere => Icons.grain_rounded,
      MagnifierType.microbe => Icons.bug_report_rounded,
      MagnifierType.soilStructure => Icons.layers_rounded,
      MagnifierType.apicalMeristem => Icons.spa_rounded,
    };
  }

  static String getLocalizedTitle(MagnifierType type, AppLocalizations l) {
    return switch (type) {
      MagnifierType.leaf => l.leaf,
      MagnifierType.stem => l.stem,
      MagnifierType.root => l.root,
      MagnifierType.rhizosphere => l.rhizosphere,
      MagnifierType.microbe => l.microbes,
      MagnifierType.soilStructure => l.soilStructure,
      MagnifierType.apicalMeristem => l.apicalMeristem,
    };
  }

  /// Compact live biophysical readings displayed directly in the Nanovision
  /// HUD and below the microscope lens so users always see real-time data
  /// even when the full inspection card is closed.
  static List<({String label, String value})> getLiveTelemetry({
    required MagnifierType type,
    required AppLocalizations l,
    required BiophysicalState state,
  }) {
    final topLayer = state.profile.layers.first;
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final tempC = topLayer.temperature - 273.15;
    final transpMmH = plant.actualTranspiration * 3.6e6;
    final turgorPct = ((plant.turgorPressure / 0.8) * 100.0).clamp(0.0, 100.0);

    return switch (type) {
      MagnifierType.apicalMeristem => [
        (label: l.heightLabel, value: '${(plant.height * 100).toStringAsFixed(1)} cm'),
        (label: l.turgorLabel, value: '${turgorPct.toStringAsFixed(0)}%'),
        (label: 'PAR', value: '${state.par.toStringAsFixed(0)} µmol/m²s'),
      ],
      MagnifierType.leaf => [
        (label: l.turgorLabel, value: '${turgorPct.toStringAsFixed(0)}%'),
        (label: 'gs', value: '${plant.stomatalConductance.toStringAsFixed(2)} mol/m²s'),
        (label: l.laiLabel, value: plant.lai.toStringAsFixed(2)),
      ],
      MagnifierType.stem => [
        (label: 'Ψ_leaf', value: '${plant.psiLeaf.toStringAsFixed(2)} MPa'),
        (label: l.fluxLabel, value: '${transpMmH.toStringAsFixed(2)} mm/h'),
        (label: l.turgorLabel, value: '${turgorPct.toStringAsFixed(0)}%'),
      ],
      MagnifierType.root => [
        (label: 'θ', value: '${(topLayer.waterContent * 100).toStringAsFixed(0)}%'),
        (label: l.rootNodes, value: '${plant.rootSystem.length}'),
        (label: l.turgorLabel, value: '${turgorPct.toStringAsFixed(0)}%'),
      ],
      MagnifierType.rhizosphere => [
        (label: l.phLabel, value: topLayer.ph.toStringAsFixed(2)),
        (label: 'Eh', value: '${topLayer.redoxPotential.toStringAsFixed(0)} mV'),
        (label: l.microbes, value: '${topLayer.microbialBiomass.toStringAsFixed(1)} mg C/kg'),
      ],
      MagnifierType.microbe => [
        (label: l.co2Label, value: '${topLayer.co2Content.toStringAsFixed(3)} mol/m³'),
        (label: l.temperature, value: '${tempC.toStringAsFixed(1)} °C'),
        (label: l.microbes, value: '${topLayer.microbialBiomass.toStringAsFixed(1)} mg C/kg'),
      ],
      MagnifierType.soilStructure => [
        (label: l.stability, value: '${(topLayer.aggregateStability * 100).toStringAsFixed(0)}%'),
        (label: l.porosity, value: '${(topLayer.porosity * 100).toStringAsFixed(0)}%'),
        (label: 'θ', value: '${(topLayer.waterContent * 100).toStringAsFixed(0)}%'),
      ],
    };
  }

  static HoverInfo createHoverInfo({
    required MagnifierType type,
    required AppLocalizations l,
    required BiophysicalState state,
    bool isPinned = true,
    Offset? screenPosition,
  }) {
    final topLayer = state.profile.layers.first;
    final plant = state.plants.isNotEmpty ? state.plants.first : state.plant;
    final magLevel = getMagnificationLevel(type);
    final tempC = topLayer.temperature - 273.15;
    final transpMmH = plant.actualTranspiration * 3.6e6;
    final turgorPct = ((plant.turgorPressure / 0.8) * 100.0).clamp(0.0, 100.0);

    String title;
    String desc;
    String? formula;
    Map<String, String> stats;

    switch (type) {
      case MagnifierType.apicalMeristem:
        title = '${l.apicalMeristem} ($magLevel)';
        desc = l.meristemDesc;
        formula = 'd(Cell)/dt = μ · N · P';
        stats = {
          l.heightLabel: '${(plant.height * 100).toStringAsFixed(1)} cm',
          l.turgorLabel: '${turgorPct.toStringAsFixed(0)}%',
          'PAR': '${state.par.toStringAsFixed(0)} µmol/m²s',
          l.rateLabel: plant.turgorPressure > 0.5
              ? l.activeGrowth
              : l.stressedState,
        };
        break;

      case MagnifierType.leaf:
        title = '${l.plantCanopy.toUpperCase()} ($magLevel)';
        desc = l.plantCanopyDesc;
        formula = '6 CO₂ + 6 H₂O + hν → C₆H₁₂O₆ + 6 O₂';
        stats = {
          l.turgorLabel: '${turgorPct.toStringAsFixed(0)}%',
          'gs': '${plant.stomatalConductance.toStringAsFixed(2)} mol/m²s',
          l.heightLabel: '${(plant.height * 100).toStringAsFixed(1)} cm',
          l.laiLabel: plant.lai.toStringAsFixed(2),
        };
        break;

      case MagnifierType.stem:
        title = '${l.stemCrossSection.toUpperCase()} ($magLevel)';
        desc = l.stemDesc;
        formula = 'J_v = L_p · (ΔΨ_p - σΔΨ_s)';
        stats = {
          'Ψ_leaf': '${plant.psiLeaf.toStringAsFixed(2)} MPa',
          l.fluxLabel: '${transpMmH.toStringAsFixed(2)} mm/h',
          l.turgorPressure: '${turgorPct.toStringAsFixed(0)} %',
          l.roleLabel: l.transport,
        };
        break;

      case MagnifierType.root:
        title = '${l.rootTissue.toUpperCase()} ($magLevel)';
        desc = l.rootTissueDesc;
        formula = 'Ψ_root = Ψ_soil - r_axial · Flux';
        stats = {
          'θ': '${(topLayer.waterContent * 100).toStringAsFixed(0)}%',
          l.rootNodes: plant.rootSystem.length.toString(),
          l.turgorLabel: '${turgorPct.toStringAsFixed(0)}%',
          l.processLabel: l.uptake,
        };
        break;

      case MagnifierType.rhizosphere:
        title = '${l.rhizosphere.toUpperCase()} ($magLevel)';
        desc = l.rhizosphereDesc;
        formula = 'C_exudate → Microbe_biomass + Enzymes';
        stats = {
          l.microbialBiomassLabel: '${topLayer.microbialBiomass.toStringAsFixed(1)} mg C/kg',
          l.phLabel: topLayer.ph.toStringAsFixed(2),
          'Eh': '${topLayer.redoxPotential.toStringAsFixed(0)} mV',
          l.bioActivityLabel: topLayer.redoxPotential > 400 ? l.active : l.inhibited,
        };
        break;

      case MagnifierType.microbe:
        title = '${l.microbialCell.toUpperCase()} ($magLevel)';
        desc = l.microbialCellDesc;
        formula = 'C₆H₁₂O₆ + 6 O₂ → 6 CO₂ + 6 H₂O + ATP';
        stats = {
          l.co2Label: '${topLayer.co2Content.toStringAsFixed(3)} mol/m³',
          l.temperature: '${tempC.toStringAsFixed(1)} °C',
          l.microbialBiomassLabel: '${topLayer.microbialBiomass.toStringAsFixed(1)} mg C/kg',
          l.processLabel: l.metabolismLabel,
        };
        break;

      case MagnifierType.soilStructure:
        title = '${l.soilStructure.toUpperCase()} ($magLevel)';
        desc = l.soilStructureTexture;
        formula = 'Stability = f(EPS, Clay, Fungal_Hyphae)';
        stats = {
          l.stabilityLabel(''): '${(topLayer.aggregateStability * 100).toStringAsFixed(0)}%',
          l.clayFractionLabel: '${(topLayer.clayFraction * 100).toStringAsFixed(0)}%',
          l.porosity: '${(topLayer.porosity * 100).toStringAsFixed(0)}%',
          'θ': '${(topLayer.waterContent * 100).toStringAsFixed(0)}%',
        };
        break;
    }

    return HoverInfo(
      title: title,
      description: desc,
      formula: formula,
      stats: stats,
      isPinned: isPinned,
      screenPosition: screenPosition,
      type: TooltipType.inspector,
      accentColor: const Color(0xFF06B6D4),
    );
  }
}
