part of 'editor.dart';

double _globalPageScale(RenderBox box) =>
    (box.localToGlobal(const Offset(1, 0)) - box.localToGlobal(Offset.zero))
        .distance;

bool _selectionTouches(SelectResult selection, Offset point) =>
    selection.images.any((image) => image.dstRect.contains(point)) ||
    selection.strokes.any(
      (stroke) => stroke.lowQualityPath
          .getBounds()
          .inflate(math.max(4.0, stroke.options.size / 2))
          .contains(point),
    );

class _SelectionAcrossPanes {
  _SelectionAcrossPanes(
    this.source,
    this.page,
    this.selection,
    this.start,
    RenderBox box,
  ) : origin = box.localToGlobal(Offset.zero),
      grab = box.globalToLocal(start),
      scale = _globalPageScale(box),
      position = ValueNotifier(start);

  final EditorState source;
  final EditorPage page;
  final SelectResult selection;
  final Offset start, origin, grab;
  final double scale;
  final ValueNotifier<Offset> position;
  bool cancelled = false;
}

extension on _EditorWorkspaceState {
  void _startSelectionDrag(
    EditorState source,
    EditorPage page,
    SelectResult selection,
    Offset point,
  ) {
    if (_movingObjects) return;
    final box = page.renderBox!;
    final drag = _SelectionAcrossPanes(source, page, selection, point, box);
    _selectionDrag = drag;
    _refresh();
  }

  SelectResult? _hiddenSelection(EditorState source, EditorPage page) {
    final drag = _selectionDrag;
    return drag != null && drag.source == source && drag.page == page
        ? drag.selection
        : null;
  }

  bool _updateSelectionDrag(EditorState source, Offset point) {
    final drag = _selectionDrag;
    if (drag == null || drag.source != source) return false;
    if (!drag.cancelled) drag.position.value = point;
    return true;
  }

  void _cancelSelectionDrag(EditorState source) {
    if (_selectionDrag case final drag? when drag.source == source)
      drag.cancelled = true;
  }

  void _clearSelectionDrag(_SelectionAcrossPanes drag) {
    if (!mounted || _selectionDrag != drag) return;
    _selectionDrag = null;
    _refresh();
    drag.position.dispose();
    if (drag.source.mounted) drag.source._setState();
  }

  bool _endSelectionDrag(EditorState source) {
    final drag = _selectionDrag;
    if (drag == null || drag.source != source) return false;
    final point = drag.position.value;
    final drop = drag.cancelled || point == drag.start
        ? null
        : _dropTarget(point);
    if (drop == null) {
      _clearSelectionDrag(drag);
      return true;
    }
    final (target, index, box) = drop;
    final anchor = box.globalToLocal(point);
    if (target == source) {
      final selection = drag.selection;
      final oldIndex = selection.pageIndex;
      final delta = anchor - drag.grab;
      final move = Rect.fromLTRB(delta.dx, delta.dy, delta.dx, delta.dy);
      for (final stroke in selection.strokes) {
        source.moveStrokeToPage(stroke, oldIndex, index);
        stroke.shift(delta);
      }
      for (final image in selection.images) {
        source.moveImageToPage(image, oldIndex, index);
        image.dstRect = image.dstRect.shift(delta);
      }
      selection.path = selection.path.shift(delta);
      selection.pageIndex = selection.pageIndexStart = index;
      source.history.recordChange(
        HistoricMove(
          pageIndex: index,
          prevPageIndex: oldIndex,
          strokes: selection.strokes,
          images: selection.images,
          offset: move,
        ),
      );
      drag.page.redrawStrokes();
      source.coreInfo.pages[index].redrawStrokes();
      _clearSelectionDrag(drag);
      source.autosaveAfterDelay();
    } else {
      final ratio = drag.scale / _globalPageScale(box);
      unawaited(
        _transferSelection(
          drag,
          target,
          index,
          ratio,
          anchor - drag.grab * ratio,
        ),
      );
    }
    return true;
  }

