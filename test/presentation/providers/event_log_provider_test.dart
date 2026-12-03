import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soilscope/l10n/app_localizations.dart';
import 'package:soilscope/presentation/providers/event_log_provider.dart';

void main() {
  test('event_* entries localize in English and Finnish', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final fi = lookupAppLocalizations(const Locale('fi'));

    final entries = [
      EventLogEntry(
        key: 'event_soilTilled',
        timestamp: 0,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_irrigationApplied',
        params: const ['15'],
        timestamp: 10,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_nutrientApplied',
        params: const ['N', 'A1'],
        timestamp: 20,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_coverCropPlanted',
        timestamp: 30,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_coverCropRemoved',
        timestamp: 40,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_heatWave',
        timestamp: 50,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_flashFlood',
        timestamp: 60,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_organicMatterAdded',
        timestamp: 70,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_soilDrained',
        timestamp: 80,
        realTime: DateTime(2026),
      ),
      EventLogEntry(
        key: 'event_engineStartFailed',
        timestamp: 90,
        realTime: DateTime(2026),
      ),
    ];

    for (final entry in entries) {
      final enText = entry.getLocalizedMessage(en);
      final fiText = entry.getLocalizedMessage(fi);
      expect(enText, isNot(entry.key));
      expect(fiText, isNot(entry.key));
      expect(fiText, isNot(enText));
    }
    expect(entries[1].getLocalizedMessage(fi), contains('15 mm'));
    expect(entries[2].getLocalizedMessage(fi), contains('A1'));
  });

  test('user actions bypass insight cooldown and log is capped at 200', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(eventLogProvider.notifier);

    // Insights are deduplicated within 3600 s.
    notifier.addEvent('insight_droughtStress', 100);
    notifier.addEvent('insight_droughtStress', 200);
    expect(container.read(eventLogProvider), hasLength(1));

    // User actions are recorded immediately even back-to-back.
    for (var i = 0; i < 210; i++) {
      notifier.addEvent('event_soilTilled', 200 + i.toDouble());
    }
    expect(container.read(eventLogProvider), hasLength(EventLog.maxEntries));

    notifier.clear();
    expect(container.read(eventLogProvider), isEmpty);
  });
}
