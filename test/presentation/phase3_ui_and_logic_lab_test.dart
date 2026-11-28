import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soilscope/domain/logic_lab/evaluator.dart';
import 'package:soilscope/domain/logic_lab/models.dart';
import 'package:soilscope/domain/models/biophysical_state.dart';
import 'package:soilscope/domain/models/default_simulation_profile.dart';
import 'package:soilscope/domain/models/scenario.dart';
import 'package:soilscope/domain/services/simulation_tick_processor.dart';
import 'package:soilscope/domain/solvers/mycorrhiza_solver.dart';
import 'package:soilscope/l10n/app_localizations.dart';
import 'package:soilscope/l10n/app_localizations_en.dart';
import 'package:soilscope/presentation/widgets/analytics/analytics_health_bar.dart';
import 'package:soilscope/presentation/widgets/game/components/process_magnifier_component.dart';
import 'package:soilscope/presentation/widgets/game/components/visual_state_interpolator.dart';
import 'package:soilscope/presentation/widgets/game/logic/microscope_info_helper.dart';
import 'package:soilscope/presentation/widgets/game/nitrogen_cycle_explainer.dart';

BiophysicalState _sampleState({
  double redoxPotential = 500.0,
  double? solarRadiationOverride,
  double turgorPressure = 0.8,
  double nitrogenUptakeMgPerS = 0.001,
}) {
  final profile = defaultSoilProfile();
  final layers = profile.layers
      .asMap()
      .entries
      .map(
        (e) => e.key == 0
            ? e.value.copyWith(redoxPotential: redoxPotential)
            : e.value,
      )
      .toList();
  return BiophysicalState(
    profile: profile.copyWith(layers: layers),
    plants: [
      seedPlant().copyWith(
        turgorPressure: turgorPressure,
        nitrogenUptake: nitrogenUptakeMgPerS,
        stomatalConductance: 0.25,
      ),
    ],
    timeElapsed: 0.0,
    solarRadiationOverride: solarRadiationOverride,
  );
}

