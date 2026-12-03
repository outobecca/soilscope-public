import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soilscope/l10n/app_localizations.dart';
import 'package:soilscope/presentation/providers/tutorial_provider.dart';
import 'package:soilscope/presentation/providers/ui_state_provider.dart';
import 'package:soilscope/presentation/widgets/tutorial/quick_guide_dialog.dart';
import 'package:soilscope/presentation/widgets/tutorial/spotlight_painter.dart';
import 'package:soilscope/presentation/widgets/tutorial_overlay_widget.dart';
import 'package:soilscope/domain/models/scenario.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildTestWidget({required WidgetRefCallback onReady}) {
    return ProviderScope(
      child: MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('fi'), Locale('en')],
        locale: const Locale('fi'),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, child) {
              onReady(ref);
              return const Stack(
                children: [
                  Center(child: Text('Background Content')),
                  Positioned.fill(child: TutorialOverlayWidget()),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  group('TutorialProvider unit tests', () {
    test('initial state is inactive and not completed', () {
      final container = ProviderContainer();
      final state = container.read(tutorialProvider);
      expect(state.isVisible, false);
      expect(state.currentStepIndex, 0);
      expect(state.isCompleted, false);
      expect(state.isQuickGuideOpen, false);
    });

    test('startTutorial activates tour at step 0', () {
      final container = ProviderContainer();
      container.read(tutorialProvider.notifier).startTutorial();

      final state = container.read(tutorialProvider);
      expect(state.isVisible, true);
      expect(state.currentStepIndex, 0);
    });

    test('nextStep and previousStep navigate steps properly', () {
      final container = ProviderContainer();
      final notifier = container.read(tutorialProvider.notifier);
      notifier.startTutorial();

      notifier.nextStep();
      expect(container.read(tutorialProvider).currentStepIndex, 1);

      notifier.nextStep();
      expect(container.read(tutorialProvider).currentStepIndex, 2);

      notifier.previousStep();
      expect(container.read(tutorialProvider).currentStepIndex, 1);
    });

    test('skipTutorial dismisses and marks completed', () async {
      final container = ProviderContainer();
      final notifier = container.read(tutorialProvider.notifier);
      notifier.startTutorial();
      expect(container.read(tutorialProvider).isVisible, true);

      notifier.skipTutorial();
      expect(container.read(tutorialProvider).isVisible, false);
      expect(container.read(tutorialProvider).isCompleted, true);
    });

    test('quick guide toggle works', () {
      final container = ProviderContainer();
      final notifier = container.read(tutorialProvider.notifier);

      notifier.openQuickGuide();
      expect(container.read(tutorialProvider).isQuickGuideOpen, true);

      notifier.closeQuickGuide();
      expect(container.read(tutorialProvider).isQuickGuideOpen, false);
    });
  });

  group('TutorialOverlayWidget widget tests', () {
    testWidgets('overlay is hidden when tutorial is inactive',
        (tester) async {
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {}),
      );
      await tester.pump();

      expect(find.text('Background Content'), findsOneWidget);
      expect(find.text('Tervetuloa SoilScopeen!'), findsNothing);
    });

    testWidgets('shows step 1 when started and navigates to step 2',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      // Start tutorial
      widgetRef!.read(tutorialProvider.notifier).startTutorial();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Should show step 1
      expect(find.text('Tervetuloa SoilScopeen!'), findsOneWidget);
      expect(find.text('VAIHE 1 / 7'), findsOneWidget);
      expect(find.text('Seuraava'), findsOneWidget);

      // Tap Next
      await tester.tap(find.text('Seuraava'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Should show step 2
      expect(find.text('VAIHE 2 / 7'), findsOneWidget);
      expect(find.text('Simulaationäkymä & Tarkastelupisteet'), findsOneWidget);
      expect(find.text('Edellinen'), findsOneWidget);

      // Tap Previous
      await tester.tap(find.text('Edellinen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Back to step 1
      expect(find.text('VAIHE 1 / 7'), findsOneWidget);
      expect(find.text('Tervetuloa SoilScopeen!'), findsOneWidget);
    });

    testWidgets('opens quick guide and shows tabs', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      widgetRef!.read(tutorialProvider.notifier).startTutorial();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Tap Pikaopas button
      await tester.tap(find.text('Pikaopas'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Quick guide should be open
      expect(find.text('SoilScope-Pikaopas'), findsOneWidget);
      expect(find.text('Käyttöliittymä'), findsOneWidget);
      expect(find.text('SPAC-Tiede'), findsOneWidget);
      expect(find.text('Biokemia'), findsOneWidget);
      expect(find.text('Käytännön vinkit'), findsOneWidget);

      // Close quick guide
      await tester.tap(find.text('Sulje opas'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('SoilScope-Pikaopas'), findsNothing);
    });

    testWidgets('dialog-hosted quick guide closes with X and footer button',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('fi'),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const QuickGuideDialog(),
                  ),
                  child: const Text('Avaa opas'),
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> openGuide() async {
        await tester.tap(find.text('Avaa opas'));
        await tester.pumpAndSettle();
        expect(find.text('SoilScope-Pikaopas'), findsOneWidget);
      }

      await openGuide();
      await tester.tap(find.byTooltip('Sulje'));
      await tester.pumpAndSettle();
      expect(find.text('SoilScope-Pikaopas'), findsNothing);
      expect(find.text('Avaa opas'), findsOneWidget);

      await openGuide();
      await tester.tap(find.text('Sulje opas'));
      await tester.pumpAndSettle();
      expect(find.text('SoilScope-Pikaopas'), findsNothing);
      expect(find.text('Avaa opas'), findsOneWidget);
    });

    testWidgets('displays scenario specific step if present',
        (tester) async {
      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      const step = ScenarioTutorialStep(
        triggerTime: 1.0,
        targetId: 'rhizosphere',
        title: 'Skenaariotehtävä: Juuristo',
        description: 'Tarkastele juuriston eritteitä ja mikrobeja.',
      );

      widgetRef!.read(activeTutorialStepProvider.notifier).setTutorialStep(step);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Skenaariotehtävä: Juuristo'), findsOneWidget);
      expect(find.text('Tarkastele juuriston eritteitä ja mikrobeja.'), findsOneWidget);
      expect(find.textContaining('RHIZOSPHERE'), findsOneWidget);
      expect(find.text('Avaa Nanovision'), findsOneWidget);
      expect(find.text('Pikaopas'), findsOneWidget);
    });

    testWidgets('onboarding tour copy matches actual UI controls',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      final notifier = widgetRef!.read(tutorialProvider.notifier);
      notifier.startTutorial();
      await tester.pump();

      // Step 3 (index 2): Dashboard (☰) — must NOT claim Texture Triangle.
      notifier.goToStep(2);
      await tester.pump();
      expect(find.text('Kojelauta (☰)'), findsOneWidget);
      expect(find.textContaining('Maalajikolmio'), findsNothing);
      expect(find.textContaining('Datanäkymä'), findsOneWidget);

      // Step 4 (index 3): Controls (⚙) & Quick actions (⚡) — owns Texture Triangle.
      notifier.goToStep(3);
      await tester.pump();
      expect(find.text('Ohjaimet (⚙) & Pikatoiminnot (⚡)'), findsOneWidget);
      expect(find.textContaining('Maalajikolmio'), findsOneWidget);
      expect(find.textContaining('Pikatoiminnot (⚡)'), findsWidgets);

      // Step 5 (index 4): Playback, Speed (including 0.5x) & Timeline toggle.
      notifier.goToStep(4);
      await tester.pump();
      expect(find.textContaining('0.5x'), findsOneWidget);
      expect(find.textContaining('Aikajana-painikkeesta'), findsOneWidget);

      // Step 6 (index 5): Microscope (🔬) & View modes under More actions (•••).
      notifier.goToStep(5);
      await tester.pump();
      expect(find.text('Mikroskooppi (🔬) & Näkymätilat (•••)'), findsOneWidget);
      expect(find.textContaining('Lisää toimintoja (•••) → Näkymä'), findsWidgets);
    });

    testWidgets(
        'quickActions scenario step dismisses overlay and opens Quick actions sheet',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      const step = ScenarioTutorialStep(
        triggerTime: 15.0,
        targetId: 'quickActions',
        title: 'Maan kuohkeutus ja syväjuuriset kasvit',
        description: 'Fallback description',
      );
      widgetRef!.read(activeTutorialStepProvider.notifier).setTutorialStep(step);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Pikatoiminnot (⚡)'), findsOneWidget);
      expect(find.text('Avaa Pikatoiminnot'), findsOneWidget);

      await tester.tap(find.text('Avaa Pikatoiminnot'));
      await tester.pumpAndSettle();

      // Overlay dismissed and Quick actions sheet opened to field interventions.
      expect(widgetRef!.read(activeTutorialStepProvider), isNull);
      expect(find.text('Muokkaus'), findsOneWidget);
      expect(find.text('Kerääjäkasvi'), findsOneWidget);
      expect(find.text('Salaojita maa'), findsOneWidget);
    });

    testWidgets(
        'dashboard and controls scenario actions dismiss overlay before opening sidebars',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      WidgetRef? widgetRef;
      await tester.pumpWidget(
        buildTestWidget(onReady: (ref) {
          widgetRef = ref;
        }),
      );
      await tester.pump();

      widgetRef!.read(activeTutorialStepProvider.notifier).setTutorialStep(
            const ScenarioTutorialStep(
              triggerTime: 0.0,
              targetId: 'dashboard',
              title: 'Vaarallinen nitraattipitoisuus',
              description: 'Desc',
            ),
          );
      await tester.pump();

      await tester.tap(find.text('Avaa Kojelauta'));
      await tester.pump();
      expect(widgetRef!.read(activeTutorialStepProvider), isNull);
      expect(widgetRef!.read(sidebarStateProvider).isLeftOpen, isTrue);

      widgetRef!.read(activeTutorialStepProvider.notifier).setTutorialStep(
            const ScenarioTutorialStep(
              triggerTime: 0.0,
              targetId: 'controls',
              title: 'Säädä ilmakehää',
              description: 'Desc',
            ),
          );
      await tester.pump();

      await tester.tap(find.text('Avaa Ohjaimet'));
      await tester.pump();
      expect(widgetRef!.read(activeTutorialStepProvider), isNull);
      expect(widgetRef!.read(sidebarStateProvider).isRightOpen, isTrue);
    });
  });

  group('SpotlightPainter geometry tests', () {
    test('timeline, welcome, and canvas targets do not render a spotlight', () {
      const size = Size(1280, 800);
      for (final target in [
        TutorialTargetArea.welcome,
        TutorialTargetArea.canvas,
        TutorialTargetArea.timeline,
      ]) {
        final painter = SpotlightPainter(
          target: target,
          animationProgress: 0.0,
          isMobile: false,
          useCompactTopBar: false,
        );
        expect(painter.getTargetRects(size), isEmpty);
        expect(painter.getTargetRect(size), isNull);
      }
    });

    test('controls target spotlights both top-right Controls and bottom Quick actions', () {
      const size = Size(1280, 800);
      final painter = SpotlightPainter(
        target: TutorialTargetArea.controls,
        animationProgress: 0.0,
        isMobile: false,
        useCompactTopBar: false,
      );
      final rects = painter.getTargetRects(size);
      expect(rects, hasLength(2));
      // First rect is top-right Controls button.
      expect(rects[0].right, closeTo(size.width - 16, 1));
      expect(rects[0].top, closeTo(24, 1));
      // Second rect is bottom Quick actions bolt button (4th of 6).
      expect(rects[1].center.dx, closeTo(size.width * 0.5 + 24, 1));
      expect(rects[1].center.dy, closeTo(size.height - 44, 1));
    });

    test('observation spotlight matches actual bottom toolbar width', () {
      const size = Size(1280, 800);
      final painter = SpotlightPainter(
        target: TutorialTargetArea.observation,
        animationProgress: 0.0,
        isMobile: false,
        useCompactTopBar: false,
      );
      final rects = painter.getTargetRects(size);
      expect(rects, hasLength(1));
      expect(rects.first.width, lessThanOrEqualTo(312.0));
      expect(rects.first.center.dx, closeTo(size.width * 0.5, 1));
    });

    test('dashboard spotlight respects compact top bar below 1000 px', () {
      const tabletSize = Size(800, 900);
      final compactPainter = SpotlightPainter(
        target: TutorialTargetArea.dashboard,
        animationProgress: 0.0,
        isMobile: false,
        useCompactTopBar: true,
        topPadding: 20,
      );
      final rect = compactPainter.getTargetRect(tabletSize)!;
      expect(rect.width, 48.0);
      expect(rect.top, 44.0);
    });
  });
}

typedef WidgetRefCallback = void Function(WidgetRef ref);
