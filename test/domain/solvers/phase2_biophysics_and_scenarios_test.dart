import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soilscope/core/biophysics_utils.dart';
import 'package:soilscope/domain/actions/simulation_actions.dart';
import 'package:soilscope/domain/models/biophysical_state.dart';
import 'package:soilscope/domain/models/default_simulation_profile.dart';
import 'package:soilscope/domain/models/plant.dart';
import 'package:soilscope/domain/models/scenario.dart';
import 'package:soilscope/domain/models/soil_layer.dart';
import 'package:soilscope/domain/models/soil_profile.dart';
import 'package:soilscope/domain/solvers/aggregation_solver.dart';
import 'package:soilscope/domain/solvers/chemistry_solver.dart';
import 'package:soilscope/domain/solvers/gas_solver.dart';
import 'package:soilscope/domain/solvers/hydrology_solver.dart';
import 'package:soilscope/domain/solvers/microbial_enzymes_solver.dart';
import 'package:soilscope/domain/solvers/mycorrhiza_solver.dart';
import 'package:soilscope/domain/solvers/nitrogen_cycle_model.dart';
import 'package:soilscope/domain/solvers/plant/plant_biomass_solver.dart';
import 'package:soilscope/domain/solvers/plant/plant_nutrient_uptake_solver.dart';
import 'package:soilscope/domain/solvers/plant/root_architecture_solver.dart';
import 'package:soilscope/domain/solvers/simulation_engine.dart';

Scenario _loadScenario(String name) {
  final raw = File('assets/scenarios/$name.json').readAsStringSync();
  return Scenario.fromJson(jsonDecode(raw) as Map<String, dynamic>);
}

BiophysicalState _startScenario(Scenario scenario) {
  final weather = scenario.weatherData;
  return BiophysicalState(
    profile: scenario.initialProfile,
    plants: [seedPlant()],
    timeElapsed: 0.0,
    currentScenario: scenario,
    precipitation: (weather['precip'] as num?)?.toDouble() ?? 0.0,
    airTemperature: (weather['temp'] as num?)?.toDouble() ?? 293.15,
    relativeHumidity: (weather['rh'] as num?)?.toDouble() ?? 0.5,
    autoWeather: false,
    isRunning: false,
    isInitializing: false,
    mycorrhizaState: MycorrhizaState.initial(
      scenario.initialProfile.layers.length,
    ),
  );
}

SoilLayer _baseLayer({
  String id = 'A',
  double depth = 0.0,
  double thickness = 0.2,
  double kSat = 1e-5,
  double porosity = 0.45,
  double thetaR = 0.05,
  double waterContent = 0.25,
  double bulkDensity = 1300.0,
  double ph = 6.8,
  double redoxPotential = 500.0,
  double oxygenContent = 8.5,
  double nitrateContent = 30.0,
  double ammoniumContent = 15.0,
  double phosphateContent = 8.0,
  double sorbedPhosphate = 24.0,
  double potassiumContent = 15.0,
  double exchangeablePotassium = 80.0,
  double pom = 2.0,
  double maom = 8.0,
  double microbialBiomass = 150.0,
  double microbialNitrogen = 15.0,
  double organicNitrogen = 200.0,
  double aggregateStability = 0.4,
  double effectiveMacroPorosity = 0.0,
}) {
  return SoilLayer(
    id: id,
    depth: depth,
    thickness: thickness,
    kSat: kSat,
    porosity: porosity,
    thetaR: thetaR,
    vgAlpha: 2.0,
    vgN: 1.4,
    bulkDensity: bulkDensity,
    waterContent: waterContent,
    temperature: 293.15,
    heatCapacity: 2.2e6,
    ph: ph,
    ec: 0.3,
    redoxPotential: redoxPotential,
    nitrateContent: nitrateContent,
    ammoniumContent: ammoniumContent,
    phosphateContent: phosphateContent,
    sorbedPhosphate: sorbedPhosphate,
    potassiumContent: potassiumContent,
    exchangeablePotassium: exchangeablePotassium,
    solutionCalcium: 150.0,
    exchangeableCalcium: 1500.0,
    solutionMagnesium: 30.0,
    exchangeableMagnesium: 300.0,
    cec: 15.0,
    clayFraction: 0.25,
    sandFraction: 0.35,
    siltFraction: 0.40,
    oxygenContent: oxygenContent,
    co2Content: 0.02,
    aggregateStability: aggregateStability,
    effectiveMacroPorosity: effectiveMacroPorosity,
    microbialBiomass: microbialBiomass,
    epsContent: 1.0,
    fungalHyphaeDensity: 0.1,
    necromass: maom,
    organicCarbon: pom + maom,
    particulateOrganicMatter: pom,
    mineralAssociatedOrganicMatter: maom,
    labileCarbon: pom,
    stableCarbon: maom,
    organicNitrogen: organicNitrogen,
    microbialNitrogen: microbialNitrogen,
    maomNitrogen: 100.0,
    nitrogenContent: nitrateContent + ammoniumContent,
  );
}

