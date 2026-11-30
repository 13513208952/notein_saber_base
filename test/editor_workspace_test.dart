import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/editor/editor_page_overview.dart';
import 'package:saber/components/editor/editor_pen_palette.dart';
import 'package:saber/components/home/reference_note_creation.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';

import 'utils/test_editor.dart';
import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  setupMockPrinting();

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('saber-workspace-');
    await FileManager.init(
      documentsDirectory: dir.path,
      shouldWatchRootDirectory: false,
    );
    addTearDown(() => dir.delete(recursive: true));
  });

  testWidgets(
    'two live canvases share tools, move images and snap or close at the divider',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 750);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previousTool = stows.lastTool.value;
      final hidden = stows.editorHiddenActions.value;
      final finger = stows.editorFingerDrawing.value;
      final autosave = stows.autosaveDelay.value;
      stows.lastTool.value = .ballpointPen;
      stows.editorHiddenActions.value = '';
      stows.editorFingerDrawing.value = true;
      stows.autosaveDelay.value = -1;
      EditorImage.shouldLoadOutImmediately = true;
      addTearDown(() {
        stows.lastTool.value = previousTool;
        stows.editorHiddenActions.value = hidden;
        stows.editorFingerDrawing.value = finger;
        stows.autosaveDelay.value = autosave;
        EditorImage.shouldLoadOutImmediately = false;
      });
      await tester.runAsync(() async {
        await _seedNote('/First split note', image: true);
        await _seedNote('/Second split note');
        await _seedNote('/Third split note');
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: const MaterialApp(home: Editor(path: '/First split note')),
        ),
      );
      final panes = findEditorPanes();
      List<EditorState> states() =>
          tester.stateList<EditorState>(panes).toList();
      await _waitFor(
        tester,
        () => states().single.coreInfo.filePath == '/First split note',
      );
      final source = states().single;

      Future<TestGesture> dragDocument(String title, Offset to) async {
        final card = find.text(title);
        await _waitFor(tester, () => card.evaluate().isNotEmpty);
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        final drag = await tester.startGesture(tester.getCenter(card));
        await tester.pump(const Duration(milliseconds: 550));
        await drag.moveTo(to);
        await tester.pumpAndSettle();
        return drag;
      }

      await tester.tap(find.byTooltip('Documents'));
      final cancelled = await dragDocument(
        'Second split note',
        const Offset(825, 300),
      );
      expect(panes, findsOneWidget);
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(states().single, same(source));
      expect(find.text('Second split note').hitTestable(), findsOneWidget);
      final second = await dragDocument(
        'Second split note',
        const Offset(825, 300),
      );
      await second.up();
      await _waitFor(
        tester,
        () =>
            states().length == 2 &&
            states().last.coreInfo.filePath == '/Second split note',
      );
      final target = states().last;
      expect(states().first, same(source));
      expect(target.currentTool.toolId, ToolId.ballpointPen);
      expect(find.byType(EditorPenPalette), findsOneWidget);
      expect(tester.getSize(panes.first).width, closeTo(550, 1));

      await tester.tap(find.byTooltip('Documents'));
      await _waitFor(
        tester,
        () => find.text('Second split note').evaluate().isNotEmpty,
      );
      for (final title in ['First split note', 'Second split note']) {
        expect(
          find.ancestor(
            of: find.text(title),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.selected == true,
            ),
          ),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(find.text('First split note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('First split note'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Page overview'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditorPageOverview>(find.byType(EditorPageOverview))
            .coreInfo,
        same(source.coreInfo),
      );
      await tester.tapAt(const Offset(665, 385));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditorPageOverview>(find.byType(EditorPageOverview))
            .coreInfo,
        same(target.coreInfo),
      );
      await tester.tap(find.byTooltip('Page overview'));
      await tester.pumpAndSettle();
      double pageScale(EditorState pane) {
        final box = pane.coreInfo.pages.first.renderBox!;
        return (box.localToGlobal(const Offset(1, 0)) -
                box.localToGlobal(Offset.zero))
            .distance;
      }

      await tester.tap(find.byTooltip('Fit page width'));
      await tester.pumpAndSettle();
      expect(pageScale(target), lessThan(pageScale(source) * .8));
      final existingTargetStrokes = target.coreInfo.pages.first.strokes.length;

      await tester.tap(find.byTooltip('Lasso'));
      await tester.pumpAndSettle();
      expect(source.currentTool.toolId, ToolId.select);
      final image = find.byType(CanvasImage).first;
      final screenImageWidth =
          source.coreInfo.pages.first.images.single.dstRect.width *
          pageScale(source);
      await tester.tap(image);
      await tester.pumpAndSettle();
      final start = tester.getCenter(image);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(24, 0));
      await tester.pump();
      await drag.moveTo(const Offset(825, 260));
      await tester.pump();
      await drag.up();
      await _waitFor(
        tester,
        () => target.coreInfo.pages.first.images.isNotEmpty,
      );
      expect(source.coreInfo.pages.first.images, isEmpty);
      expect(
        target.coreInfo.pages.first.images.single.srcRect.size,
        const Size(1, 1),
      );
      expect(
        target.coreInfo.pages.first.images.single.dstRect.width *
            pageScale(target),
        closeTo(screenImageWidth, .1),
      );

      await tester.tapAt(const Offset(140, 410));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(t.editor.pens.ballpointPen));
      await tester.pumpAndSettle();
      await tester.timedDragFrom(
        const Offset(180, 400),
        const Offset(110, 0),
        const Duration(milliseconds: 180),
      );
      await tester.pumpAndSettle();
      final stroke = source.coreInfo.pages.first.strokes.single;
      final screenStrokeWidth =
          stroke.highQualityPath.getBounds().width * pageScale(source);
      final screenBrushWidth = stroke.options.size * pageScale(source);
      await tester.tap(find.byTooltip('Lasso'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rectangle'));
      await tester.pumpAndSettle();
      await tester.timedDragFrom(
        const Offset(155, 365),
        const Offset(155, 70),
        const Duration(milliseconds: 180),
      );
      await tester.pumpAndSettle();
      expect((source.currentTool as Select).selectResult.strokes, [stroke]);
      final move = await tester.startGesture(const Offset(215, 397));
      await move.moveBy(const Offset(22, 0));
      await tester.pump();
      await move.moveTo(const Offset(795, 450));
      await tester.pump();
      expect(source.coreInfo.pages.first.strokes.single, same(stroke));
      expect(target.coreInfo.pages.first.strokes, hasLength(existingTargetStrokes));
      await move.up();
      await _waitFor(
        tester,
        () => target.coreInfo.pages.first.strokes.length == existingTargetStrokes + 1,
      );
      expect(source.coreInfo.pages.first.strokes, isEmpty);
      final moved = target.coreInfo.pages.first.strokes.last;
      expect(
        moved.highQualityPath.getBounds().width * pageScale(target),
        closeTo(screenStrokeWidth, .5),
      );
      expect(
        moved.options.size * pageScale(target),
        closeTo(screenBrushWidth, .1),
      );
      source.cancelAutosaveAndMarkSaved();
      target.cancelAutosaveAndMarkSaved();

      await tester.tap(find.byTooltip('More editor options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Toolbar settings'));
      await tester.pumpAndSettle();
      final hideText = find.byTooltip('Hide Text');
      await tester.ensureVisible(hideText);
      await tester.pumpAndSettle();
      await tester.tap(hideText);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Show Text'), findsOneWidget);
      await tester.tap(find.text('Toolbar settings'));
      await tester.pumpAndSettle();
      expect(find.text('Writing mode'), findsOneWidget);
      await tester.tapAt(const Offset(100, 110));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Documents'));
      final third = await dragDocument(
        'Third split note',
        const Offset(420, 300),
      );
      await third.up();
      await _waitFor(
        tester,
        () =>
            states().length == 2 &&
            states().first.coreInfo.filePath == '/Third split note',
      );
      expect(states().last, same(target));

      Future<void> resize(double x) async {
        final middle = tester.getRect(panes.first).right;
        final drag = await tester.startGesture(Offset(middle, 380));
        await drag.moveBy(Offset(x > middle ? 19 : -19, 0));
        await drag.moveTo(Offset(x, 380));
        await drag.up();
        await tester.pumpAndSettle();
      }

      await resize(576);
      expect(tester.getSize(panes.first).width, closeTo(550, 1));
      final fixedScale = pageScale(target);
      await resize(156);
      expect(panes, findsNWidgets(2));
      expect(tester.getSize(panes.first).width, inInclusiveRange(110, 180));
      expect(pageScale(target), closeTo(fixedScale, .0001));
      await resize(55);
      expect(panes, findsOneWidget);
      expect(states().single, same(target));
      expect(tester.getSize(panes.first).width, 1100);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('ink, all eraser modes and rectangle selection cross a page seam',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 750);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final finger = stows.editorFingerDrawing.value;
    final autosave = stows.autosaveDelay.value;
    final previousTool = stows.lastTool.value;
    final oneShot = stows.disableEraserAfterUse.value;
    stows.editorFingerDrawing.value = true;
    stows.autosaveDelay.value = -1;
    stows.disableEraserAfterUse.value = false;
    addTearDown(() {
      stows.editorFingerDrawing.value = finger;
      stows.autosaveDelay.value = autosave;
      stows.lastTool.value = previousTool;
      stows.disableEraserAfterUse.value = oneShot;
    });

    const path = '/Seam';
    await tester.runAsync(() async {
      final note = await EditorCoreInfo.loadFromFilePath(path);
      for (var i = 0; i < 3; i++) {
        note.pages.add(EditorPage(size: const Size(1000, 290)));
      }
      final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile('$path${Editor.extension}', bytes, awaitWrite: true);
      note.dispose();
    });
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: Editor(path: path))));
    final state = tester.state<EditorState>(findEditorPanes());
    await _waitFor(tester, () => state.coreInfo.filePath == path &&
        state.coreInfo.pages[1].renderBox?.attached == true);
    final pages = state.coreInfo.pages;
    final top = pages[0].renderBox!.localToGlobal(const Offset(400, 230));
    final bottom = pages[1].renderBox!.localToGlobal(const Offset(400, 65));

    Future<void> gesture(List<Offset> points) async {
      final pointer = await tester.startGesture(points.first);
      for (final point in points.skip(1)) {
        await pointer.moveTo(point);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await pointer.up();
      await tester.pumpAndSettle();
    }

    state.currentTool = Pen.ballpointPen();
    await gesture([
      top, top + const Offset(0, 24), top + const Offset(0, 42), bottom,
    ]);
    final original = [pages[0].strokes.single, pages[1].strokes.single];
    state.undo();
    expect(pages.take(2).expand((page) => page.strokes), isEmpty);
    state.redo();
    expect(pages.take(2).expand((page) => page.strokes), original);

    final up = top - const Offset(0, 28);
    final down = bottom + const Offset(0, 28);
    for (final (mode, points) in [
      (EraserMode.trajectory, [up, top, bottom, down]),
      (EraserMode.object, [down, bottom, top, up]),
      (EraserMode.lasso, [
        up - const Offset(55, 0), up + const Offset(55, 0),
        down + const Offset(55, 0), down - const Offset(55, 0),
        up - const Offset(55, 0),
      ]),
    ]) {
      state.currentTool = Eraser(mode: mode, size: 12);
      await gesture(points);
      expect(pages.take(2).expand((page) => page.strokes), isEmpty,
          reason: '$mode should erase ink on both pages');
      state.undo();
      expect(pages.take(2).expand((page) => page.strokes), original);
      state.redo();
      expect(pages.take(2).expand((page) => page.strokes), isEmpty);
      state.undo();
    }

    state.currentTool = Select()..shape = .rectangle;
    await gesture([
      up - const Offset(55, 0), up - const Offset(30, -20),
      down + const Offset(55, 0),
    ]);
    final selection = state.currentTool as Select;
    expect(selection.resultForPage(0)?.strokes, [original[0]]);
    expect(selection.resultForPage(1)?.strokes, [original[1]]);
    await tester.tap(find.byTooltip(t.editor.selectionBar.delete));
    await tester.pumpAndSettle();
    expect(pages.take(2).expand((page) => page.strokes), isEmpty);
    state.undo();
    expect(pages.take(2).expand((page) => page.strokes), original);
    state.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('change template uses the creation swatches without changing the pattern',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 750);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final autosave = stows.autosaveDelay.value;
    stows.autosaveDelay.value = -1;
    addTearDown(() => stows.autosaveDelay.value = autosave);
    const path = '/Paper colors';
    await tester.runAsync(() => _seedNote(path));
    await tester.pumpWidget(TranslationProvider(
      child: const MaterialApp(home: Editor(path: path)),
    ));
    final state = tester.state<EditorState>(findEditorPanes());
    await _waitFor(tester, () => state.coreInfo.filePath == path);
    final original = state.coreInfo.backgroundColor;
    final pattern = state.coreInfo.backgroundPattern;

    await tester.tap(find.byTooltip('More editor options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change template'));
    await tester.pumpAndSettle();
    expect(find.text('Paper color'), findsOneWidget);
    const names = ['Cream', 'White', 'Mist', 'Gray', 'Dark'];
    Finder swatch(String name) => find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == name,
    ).hitTestable();
    final centers = names.map((name) => tester.getCenter(swatch(name))).toList();
    expect(centers.map((point) => point.dy).toSet(), hasLength(1));
    expect(centers.map((point) => point.dx), orderedEquals(
      centers.map((point) => point.dx).toList()..sort(),
    ));

    await tester.tap(swatch('Mist'));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(swatch('Mist')).isSelected, isTrue);
    expect(state.coreInfo.backgroundColor, const Color(0xffe8f0ee));
    expect(state.coreInfo.backgroundPattern, pattern);
    state.undo();
    expect(state.coreInfo.backgroundColor, original);
    state.redo();
    expect(state.coreInfo.backgroundColor, const Color(0xffe8f0ee));
    state.cancelAutosaveAndMarkSaved();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'standard templates restore paper, orientation and cover but not the title',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 750);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late BuildContext home;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                home = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      Future<Future<String?> Function()> open() async {
        late Future<String?> result;
        await tester.runAsync(() async {
          result = createStandardReferenceNote(home, '/');
        });
        await _waitFor(
          tester,
          () => find.byType(TextFormField).evaluate().isNotEmpty,
        );
        return () => result;
      }

      final first = await open();
      await tester.tap(find.byTooltip('Landscape'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mist').first);
      await tester.tap(find.text('Grid'));
      await tester.tap(find.text('Cover'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Gray'));
      await tester.enterText(find.byType(TextFormField), 'Named test');
      String? path;
      first().then((value) => path = value);
      await tester.tap(find.text(t.home.newFolder.create));
      await _waitFor(tester, () => path != null);
      expect(path, '/Named test');
      expect(
        ReferenceNoteStorage.note(path!)['cover'],
        const Color(0xffe8e4e5).toARGB32(),
      );
      final second = await open();
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        isEmpty,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is HomePaperPreview &&
              w.pattern == CanvasBackgroundPattern.grid &&
              w.color == const Color(0xffe8f0ee),
        ),
        findsWidgets,
      );
      expect(
        tester
            .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
            .selected,
        {true},
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is HomePaperPreview && w.color == const Color(0xffe8e4e5),
        ),
        findsWidgets,
      );
      var cancelled = false;
      second().then((value) {
        expect(value, isNull);
        cancelled = true;
      });
      await tester.tap(find.byTooltip('Portrait'));
      await tester.tap(find.text(t.common.cancel));
      await _waitFor(tester, () => cancelled);
      expect(ReferenceNoteStorage.lastTemplate?.landscape, isTrue);
    },
  );
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var frame = 0; frame < 100; frame++) {
    await tester.pump(const Duration(milliseconds: 32));
    if (ready()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail('Editor did not reach the requested state');
}

Future<void> _seedNote(String path, {bool image = false}) async {
  final note = await EditorCoreInfo.loadFromFilePath(path);
  final page = EditorPage(size: EditorPage.normalizePageSize(210, 297));
  note.pages.add(page);
  if (image) {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const Color(0xff2079ba), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final pixel = await picture.toImage(1, 1);
    final png = (await pixel.toByteData(format: ui.ImageByteFormat.png))!.buffer
        .asUint8List();
    pixel.dispose();
    picture.dispose();
    page.images.add(
      PngEditorImage(
        id: note.nextImageId++,
        extension: '.png',
        pageIndex: 0,
        pageSize: page.size,
        imageProvider: MemoryImage(png),
        assetCache: note.assetCache,
        onMoveImage: null,
        onDeleteImage: null,
        onMiscChange: null,
        dstRect: const Rect.fromLTWH(320, 240, 230, 140),
        srcRect: const Rect.fromLTWH(0, 0, 1, 1),
      ),
    );
  }
  final (bytes, assets) = note.saveToBinary(currentPageIndex: 0);
  final file = '$path${Editor.extension}';
  await FileManager.writeFile(file, bytes, awaitWrite: true);
  for (var i = 0; i < assets.length; i++) {
    await FileManager.writeFile(
      '$file.$i',
      await assets.getBytes(i),
      awaitWrite: true,
    );
  }
  note.dispose();
}
