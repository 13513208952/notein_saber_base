import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

void main() {
  FlavorConfig.setup();

  setUp(() {
    stows.editorFlipPageNumber.value = false;
    stows.editorSinglePageScroll.value = false;
    stows.editorFreePaper.value = false;
    stows.editorPullToAddPage.value = false;
  });

  testWidgets('fit width fills the viewport and restores centered paper', (tester) async {
    final (canvas, _) = await _mountCanvas(tester);
    final paper = find.byKey(const ValueKey('paper-0'));
    expect(tester.getSize(paper).width, 500);
    canvas.toggleFitWidth();
    await tester.pumpAndSettle();
    expect(tester.getRect(paper).width, closeTo(800, .1));
    expect(tester.getRect(paper).left, closeTo(0, .1));
    canvas.toggleFitWidth();
    await tester.pumpAndSettle();
    expect(tester.getRect(paper).width, closeTo(500, .1));
    expect(tester.getRect(paper).left, closeTo(150, .1));
  });

  testWidgets('page number scrubs, flips sides, and supports keyboard input', (
    tester,
  ) async {
    final (canvas, _) = await _mountCanvas(tester);
    final indicator = tester.getCenter(find.text('1'));
    expect(indicator.dx, greaterThan(760));

    await tester.dragFrom(indicator, const Offset(0, 490));
    await tester.pumpAndSettle();
    expect(canvas.visiblePageIndex, 2);
    expect(find.text('3'), findsOneWidget);

    stows.editorFlipPageNumber.value = true;
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('3')).dx, lessThan(40));

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(canvas.visiblePageIndex, 0);
  });

  testWidgets('single-page gestures scroll within a tall page before turning', (
    tester,
  ) async {
    stows.editorSinglePageScroll.value = true;
    final (canvas, _) = await _mountCanvas(tester, pageHeight: 1000);
    expect(find.byKey(const ValueKey('paper-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('paper-1')), findsNothing);

    await _pan(tester, const Offset(0, -160));
    expect(canvas.visiblePageIndex, 0);
    await _pan(tester, const Offset(0, -480));
    expect(canvas.visiblePageIndex, 1);
    expect(find.byKey(const ValueKey('paper-0')), findsNothing);
    expect(find.byKey(const ValueKey('paper-1')), findsOneWidget);

    tester.binding.handlePointerEvent(
      const PointerScrollEvent(
        position: Offset(400, 300),
        scrollDelta: Offset(0, -20),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(canvas.visiblePageIndex, 0);
  });

  testWidgets('free paper pans at normal zoom and recenters when disabled', (
    tester,
  ) async {
    stows.editorFreePaper.value = true;
    final (_, controller) = await _mountCanvas(tester);
    await _pan(tester, const Offset(160, 0));
    expect(controller.value.entry(0, 3), greaterThan(100));

    stows.editorFreePaper.value = false;
    await tester.pumpAndSettle();
    expect(controller.value.entry(0, 3), 0);
    await _pan(tester, const Offset(160, 0));
    expect(controller.value.entry(0, 3), 0);
  });

  testWidgets('pull appends only on release past the final-page threshold', (
    tester,
  ) async {
    stows.editorSinglePageScroll.value = true;
    stows.editorPullToAddPage.value = true;
    var appended = 0;
    final (canvas, _) = await _mountCanvas(
      tester,
      count: 2,
      onPullAddPage: () => appended++,
    );

    await _pan(tester, const Offset(0, -220));
    expect(canvas.visiblePageIndex, 1);
    expect(appended, 0);
    await _pan(tester, const Offset(0, -80));
    expect(appended, 0);

    final cancelled = await _startPan(tester, const Offset(0, -220));
    await tester.pump();
    expect(find.text('Release to add a page'), findsOneWidget);
    expect(appended, 0);
    await cancelled.cancel();
    await tester.pump();
    expect(appended, 0);

    await _pan(tester, const Offset(0, -220));
    expect(appended, 1);
    expect(find.text('Release to add a page'), findsNothing);
  });

  testWidgets('wheel pull appends after a pause at the continuous bottom', (
    tester,
  ) async {
    stows.editorPullToAddPage.value = true;
    var appended = 0;
    final (canvas, _) = await _mountCanvas(
      tester,
      count: 2,
      onPullAddPage: () => appended++,
    );

    await _pan(tester, const Offset(0, -300));
    expect(appended, 0);
    tester.binding.handlePointerEvent(
      const PointerScrollEvent(
        position: Offset(400, 300),
        scrollDelta: Offset(0, 200),
      ),
    );
    await tester.pump();
    expect(canvas.visiblePageIndex, 1);
    expect(find.text('Release to add a page'), findsOneWidget);
    expect(appended, 0);

    await tester.pump(const Duration(milliseconds: 150));
    expect(appended, 1);
  });
}

Future<(CanvasGestureDetectorState, TransformationController)> _mountCanvas(
  WidgetTester tester, {
  int count = 3,
  double pageHeight = 400,
  VoidCallback? onPullAddPage,
}) async {
  final controller = TransformationController();
  final pages = List.generate(
    count,
    (_) => EditorPage(size: Size(500, pageHeight)),
  );
  addTearDown(() {
    for (final page in pages) {
      page.dispose();
    }
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CanvasGestureDetector(
          filePath: '',
          pages: pages,
          initialPageIndex: null,
          transformationController: controller,
          isDrawGesture: (_) => false,
          onDrawStart: (_) {},
          onDrawUpdate: (_) {},
          onDrawEnd: (_) {},
          updatePointerData: (_, _) {},
          onHovering: () {},
          onHoveringEnd: () {},
          onStylusButtonChanged: (_) {},
          undo: () {},
          redo: () {},
          isTextEditing: () => false,
          onPullAddPage: onPullAddPage,
          pageBuilder: (_, index) => SizedBox(
            key: ValueKey('paper-$index'),
            width: 500,
            height: pageHeight,
          ),
          placeholderPageBuilder: (_, _) => SizedBox(
            width: 500,
            height: pageHeight,
          ),
        ),
      ),
    ),
  );
  return (tester.state<CanvasGestureDetectorState>(find.byType(CanvasGestureDetector)), controller);
}

Future<TestGesture> _startPan(WidgetTester tester, Offset delta) async {
  final gesture = await tester.startGesture(const Offset(400, 300));
  final slop = delta / delta.distance * 45;
  await gesture.moveBy(slop);
  await gesture.moveBy(delta - slop);
  return gesture;
}

Future<void> _pan(WidgetTester tester, Offset delta) async {
  final gesture = await _startPan(tester, delta);
  await gesture.up();
  await tester.pumpAndSettle();
}
