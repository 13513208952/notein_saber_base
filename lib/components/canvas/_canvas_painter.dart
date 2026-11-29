import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:one_dollar_unistroke_recognizer/one_dollar_unistroke_recognizer.dart';
import 'package:path_drawing/path_drawing.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_circle_stroke.dart';
import 'package:saber/components/canvas/_rectangle_stroke.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/data/tools/shape_pen.dart';

class CanvasPainter extends CustomPainter {
  const new({
    super.repaint,
    this.invert = false,
    required this.strokes,
    required this.currentStroke,
    required this.currentSelection,
    required this.primaryColor,
    required this.page,
    required this.showPageIndicator,
    required this.pageIndex,
    required this.totalPages,
    required this.currentScale,
    required this.defaultTextStyle,
  });

  final bool invert;
  final List<Stroke> strokes;
  final Stroke? currentStroke;
  final SelectResult? currentSelection;
  final Color primaryColor;
  final EditorPage page;
  final bool showPageIndicator;
  final int pageIndex;
  final int totalPages;
  final double currentScale;
  final TextStyle defaultTextStyle;

  @override
  void paint(Canvas canvas, Size size) {
    _drawNonHighlighterStrokes(canvas);
    _drawCurrentStroke(canvas);
    _drawDetectedShape(canvas);
    _drawSelection(canvas);
    _drawPageIndicator(canvas, size);
  }

  @override
  bool shouldRepaint(CanvasPainter oldDelegate) {
    return currentStroke != null ||
        oldDelegate.currentStroke != null ||
        invert != oldDelegate.invert ||
        strokes != oldDelegate.strokes ||
        currentSelection != oldDelegate.currentSelection ||
        primaryColor != oldDelegate.primaryColor ||
        page != oldDelegate.page ||
        showPageIndicator != oldDelegate.showPageIndicator ||
        pageIndex != oldDelegate.pageIndex ||
        totalPages != oldDelegate.totalPages ||
        currentScale != oldDelegate.currentScale;
  }

  void _drawNonHighlighterStrokes(Canvas canvas) {
    late final paint = Paint();

    for (final stroke in strokes) {
      if (stroke.toolId == .highlighter) continue;

      var color = stroke.color.withInversion(invert);
      if (currentSelection?.strokes.contains(stroke) ?? false) {
        color = Color.lerp(color, primaryColor, 0.5)!;
      }

      paint.color = color;
      paint.shader = null;
      paint.maskFilter = null;
      if (stroke.toolId == .pencil) {
        if (shouldUsePencilShader(stroke.options.size)) {
          paint.color = Colors.white;
          paint.shader = page.pencilShader
            ..setFloat(0, color.r)
            ..setFloat(1, color.g)
            ..setFloat(2, color.b);
          paint.maskFilter = _getPencilMaskFilter(stroke.options.size);
        } else {
          // Fast imitation of pencil when zoomed out
          final background = invert ? Colors.black : Colors.white;
          paint.color = Color.lerp(background, color, 0.6)!;
        }
      }

      late final shapePaint = Paint()
        ..color = paint.color
        ..style = .stroke
        ..strokeWidth = stroke.options.size;

      if (stroke is CircleStroke) {
        canvas.drawCircle(stroke.center, stroke.radius, shapePaint);
      } else if (stroke is RectangleStroke) {
        final strokeSize = stroke.options.size;
        canvas.drawRRect(
          RRect.fromRectAndRadius(stroke.rect, Radius.circular(strokeSize / 4)),
          shapePaint,
        );
      } else {
        canvas.drawPath(_selectPath(stroke), paint);
      }
    }
  }

