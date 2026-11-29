import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

const _pageSize = Size(64, 64);
const _rasterSize = Size(80, 64);
const _red = Color(0x1AFF0000);
const _blue = Color(0xDB0000FF);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();

  test('highlighter ignores stylus pressure', () {
    final page = EditorPage(size: _pageSize);
    addTearDown(page.dispose);
    final highlighter = Highlighter();

    Stroke draw(double pressure) {
      highlighter.onDragStart(const Offset(8, 12), page, 0, pressure);
      highlighter.onDragUpdate(const Offset(40, 12), pressure);
      return highlighter.onDragEnd()!;
    }

    final light = draw(0.05);
    final heavy = draw(1);
    expect(light.pressureEnabled, isFalse);
    expect(light.options.simulatePressure, isFalse);
    expect(light.highQualityPolygon, heavy.highQualityPolygon);
  });

  test('repeated marks do not darken even at an antialiased edge', () async {
    const rect = Rect.fromLTWH(8.25, 8.25, 64, 28);
    final first = _RectStroke(rect, _red);
    final second = _RectStroke(rect, _red);
    final one = await _rasterize([first]);
    final repeated = await _rasterize([first, second]);

    expect(_pixel(one, _rasterSize, 16, 16) & 0xff, Highlighter.alpha);
    expect(
      _pixel(one, _rasterSize, 8, 16) & 0xff,
      inInclusiveRange(1, Highlighter.alpha - 1),
    );
    expect(_pixel(one, _rasterSize, 65, 16), 0);
    expect(repeated.buffer.asUint8List(), orderedEquals(one.buffer.asUint8List()));
  });

  test('newest color wins without increasing layer opacity', () async {
    final first = _RectStroke(const Rect.fromLTWH(8, 8, 40, 24), _red);
    final second = _RectStroke(const Rect.fromLTWH(24, 16, 32, 24), _blue);
    final preview = await _rasterize([first], currentStroke: second);
    final committed = await _rasterize([first, second]);

    const alpha = Highlighter.alpha;
    expect(_pixel(preview, _rasterSize, 12, 20), (alpha << 24) | alpha);
    expect(_pixel(preview, _rasterSize, 30, 20), (alpha << 8) | alpha);
    expect(_pixel(preview, _rasterSize, 52, 20), (alpha << 8) | alpha);
    expect(
      committed.buffer.asUint8List(),
      orderedEquals(preview.buffer.asUint8List()),
    );
  });

  for (final (mode, paper, glyph) in [
    (BlendMode.darken, Colors.white, Colors.black),
    (BlendMode.lighten, Colors.black, Colors.white),
  ]) {
    test('${mode.name} preserves contrasting PDF text', () async {
      final stroke = _RectStroke(const Rect.fromLTWH(8, 8, 40, 32), _red);
      final pixels = await _rasterize(
        [stroke],
        blendMode: mode,
        backdrop: (paper: paper, glyph: glyph),
      );

      expect(
        _pixel(pixels, _rasterSize, 24, 24),
        _pixel(pixels, _rasterSize, 24, 46),
      );
      expect(
        _pixel(pixels, _rasterSize, 12, 24),
        isNot(_pixel(pixels, _rasterSize, 4, 24)),
      );
    });
  }

  test('export composites highlights below regular ink', () async {
    const size = Size(160, 160);
    const ink = Color(0xff283c8c);
    final page = EditorPage(
      size: size,
      strokes: [
        _RectStroke(const Rect.fromLTWH(24, 32, 88, 48), _red),
        _RectStroke(const Rect.fromLTWH(32, 48, 88, 8), ink, toolId: .fountainPen),
      ],
    );
    addTearDown(page.dispose);
    final coreInfo = EditorCoreInfo(filePath: '')
      ..backgroundColor = Colors.white
      ..backgroundPattern = .none
      ..pages.add(page);

    Future<ByteData> screenshot({required bool allStrokes}) async {
      return _readPixels(
        await EditorExporter.screenshotPage(
          coreInfo: coreInfo,
          pageIndex: 0,
          rasterizeAllStrokes: allStrokes,
          pixelRatio: 1,
        ),
      );
    }

    final pdfBackdrop = await screenshot(allStrokes: false);
    final imageExport = await screenshot(allStrokes: true);
    expect(_pixel(pdfBackdrop, size, 48, 52), _pixel(pdfBackdrop, size, 48, 60));
    expect(_pixel(pdfBackdrop, size, 48, 52), isNot(0xffffffff));
    expect(_pixel(imageExport, size, 48, 52), 0x283c8cff);
    expect(_pixel(imageExport, size, 48, 60), _pixel(pdfBackdrop, size, 48, 60));
  });
}

Future<ByteData> _rasterize(
  List<Stroke> strokes, {
  Stroke? currentStroke,
  BlendMode blendMode = .srcOver,
  ({Color paper, Color glyph})? backdrop,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & _rasterSize);
  if (backdrop != null) {
    canvas.drawPaint(Paint()..color = backdrop.paper);
    canvas.drawRect(
      const Rect.fromLTWH(20, 16, 8, 36),
      Paint()..color = backdrop.glyph,
    );
  }
  CanvasHighlightsPainter(
    strokes: strokes,
    currentStroke: currentStroke,
    currentSelection: null,
    primaryColor: Colors.amber,
    currentScale: 1,
    invert: false,
    backgroundBlendMode: blendMode,
  ).paint(canvas, _pageSize);
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(
      _rasterSize.width.toInt(),
      _rasterSize.height.toInt(),
    );
    return await _readPixels(image);
  } finally {
    picture.dispose();
  }
}

Future<ByteData> _readPixels(ui.Image image) async {
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  } finally {
    image.dispose();
  }
}

int _pixel(ByteData pixels, Size size, int x, int y) =>
    pixels.getUint32(4 * (y * size.width.toInt() + x));

class _RectStroke extends Stroke {
  _RectStroke(Rect rect, Color color, {ToolId toolId = .highlighter})
    : _path = (Path()..addRect(rect)),
      super(
        color: color,
        pressureEnabled: false,
        options: StrokeOptions(size: 1),
        pageIndex: 0,
        page: const HasSize(_pageSize),
        toolId: toolId,
      );

  final Path _path;

  @override
  Path get highQualityPath => _path;
}
