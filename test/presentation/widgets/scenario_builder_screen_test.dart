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
}