  void _drawCurrentStroke(Canvas canvas) {
    if (currentStroke == null || currentStroke!.toolId == .highlighter) return;

    final color = currentStroke!.color.withInversion(invert);
    final paint = Paint();

    paint.color = color;
    paint.shader = null;
    paint.maskFilter = null;
    if (currentStroke!.toolId == .pencil) {
      paint.color = Colors.white;
      paint.shader = page.pencilShader
        ..setFloat(0, color.r)
        ..setFloat(1, color.g)
        ..setFloat(2, color.b);
      paint.maskFilter = _getPencilMaskFilter(currentStroke!.options.size);
    }

    // Current stroke always uses high quality
    canvas.drawPath(currentStroke!.highQualityPath, paint);
  }
  void _drawDetectedShape(Canvas canvas) {
    final shape = ShapePen.detectedShape;
    if (shape == null) return;

    final color = currentStroke?.color.withInversion(invert) ?? Colors.black;
    final shapePaint = Paint()
      ..color = Color.lerp(color, primaryColor, 0.5)!.withValues(alpha: 0.7)
      ..style = .stroke
      ..strokeWidth = currentStroke?.options.size ?? 3;

    switch (shape.name) {
      case null:
        break;
      case DefaultUnistrokeNames.line:
        var (firstPoint, lastPoint) = shape.convertToLine();
        (firstPoint, lastPoint) = Stroke.snapLine(
          firstPoint is PointVector
              ? firstPoint
              : PointVector.fromOffset(offset: firstPoint),
          lastPoint is PointVector
              ? lastPoint
              : PointVector.fromOffset(offset: lastPoint),
        );
        canvas.drawLine(firstPoint, lastPoint, shapePaint);
      case DefaultUnistrokeNames.rectangle:
        final rect = shape.convertToRect();
        canvas.drawRect(rect, shapePaint);
      case DefaultUnistrokeNames.circle:
        final (center, radius) = shape.convertToCircle();
        canvas.drawCircle(center, radius, shapePaint);
      case DefaultUnistrokeNames.triangle:
      case DefaultUnistrokeNames.star:
        final polygon = shape.convertToCanonicalPolygon();
        canvas.drawPath(Path()..addPolygon(polygon, true), shapePaint);
    }
  }

  void _drawSelection(Canvas canvas) {
    if (currentSelection == null) return;

    // draw translucent fill
    canvas.drawPath(
      currentSelection!.path,
      Paint()..color = primaryColor.withValues(alpha: 0.1),
    );

    // draw dashed stroke
    canvas.drawPath(
      dashPath(
        currentSelection!.path,
        dashArray: CircularIntervalList([10, 10]),
      ),
      Paint()
        ..color = primaryColor
        ..strokeWidth = 3
        ..style = .stroke,
    );
  }

  static const double _pageIndicatorFontSize = 20;
  static const double _pageIndicatorPadding = 5;
  void _drawPageIndicator(Canvas canvas, Size pageSize) {
    if (!showPageIndicator) return;

    final style = ui.ParagraphStyle(
      textAlign: .end,
      textDirection: .ltr,
      maxLines: 1,
    );

    final builder = ui.ParagraphBuilder(style)
      ..pushStyle(
        ui.TextStyle(
          color: Colors.black.withInversion(invert).withValues(alpha: 0.5),
          fontSize: _pageIndicatorFontSize,
          fontFamily: defaultTextStyle.fontFamily,
          fontFamilyFallback: defaultTextStyle.fontFamilyFallback,
        ),
      )
      ..addText('${pageIndex + 1} / $totalPages');

    final paragraph = builder.build();
    paragraph.layout(
      ui.ParagraphConstraints(
        width: pageSize.width - 2 * _pageIndicatorPadding,
      ),
    );

    canvas.drawParagraph(
      paragraph,
      Offset(
        _pageIndicatorPadding,
        pageSize.height - _pageIndicatorPadding - _pageIndicatorFontSize * 1.2,
      ),
    );
  }

  static MaskFilter _getPencilMaskFilter(double size) =>
      MaskFilter.blur(BlurStyle.normal, min(size * 0.2, 3));
  bool shouldUsePencilShader(double strokeSize) =>
      currentScale >= _zoomThreshold && (strokeSize * currentScale) >= 3;

  static const _zoomThreshold = 0.9;
  Path _selectPath(Stroke stroke) => switch (currentScale) {
    < _zoomThreshold => stroke.lowQualityPath,
    _ => stroke.highQualityPath,
  };
}

