import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/editor/editor_page_overview.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_metadata_change.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  testWidgets('thumbnail actions open to its left without moving the overview', (tester) async {
    const size = Size(1568, 980);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final note = EditorCoreInfo(filePath: '/Thumbnails')
      ..pages.addAll([EditorPage(), EditorPage()]);
    final selection = ValueNotifier(0);
    addTearDown(note.dispose);
    addTearDown(selection.dispose);
    final jumpedTo = <int>[];
    final copied = <int>[];
    final exported = <int>[];
    final trashed = <int>[];
    final edits = <EditorMetadataChange>[];

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: EditorPageOverview(
        open: true,
        coreInfo: note,
        currentPageIndex: selection,
        onClose: () {},
        onOpenDocuments: () {},
        onJumpToPage: jumpedTo.add,
        onShowTiles: () {},
        onDuplicatePage: copied.add,
        onExportPage: exported.add,
        onTrashPage: trashed.add,
        onMetadataChanged: edits.add,
      )),
    ));
    await tester.pumpAndSettle();

    final trigger = find.byTooltip('More page actions');
    final triggerBefore = tester.getRect(trigger);
    Future<void> openActions() async {
      await tester.tap(trigger);
      await tester.pumpAndSettle();
    }
    await openActions();

    final menuRows = <Rect>[];
    for (final title in [
      'Add to outline',
      'Add note',
      'Duplicate',
      'Export and share',
      'Tag this page',
      'Move to Trash',
    ]) {
      final row = find.ancestor(
        of: find.text(title),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      );
      expect(row, findsOneWidget);
      menuRows.add(tester.getRect(row));
    }
    final panelLeft = size.width - editorPanelWidth(size.width);
    expect(menuRows.first.width, closeTo(245, 1));
    expect(menuRows.first.right, closeTo(panelLeft - 14, 1));
    expect(menuRows.first.top, lessThan(triggerBefore.top));
    expect(menuRows.last.bottom - menuRows.first.top, closeTo(366, 1));
    expect(tester.getRect(trigger), triggerBefore);
    expect(tester.widget<Text>(find.text('Move to Trash')).style!.color, const Color(0xffeea2b0));

    await tester.tap(find.text('Add to outline'));
    await tester.pumpAndSettle();
    expect(find.text('Add outline · Page 1'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, 'Confirm');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Introduction');
    await tester.pump();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(note.pages.first.outlineTitle, 'Introduction');
    expect(edits.single.after, 'Introduction');

    await openActions();
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    expect(find.text('Add note · Page 1'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Keep this example');
    await tester.pump();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(note.pages.first.comment, 'Keep this example');

    for (final (title, indices) in [
      ('Duplicate', copied),
      ('Export and share', exported),
      ('Move to Trash', trashed),
    ]) {
      await openActions();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(indices, [0]);
    }
    await tester.tap(find.byTooltip('Document bookmarks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Introduction'));
    expect(jumpedTo, [0]);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