void main() {
  group('Phase 3 UI units, coupling, and Logic Lab', () {
    test(
      'NitrogenPoolTotals computes thickness-weighted mean concentrations',
      () {
        final base = defaultSoilProfile().layers.first;
        final layers = [
          base.copyWith(
            id: 'A1',
            thickness: 0.2,
            nitrateContent: 20.0,
            ammoniumContent: 10.0,
            organicNitrogen: 400.0,
            maomNitrogen: 600.0,
            microbialNitrogen: 0.0,
            nitrousOxideContent: 0.01,
          ),
          base.copyWith(
            id: 'B1',
            thickness: 0.6,
            nitrateContent: 4.0,
            ammoniumContent: 2.0,
            organicNitrogen: 100.0,
            maomNitrogen: 100.0,
            microbialNitrogen: 0.0,
            nitrousOxideContent: 0.05,
          ),
        ];

        final totals = NitrogenPoolTotals.fromLayers(layers);
        // Expected weighted mean: (0.2*20 + 0.6*4) / 0.8 = 6.4 / 0.8 = 8.0
        expect(totals.nitrate, closeTo(8.0, 1e-9));
        expect(totals.ammonium, closeTo(4.0, 1e-9));
        expect(totals.organic, closeTo(400.0, 1e-9));
        expect(totals.nitrousOxide, closeTo(0.04, 1e-9));
      },
    );

    test('applyCultivationEvent fertilize converts kg/ha to mg/kg in horizon', () {
      final state = _sampleState();
      final before = state.profile.layers.first;
      // 28 kg/ha over A1 (thickness=0.2 m, bulkDensity=1400 kg/m³ => 280 kg/m²)
      // 28 * 100 mg/m² / 280 kg/m² = 10.0 mg/kg total N (5 mg/kg NO3 + 5 mg/kg NH4).
      final after = applyCultivationEvent(
        state,
        const CultivationEvent(
          executionTime: 0,
          type: 'fertilize',
          amount: 28.0,
          layerId: 'A1',
          extraData: 'N',
        ),
      );
      final top = after.profile.layers.first;
      final addedN =
          (top.nitrateContent - before.nitrateContent) +
          (top.ammoniumContent - before.ammoniumContent);
      expect(addedN, closeTo(10.0, 1e-6));
    });

    test(
      'VisualStateInterpolator mixes carbon, structure, time, and mycorrhiza',
      () {
        final interpolator = VisualStateInterpolator(transitionSeconds: 1.0);
        final fromState = _sampleState(solarRadiationOverride: 200.0).copyWith(
          timeElapsed: 100.0,
          mycorrhizaState: const MycorrhizaState(
            rootColonization: 0.2,
            totalHyphalLength: 10.0,
            layerHyphalDensities: [1.0, 0.5, 0.0],
            carbonTransferredToday: 0.1,
            pTransferredToday: 1.0,
            nTransferredToday: 2.0,
            fungalBiomass: 0.4,
          ),
        );
        final toLayers = fromState.profile.layers
            .asMap()
            .entries
            .map(
              (e) => e.key == 0
                  ? e.value.copyWith(
                      particulateOrganicMatter: 4.5,
                      mineralAssociatedOrganicMatter: 35.0,
                      porosity: 0.55,
                      bulkDensity: 1200.0,
                      effectiveMacroPorosity: 0.10,
                      methaneContent: 0.4,
                      sorbedPhosphate: 50.0,
                      solutionCalcium: 120.0,
                      solutionMagnesium: 40.0,
                    )
                  : e.value,
            )
            .toList();
        final toState = fromState.copyWith(
          profile: fromState.profile.copyWith(layers: toLayers),
          timeElapsed: 300.0,
          solarRadiationOverride: 600.0,
          mycorrhizaState: const MycorrhizaState(
            rootColonization: 0.6,
            totalHyphalLength: 30.0,
            layerHyphalDensities: [3.0, 1.5, 1.0],
            carbonTransferredToday: 0.5,
            pTransferredToday: 5.0,
            nTransferredToday: 6.0,
            fungalBiomass: 1.2,
          ),
        );

        interpolator.setTarget(fromState, immediate: true);
        interpolator.setTarget(toState);
        interpolator.advance(0.5);
        final mid = interpolator.value!;

        expect(mid.timeElapsed, closeTo(200.0, 1e-6));
        expect(mid.solarRadiationOverride, closeTo(400.0, 1e-6));
        final top = mid.profile.layers.first;
        expect(top.particulateOrganicMatter, closeTo(2.5, 1e-6));
        expect(top.mineralAssociatedOrganicMatter, closeTo(30.0, 1e-6));
        expect(top.porosity, closeTo(0.50, 1e-6));
        expect(top.bulkDensity, closeTo(1300.0, 1e-6));
        expect(top.methaneContent, closeTo(0.2, 1e-6));
        expect(top.sorbedPhosphate, closeTo(40.0, 1e-6));
        expect(mid.mycorrhizaState!.rootColonization, closeTo(0.4, 1e-6));
        expect(
          mid.mycorrhizaState!.layerHyphalDensities[0],
          closeTo(2.0, 1e-6),
        );
        expect(mid.mycorrhizaState!.nTransferredToday, closeTo(4.0, 1e-6));
      },
    );

    test(
      'MicroscopeInfoHelper reports normalized turgor, PAR in umol, and mg C/kg',
      () {
        final l = AppLocalizationsEn();
        final state = _sampleState(
          solarRadiationOverride: 500.0,
          turgorPressure: 0.8,
        );

        final meristem = MicroscopeInfoHelper.getLiveTelemetry(
          type: MagnifierType.apicalMeristem,
          l: l,
          state: state,
        );
        expect(meristem[1].value, '100%');
        expect(meristem[2].value, contains('µmol/m²s'));
        expect(meristem[2].value, contains('1050'));

        final rhizo = MicroscopeInfoHelper.getLiveTelemetry(
          type: MagnifierType.rhizosphere,
          l: l,
          state: state,
        );
        expect(rhizo[2].value, contains('mg C/kg'));
        expect(rhizo[2].value, isNot(contains('kg/m³')));

        final hover = MicroscopeInfoHelper.createHoverInfo(
          type: MagnifierType.microbe,
          l: l,
          state: state,
        );
        expect(hover.stats!.values.any((v) => v.contains('mg C/kg')), isTrue);
        expect(hover.stats!.values.any((v) => v.contains('kg/m³')), isFalse);
      },
    );

    test(
      'LogicEvaluator converts n_uptake to mg/d and round-trips aerobic & anaerobic Eh',
      () {
        final aerobic = _sampleState(
          redoxPotential: 450.0,
          solarRadiationOverride: 400.0,
          nitrogenUptakeMgPerS: 0.002,
        );
        final anaerobic = _sampleState(redoxPotential: -200.0);

        final graph = LogicGraph(
          nodes: [
            LogicNode(
              id: 'n_up',
              label: 'N uptake',
              type: NodeType.input,
              operation: 'n_uptake',
            ),
            LogicNode(
              id: 'par',
              label: 'PAR',
              type: NodeType.input,
              operation: 'par',
            ),
            LogicNode(
              id: 'pe0',
              label: 'pe0',
              type: NodeType.constant,
              value: 13.75,
            ),
            LogicNode(
              id: 'ratio',
              label: 'ratio',
              type: NodeType.input,
              operation: 'redox_ratio',
            ),
            LogicNode(id: 'n', label: 'n', type: NodeType.constant, value: 4.0),
            LogicNode(
              id: 'redox',
              label: 'Redox',
              type: NodeType.function,
              operation: 'Redox',
            ),
            LogicNode(
              id: 'pe_ref',
              label: 'pe ref',
              type: NodeType.input,
              operation: 'redox_pe',
            ),
          ],
          connections: [
            NodeConnection(
              fromNodeId: 'pe0',
              fromPortIndex: 0,
              toNodeId: 'redox',
              toPortIndex: 0,
            ),
            NodeConnection(
              fromNodeId: 'ratio',
              fromPortIndex: 0,
              toNodeId: 'redox',
              toPortIndex: 1,
            ),
            NodeConnection(
              fromNodeId: 'n',
              fromPortIndex: 0,
              toNodeId: 'redox',
              toPortIndex: 2,
            ),
          ],
        );

        final resAero = LogicEvaluator.evaluate(graph, aerobic);
        expect(
          resAero.nodes.firstWhere((n) => n.id == 'n_up').value,
          closeTo(0.002 * 86400.0, 1e-6),
        );
        expect(
          resAero.nodes.firstWhere((n) => n.id == 'par').value,
          closeTo(840.0, 1e-6),
        );
        final aeroPe = resAero.nodes.firstWhere((n) => n.id == 'redox').value;
        final aeroRef = resAero.nodes.firstWhere((n) => n.id == 'pe_ref').value;
        expect(aeroPe, closeTo(aeroRef, 1e-3));

        final resAnaero = LogicEvaluator.evaluate(graph, anaerobic);
        final anaeroPe = resAnaero.nodes
            .firstWhere((n) => n.id == 'redox')
            .value;
        final anaeroRef = resAnaero.nodes
            .firstWhere((n) => n.id == 'pe_ref')
            .value;
        expect(anaeroPe, lessThan(0.0));
        expect(anaeroPe, closeTo(anaeroRef, 1e-3));
      },
    );

    testWidgets(
      'AnalyticsHealthBar inverts labels and semantics when higherIsBetter is false',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: Scaffold(
              body: AnalyticsHealthBar(
                label: 'Leaching Risk',
                value: 0.1,
                higherIsBetter: false,
              ),
            ),
          ),
        );

        final resilientLeft = tester.getTopLeft(find.text('Resilient')).dx;
        final fragileLeft = tester.getTopLeft(find.text('Fragile')).dx;
        expect(resilientLeft, lessThan(fragileLeft));

        final indicator = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        // Low risk (0.1) with higherIsBetter: false -> emerald healthy green.
        expect(indicator.color, const Color(0xFF059669));
      },
    );
  });
}