/// Paints a single translucent highlight layer, between the page background
/// (including imported PDFs) and its text and ink.
class CanvasHighlightsPainter extends CustomPainter {
  const new({
    super.repaint,
    required this.strokes,
    required this.currentStroke,
    required this.currentSelection,
    required this.primaryColor,
    required this.currentScale,
    required this.invert,
    this.backgroundBlendMode = .srcOver,
  });

  final List<Stroke> strokes;
  final Stroke? currentStroke;
  final SelectResult? currentSelection;
  final Color primaryColor;
  final double currentScale;
  final bool invert;
  final BlendMode backgroundBlendMode;

  @override
  void paint(Canvas canvas, Size size) {
    final pageBounds = Offset.zero & size;
    final clip = pageBounds.intersect(canvas.getLocalClipBounds());
    if (clip.isEmpty) return;
    List<({Path path, Rect bounds, Color color})>? highlights;
    Rect? layerBounds;

    void add(Stroke stroke, Path path) {
      final bounds = path.getBounds();
      if (!bounds.overlaps(clip)) return;
      (highlights ??= []).add((
        path: path,
        bounds: bounds,
        color: stroke.color.withValues(alpha: 1).withInversion(invert),
      ));
      layerBounds = layerBounds?.expandToInclude(bounds) ?? bounds;
    }

    for (final stroke in strokes) {
      if (stroke.toolId != .highlighter || identical(stroke, currentStroke)) {
        continue;
      }
      add(stroke, _selectPath(stroke));
    }
    final preview = currentStroke;
    if (preview != null && preview.toolId == .highlighter) {
      add(preview, preview.highQualityPath);
    }

    final visibleHighlights = highlights;
    final bounds = layerBounds;
    if (visibleHighlights != null && bounds != null) {
      final clippedBounds = bounds.intersect(clip);
      final needsClip = clippedBounds != bounds;
      if (needsClip) {
        // The saveLayer bounds are only a hint, not a clip at the paper edge.
        canvas.save();
        canvas.clipRect(pageBounds, doAntiAlias: false);
      }
      canvas.saveLayer(
        clippedBounds,
        Paint()
          ..color = const Color.fromARGB(Highlighter.alpha, 255, 255, 255)
          ..blendMode = backgroundBlendMode,
      );
      final paint = Paint()..blendMode = .plus;
      for (var i = 0; i < visibleHighlights.length; i++) {
        final highlight = visibleHighlights[i];
        var visiblePath = highlight.path;
        var visibleBounds = highlight.bounds;
        // Give each covered point to its newest stroke. Removing overlaps
        // before rasterization keeps even coincident antialiased edges from
        // gaining opacity. Add the remaining disjoint pixel coverages.
        for (var j = i + 1; j < visibleHighlights.length; j++) {
          final front = visibleHighlights[j];
          if (!visibleBounds.overlaps(front.bounds)) continue;
          visiblePath = Path.combine(
            .difference,
            visiblePath,
            front.path,
          );
          visibleBounds = visiblePath.getBounds();
          if (visibleBounds.isEmpty) break;
        }
        if (!visibleBounds.isEmpty) {
          canvas.drawPath(visiblePath, paint..color = highlight.color);
        }
      }
      canvas.restore();
      if (needsClip) canvas.restore();
    }

    final selection = currentSelection;
    if (selection != null) {
      late final outline = Paint()
        ..color = primaryColor
        ..style = .stroke
        ..strokeWidth = 2;
      for (final stroke in selection.strokes) {
        if (stroke.toolId == .highlighter) {
          canvas.drawPath(_selectPath(stroke), outline);
        }
      }
    }
  }

  Path _selectPath(Stroke stroke) =>
      currentScale < CanvasPainter._zoomThreshold
      ? stroke.lowQualityPath
      : stroke.highQualityPath;

  @override
  bool shouldRepaint(CanvasHighlightsPainter oldDelegate) =>
      currentStroke?.toolId == .highlighter ||
      oldDelegate.currentStroke?.toolId == .highlighter ||
      strokes != oldDelegate.strokes ||
      currentSelection != oldDelegate.currentSelection ||
      primaryColor != oldDelegate.primaryColor ||
      currentScale != oldDelegate.currentScale ||
      invert != oldDelegate.invert ||
      backgroundBlendMode != oldDelegate.backgroundBlendMode;
}