  Future<void> _transferSelection(
    _SelectionAcrossPanes drag,
    EditorState target,
    int index,
    double ratio,
    Offset offset,
  ) async {
    final selection = drag.selection;
    final source = drag.source;
    final page = target.coreInfo.pages[index];
    try {
      final images = <EditorImage>[
        for (final image in selection.images)
          await _copyImageTo(
            image,
            target,
            index,
            (image.dstRect.topLeft * ratio + offset) &
                (image.dstRect.size * ratio),
          ),
      ];
      if (!mounted ||
          !source.mounted ||
          !source._canEdit ||
          !target.mounted ||
          !target._canEdit ||
          !source.coreInfo.pages.contains(drag.page) ||
          target.coreInfo.pages.indexOf(page) != index ||
          !selection.strokes.every(drag.page.strokes.contains) ||
          !selection.images.every(drag.page.images.contains))
        return;
      final strokes = [
        for (final stroke in selection.strokes)
          stroke.mappedTo(page, index, scale: ratio, offset: offset),
      ];
      final matrix = Matrix4.translationValues(offset.dx, offset.dy, 0)
        ..scaleByDouble(ratio, ratio, 1, 1);
      target._setTool(target._selection);
      target.setState(() {
        page.strokes.addAll(strokes);
        page.images.addAll(images);
        target._selection
          ..doneSelecting = true
          ..selectResult = SelectResult(
            pageIndex: index,
            pageIndexStart: index,
            strokes: strokes,
            images: images,
            path: selection.path.transform(matrix.storage),
          );
        target.history.recordChange(
          HistoricAdd(strokes: strokes, images: images),
        );
      });
      drag.page.strokes.removeWhere(selection.strokes.contains);
      drag.page.images.removeWhere(selection.images.contains);
      source.history.recordChange(
        HistoricDelete(strokes: selection.strokes, images: selection.images),
      );
      source._selection.unselect();
      page.redrawStrokes();
      drag.page.redrawStrokes();
      target.autosaveAfterDelay();
      source.autosaveAfterDelay();
      _focus(target);
    } catch (error, stack) {
      source.log.warning(
        'Cannot move selection to the other note',
        error,
        stack,
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.panelText('Could not move selection', '无法移动选区'),
            ),
          ),
        );
    } finally {
      _clearSelectionDrag(drag);
    }
  }

  Widget _buildSelectionDrag(_SelectionAcrossPanes drag) {
    final selection = drag.selection;
    final theme = Theme.of(context);
    final invert = stows.editorAutoInvert.value && theme.brightness == .dark;
    final size = drag.page.size;
    final workspace = (context.findRenderObject()! as RenderBox).globalToLocal(
      drag.origin,
    );
    final primary = theme.colorScheme.primary;
    return IgnorePointer(
      child: ValueListenableBuilder<Offset>(
        valueListenable: drag.position,
        builder: (context, point, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: workspace.dx + point.dx - drag.start.dx,
              top: workspace.dy + point.dy - drag.start.dy,
              width: size.width,
              height: size.height,
              child: Transform.scale(
                scale: drag.scale,
                alignment: Alignment.topLeft,
                child: child,
              ),
            ),
          ],
        ),
        child: RepaintBoundary(
          child: SizedBox.fromSize(
            size: size,
            child: CustomPaint(
              foregroundPainter: CanvasPainter(
                invert: invert,
                strokes: selection.strokes,
                currentStroke: null,
                currentSelection: selection,
                primaryColor: primary,
                page: drag.page,
                showPageIndicator: false,
                pageIndex: selection.pageIndex,
                totalPages: 1,
                currentScale: drag.scale,
                defaultTextStyle: theme.textTheme.bodyMedium!,
              ),
              painter: CanvasHighlightsPainter(
                invert: invert,
                strokes: selection.strokes,
                currentStroke: null,
                currentSelection: selection,
                primaryColor: primary,
                currentScale: drag.scale,
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final image in selection.images)
                    Positioned.fromRect(
                      rect: image.dstRect,
                      child: _DragImagePreview(image, invert: invert),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<EditorImage> _copyImageTo(
  EditorImage image,
  EditorState target,
  int index,
  Rect rect, {
  bool activate = false,
}) async {
  final assets = OrderedAssetCache();
  final json = image.toJson(assets)
    ..addAll({
      'id': target.coreInfo.nextImageId++,
      'i': index,
      'x': rect.left,
      'y': rect.top,
      'w': rect.width,
      'h': rect.height,
    });
  final bytes = <Uint8List>[];
  for (var i = 0; i < assets.length; i++) {
    final asset = await assets.getBytes(i);
    bytes.add(asset is Uint8List ? asset : Uint8List.fromList(asset));
  }
  return EditorImage.fromJson(
      json,
      inlineAssets: bytes,
      sbnPath: target.coreInfo.filePath,
      assetCache: target.coreInfo.assetCache,
    )
    ..newImage = activate
    ..onMoveImage = target.onMoveImage
    ..onDeleteImage = target.onDeleteImage
    ..onMiscChange = target.autosaveAfterDelay;
}

class _DragImagePreview extends StatelessWidget {
  const _DragImagePreview(this.image, {required this.invert});
  final EditorImage image;
  final bool invert;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: SizedOverflowBox(
      size: image.srcRect.size,
      alignment: Alignment.topLeft,
      child: Transform.translate(
        offset: -image.srcRect.topLeft,
        child: image.buildImageWidget(
          context: context,
          overrideBoxFit: null,
          isBackground: false,
          invert: invert && image.invertible,
        ),
      ),
    ),
  );
}
