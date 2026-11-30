import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:sbn/tool_id.dart';

enum SelectionShape { freehand, rectangle }

class Select extends Tool {
  new();

  static final _currentSelect = Select();
  static Select get currentSelect => _currentSelect;

  /// The minimum ratio of points inside a stroke or image
  /// for it to be selected.
  static const minPercentInside = 0.7;

  var _selectResult = SelectResult(
    pageIndex: -1,
    strokes: const [],
    images: const [],
    path: Path(),
    pageIndexStart: null,
  );
  Map<int, SelectResult>? _acrossPages;

  SelectResult get selectResult => _selectResult;
  set selectResult(SelectResult result) {
    _selectResult = result;
    _acrossPages = null;
  }

  bool get spansPages => _acrossPages != null;
  Iterable<SelectResult> get selectedPages => _acrossPages?.values ?? [_selectResult];

  SelectResult? resultForPage(int index) =>
      _acrossPages?[index] ??
      (_selectResult.pageIndex == index ? _selectResult : null);

  void selectPages(Map<int, SelectResult> results) {
    if (results.isEmpty) return unselect();
    _selectResult = results.values.first;
    _acrossPages = results.length > 1 ? results : null;
    doneSelecting = true;
  }
  var doneSelecting = false;
  SelectionShape shape = .freehand;
  Offset _origin = .zero;


  @override
  ToolId get toolId => .select;

  void unselect() {
    doneSelecting = false;
    _acrossPages = null;
    selectResult.pageIndex = -1;
  }

  Color? getDominantStrokeColor() {
    if (!doneSelecting) return null;

    final colorDistribution = <Color, int>{};
    for (final result in selectedPages) {
      for (final stroke in result.strokes) {
        colorDistribution.update(
          stroke.color,
          (value) => value + stroke.length,
          ifAbsent: () => stroke.length,
        );
      }
    }
    if (colorDistribution.isEmpty) return null;

    return colorDistribution.entries.reduce((a, b) {
      return a.value > b.value ? a : b;
    }).key;
  }

  void onDragStart(Offset position, int pageIndex) {
    doneSelecting = false;
    selectResult = SelectResult(
      pageIndex: pageIndex,
      strokes: [],
      images: [],
      path: Path(),
      pageIndexStart: pageIndex,
    );
    _origin = position;
    if (shape == .freehand) {
      selectResult.path.moveTo(position.dx, position.dy);
    }
  }

  void onDragUpdate(Offset position) {
    if (shape == .rectangle) {
      selectResult.path
        ..reset()
        ..addRect(Rect.fromPoints(_origin, position));
    } else {
      selectResult.path.lineTo(position.dx, position.dy);
    }
  }

  /// Selects complete objects when any part intersects the selection area.
  void onDragEnd(List<Stroke> strokes, List<EditorImage> images) {
    selectResult.path.close();
    selectResult.collect(strokes, images);
    doneSelecting = true;
  }

  static double polygonPercentInside(Path selection, List<Offset> polygon) {
    int pointsInside = 0;
    for (final point in polygon) {
      if (selection.contains(point)) {
        pointsInside++;
      }
    }
    return pointsInside / polygon.length;
  }
}

class SelectResult {
  int pageIndex;
  final List<Stroke> strokes;
  final List<EditorImage> images;
  Path path;
  int? pageIndexStart;

  new({
    required this.pageIndex,
    required this.strokes,
    required this.images,
    required this.path,
    required this.pageIndexStart,
  });

  void collect(List<Stroke> pageStrokes, List<EditorImage> pageImages) {
    final bounds = path.getBounds();
    bool intersects(Path object) => !Path.combine(
      PathOperation.intersect, path, object,
    ).getBounds().isEmpty;

    for (final stroke in pageStrokes) {
      final outline = stroke.lowQualityPath;
      if (bounds.overlaps(outline.getBounds()) && intersects(outline)) {
        strokes.add(stroke);
      }
    }
    for (final image in pageImages) {
      final rect = image.dstRect;
      if (bounds.overlaps(rect) && intersects(Path()..addRect(rect))) {
        images.add(image);
      }
    }
  }

  bool get isEmpty {
    return strokes.isEmpty && images.isEmpty;
  }

  SelectResult copyWith({
    int? pageIndex,
    List<Stroke>? strokes,
    List<EditorImage>? images,
    Path? path,
    int? pageIndexStart,
  }) {
    return SelectResult(
      pageIndex: pageIndex ?? this.pageIndex,
      strokes: strokes ?? this.strokes,
      images: images ?? this.images,
      path: path ?? this.path,
      pageIndexStart: pageIndexStart ?? this.pageIndexStart,
    );
  }
}
