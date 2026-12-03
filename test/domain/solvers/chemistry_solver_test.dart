import 'package:flutter_test/flutter_test.dart';
import 'package:soilscope/domain/models/soil_layer.dart';
import 'package:soilscope/domain/models/soil_profile.dart';
import 'package:soilscope/domain/solvers/chemistry_solver.dart';

void main() {
  group('ChemistrySolver', () {
    test('Calculates high Eh for aerobic soil', () {
      final layer = _createLayer(0.1, 0.45); // afp = 0.35 (aerobic)
      final profile = SoilProfile(
        id: 't',
        name: 'T',
        layers: [layer],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );

      final updated = ChemistrySolver.solve(profile, 1.0);
      // Empirical soil redox ladder (Reddy & DeLaune 2008): aerobic soil at pH 6.5
      // sits around +500..+550 mV.
      expect(updated.layers[0].redoxPotential, greaterThan(400.0));
      expect(updated.layers[0].redoxPotential, lessThan(650.0));
    });

    test('Calculates low Eh for saturated soil', () {
      final layer = _createLayer(
        0.45,
        0.45,
        oxygen: 0.0,
      ); // afp = 0.0 (anaerobic)
      final profile = SoilProfile(
        id: 't',
        name: 'T',
        layers: [layer],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );

      // Kinetic redox relaxation settles smoothly into denitrification range
      // over several hours without an unphysical single-second 600 mV snap.
      final shortStep = ChemistrySolver.solve(profile, 2.0);
      expect(shortStep.layers[0].redoxPotential, greaterThan(550.0));

      final updated = ChemistrySolver.solve(profile, 3600.0 * 8);
      // With O2 depleted and NO3 present, suboxic Eh drops into denitrification range (< 350 mV).
      expect(updated.layers[0].redoxPotential, lessThan(350.0));
      expect(updated.layers[0].redoxPotential, greaterThan(150.0));
    });

    test('Calculates EC based on ion concentration', () {
      // Elemental equivalent weights (NO3-N, NH4-N, PO4-P) with 0.05 * (anions + cations).
      final layer = _createLayer(0.25, 0.45);
      final profile = SoilProfile(
        id: 't',
        name: 'T',
        layers: [layer],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );

      final updated = ChemistrySolver.solve(profile, 1.0);
      expect(updated.layers[0].ec, closeTo(3.19, 0.05));
      expect(updated.layers[0].ec, closeTo(updated.layers[0].calculatedEC, 0.05));
    });

    test('Langmuir Isotherm: Kinetic (gradual) partitioning of Phosphate', () {
      // Total P = 10 (sol) + 0 (sorbed) = 10
      // Equilibrium P_sol is approx 0.5 (calculated previously)
      final layer = _createLayer(0.25, 0.45); // phos=10, sorbed=0
      final profile = SoilProfile(
        id: 't',
        name: 'T',
        layers: [layer],
        surfaceAlbedo: 0.2,
        slope: 0.0,
      );

      // Run for 1 hour (3600s)
      // kSorption = 1e-5. 1 - exp(-1e-5 * 3600) approx 1 - exp(-0.036) approx 0.035
      // Drop should be approx 0.035 * (10 - 0.5) = 0.33
      final updated = ChemistrySolver.solve(profile, 3600.0);

      expect(updated.layers[0].phosphateContent, lessThan(10.0));
      expect(
        updated.layers[0].phosphateContent,
        greaterThan(9.0),
      ); // Should not drop to equilibrium instantly
      expect(updated.layers[0].sorbedPhosphate, greaterThan(0.0));
    });
    group('pH Dynamics', () {
      test('Nitrification causes acidification', () {
        final layer = _createLayer(
          0.2,
          0.45,
        ).copyWith(ph: 7.0, ammoniumContent: 50.0);
        final profile = SoilProfile(
          id: 't',
          name: 'T',
          layers: [layer],
          surfaceAlbedo: 0.2,
          slope: 0.0,
        );

        final updated = ChemistrySolver.solve(profile, 3600.0 * 24); // 24h
        expect(updated.layers[0].ph, lessThan(7.0));
      });
    });
  });
}

SoilLayer _createLayer(double wc, double p, {double oxygen = 8.5}) {
  return SoilLayer(
    id: 'A',
    depth: 0.0,
    thickness: 0.2,
    kSat: 1e-5,
    porosity: p,
    thetaR: 0.05,
    vgAlpha: 2.0,
    vgN: 1.4,
    vgL: 0.5,
    bulkDensity: 1300,
    waterContent: wc,
    temperature: 293.15,
    heatCapacity: 800,
    ph: 6.5,
    ec: 0.1,
    redoxPotential: 600,
    nitrateContent: 50,
    ammoniumContent: 20,
    phosphateContent: 10,
    sorbedPhosphate: 0.0,
    potassiumContent: 10,
    exchangeablePotassium: 100,
    cec: 15,
    clayFraction: 0.2,
    oxygenContent: oxygen,
    co2Content: 0.02,
    microbialBiomass: 100,
    epsContent: 0.1,
    fungalHyphaeDensity: 0.1,
    necromass: 1.0,
    organicCarbon: 2.0,
    particulateOrganicMatter: 10.0,
    mineralAssociatedOrganicMatter: 1.0,
    nitrogenContent: 70.0,
  );
}
