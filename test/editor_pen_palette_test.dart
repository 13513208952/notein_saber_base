import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/editor/editor_pen_palette.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/tool_id.dart';

import 'utils/test_editor.dart';
import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  setupMockPrinting();

  testWidgets(
    'five dock tools in order; only the fountain pen keeps stylus pressure',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(
        () => FileManager.init(shouldWatchRootDirectory: false),
      );
      final lastTool = stows.lastTool.value;
      final straightening = stows.autoStraightenLines.value;
      final penOptions = stows.lastHighlighterOptions.value;
      final width = penOptions.size;
      final presets = stows.highlighterWidthPresets.value;
      stows.highlighterWidthPresets.value = const [.5, .7, 1.0];
      stows.lastTool.value = ToolId.shapePen;
      stows.autoStraightenLines.value = false;
      addTearDown(() {
        stows.lastTool.value = lastTool;
        stows.autoStraightenLines.value = straightening;
        penOptions.size = width;
        stows.highlighterWidthPresets.value = presets;
      });

      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(home: Editor(path: '/five-tool-regression')),
        ),
      );
      await tester.pumpAndSettle();
      final editor = tester.state<EditorState>(findEditorPanes());
      final fingerDrawing = stows.editorFingerDrawing.value;
      addTearDown(() => stows.editorFingerDrawing.value = fingerDrawing);
      await tester.tap(find.byTooltip('Writing input'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stylus'));
      await tester.pumpAndSettle();
      expect(stows.editorFingerDrawing.value, isFalse);
      await tester.tap(find.byTooltip('Writing input'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finger / capacitive stylus'));
      await tester.pumpAndSettle();
      expect(stows.editorFingerDrawing.value, isTrue);
      final dock = find.byType(EditorPenPalette);
      Finder tool(String label) =>
          find.descendant(of: dock, matching: find.byTooltip(label));
      final fountain = tool(t.editor.pens.fountainPen);
      final highlighter = tool(t.editor.pens.highlighter);
      final eraser = tool('Eraser');
      final lasso = tool('Lasso');
      final ballpoint = tool(t.editor.pens.ballpointPen);
      final centers = [
        for (final button in [fountain, highlighter, eraser, lasso, ballpoint])
          tester.getCenter(button).dx,
      ];
      expect(centers, orderedEquals([...centers]..sort()));
      expect(centers.toSet(), hasLength(5));
      expect(tool(t.editor.pens.shapePen), findsNothing);
      expect(editor.currentTool.toolId, ToolId.fountainPen);

      Future<void> draw(int index, Offset start) async {
        const kind = PointerDeviceKind.stylus;
        tester.binding.handlePointerEvent(
          PointerDownEvent(
            pointer: index,
            position: start,
            kind: kind,
            pressureMin: 0,
            pressureMax: 1,
            pressure: .2,
          ),
        );
        for (var i = 1; i <= 4; i++) {
          tester.binding.handlePointerEvent(
            PointerMoveEvent(
              pointer: index,
              kind: kind,
              position: start + Offset(16.0 * i, 0),
              delta: const Offset(16, 0),
              pressureMin: 0,
              pressureMax: 1,
              pressure: .2 + .15 * i,
            ),
          );
          await tester.pump();
        }
        tester.binding.handlePointerEvent(
          PointerUpEvent(
            pointer: index,
            kind: kind,
            position: start + const Offset(64, 0),
          ),
        );
        await tester.pump();
      }

      await draw(1, const Offset(480, 230));
      await tester.tap(highlighter);
      await tester.pump();
      await tester.tap(find.text('0.70'));
      await tester.pump();
      await draw(2, const Offset(480, 285));
      await tester.tap(eraser);
      await tester.pump();
      expect(editor.currentTool.toolId, ToolId.eraser);
      await tester.tap(find.text('8'));
      await tester.pump();
      await tester.tap(find.byTooltip('Erase object'));
      await tester.pump();
      expect(find.text('8'), findsOneWidget);
      await tester.tap(lasso);
      await tester.pump();
      expect(editor.currentTool.toolId, ToolId.select);
      await tester.tap(ballpoint);
      await tester.pump();
      await draw(3, const Offset(480, 340));

      final strokes = editor.coreInfo.pages.first.strokes;
      expect(strokes.map((stroke) => stroke.toolId), [
        ToolId.fountainPen,
        ToolId.highlighter,
        ToolId.ballpointPen,
      ]);
      expect(strokes.first.pressureEnabled, isTrue);
      expect(
        strokes.first.points.map((point) => point.pressure).toSet(),
        hasLength(greaterThan(1)),
      );
      for (final stroke in strokes.skip(1)) {
        expect(stroke.pressureEnabled, isFalse);
        expect(stroke.options.simulatePressure, isFalse);
        expect(
          stroke.points.map((point) => point.pressure),
          everyElement(isNull),
        );
      }
      expect(strokes[1].options.size, closeTo(35, .01));
      await tester.tap(highlighter);
      await tester.pump();
      expect((editor.currentTool as Pen).options.size, closeTo(35, .01));
      await tester.tap(find.text('0.70'));
      await tester.pumpAndSettle();
      final widthSlider = find.byType(Slider);
      final track = tester.getRect(widthSlider);
      final widthDrag = await tester.startGesture(track.center);
      await widthDrag.moveBy(const Offset(42, 0));
      await tester.pump();
      expect(tester.widget<Slider>(widthSlider).value, greaterThan(.7));
      expect(stows.highlighterWidthPresets.value[1], .7);
      await widthDrag.up();
      await tester.pumpAndSettle();
      final edited = stows.highlighterWidthPresets.value[1];
      expect(edited, isNot(.7));
      expect(stows.highlighterWidthPresets.value, [.5, edited, 1.0]);
      await tester.tap(find.text('0.50'));
      await tester.pumpAndSettle();
      expect((editor.currentTool as Pen).options.size, 25);
      await tester.tap(find.text(edited.toStringAsFixed(2)));
      await tester.pumpAndSettle();
      expect(
        (editor.currentTool as Pen).options.size,
        closeTo(edited * 50, .01),
      );
      await tester.tap(find.byTooltip('Color depth'));
      await tester.pumpAndSettle();
      final pen = editor.currentTool as Pen;
      final previousColor = pen.color;
      final colorSlider = find.byType(Slider);
      final colorTrack = tester.getRect(colorSlider);
      final colorDrag = await tester.startGesture(colorTrack.center);
      await colorDrag.moveBy(const Offset(-36, 0));
      await tester.pump();
      final liveDepth = tester.widget<Slider>(colorSlider).value;
      expect(liveDepth, inExclusiveRange(0, .5));
      expect(pen.color, previousColor);
      await colorDrag.up();
      await tester.pumpAndSettle();
      expect(
        1 - HSLColor.fromColor(pen.color).lightness,
        closeTo(liveDepth, .01),
      );
      expect(pen.color.a, previousColor.a);
      editor.cancelAutosaveAndMarkSaved();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
