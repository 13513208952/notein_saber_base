import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/editor/editor_pen_dock.dart';

void main() {
  testWidgets('pen dock snaps to edges, floats, and redocks on tap', (
    tester,
  ) async {
    const stageKey = ValueKey('editor stage');
    const paletteKey = ValueKey('pen palette');
    const previewKey = ValueKey('compact preview');
    final changes = <AxisDirection>[];
    var canvasTaps = 0;
    var paletteTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            key: stageKey,
            width: 600,
            height: 420,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => canvasTaps++,
                ),
                EditorPenDock(
                  initialDock: AxisDirection.down,
                  onDockChanged: changes.add,
                  compactChild: const SizedBox(
                    key: previewKey,
                    width: 32,
                    height: 44,
                  ),
                  child: GestureDetector(
                    key: paletteKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: () => paletteTaps++,
                    child: const SizedBox(width: 220, height: 56),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final stage = tester.getRect(find.byKey(stageKey));
    final palette = find.byKey(paletteKey);
    final preview = find.byKey(previewKey);
    final grip = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.label == 'Pen dock grip',
    );

    Future<void> dragGripTo(Offset target) async {
      final start = tester.getCenter(grip);
      final gesture = await tester.startGesture(start);
      await gesture.moveTo(Offset.lerp(start, target, .25)!);
      await tester.pump();
      expect(preview, findsOneWidget);
      await gesture.moveTo(target);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    expect(tester.getCenter(palette).dy, greaterThan(stage.bottom - 60));
    await tester.tapAt(stage.center);
    expect(canvasTaps, 1);

    await dragGripTo(stage.centerLeft + const Offset(8, 0));
    expect(changes, [AxisDirection.left]);
    final leftPalette = tester.getCenter(palette);
    expect(leftPalette.dx, lessThan(stage.left + 60));
    expect(leftPalette.dy, closeTo(stage.center.dy, 1));
    await tester.tapAt(leftPalette);
    expect(paletteTaps, 1);
    expect(canvasTaps, 1);

    await dragGripTo(stage.topCenter + const Offset(0, 8));
    expect(changes, [AxisDirection.left, AxisDirection.up]);
    final topPalette = tester.getCenter(palette);
    expect(topPalette.dx, closeTo(stage.center.dx, 1));
    expect(topPalette.dy, lessThan(stage.top + 60));

    await dragGripTo(stage.center);
    expect(changes, [AxisDirection.left, AxisDirection.up]);
    expect(palette, findsNothing);
    expect(tester.getCenter(preview), stage.center);
    await tester.tapAt(topPalette);
    expect(canvasTaps, 2);
    expect(paletteTaps, 1);

    await tester.tapAt(stage.center);
    await tester.pumpAndSettle();
    expect(changes, [AxisDirection.left, AxisDirection.up]);
    expect(preview, findsNothing);
    expect(tester.getCenter(palette), topPalette);
    await tester.tapAt(topPalette);
    await tester.tapAt(stage.center);
    expect(paletteTaps, 2);
    expect(canvasTaps, 3);
  });
}
