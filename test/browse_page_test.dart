import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/pages/home/browse.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  group('BrowsePage', () {
    FlavorConfig.setup();
    setupMockPathProvider();

    setUp(() async {
      await FileManager.init(shouldWatchRootDirectory: false);
    });
    tearDown(() => BrowsePage.overrideChildren = null);

    test('default titles use hexadecimal counters and skip existing SBN files', () async {
      final directory = await FileManager.getFile('/placeholder').parent.createTemp('note-titles-');
      addTearDown(() => directory.delete(recursive: true));
      final folder = '/${directory.uri.pathSegments.where((segment) => segment.isNotEmpty).last}/';
      for (var number = 1; number <= 17; number++) {
        final path = await FileManager.newFilePath(folder);
        expect(path, '$folder${'New note '}${number.toRadixString(16)}');
        await FileManager.getFile('$path${number.isOdd ? '.sbn' : '.sbn2'}').create();
      }
    });

    testWidgets('library menu dismisses from the backdrop and opens favorites', (tester) async {
      await tester.pumpWidget(_BrowseApp(
        path: null, children: DirectoryChildren(const [], const []),
      ));
      await tester.pumpAndSettle();
      final menu = find.byIcon(Icons.menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('All documents'), findsOneWidget);
      expect(find.text('Log in'), findsNothing);
      await tester.tapAt(const Offset(650, 270));
      await tester.pumpAndSettle();
      expect(find.text('All documents'), findsNothing);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('My favorites'));
      await tester.pumpAndSettle();
      expect(find.text('All documents'), findsNothing);
      expect(find.text('My favorites'), findsOneWidget);
    });

    for (final depth in [0, 1, 4]) {
      final path = switch (depth) {
        0 => null,
        1 => '/folder1',
        _ => '/path/to/a/deep folder',
      };
      group('at $depth depth:', () {
        testWidgets('Empty categories retain navigation and creation', (tester) async {
          await tester.pumpWidget(_BrowseApp(
            path: path,
            children: DirectoryChildren(const [], const []),
          ));
          await tester.pumpAndSettle();

          expect(find.text('No notes yet'), findsOneWidget);
          expect(find.byTooltip('New'), findsOneWidget);
          expect(find.byTooltip('Quick note'), findsOneWidget);
          expect(find.byIcon(Icons.arrow_back), depth == 0 ? findsNothing : findsOneWidget);
          await tester.tap(find.text('PDF'));
          await tester.pumpAndSettle();
          expect(find.text('No notes yet'), findsOneWidget);
        });

        testWidgets('Folders and notes filter in either layout', (tester) async {
          final children = DirectoryChildren(
            const ['subfolder1', 'subfolder2'],
            const ['file1', 'file2', 'file3'],
          );
          await tester.pumpWidget(_BrowseApp(path: path, children: children));
          await tester.pumpAndSettle();

          expect(find.text('subfolder1'), findsOneWidget);
          expect(find.text('file2'), findsOneWidget);
          await tester.tap(find.text('Folders'));
          await tester.pumpAndSettle();
          expect(find.text('subfolder2'), findsOneWidget);
          expect(find.text('file2'), findsNothing);
          await tester.tap(find.text('Notes'));
          await tester.tap(find.byTooltip('Search'));
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'file2');
          await tester.pumpAndSettle();
          expect(find.text('file2'), findsWidgets);
          expect(find.text('file1'), findsNothing);
          expect(find.text('subfolder1'), findsNothing);

          await tester.tap(find.byTooltip('List layout'));
          await tester.pumpAndSettle();
          expect(find.byTooltip('Grid layout'), findsOneWidget);
          expect(find.byTooltip('More actions for file2'), findsOneWidget);
          await tester.tap(find.byTooltip('Grid layout'));
          await tester.pumpAndSettle();
        });
      });
    }
  });
}

class _BrowseApp extends StatelessWidget {
  const new({required this.path, required this.children});

  final String? path;
  final DirectoryChildren children;

  @override
  Widget build(BuildContext context) {
    BrowsePage.overrideChildren = children;
    return MaterialApp(
      theme: SaberTheme.createThemeFromSeed(Colors.yellow, .light, .android),
      home: BrowsePage(path: path),
    );
  }
}
