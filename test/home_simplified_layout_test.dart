import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/browse.dart';
import 'package:saber/pages/home/home.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  group('simplifiedHomeLayout', () {
    setupMockPathProvider();

    FlavorConfig.setup();
    stows.sentryConsent.value = .granted;
    stows.homeLayout.value = .simpleGrid;

    setUp(() async {
      await FileManager.init(shouldWatchRootDirectory: false);
      BrowsePage.overrideChildren = DirectoryChildren(const [], const ['First note']);
    });
    tearDown(() => BrowsePage.overrideChildren = null);

    testWidgets('Existing simplified grid preference can be changed to list', (tester) async {
      await tester.pumpWidget(
        TranslationProvider(child: const MaterialApp(
          home: HomePage(subpage: HomePage.browseSubpage, path: ''),
        )),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GridView), findsOneWidget);
      expect(find.text('First note'), findsOneWidget);
      await tester.tap(find.byTooltip('List layout'));
      await tester.pumpAndSettle();

      expect(stows.homeLayout.value.name, 'list');
      expect(find.byType(GridView), findsNothing);
      expect(find.text('First note'), findsOneWidget);
    });
  });
}
