part of 'editor.dart';

class _EditorSlot {
  _EditorSlot(
    this.path, {
    GlobalKey<EditorState>? key,
    this.title,
    this.pdfPath,
    this.tool,
  }) : key = key ?? GlobalKey<EditorState>();

  final String? path;
  final GlobalKey<EditorState> key;
  final String? title, pdfPath;
  final Tool? tool;
  EditorState? get state => key.currentState;
  String? get loadedPath {
    final loaded = state?.coreInfo.filePath;
    return loaded == null || loaded.isEmpty ? path : loaded;
  }
}

class _EditorWorkspaceState extends State<Editor>
    with SingleTickerProviderStateMixin {
  static const _closeThreshold = .10;
  static const _snapDistance = .045;
  static const _splitDuration = Duration(milliseconds: 220);

  late final _slots = [
    _EditorSlot(
      widget.path,
      key: widget.paneKey,
      title: widget.customTitle,
      pdfPath: widget.pdfPath,
    ),
  ];
  late _EditorSlot _focused = _slots.first;
  late final _divider = AnimationController(vsync: this, value: 1);
  EditorState? get _current => _focused.state;
  bool get _isSplit => _slots.length == 2;
  bool _documentsOpen = false, _overviewOpen = false, _pensOpen = true;
  final _canvasInteractions = ChangeNotifier();
  bool _choosingSecond = false, _changingDocuments = false;
  bool _refreshPending = false;
  bool get _canSplit =>
      !_changingDocuments &&
      _focused.loadedPath != null &&
      !Editor.isReservedPath(_focused.loadedPath!);
  _ImageAcrossPanes? _imageDrag;
  bool _transferringImage = false;
  _SelectionAcrossPanes? _selectionDrag;
  bool get _movingObjects => _transferringImage || _selectionDrag != null;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      if (state != .inactive && state != .hidden && state != .paused) return;
      for (final slot in _slots) {
        final pane = slot.state;
        if (pane == null) continue;
        if (pane._drawing && pane.currentTool is Pen) {
          pane.onDrawEnd(ScaleEndDetails());
        }
        if (pane.savingState.value != .saved) unawaited(pane.saveToFile());
      }
    });
    DynamicMaterialApp.addFullscreenListener(_refresh);
    stows.editorActionOrder.addListener(_refresh);
    stows.editorHiddenActions.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  void _paneChanged(EditorState pane) {
    if (pane.widget.key != _focused.key || _refreshPending || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      _refresh();
      return;
    }
    _refreshPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshPending = false;
      if (mounted) _refresh();
    });
  }

  void _setOverview(bool open) {
    if (_current case final pane? when open)
      pane._pageIndex.value = pane.currentPageIndex;
    setState(() => _overviewOpen = open);
  }

  void _setDocuments(bool open) => setState(() {
    _documentsOpen = open;
    if (!open) _choosingSecond = false;
  });

  void _togglePens() => setState(() => _pensOpen = !_pensOpen);

  bool _drawingInAnotherPane(EditorState pane) => _slots.any(
    (slot) => slot.state != pane && (slot.state?._drawing ?? false),
  );

  void _focus(EditorState pane) {
    if (_current == pane || _changingDocuments || _drawingInAnotherPane(pane))
      return;
    final next = _slots.firstWhere((slot) => slot.key == pane.widget.key);
    _selectSlot(next);
  }

  void _canvasInteracted(EditorState pane) {
    _focus(pane);
    if (_overviewOpen) _setOverview(false);
    _canvasInteractions.notifyListenersPlease();
  }

  void _selectSlot(_EditorSlot next) {
    if (_focused == next) return;
    _current?.quillFocus.value?.focusNode.unfocus();
    setState(() => _focused = next);
  }

  void _shareTool(EditorState source, Tool tool) {
    if (!_isSplit || tool == Tool.textEditing) return;
    for (final slot in _slots) {
      final other = slot.state;
      if (other != null && other != source) other._adoptSharedTool(tool);
    }
  }

  Tool? get _penTool {
    final tool = _current?.currentTool;
    return tool == Tool.textEditing ? Pen.currentPen : tool;
  }

  void _toggleSplit() {
    if (!_canSplit) return;
    if (_isSplit) {
      unawaited(_closePane(_slots.firstWhere((slot) => slot != _focused)));
    } else {
      setState(() {
        _choosingSecond = true;
        _documentsOpen = true;
      });
    }
  }

  Future<bool> _savePane(_EditorSlot slot) async {
    final pane = slot.state;
    if (pane == null || pane.savingState.value == .saved) return true;
    await pane.saveToFile();
    if (!mounted || !pane.mounted) return false;
    if (pane.savingState.value == .saved) return true;
    pane.snackBarNeedsToSaveBeforeExiting();
    return false;
  }

  Future<void> _openDocument(String path) async {
    if (_changingDocuments || _movingObjects) return;
    for (final slot in _slots) {
      if (slot.loadedPath != path) continue;
      if (_choosingSecond) return;
      _selectSlot(slot);
      _setDocuments(false);
      return;
    }
    if (_choosingSecond && !_isSplit) {
      await _openInSplit(path, AxisDirection.right);
      return;
    }
    await _replacePane(_focused, path);
  }

  Future<void> _openInSplit(String path, AxisDirection side) async {
    if (!_canSplit ||
        _movingObjects ||
        _slots.any((slot) => slot.loadedPath == path))
      return;
    final onRight = side == AxisDirection.right;
    if (_isSplit) {
      await _replacePane(onRight ? _slots.last : _slots.first, path);
      return;
    }
    final next = _EditorSlot(path, tool: _penTool);
    _divider.value = onRight ? 1 : 0;
    setState(() {
      _slots.insert(onRight ? 1 : 0, next);
      _focused = next;
      _choosingSecond = _documentsOpen = false;
    });
    unawaited(_animateDivider(.5));
  }

  Future<void> _replacePane(_EditorSlot previous, String path) async {
    setState(() => _changingDocuments = true);
    final saved = await _savePane(previous);
    if (!mounted) return;
    setState(() {
      _changingDocuments = false;
      if (!saved) return;
      final next = _EditorSlot(path, tool: _penTool);
      _slots[_slots.indexOf(previous)] = next;
      _focused = next;
      _choosingSecond = _documentsOpen = false;
    });
  }

  Future<void> _animateDivider(double target) => _divider.animateTo(
    target,
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : _splitDuration,
    curve: Curves.easeOutCubic,
  );

  Future<void> _closePane(_EditorSlot closing) async {
    if (_changingDocuments || _movingObjects || !_isSplit) return;
    setState(() => _changingDocuments = true);
    final saved = await _savePane(closing);
    if (!mounted) return;
    if (!saved) {
      setState(() => _changingDocuments = false);
      unawaited(_animateDivider(.5));
      return;
    }
    _selectSlot(_slots.firstWhere((slot) => slot != closing));
    try {
      await _divider
          .animateTo(
            closing == _slots.first ? 0 : 1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : _splitDuration,
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    setState(() {
      _slots.remove(closing);
      _changingDocuments = false;
    });
  }

  void _settleDivider() {
    if (_divider.value <= _closeThreshold) {
      unawaited(_closePane(_slots.first));
    } else if (_divider.value >= 1 - _closeThreshold) {
      unawaited(_closePane(_slots.last));
    } else if ((_divider.value - .5).abs() <= _snapDistance) {
      unawaited(_animateDivider(.5));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final showChrome =
        !DynamicMaterialApp.isFullscreen ||
        stows.editorToolbarShowInFullscreen.value;
    final hasNote = current != null && current.coreInfo.filePath.isNotEmpty;
    final overview = _overviewOpen && hasNote;
    final activePaths = <String>{
      for (final slot in _slots)
        if (slot.loadedPath case final path?) path,
    };
    final panes = [
      for (final slot in _slots)
        _EditorPane(
          key: slot.key,
          workspace: this,
          focused: slot == _focused,
          path: slot.path,
          customTitle: slot.title,
          pdfPath: slot.pdfPath,
          initialTool: slot.tool,
        ),
    ];
    return Scaffold(
      backgroundColor: const Color(0xff171717),
      body: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned.fill(
              child: AnimatedPadding(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : editorPageOverviewDuration,
                curve: editorPanelMotionCurve,
                padding: EdgeInsets.only(
                  right: overview && constraints.maxWidth > 720
                      ? editorPanelWidth(constraints.maxWidth)
                      : 0,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    EditorImageDragScope(
                      onUpdate: _previewImageDrag,
                      onDrop: _dropImage,
                      onCancel: _clearImageDrag,
                      child: _buildPanes(panes),
                    ),
                    if (current != null &&
                        showChrome &&
                        _pensOpen &&
                        current._canEdit)
                      SafeArea(
                        top: false,
                        child: EditorPenDock(
                          initialDock: stows.editorToolbarAlignment.value,
                          onDockChanged: (edge) =>
                              stows.editorToolbarAlignment.value = edge,
                          compactChild: EditorPenPreview(
                            tool: _penTool!.toolId,
                          ),
                          child: current._buildPalette(),
                        ),
                      ),
                    if (current != null && showChrome)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: current._buildCommands(context, overview),
                      ),
                  ],
                ),
              ),
            ),
            if (_selectionDrag case final drag?)
              Positioned.fill(child: _buildSelectionDrag(drag)),
            if (_imageDrag case final drag?)
              Positioned.fromRect(
                rect: drag.rect,
                child: IgnorePointer(
                  child: Material(
                    elevation: 4,
                    child: Opacity(
                      opacity: .85,
                      child: drag.image.buildImageWidget(
                        context: context,
                        overrideBoxFit: BoxFit.fill,
                        isBackground: false,
                        invert: false,
                      ),
                    ),
                  ),
                ),
              ),
            if (hasNote)
              Positioned.fill(child: current._buildOverview(overview)),
            Positioned.fill(
              child: EditorDocumentOverlay(
                open: _documentsOpen,
                activePaths: activePaths,
                choosingSecond: _choosingSecond,
                canvasWidth:
                    constraints.maxWidth -
                    (overview && constraints.maxWidth > 720
                        ? editorPanelWidth(constraints.maxWidth)
                        : 0),
                splitFraction: _isSplit ? _divider.value : .5,
                onSplitDocument: _canSplit ? _openInSplit : null,
                onClose: () => _setDocuments(false),
                onOpenDocument: _openDocument,
                onCreateStandard: () =>
                    _current?._createFromDocuments(quick: false),
                onCreateQuick: () =>
                    _current?._createFromDocuments(quick: true),
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: current == null || showChrome
          ? null
          : current._editorAction(
              Icons.fullscreen_exit,
              t.editor.toolbar.fullscreen,
              current._toggleFullscreen,
            ),
    );
  }

  Widget _buildPanes(List<_EditorPane> panes) => LayoutBuilder(
    builder: (context, bounds) {
      return AnimatedBuilder(
        animation: _divider,
        builder: (context, _) {
          final split = panes.length == 2;
          final x = bounds.maxWidth * _divider.value;
          return Stack(
            fit: StackFit.expand,
            children: [
              for (var i = 0; i < panes.length; i++)
                Positioned(
                  key: ObjectKey(panes[i].key),
                  top: 0,
                  bottom: 0,
                  left: i == 0 ? 0 : x,
                  width: math.max(
                    1.0,
                    !split
                        ? bounds.maxWidth
                        : i == 0
                        ? x
                        : bounds.maxWidth - x,
                  ),
                  child: ClipRect(
                    child: IgnorePointer(
                      ignoring: _changingDocuments,
                      child: panes[i],
                    ),
                  ),
                ),
              if (split)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: x - 13,
                  width: 26,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: _changingDocuments
                          ? null
                          : (_) => _divider.stop(),
                      onHorizontalDragUpdate: _changingDocuments
                          ? null
                          : (details) {
                              _divider.value =
                                  (_divider.value +
                                          details.delta.dx / bounds.maxWidth)
                                      .clamp(.025, .975);
                            },
                      onHorizontalDragEnd: _changingDocuments
                          ? null
                          : (_) => _settleDivider(),
                      onHorizontalDragCancel: _changingDocuments
                          ? null
                          : _settleDivider,
                      onDoubleTap: _changingDocuments
                          ? null
                          : () => _animateDivider(.5),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          const VerticalDivider(
                            width: 2,
                            thickness: 2,
                            color: Color(0xff454545),
                          ),
                          Align(
                            alignment: Alignment(
                              _focused == _slots.first ? -.10 : .10,
                              0,
                            ),
                            child: Container(
                              width: 4,
                              height: 62,
                              decoration: BoxDecoration(
                                color: const Color(0xff0782fa),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
    },
  );

  (EditorState, int, RenderBox)? _dropTarget(
    Offset global, {
    EditorState? except,
  }) {
    if (!_isSplit || _changingDocuments) return null;
    for (final slot in _slots) {
      final target = slot.state;
      if (target == null || target == except || !target._canEdit) continue;
      final box = target._canvasGestureDetectorKey.currentContext
          ?.findRenderObject();
      if (box is! RenderBox ||
          !box.hasSize ||
          !(Offset.zero & box.size).contains(box.globalToLocal(global)))
        continue;
      final index = target.onWhichPageIsFocalPoint(global);
      if (index == null) return null;
      return (target, index, target.coreInfo.pages[index].renderBox!);
    }
    return null;
  }

  EditorState? _imageSource(EditorImage image) {
    for (final slot in _slots) {
      final pane = slot.state;
      if (pane != null &&
          pane._canEdit &&
          image.pageIndex < pane.coreInfo.pages.length &&
          pane.coreInfo.pages[image.pageIndex].images.contains(image))
        return pane;
    }
    return null;
  }

  void _clearImageDrag() {
    if (_imageDrag != null) setState(() => _imageDrag = null);
  }

  void _previewImageDrag(EditorImage image, Offset global, Offset grab) {
    final source = _imageSource(image);
    final pageBox =
        source == null || _dropTarget(global, except: source) == null
        ? null
        : source.coreInfo.pages[image.pageIndex].renderBox;
    if (pageBox == null || !pageBox.attached) {
      _clearImageDrag();
      return;
    }
    final workspaceBox = context.findRenderObject()! as RenderBox;
    final at = workspaceBox.globalToLocal(global);
    final extent =
        pageBox.localToGlobal(image.dstRect.size.bottomRight(Offset.zero)) -
        pageBox.localToGlobal(Offset.zero);
    setState(
      () => _imageDrag = _ImageAcrossPanes(
        image,
        Rect.fromLTWH(
          at.dx - grab.dx * extent.dx,
          at.dy - grab.dy * extent.dy,
          extent.dx,
          extent.dy,
        ),
      ),
    );
  }

  bool _dropImage(EditorImage image, Offset global, Offset grab) {
    _clearImageDrag();
    if (_movingObjects) return false;
    final source = _imageSource(image);
    if (source == null) return false;
    final destination = _dropTarget(global, except: source);
    final sourceBox = source.coreInfo.pages[image.pageIndex].renderBox;
    if (destination == null || sourceBox == null || !sourceBox.attached)
      return false;
    final (target, index, targetBox) = destination;
    final scale = _globalPageScale(sourceBox) / _globalPageScale(targetBox);
    final size = image.dstRect.size * scale;
    final position =
        targetBox.globalToLocal(global) -
        Offset(grab.dx * size.width, grab.dy * size.height);
    _transferringImage = true;
    unawaited(_transferImage(source, image, target, index, position & size));
    return true;
  }

  Future<void> _transferImage(
    EditorState source,
    EditorImage image,
    EditorState target,
    int index,
    Rect rect,
  ) async {
    final sourcePage = source.coreInfo.pages[image.pageIndex];
    final targetPage = target.coreInfo.pages[index];
    try {
      final moved = await _copyImageTo(
        image,
        target,
        index,
        rect,
        activate: true,
      );
      if (!mounted ||
          !source.mounted ||
          !source._canEdit ||
          !target.mounted ||
          !target._canEdit ||
          !sourcePage.images.contains(image) ||
          target.coreInfo.pages.indexOf(targetPage) != index)
        return;
      target._setTool(target._selection);
      target.setState(() {
        targetPage.images.add(moved);
        target.history.recordChange(
          HistoricAdd(strokes: const [], images: [moved]),
        );
      });
      target.autosaveAfterDelay();
      if (source._selection.selectResult.images.contains(image))
        source._selection.unselect();
      source.onDeleteImage(image);
      _focus(target);
    } catch (error, stack) {
      source.log.warning('Cannot move image to the other note', error, stack);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.panelText('Could not move the image', '无法移动图片'),
            ),
          ),
        );
    } finally {
      _transferringImage = false;
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _canvasInteractions.dispose();
    DynamicMaterialApp.removeFullscreenListener(_refresh);
    stows.editorActionOrder.removeListener(_refresh);
    stows.editorHiddenActions.removeListener(_refresh);
    if (DynamicMaterialApp.isFullscreen)
      DynamicMaterialApp.setFullscreen(false, updateSystem: true);
    _divider.dispose();
    _selectionDrag?.position.dispose();
    super.dispose();
  }
}

class _ImageAcrossPanes {
  const _ImageAcrossPanes(this.image, this.rect);
  final EditorImage image;
  final Rect rect;
}