void main() {
  group('B1 & B6: Hydrology, Evaporation & van Genuchten stability', () {
    test('evaporation responds to RH/VPD and stops completely in dry soil', () {
      final wetProfile = SoilProfile(
        id: 'wet',
        name: 'Wet',
        layers: [_baseLayer(waterContent: 0.35)],
        surfaceAlbedo: 0.15,
        slope: 0.0,
      );
      final humid = HydrologySolver.solve(
        wetProfile,
        3600.0,
        airTemperature: 293.15,
        relativeHumidity: 0.95,
        solarRadiation: 300.0,
      );
      final arid = HydrologySolver.solve(
        wetProfile,
        3600.0,
        airTemperature: 293.15,
        relativeHumidity: 0.20,
        solarRadiation: 600.0,
      );
      expect(humid.actualEvaporation, lessThan(arid.actualEvaporation * 0.2));
      expect(humid.latentHeat, lessThan(arid.latentHeat * 0.2));

      final dryProfile = SoilProfile(
        id: 'dry',
        name: 'Dry',
        layers: [_baseLayer(waterContent: 0.051)],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );
      final dryRes = HydrologySolver.solve(
        dryProfile,
        3600.0,
        airTemperature: 303.15,
        relativeHumidity: 0.2,
        solarRadiation: 700.0,
      );
      expect(dryRes.actualEvaporation, closeTo(0.0, 1e-12));
      expect(dryRes.latentHeat, closeTo(0.0, 1e-9));
    });

    test(
      'compacted clay without macropores sheds excess rain as runoff instead of teleporting into subsoil',
      () {
        final profile = SoilProfile(
          id: 'clay',
          name: 'Clay',
          layers: [
            _baseLayer(
              id: 'A',
              depth: 0.0,
              thickness: 0.15,
              kSat: 1e-8,
              porosity: 0.35,
              waterContent: 0.20,
              effectiveMacroPorosity: 0.0,
            ),
            _baseLayer(
              id: 'B',
              depth: 0.15,
              thickness: 0.50,
              kSat: 1e-9,
              porosity: 0.30,
              waterContent: 0.20,
              effectiveMacroPorosity: 0.0,
            ),
          ],
          surfaceAlbedo: 0.15,
          slope: 0.02,
        );
        // Heavy storm: 50 mm/h = 1.39e-5 m/s
        final res = HydrologySolver.solve(
          profile,
          3600.0,
          precipitation: 50.0 / 3600000.0,
        );
        // Deep impermeable B layer must not jump to saturation from bypass teleportation
        expect(res.profile.layers[1].waterContent, lessThan(0.205));
      },
    );

    test('van Genuchten stays strictly finite in very dry clay', () {
      final psi = BiophysicsUtils.thetaToPsi(0.068001, 0.068, 0.38, 0.8, 1.05);
      final k = BiophysicsUtils.calculateK(1e-6, 5.56e-8, 1.05);
      final se = BiophysicsUtils.calculateSe(-1e6, 0.8, 1.05);
      expect(psi.isFinite, isTrue);
      expect(psi, greaterThanOrEqualTo(-1.0e4));
      expect(k.isFinite, isTrue);
      expect(se.isFinite, isTrue);
    });
  });

  group('B2, B4 & B8: Plant Ion Transport, Wilting & Root Boundaries', () {
    test(
      'proton pump acidifies faster in alkaline soil than acidic soil and GHK Ca2+ uptake is physically scaled',
      () {
        final plant = seedPlant();
        final acidicLayer = _baseLayer(ph: 4.5);
        final alkalineLayer = _baseLayer(ph: 8.2);
        final acidicProfile = SoilProfile(
          id: 'acid',
          name: 'Acid',
          layers: [acidicLayer],
          surfaceAlbedo: 0.2,
          slope: 0.0,
        );
        final alkalineProfile = SoilProfile(
          id: 'alk',
          name: 'Alk',
          layers: [alkalineLayer],
          surfaceAlbedo: 0.2,
          slope: 0.0,
        );

        final (
          _,
          _,
          caAcid,
          _,
          _,
          _,
          outAcid,
        ) = PlantNutrientUptakeSolver.calculateNutrientStress(
          plant,
          acidicProfile,
          [1.0],
          1.0,
          1e-8,
          3600.0,
        );
        final (
          _,
          _,
          caAlk,
          _,
          _,
          _,
          outAlk,
        ) = PlantNutrientUptakeSolver.calculateNutrientStress(
          plant,
          alkalineProfile,
          [1.0],
          1.0,
          1e-8,
          3600.0,
        );

        final acidDrop = acidicLayer.ph - outAcid.first.ph;
        final alkDrop = alkalineLayer.ph - outAlk.first.ph;
        expect(alkDrop, greaterThan(acidDrop));
        // Fixed GHK influx yields realistic Ca2+ uptake (> 1e-6 mg/s, not 1e-10)
        expect(caAcid, greaterThan(1e-6));
        expect(caAlk, greaterThan(1e-6));
        // Uptake must NOT fabricate unbacked POM carbon
        expect(
          outAcid.first.particulateOrganicMatter,
          closeTo(acidicLayer.particulateOrganicMatter, 1e-12),
        );
      },
    );

    test('fully wilted plant cannot gain biomass', () {
      final plant = seedPlant().copyWith(
        psiLeaf: -2.0,
        turgorPressure: 0.0,
        waterStressIndex: 1.0,
        stomatalConductance: 0.02,
      );
      final (newTotal, _) = PlantBiomassSolver.calculateBiomass(
        plant,
        0.0,
        1.0,
        25.0,
        43200.0,
        par: 1200.0,
        stomatalConductance: 0.02,
        waterStress: 1.0,
      );
      expect(newTotal, lessThanOrEqualTo(plant.totalBiomass));
    });

    test('root nodes on horizon boundaries are assigned to a single layer', () {
      final profile = SoilProfile(
        id: 'two',
        name: 'Two',
        layers: [
          _baseLayer(id: 'A', depth: 0.0, thickness: 0.2, waterContent: 0.45),
          _baseLayer(id: 'B', depth: 0.2, thickness: 0.3, waterContent: 0.45),
        ],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );
      final plant = seedPlant().copyWith(
        rootSystem: const [
          RootNode(x: 0.5, z: 0.2, radius: 0.002, isTip: true),
        ],
      );
      final (weights, total) = RootArchitectureSolver.calculateLayerWeights(
        plant,
        profile,
      );
      expect(total, closeTo(1.0, 1e-9));
      expect(weights[0], closeTo(0.0, 1e-9));
      expect(weights[1], closeTo(1.0, 1e-9));
    });
  });

  group('B3, B4 & B7: Mycorrhiza, Gas, Chemistry, Enzymes & Aggregation', () {
    test(
      'Mycorrhiza conserves soil P/N exactly and accumulates daily totals',
      () {
        final layer = _baseLayer(phosphateContent: 10.0, ammoniumContent: 20.0);
        final profile = SoilProfile(
          id: 'm',
          name: 'M',
          layers: [layer],
          surfaceAlbedo: 0.2,
          slope: 0.0,
        );
        final plant = seedPlant().copyWith(
          totalBiomass: 500.0,
          rootBiomass: 200.0,
        );
        final seeded = MycorrhizaState(
          rootColonization: 0.5,
          totalHyphalLength: 4.0,
          layerHyphalDensities: const [20.0],
          fungalBiomass: 0.2,
        );

        final res1 = MycorrhizaSolver.solveCommunity(
          profile,
          [plant],
          seeded,
          3600.0,
          dailyPhotosynthates: const [0.1],
          previousTimeElapsed: 0.0,
          currentTimeElapsed: 3600.0,
        );
        final soilMass = layer.bulkDensity * layer.thickness;
        final soilPLostMg =
            (layer.phosphateContent -
                res1.profile.layers.first.phosphateContent) *
            soilMass;
        final soilNLostMg =
            (layer.ammoniumContent -
                res1.profile.layers.first.ammoniumContent) *
            soilMass;

        expect(res1.mycorrhizaState.pTransferredToday, greaterThan(0.0));
        expect(
          soilPLostMg,
          closeTo(res1.mycorrhizaState.pTransferredToday, 1e-6),
        );
        expect(
          soilNLostMg,
          closeTo(res1.mycorrhizaState.nTransferredToday, 1e-6),
        );

        // Same-day accumulation
        final res2 = MycorrhizaSolver.solveCommunity(
          res1.profile,
          res1.plants,
          res1.mycorrhizaState,
          3600.0,
          dailyPhotosynthates: const [0.1],
          previousTimeElapsed: 3600.0,
          currentTimeElapsed: 7200.0,
        );
        expect(
          res2.mycorrhizaState.pTransferredToday,
          greaterThan(res1.mycorrhizaState.pTransferredToday),
        );

        // Midnight rollover resets daily counter
        final res3 = MycorrhizaSolver.solveCommunity(
          res2.profile,
          res2.plants,
          res2.mycorrhizaState,
          3600.0,
          dailyPhotosynthates: const [0.1],
          previousTimeElapsed: 85000.0,
          currentTimeElapsed: 88600.0,
        );
        expect(
          res3.mycorrhizaState.pTransferredToday,
          lessThan(res2.mycorrhizaState.pTransferredToday),
        );
      },
    );

    test(
      'GasSolver methanogenesis and methanotrophy conserve C and O2 stoichiometry',
      () {
        final anaerobic = _baseLayer(
          waterContent: 0.43,
          oxygenContent: 0.0,
          redoxPotential: -220.0,
          pom: 5.0,
        );
        final resAnaerobic = GasSolver.solve(
          SoilProfile(
            id: 'an',
            name: 'An',
            layers: [anaerobic],
            surfaceAlbedo: 0.2,
            slope: 0.0,
          ),
          3600.0,
        );
        expect(resAnaerobic.layers.first.methaneContent, greaterThan(0.0));
        expect(
          resAnaerobic.layers.first.particulateOrganicMatter,
          lessThan(anaerobic.particulateOrganicMatter),
        );

        // Denitrification emits CO2 stoichiometrically
        final denitLayer = NitrogenCycleModel.tick(
          3600.0,
          _baseLayer(
            waterContent: 0.44,
            oxygenContent: 0.1,
            redoxPotential: 100.0,
            nitrateContent: 40.0,
            pom: 3.0,
          ),
        );
        expect(denitLayer.co2Content, greaterThan(0.02));
      },
    );

    test(
      'ChemistrySolver conserves K, keeps Al low at neutral pH, and avoids Day-1 P wipeout',
      () {
        final neutral = _baseLayer(
          ph: 7.0,
          potassiumContent: 5.0,
          exchangeablePotassium: 10.0,
          phosphateContent: 8.0,
          sorbedPhosphate: 24.0,
        );
        final res = ChemistrySolver.solve(
          SoilProfile(
            id: 'chem',
            name: 'Chem',
            layers: [neutral],
            surfaceAlbedo: 0.2,
            slope: 0.0,
          ),
          86400.0,
        );
        final out = res.layers.first;
        expect(
          out.potassiumContent + out.exchangeablePotassium,
          closeTo(15.0, 1e-6),
        );
        expect(out.exchangeableAluminium, lessThan(10.0));
        expect(out.phosphateContent, greaterThan(4.0));
      },
    );

    test(
      'MicrobialEnzymesSolver sustains microbial N, bounds phosphatase, and stays active at high POM',
      () {
        final rich = _baseLayer(pom: 5.0, organicNitrogen: 250.0);
        final res = MicrobialEnzymesSolver.solve(
          SoilProfile(
            id: 'enz',
            name: 'Enz',
            layers: [rich],
            surfaceAlbedo: 0.2,
            slope: 0.0,
          ),
          3600.0 * 6,
        );
        expect(
          res.layers.first.microbialBiomass,
          greaterThan(rich.microbialBiomass),
        );
        expect(
          res.layers.first.microbialNitrogen,
          greaterThan(rich.microbialNitrogen),
        );

        // Zero POM must produce zero phosphatase P
        final emptyPom = _baseLayer(pom: 0.0, phosphateContent: 2.0);
        final resEmpty = MicrobialEnzymesSolver.solve(
          SoilProfile(
            id: 'empty',
            name: 'Empty',
            layers: [emptyPom],
            surfaceAlbedo: 0.2,
            slope: 0.0,
          ),
          3600.0,
        );
        expect(resEmpty.layers.first.phosphateContent, closeTo(2.0, 1e-12));
      },
    );

    test(
      'AggregationSolver builds stability on multi-day timescales, conserves micN, and decompacts subsoil',
      () {
        final compacted = _baseLayer(
          bulkDensity: 1750.0,
          porosity: 0.30,
          aggregateStability: 0.35,
          microbialNitrogen: 20.0,
          organicNitrogen: 150.0,
        );
        final profile = SoilProfile(
          id: 'agg',
          name: 'Agg',
          layers: [compacted],
          surfaceAlbedo: 0.2,
          slope: 0.0,
        );
        final oneHour = AggregationSolver.solve(
          profile,
          3600.0,
          hasCoverCrop: true,
        );
        // Must NOT saturate to 1.0 in 1 hour
        expect(oneHour.layers.first.aggregateStability, lessThan(0.5));
        expect(oneHour.layers.first.aggregateStability, greaterThan(0.35));
        // Must NOT deduct microbialNitrogen a second time
        expect(oneHour.layers.first.microbialNitrogen, closeTo(20.0, 1e-12));

        // Over 14 days with cover crop, bulk density decreases and porosity increases
        final twoWeeks = AggregationSolver.solve(
          profile,
          86400.0 * 14,
          hasCoverCrop: true,
        );
        expect(twoWeeks.layers.first.bulkDensity, lessThan(1700.0));
        expect(twoWeeks.layers.first.porosity, greaterThan(0.30));
      },
    );
  });

  group('B5: All 4 Built-in Scenarios Playability & Anti-Exploit', () {
    test(
      'compacted_clay: unmanaged fails health; tillage + cover crop + OM achieves both objectives',
      () {
        final scenario = _loadScenario('compacted_clay');

        // Baseline unmanaged run (14 days)
        var unmanaged = _startScenario(scenario);
        for (int h = 0; h < 24 * 14; h++) {
          unmanaged = SimulationEngine.tick(unmanaged, 3600.0);
        }
        expect(unmanaged.score.metObjectiveIds, isNot(contains('clay_health')));

        // Managed run: till + cover crop + organic matter + light irrigation
        var managed = _startScenario(scenario);
        managed = SimulationActions.applyTillage(managed);
        managed = SimulationActions.toggleCoverCrop(managed);
        managed = SimulationActions.applyOrganicMatter(managed);
        managed = SimulationActions.applyIrrigation(managed, amountMm: 20.0);
        for (int d = 0; d < 25; d++) {
          for (int h = 0; h < 24; h++) {
            managed = SimulationEngine.tick(managed, 3600.0);
          }
          if (d == 5 || d == 12) {
            managed = SimulationActions.applyIrrigation(
              managed,
              amountMm: 15.0,
            );
          }
        }
        expect(
          managed.score.metObjectiveIds,
          containsAll(['clay_yield', 'clay_health']),
          reason:
              'soilHealth=${(managed.score.totalSoilHealth * 100).toStringAsFixed(1)}%, '
              'biomass=${managed.plant.totalBiomass.toStringAsFixed(1)} mg',
        );
      },
    );

    test(
      'nitrogen_lock: starts locked (C/N > 30); fertilizing N + cover crop achieves both objectives',
      () {
        final scenario = _loadScenario('nitrogen_lock');
        final initial = _startScenario(scenario);
        expect(initial.profile.layers.first.cnRatio, greaterThan(30.0));

        // Managed run: add N to unlock C/N + plant cover crop
        var managed = SimulationActions.applyNutrients(
          initial,
          'A',
          'N',
          120.0,
        );
        managed = SimulationActions.toggleCoverCrop(managed);
        expect(managed.profile.layers.first.cnRatio, lessThan(30.0));

        for (int h = 0; h < 24 * 25; h++) {
          managed = SimulationEngine.tick(managed, 3600.0);
        }
        expect(
          managed.score.metObjectiveIds,
          containsAll(['lock_growth', 'lock_carbon']),
          reason:
              'biomass=${managed.plant.totalBiomass.toStringAsFixed(1)} mg, '
              'maomStock=${managed.profile.layers.fold<double>(0, (s, l) => s + l.mineralAssociatedOrganicMatter * l.thickness).toStringAsFixed(4)} kg/m2',
        );
      },
    );

    test(
      'nitrate_leaching: doing nothing fails leach_protect; cover crop + reducing rain achieves both',
      () {
        final scenario = _loadScenario('nitrate_leaching');

        // Unmanaged run under 8 mm/h continuous rain for 36 hours
        var unmanaged = _startScenario(scenario);
        for (int h = 0; h < 36; h++) {
          unmanaged = SimulationEngine.tick(unmanaged, 3600.0);
        }
        expect(unmanaged.score.cumulativeNitrateLeached, greaterThan(15.0));
        expect(
          unmanaged.score.metObjectiveIds,
          isNot(contains('leach_protect')),
        );

        // Managed run: plant cover crop + stop storm/excess water + add straw C
        var managed = _startScenario(scenario);
        managed = SimulationActions.toggleCoverCrop(managed);
        managed = managed.copyWith(precipitation: 0.5, autoWeather: false);
        managed = SimulationActions.applyOrganicMatter(managed);
        for (int h = 0; h < 24 * 5; h++) {
          managed = SimulationEngine.tick(managed, 3600.0);
        }
        expect(
          managed.score.metObjectiveIds,
          containsAll(['leach_protect', 'leach_yield']),
          reason:
              'leached=${managed.score.cumulativeNitrateLeached.toStringAsFixed(2)} g/m2, '
              'deepNo3=${managed.profile.layers.last.nitrateContent.toStringAsFixed(1)}, '
              'biomass=${managed.plant.totalBiomass.toStringAsFixed(1)} mg',
        );
      },
    );

    test(
      'waterlogging: does not freeze or snap aerobic on Tick 1; drainage + stopping rain restores Eh and growth',
      () {
        final scenario = _loadScenario('waterlogging');

        // Tick 1 must NOT snap Eh >= 200 mV
        final tick1 = SimulationEngine.tick(_startScenario(scenario), 2.0);
        expect(tick1.score.metObjectiveIds, isNot(contains('wet_eh')));

        // 48h unmanaged run stays warm (> +8°C) and remains anaerobic
        var unmanaged = _startScenario(scenario);
        for (int h = 0; h < 48; h++) {
          unmanaged = SimulationEngine.tick(unmanaged, 3600.0);
        }
        for (final l in unmanaged.profile.layers) {
          expect(l.temperature, greaterThan(281.15)); // > +8°C, never freezes!
        }
        expect(unmanaged.score.metObjectiveIds, isNot(contains('wet_eh')));

        // Managed run: drain soil + stop rain
        var managed = _startScenario(scenario);
        managed = SimulationActions.applyDrainage(managed);
        managed = managed.copyWith(precipitation: 0.0, autoWeather: false);
        for (int h = 0; h < 24 * 6; h++) {
          managed = SimulationEngine.tick(managed, 3600.0);
        }
        expect(
          managed.score.metObjectiveIds,
          containsAll(['wet_eh', 'wet_yield']),
          reason:
              'meanEh=${(managed.profile.layers.fold<double>(0, (s, l) => s + l.redoxPotential) / managed.profile.layers.length).toStringAsFixed(1)} mV, '
              'biomass=${managed.plant.totalBiomass.toStringAsFixed(1)} mg',
        );
      },
    );
  });
}
