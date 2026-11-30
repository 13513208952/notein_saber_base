part of 'editor.dart';

extension on EditorState {
  double? get _eraserPressure =>
      stows.editorEraserPressure.value ? currentPressure : null;

  void _recordErase(int index, List<EraserEdit> edits) {
    if (edits.isEmpty) return;
    (_eraseEdits ??= []).add((pageIndex: index, edits: edits));
    coreInfo.pages[index].redrawStrokes();
  }

  void _updatePageStroke(Tool tool, Offset global) {
    final start = dragPageIndex!;
    final end = onWhichPageIsFocalPoint(global);
    if (end == null) return;
    final pages = coreInfo.pages;
    final direction = end.compareTo(start);

    void update(EditorPage page, Offset point) {
      if (tool is Pen) {
        tool.onDragUpdate(point, currentPressure);
      } else if (tool is Eraser) {
        tool.update(point, page.strokes, pressure: _eraserPressure);
      }
      page.redrawStrokes();
    }

    if (direction != 0) {
      final previous = _lastPageStrokePoint ?? global;
      Offset seam(RenderBox box, double y) {
        final a = box.globalToLocal(previous);
        final b = box.globalToLocal(global);
        final t = a.dy == b.dy
            ? 1.0
            : ((y - a.dy) / (b.dy - a.dy)).clamp(0.0, 1.0);
        return Offset(a.dx + (b.dx - a.dx) * t, y);
      }

      for (var i = start; ; i += direction) {
        final page = pages[i];
        final box = page.renderBox;
        if (box != null && box.attached) {
          if (i != start) {
            final entry = seam(box, direction > 0 ? 0 : page.size.height);
            if (tool is Pen) {
              tool.onDragStart(entry, page, i, currentPressure);
            } else if (tool is Eraser) {
              tool.start(entry, i, page.strokes, pressure: _eraserPressure);
            }
          }
          if (i != end) {
            update(page, seam(box, direction > 0 ? page.size.height : 0));
          }
        }
        if (i == end) break;
        // The starting page may have just detached; its pending edit still
        // belongs to it. Intermediate pages without a render box were skipped.
        if (i == start || (box != null && box.attached)) {
          if (tool is Pen) {
            final stroke = tool.onDragEnd();
            if (stroke != null && !stroke.isEmpty) {
              page.strokes.add(stroke);
              (_strokeFragments ??= []).add(stroke);
              page.redrawStrokes();
            }
          } else if (tool is Eraser) {
            _recordErase(i, tool.finish(page.strokes));
          }
        }
      }
      dragPageIndex = end;
      _setState();
    }
    final page = pages[end];
    update(page, page.renderBox!.globalToLocal(global));
    _lastPageStrokePoint = global;
  }

  // A single closed path is projected onto every touched page. Splitting the
  // input path at seams would close each lobe independently and lose the middle
  // of a rectangle or a lasso that crosses the seam twice.
  Map<int, SelectResult> _projectArea(Select area, {bool complete = false}) {
    final outline = area.selectResult.path;
    if (complete) outline.close();
    final bounds = outline.getBounds().inflate(1);
    final selecting = complete && currentTool is Select;
    final results = <int, SelectResult>{};
    for (final (index, page) in coreInfo.pages.indexed) {
      final box = page.renderBox;
      if (box == null || !box.attached || !box.hasSize) continue;
      final localBounds = Rect.fromPoints(
        box.globalToLocal(bounds.topLeft),
        box.globalToLocal(bounds.bottomRight),
      );
      if (!localBounds.overlaps(Offset.zero & page.size)) continue;
      final result = SelectResult(
        pageIndex: index,
        pageIndexStart: index,
        strokes: selecting ? [] : const [],
        images: selecting ? [] : const [],
        path: outline.transform(
          Matrix4.inverted(box.getTransformTo(null)).storage,
        ),
      );
      if (selecting) result.collect(page.strokes, page.images);
      results[index] = result;
    }
    return results;
  }

  Rect _selectionMoveBounds(Select tool) {
    var minX = double.negativeInfinity, minY = double.negativeInfinity;
    var maxX = double.infinity, maxY = double.infinity;
    for (final result in tool.selectedPages) {
      final size = coreInfo.pages[result.pageIndex].size;
      void include(Rect bounds) {
        minX = math.max(minX, math.min(0, -bounds.left));
        minY = math.max(minY, math.min(0, -bounds.top));
        maxX = math.min(maxX, math.max(0, size.width - bounds.right));
        maxY = math.min(maxY, math.max(0, size.height - bounds.bottom));
      }

      for (final stroke in result.strokes) {
        include(stroke.lowQualityPath.getBounds());
      }
      for (final image in result.images) {
        include(image.dstRect);
      }
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  void _updateGroupMove(Select tool, Offset global) {
    final box = coreInfo.pages[dragPageIndex!].renderBox;
    if (box == null || !box.attached) return;
    final position = box.globalToLocal(global);
    final raw = moveOffset + position - previousPosition;
    final bounds = _groupMoveBounds!;
    final total = Offset(
      raw.dx.clamp(bounds.left, bounds.right),
      raw.dy.clamp(bounds.top, bounds.bottom),
    );
    final delta = total - moveOffset;
    previousPosition = position;
    if (delta == Offset.zero) return;
    for (final result in tool.selectedPages) {
      _shiftSelection(result, delta);
      coreInfo.pages[result.pageIndex].redrawStrokes();
    }
    moveOffset = total;
  }

  HistoricMove _selectionMove(SelectResult result, Rect move) => HistoricMove(
    pageIndex: result.pageIndex,
    prevPageIndex: result.pageIndexStart!,
    strokes: result.strokes,
    images: result.images,
    offset: move,
  );

  void _shiftSelection(SelectResult result, Offset delta) {
    for (final stroke in result.strokes) {
      stroke.shift(delta);
    }
    for (final image in result.images) {
      image.dstRect = image.dstRect.shift(delta);
    }
    result.path = result.path.shift(delta);
  }

  void _duplicateSelections(Select select) {
    const offset = Offset(25, -25);
    final copies = <int, SelectResult>{};
    final strokes = <Stroke>[];
    final images = <EditorImage>[];
    for (final result in select.selectedPages) {
      final page = coreInfo.pages[result.pageIndex];
      final newStrokes = [
        for (final stroke in result.strokes) stroke.copy()..shift(offset),
      ];
      final newImages = [
        for (final image in result.images)
          image.copy()
            ..id = coreInfo.nextImageId++
            ..dstRect = image.dstRect.shift(offset),
      ];
      page.strokes.addAll(newStrokes);
      page.images.addAll(newImages);
      page.redrawStrokes();
      strokes.addAll(newStrokes);
      images.addAll(newImages);
      copies[result.pageIndex] = result.copyWith(
        strokes: newStrokes,
        images: newImages,
        path: result.path.shift(offset),
      );
    }
    select.selectPages(copies);
    history.recordChange(HistoricAdd(strokes: strokes, images: images));
    autosaveAfterDelay();
    _setState();
  }

  void _deleteSelections(Select select) {
    final strokes = <Stroke>[];
    final images = <EditorImage>[];
    for (final result in select.selectedPages) {
      final page = coreInfo.pages[result.pageIndex];
      page.strokes.removeWhere(result.strokes.contains);
      page.images.removeWhere(result.images.contains);
      page.redrawStrokes();
      strokes.addAll(result.strokes);
      images.addAll(result.images);
    }
    select.unselect();
    history.recordChange(HistoricDelete(strokes: strokes, images: images));
    autosaveAfterDelay();
    _setState();
  }
}
