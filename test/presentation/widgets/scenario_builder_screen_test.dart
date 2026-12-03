import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:soilscope/l10n/app_localizations.dart';
import 'package:soilscope/presentation/screens/scenario_builder_screen.dart';

void main() {
  testWidgets(
    'ScenarioBuilderScreen preserves text input when sliders change',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            locale: Locale('fi'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ScenarioBuilderScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleField = find.byType(TextField).first;
      await tester.enterText(titleField, 'Oma koeskenaario');
      await tester.pump();

      // Trigger a setState via slider interaction.
      await tester.drag(find.byType(Slider).first, const Offset(40, 0));
      await tester.pump();

      final controller = tester.widget<TextField>(titleField).controller;
      expect(controller?.text, 'Oma koeskenaario');

      // Switch to tutorial tab and confirm its TextField controller survives
      // slider changes as well.
      await tester.tap(find.byIcon(Icons.school));
      await tester.pumpAndSettle();

      final tutTitleField = find.byType(TextField).first;
      await tester.enterText(tutTitleField, 'Tarkastele pintakerrosta');
      await tester.pump();

      await tester.drag(find.byType(Slider).first, const Offset(30, 0));
      await tester.pump();

      final tutController = tester.widget<TextField>(tutTitleField).controller;
      expect(tutController?.text, 'Tarkastele pintakerrosta');
    },
  );

  testWidgets(
    'ScenarioBuilderScreen exposes atmosphere sliders, clamps event day safely, and adds localized actions',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            locale: Locale('fi'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ScenarioBuilderScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Lower duration all the way to minimum (1 day) so default _eventTime (5.0)
      // must be clamped instead of throwing a Slider assertion error.
      await tester.drag(find.byType(Slider).first, const Offset(-400, 0));
      await tester.pumpAndSettle();

      // Verify weather / atmosphere controls exist on the parameters tab.
      await tester.scrollUntilVisible(
        find.text('Aurinkosäteily'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Aurinkosäteily'), findsOneWidget);
      expect(find.text('Ilman lämpötila'), findsOneWidget);

      // Switch to Actions tab: must not throw and should add a localized event.
      await tester.tap(find.byIcon(Icons.agriculture));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.byType(ListTile), findsOneWidget);
      expect(find.textContaining('kg/ha'), findsWidgets);
    },
  );
}
