import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/main.dart';
import 'package:saber/pages/home/browse.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  group('Home subpage transition', () {
    setupMockPathProvider();
    setUp(() async {
      FlavorConfig.setup();
      await FileManager.init(shouldWatchRootDirectory: false);
      BrowsePage.overrideChildren = DirectoryChildren(const [], const []);
    });
    tearDown(() => BrowsePage.overrideChildren = null);
    for (final brightness in Brightness.values)
      testWidgets(brightness.name, (tester) async {
        FlavorConfig.setup();
        stows.sentryConsent.value = .granted;
        stows.layoutSize.value = .phone;

        final router = GoRouter(
          initialLocation: App.initialLocation,
          routes: [
            GoRoute(
              path: RoutePaths.home,
              builder: (context, state) => HomePage(
                subpage:
                    state.pathParameters['subpage'] ?? HomePage.recentSubpage,
                path: state.uri.queryParameters['path'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp.router(
              title: 'Saber',
              theme: ThemeData(brightness: brightness),
              routeInformationProvider: router.routeInformationProvider,
              routeInformationParser: router.routeInformationParser,
              routerDelegate: router.routerDelegate,
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.text('No notes yet'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.settings_outlined));
        await tester.pumpAndSettle();
        final sheet = find.byType(Dialog);
        expect(sheet, findsOneWidget);
        final flip = find.text('Flip page number position');
        expect(flip, findsOneWidget);
        final previousFlip = stows.editorFlipPageNumber.value;
        addTearDown(() => stows.editorFlipPageNumber.value = previousFlip);
        await tester.tap(flip);
        await tester.pumpAndSettle();
        expect(stows.editorFlipPageNumber.value, !previousFlip);

        final advanced = find.text('Advanced settings');
        await tester.scrollUntilVisible(
          advanced,
          250,
          scrollable: find.descendant(of: sheet, matching: find.byType(Scrollable)),
        );
        await tester.tap(advanced);
        await tester.pumpAndSettle();

        expect(sheet, findsNothing);
        expect(find.text('Logged out'), findsOneWidget);

        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('No notes yet'), findsOneWidget);
      });
  });
}
