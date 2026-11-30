import 'dart:math' as math;
import 'dart:ui';

import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/select.dart';
import 'package:sbn/tool_id.dart';

enum EraserMode { trajectory, object, lasso }

/// One in-place edit, preserving both stroke identity and paint order on undo.
typedef EraserEdit = ({int index, Stroke original, List<Stroke> fragments});

class Eraser extends Tool {
  new({this.size = 10, this.mode = .trajectory});

  final double size;
  final EraserMode mode;
  var _edits = <EraserEdit>[];
  Offset? _previous;
  double? _previousRadius;
  SelectResult? outline;

  @override
  ToolId get toolId => .eraser;

  void start(Offset position, int pageIndex, List<Stroke> strokes, {double? pressure}) {
    if (mode == .lasso) {
      outline = SelectResult(
        pageIndex: pageIndex,
        strokes: const [],
        images: const [],
        path: Path()..moveTo(position.dx, position.dy),
        pageIndexStart: pageIndex,
      );
    } else {
      update(position, strokes, pressure: pressure);
    }
  }

  void update(Offset position, List<Stroke> strokes, {double? pressure}) {
    if (mode == .lasso) {
      outline?.path.lineTo(position.dx, position.dy);
      return;
    }

    final radius = size * (pressure == null ? 1 : .25 + .75 * pressure.clamp(0, 1));
    final sweep = _Sweep(_previous ?? position, position);
    final brushRadius = _previousRadius == null ? radius : (radius + _previousRadius!) / 2;
    _previous = position;
    _previousRadius = radius;

    for (var i = strokes.length - 1; i >= 0; i--) {
      final stroke = strokes[i];
      final width = stroke.options.size;
      final bounds = sweep.bounds.inflate(brushRadius + width);
      if (!bounds.overlaps(stroke.lowQualityPath.getBounds())) continue;
      if (mode == .object) {
        if (_touchesStroke(sweep, brushRadius, stroke)) {
          _replace(strokes, i, const []);
        }
      } else if (_cutStroke(sweep, brushRadius + width / 2, stroke) case final fragments?) {
        _replace(strokes, i, fragments);
      }
    }
  }

  List<EraserEdit> finish(List<Stroke> strokes) {
    if (outline?.path case final path?) {
      path.close();
      _eraseWithin(path, strokes);
    }
    outline = null;
    _previous = null;
    _previousRadius = null;
    final result = _edits;
    _edits = [];
    return result;
  }

  List<EraserEdit> eraseWithin(Path path, List<Stroke> strokes) {
    _eraseWithin(path, strokes);
    return finish(strokes);
  }

  void _eraseWithin(Path path, List<Stroke> strokes) {
    final bounds = path.getBounds();
    for (var i = strokes.length - 1; i >= 0; i--) {
      final stroke = strokes[i];
      if (bounds.overlaps(stroke.lowQualityPath.getBounds()) &&
          Select.polygonPercentInside(path, stroke.lowQualityPolygon) >
              Select.minPercentInside) {
        _replace(strokes, i, const []);
      }
    }
  }

  void _replace(List<Stroke> strokes, int index, List<Stroke> fragments) {
    _edits.add((index: index, original: strokes[index], fragments: fragments));
    strokes.replaceRange(index, index + 1, fragments);
  }

  static bool _touchesStroke(_Sweep sweep, double radius, Stroke stroke) {
    final polygon = stroke.lowQualityPolygon;
    if (polygon.isEmpty) return false;
    if (stroke.centerline.isNotEmpty &&
        (stroke.lowQualityPath.contains(sweep.start) || stroke.lowQualityPath.contains(sweep.end))) {
      return true;
    }
    if (stroke.centerline.isEmpty) radius += stroke.options.size / 2;
    var previous = polygon.last;
    for (final point in polygon) {
      if (sweep.cut(previous, point, radius) != null) return true;
      previous = point;
    }
    return false;
  }

  /// Clips the centreline against the swept eraser. Interpolate boundary
  /// samples, including pressure, so a fast gesture can cut a sparsely
  /// sampled stroke without discarding either remaining side.
  static List<Stroke>? _cutStroke(_Sweep sweep, double radius, Stroke stroke) {
    final line = stroke.centerline.isEmpty ? _shapeCenterline(stroke) : stroke.centerline;
    final iterator = line.iterator;
    if (!iterator.moveNext()) return null;
    var a = iterator.current;
    final first = a;
    if (!iterator.moveNext()) {
      return sweep.cut(first, first, radius) == null ? null : const [];
    }
    List<Stroke>? fragments;
    Stroke? fragment;
    var prefixLength = 1;
    Stroke newFragment() {
      final result = Stroke(
        color: stroke.color,
        pressureEnabled: stroke.pressureEnabled,
        options: stroke.options.copyWith(
          isComplete: true,
          simulatePressure: false,
          streamline: 0,
          start: StrokeEndOptions.start(),
          end: StrokeEndOptions.end(),
        ),
        pageIndex: stroke.pageIndex,
        page: stroke.page,
        toolId: stroke.toolId,
      );
      fragments!.add(result);
      return result;
    }

    do {
      final b = iterator.current;
      final interval = sweep.cut(a, b, radius);
      if (interval == null) {
        if (fragments == null) {
          prefixLength++;
        } else {
          if (fragment == null) {
            fragment = newFragment()..addPoint(a, a.pressure);
          }
          fragment.addPoint(b, b.pressure);
        }
      } else {
        final (enter, exit) = interval;
        if (fragments == null) {
          fragments = [];
          if (prefixLength > 1 || enter > 0) {
            fragment = newFragment();
            for (final point in line.take(prefixLength)) {
              fragment.addPoint(point, point.pressure);
            }
          }
        }
        if (enter > 0) {
          fragment ??= newFragment()..addPoint(a, a.pressure);
          _addInterpolated(fragment, a, b, enter);
        }
        fragment = null;
        if (exit < 1) {
          fragment = newFragment();
          _addInterpolated(fragment, a, b, exit);
          fragment.addPoint(b, b.pressure);
        }
      }
      a = b;
    } while (iterator.moveNext());
    return fragments;
  }

  static void _addInterpolated(Stroke stroke, PointVector a, PointVector b, double t) {
    final pressure = a.pressure == null && b.pressure == null
        ? null
        : (a.pressure ?? .5) * (1 - t) + (b.pressure ?? .5) * t;
    stroke.addPoint(Offset(a.dx + (b.dx - a.dx) * t, a.dy + (b.dy - a.dy) * t), pressure);
  }

  static Iterable<PointVector> _shapeCenterline(Stroke stroke) sync* {
    final perimeter = stroke.lowQualityPolygon;
    if (perimeter.isEmpty) return;
    for (final point in perimeter) {
      yield PointVector.fromOffset(offset: point);
    }
    yield PointVector.fromOffset(offset: perimeter.first);
  }
}

/// Intersection of a line segment with a capsule, in segment coordinates.
class _Sweep {
  _Sweep(this.start, this.end)
    : axis = end - start, bounds = Rect.fromPoints(start, end);

  final Offset start, end, axis;
  final Rect bounds;

  (double, double)? cut(Offset a, Offset b, double radius) {
    final delta = b - a;
    final aRelative = a - start;
    final axisSquared = axis.distanceSquared;
    var enter = double.infinity;
    var exit = double.negativeInfinity;

    void include(double lo, double hi) {
      if (lo > hi || hi < 0 || lo > 1) return;
      enter = math.min(enter, math.max(0, lo));
      exit = math.max(exit, math.min(1, hi));
    }

    void cap(Offset relative) {
      final speedSquared = delta.distanceSquared;
      final c = relative.distanceSquared - radius * radius;
      if (speedSquared == 0) {
        if (c <= 0) include(0, 1);
        return;
      }
      final dot = _dot(relative, delta);
      final d = dot * dot - speedSquared * c;
      // A non-moving intersection at the exact boundary isn't a cut.
      if (d <= 0) return;
      final root = math.sqrt(d);
      include((-dot - root) / speedSquared, (-dot + root) / speedSquared);
    }

    cap(aRelative);
    if (axisSquared != 0) {
      cap(a - end);
      final projection = _band(_dot(axis, aRelative), _dot(axis, delta), 0, axisSquared);
      final distance = radius * math.sqrt(axisSquared);
      final strip = _band(_cross(axis, aRelative), _cross(axis, delta), -distance, distance);
      if (projection != null && strip != null) {
        include(math.max(projection.$1, strip.$1), math.min(projection.$2, strip.$2));
      }
    }
    return enter < exit ? (enter, exit) : null;
  }

  static double _dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
  static double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

  static (double, double)? _band(double atStart, double delta, double min, double max) {
    if (delta == 0) {
      return min <= atStart && atStart <= max ? (0.0, 1.0) : null;
    }
    final a = (min - atStart) / delta;
    final b = (max - atStart) / delta;
    return delta > 0 ? (a, b) : (b, a);
  }
}
