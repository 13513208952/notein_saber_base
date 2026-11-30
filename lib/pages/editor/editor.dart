import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase, TickerCanceled;
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart' as flutter_quill;
import 'package:keybinder/keybinder.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/save_indicator.dart';
import 'package:saber/components/editor/editor_document_panel.dart';
import 'package:saber/components/editor/editor_page_overview.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/components/editor/editor_pen_dock.dart';
import 'package:saber/components/editor/editor_export_dialog.dart';
import 'package:saber/components/editor/editor_pen_palette.dart';
import 'package:saber/components/home/reference_note_creation.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/components/home/reference_home_style.dart' show homePopupPosition;
import 'package:saber/components/settings/reference_settings.dart';
import 'package:saber/components/editor/read_only_banner.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/components/toolbar/editor_bottom_sheet.dart';
import 'package:saber/components/toolbar/editor_page_manager.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/editor/editor_history.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/nextcloud/saber_syncer.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/extensions/canvas_background_pattern_localized.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/whiteboard.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/change.dart';
import 'package:super_clipboard/super_clipboard.dart';

part 'editor_workspace.dart';
part 'editor_more_options.dart';
part 'editor_selection_drag.dart';

class const _PhotoInfo(final Uint8List bytes, final String extension);

class Editor extends StatefulWidget {
  const Editor({super.key, this.path, this.customTitle, this.pdfPath, this.paneKey});

  final String? path;
  final String? customTitle;
  final String? pdfPath;
  final GlobalKey<EditorState>? paneKey;

  /// The file extension used by the app.
  /// Files with this extension are
  /// encoded in BSON format.
  static const extension = '.sbn2';

  /// The old file extension used by the app.
  /// Files with this extension are
  /// encoded in JSON format.
  static const extensionOldJson = '.sbn';

  static const double gapBetweenPages = 1;

  /// Returns true if [path] belongs to a hidden file
  /// used by other functions of the app
  static bool isReservedPath(String path) {
    return _reservedFilePaths.any((regex) => regex.hasMatch(path));
  }

  static final _reservedFilePaths = <RegExp>[
    RegExp(RegExp.escape(Whiteboard.filePath)),
  ];

  /// Whether the platform can rasterize a pdf
  static var canRasterPdf = true;

  @override
  State<Editor> createState() => _EditorWorkspaceState();
}

class _EditorPane extends StatefulWidget {
  const _EditorPane({
    required super.key,
    required this.workspace,
    required this.focused,
    required this.path,
    this.initialTool,
    this.customTitle,
    this.pdfPath,
  });

  final _EditorWorkspaceState workspace;
  final bool focused;
  final String? path;
  bool get needsNaming => path == null;
  final Tool? initialTool;
  final String? customTitle;
  final String? pdfPath;

  @override
  State<_EditorPane> createState() => EditorState();
}

class EditorState extends State<_EditorPane> {
  final log = Logger('EditorState');

  _EditorWorkspaceState get _workspace => widget.workspace;
  bool get _overviewOpen => _workspace._overviewOpen && widget.focused;
  bool _reading = false;
  bool get _canEdit => !_reading && !coreInfo.readOnly;
  final _pageIndex = ValueNotifier(0);
  final _moreAnchor = GlobalKey();

  void _jumpToPage(int index) {
    _canvasGestureDetectorKey.currentState?.jumpToPage(index);
    _pageIndex.value = index;
  }

  void _updateOverviewIndex() {
    if (_overviewOpen && mounted) _pageIndex.value = currentPageIndex;
  }

  void _appendPage(int after) {
    insertPageAfter(after);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _jumpToPage(after + 1);
    });
  }

  late var coreInfo = EditorCoreInfo.placeholder;

  final _canvasGestureDetectorKey = GlobalKey<CanvasGestureDetectorState>();
  final _transformationController = TransformationController();
  double get scrollY {
    final transformation = _transformationController.value;
    final scale = transformation.approxScale;
    final translation = transformation.getTranslation();
    final gestureDetector = _canvasGestureDetectorKey.currentState;

    if (gestureDetector == null) {
      log.warning('scrollY: Could not find CanvasGestureDetectorState');
      return translation.y / scale;
    } else {
      final middle = gestureDetector.containerBounds.maxHeight / 2;
      return (translation.y - middle) / scale + middle;
    }
  }

  var history = EditorHistory();

  late bool needsNaming = widget.needsNaming && stows.editorPromptRename.value;

  final _selection = Select();
  bool _drawing = false;

  late Tool _currentTool = () {
    final shared = widget.initialTool;
    if (shared != null) return _copyTool(shared);
    switch (stows.lastTool.value) {
      case .fountainPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.fountainPen();
        }
        return Pen.currentPen;
      case .ballpointPen:
        if (Pen.currentPen.toolId != stows.lastTool.value) {
          Pen.currentPen = Pen.ballpointPen();
        }
        return Pen.currentPen;
      case .shapePen:
      case .pencil:
      case .laserPointer:
        return Pen.currentPen = Pen.fountainPen();
      case .highlighter:
        return Highlighter.currentHighlighter;
      case .eraser:
        return Eraser();
      case .select:
        return _selection;
      case .textEditing:
        return Tool.textEditing;
    }
  }();
  Tool get currentTool => _currentTool;
  set currentTool(Tool tool) {
    _currentTool = tool is Select ? (_selection..shape = tool.shape) : tool;
    if (_currentTool is! Eraser) _lastNonEraserTool = _currentTool;
    stows.lastTool.value = tool.toolId;
    _workspace._shareTool(this, tool);
  }

  ValueNotifier<SavingState> savingState = ValueNotifier(SavingState.saved);
  Timer? _delayedSaveTimer;
  Future<void>? _fileSave;
  Timer? _watchServerTimer;

  // used to prevent accidentally drawing when pinch zooming
  var lastSeenPointerCount = 0;
  Timer? _lastSeenPointerCountTimer;

  ValueNotifier<QuillStruct?> quillFocus = ValueNotifier(null);

  /// The last non-Eraser [currentTool] value.
  late Tool _lastNonEraserTool = Pen.currentPen;

  /// If the stylus button is pressed, or was pressed, during the current draw gesture.
  ///
  /// For now, this also includes when an [PointerDeviceKind.inverseStylus] is
  /// used since the stylus rear-end and stylus button currently act the same.
  /// If we add customized button bindings, we may have to separate this again.
  var stylusButtonWasPressed = false;

  @override
  void initState() {
    DynamicMaterialApp.addFullscreenListener(_setState);

    _initAsync();
    if (widget.focused) _assignKeybindings();
    widget.workspace._paneChanged(this);
    _transformationController.addListener(_updateOverviewIndex);

    super.initState();
  }

  @override
  void didUpdateWidget(_EditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focused == widget.focused) return;
    if (widget.focused) {
      _assignKeybindings();
      _updateOverviewIndex();
    } else {
      _removeKeybindings();
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (mounted) _workspace._paneChanged(this);
  }

  void _initAsync() async {
    final filePath = widget.path ?? await FileManager.newFilePath('/');
    if (!mounted) return;
    filenameTextEditingController.text = p.basename(filePath);

    if (needsNaming) {
      filenameTextEditingController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: filenameTextEditingController.text.length,
      );
    }

    await _loadCoreInfo(filePath);

    if (mounted && widget.pdfPath != null) {
      await importPdfFromFilePath(widget.pdfPath!);
    }
  }

  Tool _copyTool(Tool tool) => switch (tool) {
    Select(:final shape) => _selection..shape = shape,
    Eraser(:final mode, :final size) => Eraser(mode: mode, size: size),
    _ => tool,
  };

  void _adoptSharedTool(Tool tool) {
    if (_drawing) return;
    setState(() {
      if (_currentTool == Tool.textEditing) quillFocus.value?.focusNode.unfocus();
      if (tool is! Select) _selection.unselect();
      _currentTool = _copyTool(tool);
      if (_currentTool is! Eraser) _lastNonEraserTool = _currentTool;
    });
  }

  Future _loadCoreInfo(String filePath) async {
    final loaded = await EditorCoreInfo.loadFromFilePath(filePath);
    if (!mounted) {
      loaded.dispose();
      return;
    }
    coreInfo = loaded;
    if (coreInfo.readOnly) {
      log.info('Loaded file as read-only: ${coreInfo.readOnlyReason}');
    }

    for (int pageIndex = 0; pageIndex < coreInfo.pages.length; pageIndex++) {
      listenToQuillChanges(coreInfo.pages[pageIndex].quill, pageIndex);
    }

    if (coreInfo.pages.isEmpty) {
      createPage(-1);
    } else {
      for (final page in coreInfo.pages) {
        page.backgroundImage?.onMoveImage = onMoveImage;
        page.backgroundImage?.onDeleteImage = onDeleteImage;
        page.backgroundImage?.onMiscChange = autosaveAfterDelay;
        for (final image in page.images) {
          image.onMoveImage = onMoveImage;
          image.onDeleteImage = onDeleteImage;
          image.onMiscChange = autosaveAfterDelay;
        }
      }
    }

    if (currentTool == Tool.textEditing) {
      int pageIndex;
      if (coreInfo.initialPageIndex != null) {
        pageIndex = coreInfo.initialPageIndex!;
      } else {
        pageIndex = 0;
      }
      assert(pageIndex < coreInfo.pages.length);

      quillFocus.value = coreInfo.pages[pageIndex].quill
        ..focusNode.requestFocus();
    }

    if (coreInfo.filePath == Whiteboard.filePath &&
        stows.autoClearWhiteboardOnExit.value &&
        Whiteboard.needsToAutoClearWhiteboard) {
      // clear whiteboard (and add to history)
      clearAllPages();

      // save cleared whiteboard
      await saveToFile();
      Whiteboard.needsToAutoClearWhiteboard = false;
    } else {
      setState(() {});
    }
  }

  void _setState() => setState(() {});

  Keybinding? _ctrlZ, _ctrlY, _ctrlShiftZ;
  final _editorShortcuts = <Keybinding>[];

  void _assignKeybindings() {
    _ctrlZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    _ctrlY = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.keyY),
    ], inclusive: true);
    _ctrlShiftZ = Keybinding([
      KeyCode.ctrl,
      KeyCode.shift,
      KeyCode.from(LogicalKeyboardKey.keyZ),
    ], inclusive: true);
    Keybinder.bind(_ctrlZ!, undo);
    Keybinder.bind(_ctrlY!, redo);
    Keybinder.bind(_ctrlShiftZ!, redo);
    void bind(List<KeyCode> keys, VoidCallback action) {
      final binding = Keybinding(keys, inclusive: true);
      _editorShortcuts.add(binding);
      Keybinder.bind(binding, action);
    }
    bind([KeyCode.ctrl, KeyCode.from(LogicalKeyboardKey.keyF)], _toggleFingerDrawing);
    bind([KeyCode.ctrl, KeyCode.from(LogicalKeyboardKey.keyE)], () {
      if (_canEdit) _setTool(currentTool is Eraser ? _lastNonEraserTool : Eraser());
    });
    bind([KeyCode.ctrl, KeyCode.shift, KeyCode.from(LogicalKeyboardKey.keyS)], _showExport);
    bind([KeyCode.from(LogicalKeyboardKey.f11)], _toggleFullscreen);
    bind([KeyCode.ctrl, KeyCode.from(LogicalKeyboardKey.keyV)], () {
      if (_canEdit && currentTool != Tool.textEditing) paste();
    });
  }

  void _removeKeybindings() {
    if (_ctrlZ != null) Keybinder.remove(_ctrlZ!);
    if (_ctrlY != null) Keybinder.remove(_ctrlY!);
    if (_ctrlShiftZ != null) Keybinder.remove(_ctrlShiftZ!);
    for (final binding in _editorShortcuts) {
      Keybinder.remove(binding);
    }
    _editorShortcuts.clear();
    _ctrlZ = _ctrlY = _ctrlShiftZ = null;
  }

  /// Creates pages until the given page index exists,
  /// plus an extra blank page
  void createPage(int pageIndex) {
    while (pageIndex >= coreInfo.pages.length - 1) {
      final page = EditorPage();
      coreInfo.pages.add(page);
      listenToQuillChanges(page.quill, coreInfo.pages.length - 1);
    }
  }

  void removeExcessPages() {
    bool removedAPage = false;

    // remove excess pages if all pages >= this one are empty
    for (int i = coreInfo.pages.length - 1; i >= 1; --i) {
      final thisPage = coreInfo.pages[i];
      final prevPage = coreInfo.pages[i - 1];
      if (thisPage.isEmpty && prevPage.isEmpty) {
        final page = coreInfo.pages.removeAt(i);
        page.dispose();
        removedAPage = true;
      } else {
        break;
      }
    }

    if (removedAPage) {
      // scroll to the last page (only if we're below the last page)

      final scrollY = this.scrollY;
      late final topOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length - 1,
        pages: coreInfo.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
      );
      final bottomOfLastPage = -CanvasGestureDetector.getTopOfPage(
        pageIndex: coreInfo.pages.length,
        pages: coreInfo.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
      );

      if (scrollY < bottomOfLastPage) {
        _transformationController.value = Matrix4.translationValues(
          0,
          // Slight upwards offset so that the page is not flush with the top of the screen
          topOfLastPage + 50,
          0,
        );
      }
    }
  }

  void undo([Historic? historic]) {
    if (historic == null) {
      if (!history.canUndo) return;

      // if we disabled redo, re-enable it
      if (!history.canRedo) {
        // no redo is possible, so clear the redo stack
        history.clearRedo();
        // don't disable redoing anymore
        history.canRedo = true;
      }

      historic = history.undo();
    }

    switch (historic) {
      case (final HistoricAdd historic):
        for (final stroke in historic.strokes) {
          coreInfo.pages[stroke.pageIndex].strokes.remove(stroke);
        }
        for (final image in historic.images) {
          coreInfo.pages[image.pageIndex].images.remove(image);
        }
        removeExcessPages();

      case (final HistoricDelete historic):
        for (final stroke in historic.strokes) {
          createPage(stroke.pageIndex);
          coreInfo.pages[stroke.pageIndex].strokes.add(stroke);
        }
        for (final image in historic.images) {
          createPage(image.pageIndex);
          coreInfo.pages[image.pageIndex].images.add(image);
          image.newImage = true;
        }

      case (final HistoricErase historic):
        final strokes = coreInfo.pages[historic.pageIndex].strokes;
        if (historic.restore) {
          for (final edit in historic.edits.reversed) {
            strokes.replaceRange(edit.index, edit.index + edit.fragments.length, [edit.original]);
          }
        } else {
          for (final edit in historic.edits) {
            strokes.replaceRange(edit.index, edit.index + 1, edit.fragments);
          }
        }
        coreInfo.pages[historic.pageIndex].redrawStrokes();

      case (final HistoricPageDelete historic):
        // make sure we already have a (blank/otherwise) page at this index
        createPage(historic.pageIndex - 1);

        // insert the page at the correct index
        coreInfo.pages.insert(historic.pageIndex, historic.page);

        // fix the page indices of all following pages
        for (int i = historic.pageIndex + 1; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMultiplePageDelete historic):
        // make sure we already have a (blank/otherwise) page at this index
        createPage(historic.pageIndex - 1);

        // insert the pages at the correct index
        coreInfo.pages.insertAll(historic.pageIndex, historic.pages);

        // fix the page indices of all following pages
        for (
          var i = historic.pageIndex + historic.pages.length;
          i < coreInfo.pages.length;
          ++i
        ) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricPageInsert historic):
        // remove the page at the given index
        coreInfo.pages.removeAt(historic.pageIndex);

        // fix the page indices of all following pages
        for (int i = historic.pageIndex; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMultiplePageInsert historic):
        // remove the page at the given index
        coreInfo.pages.removeRange(
          historic.pageIndex,
          historic.pageIndex + historic.pages.length,
        );

        // fix the page indices of all following pages
        for (var i = historic.pageIndex; i < coreInfo.pages.length; ++i) {
          final page = coreInfo.pages[i];
          page.updatePageIndex(i);
        }

      case (final HistoricMove historic):
        for (final stroke in historic.strokes) {
          stroke.shift(Offset(-historic.offset.left, -historic.offset.top));
          if (historic.pageIndex != historic.prevPageIndex) {
            moveStrokeToPage(
              stroke,
              historic.pageIndex,
              historic.prevPageIndex,
            );
          }
        }
        final select = _selection;
        if (select.doneSelecting) {
          select.selectResult.path = select.selectResult.path.shift(
            Offset(-historic.offset.left, -historic.offset.top),
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            select.selectResult.pageIndexStart = historic.prevPageIndex;
            select.selectResult.pageIndex = historic.prevPageIndex;
          }
        }
        for (final image in historic.images) {
          image.dstRect = .fromLTRB(
            image.dstRect.left - historic.offset.left,
            image.dstRect.top - historic.offset.top,
            image.dstRect.right - historic.offset.right,
            image.dstRect.bottom - historic.offset.bottom,
          );
          if (historic.pageIndex != historic.prevPageIndex) {
            moveImageToPage(image, historic.pageIndex, historic.prevPageIndex);
          }
        }

      case (final HistoricQuillChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.undo();

      case (final HistoricQuillReverseChange historic):
        final quill = coreInfo.pages[historic.pageIndex].quill;
        quill.controller.redo();

      case (final HistoricColorChange historic):
        for (final entry in historic.colorChanges.entries) {
          entry.key.color = entry.value.previous;
        }

      case (final HistoricBackgroundPatternChange historic):
        coreInfo.backgroundPattern = historic.change.previous;

      case (final HistoricMetadataChange historic):
        final change = historic.change;
        change.apply(historic.restore ? change.before : change.after);
    }

    if (historic is! HistoricMove) {
      _selection.unselect();
    }

    if (mounted) setState(() {});

    autosaveAfterDelay();
  }

  void redo() {
    if (!history.canRedo) return;
    final historic = history.redo();
    undo(historic.reverse());
  }

  int? onWhichPageIsFocalPoint(Offset focalPoint) {
    for (int i = 0; i < coreInfo.pages.length; ++i) {
      final page = coreInfo.pages[i];
      final box = page.renderBox;
      if (box != null && box.attached &&
          (Offset.zero & page.size).contains(box.globalToLocal(focalPoint)))
        return i;
    }
    return null;
  }

  /// The position of the previous draw gesture event.
  /// Used to move a selection.
  Offset previousPosition = .zero;

  /// The total offset of the current move gesture.
  /// Used to record a move in the history.
  Offset moveOffset = .zero;

  var isHovering = true;
  int? dragPageIndex;
  List<Stroke>? _strokeFragments;
  Offset? _lastPenPoint;
  PointerDeviceKind? currentPointerKind;
  double? currentPressure;
  bool isDrawGesture(ScaleStartDetails details) {
    if (!_canEdit) return false;

    CanvasImage.activeListener
        .notifyListenersPlease(); // un-select active image

    _lastSeenPointerCountTimer?.cancel();
    if (lastSeenPointerCount >= 2) {
      // was a zoom gesture, ignore
      lastSeenPointerCount = lastSeenPointerCount;
      return false;
    } else if (details.pointerCount >= 2) {
      // is a zoom gesture, remove accidental stroke
      if (lastSeenPointerCount == 1 &&
          stows.editorFingerDrawing.value &&
          currentTool is Pen &&
          history.canUndo &&
          history.peekUndo() is HistoricAdd) {
        final item = history.removeAccidentalStroke();
        if (item != null) undo(item);
      }
      lastSeenPointerCount = details.pointerCount;
      return false;
    } else {
      // is a stroke
      lastSeenPointerCount = details.pointerCount;
    }

    if (currentTool == Tool.textEditing) return false;
    if (_workspace._drawingInAnotherPane(this)) return false;

    if (!stows.editorFingerDrawing.value &&
        currentPointerKind != .stylus &&
        currentPointerKind != .invertedStylus &&
        currentPressure == null) {
      log.fine('Non-stylus found, rejected stroke');
      return false;
    }

    dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);
    return dragPageIndex != null;
  }

  static const changePageThreshold = 50.0;

  void onDrawStart(ScaleStartDetails details) {
    _drawing = true;
    final page = coreInfo.pages[dragPageIndex!];
    final position = page.renderBox!.globalToLocal(details.focalPoint);
    final canRedo = history.canRedo;
    history.canRedo = false;

    if (currentTool is Pen) {
      _strokeFragments = null;
      _lastPenPoint = details.focalPoint;
      (currentTool as Pen).onDragStart(
        position,
        page,
        dragPageIndex!,
        currentPressure,
      );
    } else if (currentTool is Eraser) {
      (currentTool as Eraser).start(position, dragPageIndex!, page.strokes,
        pressure: stows.editorEraserPressure.value ? currentPressure : null);
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      if (select.doneSelecting &&
          select.selectResult.pageIndex == dragPageIndex! &&
          (select.selectResult.path.contains(position) ||
              (_workspace._isSplit && _selectionTouches(select.selectResult, position)))) {
        if (_workspace._isSplit) {
          history.canRedo = canRedo;
          _workspace._startSelectionDrag(this, page, select.selectResult, details.focalPoint);
        }
      } else {
        select.onDragStart(position, dragPageIndex!);
        history.canRedo = true; // selection doesn't affect history
      }
    }

    previousPosition = position;
    moveOffset = .zero;

    if (currentTool is! Select) {
      _selection.unselect();
    }

    // setState to let canvas know about currentStroke
    setState(() {});
  }

  void onDrawUpdate(ScaleUpdateDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    if (_workspace._updateSelectionDrag(this, details.focalPoint)) return;
    if (currentTool case final Pen pen) {
      _drawPenAcrossPages(pen, details.focalPoint);
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    Offset position = page.renderBox!.globalToLocal(details.focalPoint);
    Offset offset = position - previousPosition;

    if (currentTool is Eraser) {
      (currentTool as Eraser).update(position, page.strokes,
        pressure: stows.editorEraserPressure.value ? currentPressure : null);
      page.redrawStrokes();
    } else if (currentTool is Select) {
      final select = currentTool as Select;
      if (select.doneSelecting) {
        // Between -1 and 1
        int pageOffset = 0;
        if (position.dy > page.size.height + changePageThreshold) {
          // Selection is dragged past the bottom of the original page
          if (coreInfo.pages.length > select.selectResult.pageIndex + 1) {
            offset = Offset(
              offset.dx,
              offset.dy - (page.size.height + changePageThreshold),
            );
            pageOffset = 1;
          }
        } else if (position.dy < -changePageThreshold) {
          // Selection is dragged past the top of the original page
          if (select.selectResult.pageIndex > 0) {
            offset = Offset(
              offset.dx,
              offset.dy + (page.size.height + changePageThreshold),
            );
            pageOffset = -1;
          }
        }
        for (final stroke in select.selectResult.strokes) {
          stroke.shift(offset);
        }
        for (final image in select.selectResult.images) {
          image.dstRect = image.dstRect.shift(offset);
        }
        select.selectResult.path = select.selectResult.path.shift(offset);

        if (pageOffset != 0) {
          offset = position - previousPosition;
          selectionOffsetPage(select, pageOffset);
          dragPageIndex = onWhichPageIsFocalPoint(details.focalPoint);

          if (dragPageIndex == null) {
            return;
          }
          final pageNew = coreInfo.pages[dragPageIndex!];
          // Recalculate position according new drag page
          position = pageNew.renderBox!.globalToLocal(details.focalPoint);
          // Recalculate the offset as if the selection were always moving to one page. Important for undo/redo
          offset = Offset(
            offset.dx,
            offset.dy - pageOffset * (page.size.height + changePageThreshold),
          );
          pageNew.redrawStrokes();
        }
      } else {
        select.onDragUpdate(position);
      }
      page.redrawStrokes();
    }
    previousPosition = position;
    moveOffset += offset;
  }

  void _drawPenAcrossPages(Pen pen, Offset global) {
    final from = dragPageIndex!;
    final page = coreInfo.pages[from];
    final box = page.renderBox;
    if (box == null || !box.attached) return;
    final to = onWhichPageIsFocalPoint(global);
    if (to == null) return;
    final target = coreInfo.pages[to];
    final targetBox = target.renderBox!;
    if (from != to) {
      final previous = _lastPenPoint ?? global;
      Offset seam(RenderBox render, double edge) {
        final a = render.globalToLocal(previous);
        final b = render.globalToLocal(global);
        final part = a.dy == b.dy ? 1.0 : ((edge - a.dy) / (b.dy - a.dy)).clamp(0.0, 1.0);
        return Offset(a.dx + (b.dx - a.dx) * part, edge);
      }
      pen.onDragUpdate(seam(box, to > from ? page.size.height : 0), currentPressure);
      final finished = pen.onDragEnd();
      if (finished != null && !finished.isEmpty) {
        page.strokes.add(finished);
        (_strokeFragments ??= []).add(finished);
        page.redrawStrokes();
      }
      dragPageIndex = to;
      pen.onDragStart(seam(targetBox, to > from ? 0 : target.size.height), target, to, currentPressure);
      setState(() {});
    }
    pen.onDragUpdate(targetBox.globalToLocal(global), currentPressure);
    _lastPenPoint = global;
    target.redrawStrokes();
  }

  bool moveStrokeToPage(Stroke stroke, int pageIndexOrig, int pageIndexDest) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.strokes.remove(stroke);
    stroke.pageIndex = pageIndexDest;
    stroke.page = pageDest;
    pageDest.strokes.add(stroke);
    return true;
  }

  bool moveImageToPage(
    EditorImage image,
    int pageIndexOrig,
    int pageIndexDest,
  ) {
    if (pageIndexOrig == pageIndexDest ||
        pageIndexOrig == -1 ||
        pageIndexDest == -1) {
      return false;
    }
    if (pageIndexOrig < 0 || pageIndexOrig > coreInfo.pages.length - 1) {
      return false;
    }
    if (pageIndexDest < 0 || pageIndexDest > coreInfo.pages.length - 1) {
      return false;
    }
    final pageOrig = coreInfo.pages[pageIndexOrig];
    final pageDest = coreInfo.pages[pageIndexDest];

    pageOrig.images.remove(image);
    image.pageIndex = pageIndexDest;
    pageDest.images.add(image);
    return true;
  }

  void selectionOffsetPage(Select select, int pageOffset) {
    final int oldPage = select.selectResult.pageIndex;
    final int newPage = select.selectResult.pageIndex + pageOffset;
    if (oldPage < 0 || oldPage > coreInfo.pages.length - 1) {
      return;
    }
    if (newPage < 0 || newPage > coreInfo.pages.length - 1) {
      return;
    }
    final strokes = select.selectResult.strokes;
    final images = select.selectResult.images;

    setState(() {
      for (final stroke in strokes) {
        moveStrokeToPage(stroke, oldPage, newPage);
      }
      for (final image in images) {
        moveImageToPage(image, oldPage, newPage);
      }
      select.selectResult.pageIndex += pageOffset;
    });
  }

  void onDrawEnd(ScaleEndDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    _drawing = false;
    if (_workspace._endSelectionDrag(this)) {
      dragPageIndex = null;
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    bool shouldSave = true;
    setState(() {
      if (currentTool is Pen) {
        final newStroke = (currentTool as Pen).onDragEnd();
        final fragments = _strokeFragments;
        _strokeFragments = null;
        _lastPenPoint = null;
        if (newStroke != null && !newStroke.isEmpty) {
          if (fragments == null && stows.autoStraightenLines.value && newStroke.isStraightLine()) {
            newStroke.convertToLine();
          }
          createPage(newStroke.pageIndex);
          page.strokes.add(newStroke);
        }
        final strokes = fragments ?? <Stroke>[];
        if (newStroke != null && !newStroke.isEmpty) strokes.add(newStroke);
        if (strokes.isNotEmpty) {
          history.recordChange(HistoricAdd(strokes: strokes, images: const []));
        }
      } else if (currentTool is Eraser) {
        final erased = (currentTool as Eraser).finish(page.strokes);
        if (stylusButtonWasPressed || stows.disableEraserAfterUse.value) {
          // restore previous tool
          stylusButtonWasPressed = false;
          currentTool = _lastNonEraserTool;
        }
        if (erased.isEmpty) return;
        history.recordChange(HistoricErase(pageIndex: dragPageIndex!, edits: erased));
        page.redrawStrokes();
      } else if (currentTool is Select) {
        if (moveOffset == .zero) return;
        final select = currentTool as Select;
        if (select.doneSelecting) {
          history.recordChange(
            HistoricMove(
              pageIndex: select.selectResult.pageIndex,
              prevPageIndex: select.selectResult.pageIndexStart!,
              strokes: select.selectResult.strokes,
              images: select.selectResult.images,
              offset: .fromLTRB(
                moveOffset.dx,
                moveOffset.dy,
                moveOffset.dx,
                moveOffset.dy,
              ),
            ),
          );
          select.selectResult.pageIndexStart = select.selectResult.pageIndex;
        } else {
          shouldSave = false;
          select.onDragEnd(page.strokes, page.images);

          if (select.selectResult.isEmpty) {
            _selection.unselect();
          }
        }
      }
    });
    dragPageIndex = null;

    if (shouldSave) autosaveAfterDelay();
  }

  void onInteractionEnd(ScaleEndDetails details) {
    // reset after 1ms to keep track of the same gesture only
    _lastSeenPointerCountTimer?.cancel();
    _lastSeenPointerCountTimer = Timer(const Duration(milliseconds: 10), () {
      lastSeenPointerCount = 0;
    });
  }

  void updatePointerData(PointerDeviceKind kind, double? pressure) {
    currentPointerKind = kind;
    currentPressure = pressure;
  }

  void onHovering() {
    isHovering = true;
  }

  void onHoveringEnd() {
    isHovering = false;
  }

  void onStylusButtonChanged(bool buttonIsPressed) {
    stylusButtonWasPressed |= buttonIsPressed;

    if (!isHovering) return;
    if (buttonIsPressed) {
      // button pressed while hovering, switch to Eraser
      if (currentTool is! Eraser) {
        currentTool = Eraser();
      }
    } else {
      // button was released while hovering, switch back to non-Eraser
      if (currentTool is Eraser) {
        currentTool = _lastNonEraserTool;
      }
    }

    if (mounted) setState(() {});
  }

  void onMoveImage(EditorImage image, Rect offset) {
    history.recordChange(
      HistoricMove(
        pageIndex: image.pageIndex,
        prevPageIndex: image.pageIndex,
        strokes: [],
        images: [image],
        offset: offset,
      ),
    );
    // setState to update undo button
    setState(() {});
    autosaveAfterDelay();
  }

  void onDeleteImage(EditorImage image) {
    history.recordChange(HistoricDelete(strokes: [], images: [image]));
    setState(() {
      coreInfo.pages[image.pageIndex].images.remove(image);
    });
    autosaveAfterDelay();
  }

  void listenToQuillChanges(QuillStruct quill, int pageIndex) {
    quill.changeSubscription?.cancel();
    quill.changeSubscription = quill.controller.changes.listen((event) {
      final undoRedoButtonsNeedUpdating = !history.canUndo || history.canRedo;
      _addQuillChangeToHistory(
        quill: quill,
        pageIndex: pageIndex,
        event: event,
      );
      createPage(pageIndex); // create empty last page
      if (undoRedoButtonsNeedUpdating) {
        setState(() {});
      }
      autosaveAfterDelay();
    });
    quill.focusNode.addListener(_onQuillFocusChange);
  }

  void _onQuillFocusChange() {
    for (final page in coreInfo.pages) {
      if (!page.quill.focusNode.hasFocus) continue;
      quillFocus.value = page.quill;
    }
  }

  void _addQuillChangeToHistory({
    required QuillStruct quill,
    required int pageIndex,
    required flutter_quill.DocChange event,
  }) {
    final eventWasUndo = quill.controller.hasRedo;
    if (eventWasUndo) return;

    // the change subscription sometimes fires multiple times for the same change
    // so compare the "before" of each change to merge them
    if (history.canUndo && !history.canRedo) {
      final lastChange = history.peekUndo();
      if (lastChange is HistoricQuillChange &&
          lastChange.pageIndex == pageIndex &&
          lastChange.quillChange.before == event.before) {
        // Remove the last change, to be replaced.
        // This only pops it from the list; [this.undo] is not called.
        history.undo();
      }
    }

    history.recordChange(
      HistoricQuillChange(pageIndex: pageIndex, quillChange: event),
    );
  }

  void _refreshCurrentNote() async {
    if (coreInfo.readOnlyReason != .watchingServer) return;
    if (!stows.loggedIn) return;

    final relativeFilePath = coreInfo.filePath;
    assert(relativeFilePath.isNotEmpty, 'Cannot refresh unnamed file');
    final syncFile = await SaberSyncFile.relative(
      relativeFilePath + Editor.extension,
    );

    final bestFile = await SaberSyncInterface.getBestFile(
      syncFile,
      onLocalFileNotFound: .local,
      onEqualFiles: .local,
      preferCache: false,
    );
    if (bestFile != .remote) return;

    late final StreamSubscription<SaberSyncFile> subscription;
    void listener(SaberSyncFile transferred) {
      if (transferred != syncFile) return;
      subscription.cancel();
      _loadCoreInfo(relativeFilePath)
          .then((_) => coreInfo.readOnlyReason = .watchingServer);
    }

    subscription = syncer.downloader.transferStream.listen(listener);

    await syncer.downloader.enqueue(syncFile: syncFile);
    syncer.downloader.bringToFront(syncFile);
  }

  void autosaveAfterDelay() {
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    if (_fileSave == null) savingState.value = .waitingToSave;
    if (_delayedSaveTimer?.isActive ?? false) return;
    final delay = stows.autosaveDelay.value;
    if (delay < 0) return;
    _delayedSaveTimer = Timer(Duration(milliseconds: math.min(delay, 1500)), () {
      _delayedSaveTimer = null;
      if (_drawing) {
        autosaveAfterDelay();
      } else {
        unawaited(saveToFile());
      }
    });
  }

  void cancelAutosaveAndMarkSaved() {
    _delayedSaveTimer?.cancel();
    savingState.value = .saved;
    history.markLastChangeAsSaved();
  }

  Future<void> saveToFile() async {
    if (coreInfo.readOnly) return;
    if (_fileSave case final pending?) {
      await pending;
      if (savingState.value == .waitingToSave) await saveToFile();
      return;
    }
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();
    _delayedSaveTimer?.cancel();
    final work = _saveDocument();
    _fileSave = work;
    try {
      await work;
    } finally {
      _fileSave = null;
    }
  }

  Future<void> _saveDocument() async {
    savingState.value = .saving;

    await _renameFileNow();

    final filePath = coreInfo.filePath + Editor.extension;
    final state = history.currentState;
    final Uint8List bson;
    final OrderedAssetCache assets;
    coreInfo.assetCache.allowRemovingAssets = false;
    try {
      (bson, assets) = coreInfo.saveToBinary(
        currentPageIndex: currentPageIndex,
      );
    } finally {
      coreInfo.assetCache.allowRemovingAssets = true;
    }
    try {
      await ReferenceNoteStorage.snapshot(filePath);
      await Future.wait([
        for (var i = 0; i < assets.length; i++)
          assets.getBytes(i).then((bytes) => FileManager.writeFile(
            '$filePath.$i', bytes, awaitWrite: true, atomic: true,
          )),
      ]);
      await FileManager.writeFile(filePath, bson, awaitWrite: true, atomic: true);
      await FileManager.removeUnusedAssets(filePath, numAssets: assets.length);
      history.markStateAsSaved(state);
      savingState.value = history.isCurrentStateSaved ? .saved : .waitingToSave;
      if (!history.isCurrentStateSaved && mounted) autosaveAfterDelay();
    } catch (e, st) {
      log.severe('Failed to save file: $e', e, st);
      savingState.value = .waitingToSave;
      if (kDebugMode) rethrow;
      return;
    }

    if (!mounted) return;
    final page = coreInfo.pages.first;
    final previewHeight = page.previewHeight(lineHeight: coreInfo.lineHeight);
    final thumbnailSize = Size(720, 720 * previewHeight / page.size.width);
    final thumbnail = await EditorExporter.screenshotPage(
      coreInfo: coreInfo,
      pageIndex: 0,
      rasterizeAllStrokes: true,
      targetSize: thumbnailSize,
      cropHeight: previewHeight,
      pixelRatio: 1,
    );
    final thumbnailPng = await thumbnail.toByteData(format: .png);
    thumbnail.dispose();
    await FileManager.writeFile(
      // Note that this ends with .sbn2.p
      '$filePath.p',
      thumbnailPng!.buffer.asUint8List(),
      awaitWrite: true,
    );
  }

  late final _filenameFormKey = GlobalKey<FormState>();
  late final filenameTextEditingController = TextEditingController();
  Timer? _renameTimer;
  void renameFile([String? _]) {
    _renameTimer?.cancel();
    _renameTimer = Timer(const Duration(seconds: 5), _renameFileNow);
  }

  Future<void> _renameFileNow() async {
    final newName = filenameTextEditingController.text.trim();
    if (newName == coreInfo.fileName) return;

    if (_filenameFormKey.currentState?.validate() ??
        _validateFilenameTextField(newName) == null) {
      final oldPath = coreInfo.filePath;
      coreInfo.filePath = await FileManager.moveFile(
        coreInfo.filePath + Editor.extension,
        newName.trim() + Editor.extension,
      );
      coreInfo.filePath = coreInfo.filePath.substring(
        0,
        coreInfo.filePath.lastIndexOf(Editor.extension),
      );
      await ReferenceNoteStorage.relocate(oldPath, coreInfo.filePath);
      needsNaming = false;
    }

    final actualName = coreInfo.fileName;
    if (actualName != newName) {
      // update text field if renamed differently
      filenameTextEditingController.value = filenameTextEditingController.value
          .copyWith(
            text: actualName,
            selection: TextSelection.fromPosition(
              TextPosition(offset: actualName.length),
            ),
            composing: TextRange.empty,
          );
    }
  }

  String? _validateFilenameTextField(String? newName) {
    if (newName == null) return null;
    return FileManager.validateFilename(newName);
  }

  /// Prompts the user to pick photos from their device.
  /// Returns the number of photos picked.
  ///
  /// If [photoInfos] is provided, it will be used instead of the file picker.
  Future<int> _pickPhotos([List<_PhotoInfo>? photoInfos]) async {
    if (coreInfo.readOnly) return 0;

    final currentPageIndex = this.currentPageIndex;

    photoInfos ??= await _pickPhotosWithFilePicker();
    if (photoInfos.isEmpty) return 0;

    /// Some Android platforms allow selecting a pdf here.
    /// Tell user to use the Import PDF function instead.
    var triedToPickPdf = false;

    final images = <EditorImage>[];
    for (final _PhotoInfo photoInfo in photoInfos) {
      if (photoInfo.extension.toLowerCase() == '.pdf') {
        triedToPickPdf = true;
        continue;
      } else if (photoInfo.extension.toLowerCase() == '.svg') {
        images.add(
          SvgEditorImage(
            id: coreInfo.nextImageId++,
            svgString: utf8.decode(photoInfo.bytes),
            svgFile: null,
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      } else {
        images.add(
          PngEditorImage(
            id: coreInfo.nextImageId++,
            extension: photoInfo.extension,
            imageProvider: MemoryImage(photoInfo.bytes),
            pageIndex: currentPageIndex,
            pageSize: coreInfo.pages[currentPageIndex].size,
            onMoveImage: onMoveImage,
            onDeleteImage: onDeleteImage,
            onMiscChange: autosaveAfterDelay,
            onLoad: () => setState(() {}),
            assetCache: coreInfo.assetCache,
          ),
        );
      }
    }

    if (images.isNotEmpty) {
      // use the Select tool so that the user can move the new image
      currentTool = _selection;

      history.recordChange(HistoricAdd(strokes: const [], images: images));
      createPage(currentPageIndex);
      coreInfo.pages[currentPageIndex].images.addAll(images);
      autosaveAfterDelay();
    }

    if (triedToPickPdf && mounted) {
      await showDialog(
        context: context,
        builder: (context) => AdaptiveAlertDialog(
          title: Text(t.editor.photoPdfError.title),
          content: Text(t.editor.photoPdfError.message),
          actions: [
            CupertinoDialogAction(
              child: Text(t.common.done),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      );
    }

    return images.length;
  }

  Future<List<_PhotoInfo>> _pickPhotosWithFilePicker() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.custom,
      // Taken from
      // https://github.com/brendan-duncan/image/blob/main/doc/formats.md
      // (plus .svg)
      allowedExtensions: [
        'jpg',
        'jpeg',
        'png',
        'gif',
        'tiff',
        'bmp',
        'tga',
        'ico',
        'pvrtc',
        'svg',
        'webp',
        'psd',
        'exr',
      ],
    );
    if (files.isEmpty) return const [];

    return Future.wait([
      for (final file in files)
        () async {
          final extension = p.extension(file.path ?? file.name);
          if (extension.isEmpty) return null;
          final bytes = await file.readAsBytes();
          return _PhotoInfo(bytes, extension);
        }(),
    ]).then((list) => list.nonNulls.toList());
  }

  /// Prompts the user to pick a PDF to import.
  /// Returns whether a PDF was picked.
  Future<bool> importPdf() async {
    if (coreInfo.readOnly) return false;
    if (!Editor.canRasterPdf) return false;

    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (file == null) return false;

    return importPdfFromFilePath(file.path!);
  }

  Future<bool> importPdfFromFilePath(String path) async {
    final pdfDocument = await coreInfo.assetCache.pdfDocumentCache.load(path);
    if (pdfDocument.pages.isEmpty) {
      return false;
    }

    // insert before the empty page
    final startPageIndex = coreInfo.pages.length - 1;
    final newPages = <EditorPage>[];

    for (final pdfPage in pdfDocument.pages) {
      assert(pdfPage.pageNumber >= 1, 'pdfrx page numbers start at 1');

      // Resize to a similar size to other pages
      final pageSize = EditorPage.normalizePageSize(
        pdfPage.width,
        pdfPage.height,
      );

      final pageIndex = coreInfo.pages.length - 1;
      final page = EditorPage(
        size: pageSize,
        backgroundImage: PdfEditorImage(
          id: coreInfo.nextImageId++,
          pdfBytes: null,
          pdfFile: File(path),
          pdfPage: pdfPage.pageNumber - 1,
          pageIndex: pageIndex,
          pageSize: pageSize,
          naturalSize: pdfPage.size,
          onMoveImage: onMoveImage,
          onDeleteImage: onDeleteImage,
          onMiscChange: autosaveAfterDelay,
          onLoad: () => setState(() {}),
          assetCache: coreInfo.assetCache,
        ),
      );
      coreInfo.pages.insert(pageIndex, page);
      listenToQuillChanges(page.quill, pageIndex);
      newPages.add(page);
    }

    history.recordChange(
      HistoricMultiplePageInsert(pageIndex: startPageIndex, pages: newPages),
    );

    if (mounted) setState(() {});

    autosaveAfterDelay();

    return true;
  }

  Future paste() async {
    /// Maps image formats to their file extension.
    const Map<SimpleFileFormat, String> formats = {
      Formats.jpeg: '.jpeg',
      Formats.png: '.png',
      Formats.gif: '.gif',
      Formats.tiff: '.tiff',
      Formats.bmp: '.bmp',
      Formats.ico: '.ico',
      Formats.svg: '.svg',
      Formats.webp: '.webp',
    };

    final reader = await SystemClipboard.instance?.read();
    if (reader == null) return;

    final List<_PhotoInfo> photoInfos = [];
    final List<ReadProgress> progresses = [];

    for (final format in formats.keys) {
      if (!reader.canProvide(format)) continue;
      final progress = reader.getFile(format, (file) async {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in file.getStream()) {
          builder.add(chunk);
        }

        final bytes = builder.takeBytes();
        if (bytes.isEmpty) {
          log.warning('Pasted empty file: $file (${formats[format]})');
          return;
        }

        final String extension;
        if (file.fileName != null) {
          extension = file.fileName!.substring(file.fileName!.lastIndexOf('.'));
        } else {
          extension = formats[format]!;
        }

        photoInfos.add(_PhotoInfo(bytes, extension));
      });
      if (progress != null) progresses.add(progress);
    }

    while (progresses.isNotEmpty) {
      progresses.removeWhere((progress) => progress.fraction.value == 1);
      await Future.delayed(const Duration(milliseconds: 50));
    }

    await _pickPhotos(photoInfos);
  }


  @override
  Widget build(BuildContext context) {
    final isPdf = coreInfo.pages.any((page) => page.backgroundImage is PdfEditorImage);
    final Widget canvas = CanvasGestureDetector(
      key: _canvasGestureDetectorKey,
      filePath: coreInfo.filePath,
      keyboardEnabled: widget.focused,
      pageFitWidth: MediaQuery.sizeOf(context).width,
      isDrawGesture: isDrawGesture,
      onInteractionEnd: onInteractionEnd,
      onDrawStart: onDrawStart,
      onDrawUpdate: onDrawUpdate,
      onDrawCancel: () => _workspace._cancelSelectionDrag(this),
      onDrawEnd: onDrawEnd,
      onHovering: onHovering,
      onHoveringEnd: onHoveringEnd,
      onStylusButtonChanged: onStylusButtonChanged,
      updatePointerData: updatePointerData,
      undo: undo,
      redo: redo,
      onPullAddPage: !_canEdit || isPdf
          ? null
          : () => _appendPage(coreInfo.pages.length - 1),
      pages: coreInfo.pages,
      initialPageIndex: coreInfo.initialPageIndex,
      pageBuilder: pageBuilder,
      isTextEditing: () => currentTool == Tool.textEditing,
      placeholderPageBuilder: (BuildContext context, int pageIndex) {
        return Canvas(
          path: coreInfo.filePath,
          page: coreInfo.pages[pageIndex],
          pageIndex: 0,
          textEditing: false,
          coreInfo: EditorCoreInfo.placeholder,
          currentStroke: null,
          currentSelection: null,
          placeholder: true,
          setAsBackground: null,
          currentTool: currentTool,
          currentScale: double.minPositive,
        );
      },
      transformationController: _transformationController,
    );

    final readonlyBanner = ReadOnlyBanner(
      coreInfo.readOnlyReason,
      action: coreInfo.readOnlyReason == .versionTooNew
          ? showVersionTooNewDialog
          : null,
    );

    return ValueListenableBuilder(
      valueListenable: savingState,
      builder: (context, state, child) => PopScope(
        canPop: state == .saved,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || state == .saved) return;
          if (state == .waitingToSave) saveToFile();
          snackBarNeedsToSaveBeforeExiting();
        },
        child: child!,
      ),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _workspace._canvasInteracted(this),
        onPointerSignal: (_) => _workspace._canvasInteracted(this),
        child: Stack(fit: StackFit.expand, children: [
          ColoredBox(color: const Color(0xff171717), child: canvas),
          Align(alignment: Alignment.bottomLeft, child: readonlyBanner),
        ]),
      ),
    );
  }

  Widget _buildPalette() => EditorPenPalette(
          setTool: _setTool,
          canvasInteractions: _workspace._canvasInteractions,
          tool: currentTool,
          duplicateSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) return;

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              const duplicationFeedbackOffset = Offset(25, -25);

              final duplicatedStrokes = strokes.map((stroke) {
                return stroke.copy()..shift(duplicationFeedbackOffset);
              }).toList();

              final duplicatedImages = images.map((image) {
                return image.copy()
                  ..id = coreInfo.nextImageId++
                  ..dstRect = image.dstRect.shift(duplicationFeedbackOffset);
              }).toList();

              page.strokes.addAll(duplicatedStrokes);
              page.images.addAll(duplicatedImages);

              select.selectResult = select.selectResult.copyWith(
                strokes: duplicatedStrokes,
                images: duplicatedImages,
                path: select.selectResult.path.shift(duplicationFeedbackOffset),
              );

              history.recordChange(
                HistoricAdd(
                  strokes: duplicatedStrokes,
                  images: duplicatedImages,
                ),
              );
              autosaveAfterDelay();
            });
          },
          deleteSelection: () {
            final select = currentTool as Select;
            if (!select.doneSelecting) {
              return;
            }

            setState(() {
              final page = coreInfo.pages[select.selectResult.pageIndex];
              final strokes = select.selectResult.strokes;
              final images = select.selectResult.images;

              for (final stroke in strokes) {
                page.strokes.remove(stroke);
              }
              for (final image in images) {
                page.images.remove(image);
              }

              select.unselect();

              history.recordChange(
                HistoricDelete(strokes: strokes, images: images),
              );
              autosaveAfterDelay();
            });
          },
          setColor: _setInkColor,
          quillFocus: quillFocus,
  );

  Widget _buildOverview(bool open) => EditorPageOverview(
    open: open,
    coreInfo: coreInfo,
    currentPageIndex: _pageIndex,
    onClose: () => _workspace._setOverview(false),
    onOpenDocuments: () => _workspace._setDocuments(true),
    onJumpToPage: _jumpToPage,
    onShowTiles: _showPageManager,
    onDuplicatePage: _canEdit ? duplicatePage : null,
    onExportPage: (index) => _showExport(pageIndex: index),
    onTrashPage: _canEdit && coreInfo.pages.length > 1 ? _trashPage : null,
    onMetadataChanged: _canEdit ? (change) {
      history.recordChange(HistoricMetadataChange(change: change));
      autosaveAfterDelay();
    } : null,
  );

  void _setTool(Tool tool) => setState(() {
    if (currentTool case final Select selection when tool is! Select) selection.unselect();
    if (currentTool == Tool.textEditing && tool != Tool.textEditing) {
      quillFocus.value?.focusNode.unfocus();
    }
    currentTool = tool;
    if (tool is Pen && tool is! Highlighter) Pen.currentPen = tool;
  });

  void _setInkColor(Color color) => setState(() {
    switch (currentTool) {
      case final Highlighter highlighter:
        highlighter.color = color.withAlpha(Highlighter.alpha);
        stows.lastHighlighterColor.value = highlighter.color.toARGB32();
      case final Pen pen:
        pen.color = color;
        if (pen.toolId == .fountainPen) {
          stows.lastFountainPenColor.value = color.toARGB32();
        } else {
          stows.lastBallpointPenColor.value = color.toARGB32();
        }
      case final Select selection when selection.doneSelecting:
        final strokes = selection.selectResult.strokes;
        if (strokes.isEmpty) return;
        final changes = <Stroke, Change<Color>>{};
        for (final stroke in strokes) {
          changes[stroke] = Change(previous: stroke.color, current: color);
          stroke.color = color;
        }
        history.recordChange(HistoricColorChange(
          pageIndex: strokes.first.pageIndex, colorChanges: changes,
        ));
        autosaveAfterDelay();
    }
  });

  void _toggleFullscreen() => DynamicMaterialApp.setFullscreen(
    !DynamicMaterialApp.isFullscreen, updateSystem: true,
  );

  void _toggleFingerDrawing() => _setFingerDrawing(!stows.editorFingerDrawing.value);

  void _setFingerDrawing(bool enabled) {
    stows.editorFingerDrawing.value = enabled;
    lastSeenPointerCount = 0;
  }

  Widget _inputModeButton() => ValueListenableBuilder(
    valueListenable: stows.editorFingerDrawing,
    builder: (context, fingerDrawing, _) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: const ColorScheme.dark(surface: Color(0xff202020)),
      ),
      child: SizedBox.square(
        dimension: 40,
        child: PopupMenuButton<bool>(
          tooltip: context.panelText('Writing input', '书写输入方式'),
          position: PopupMenuPosition.under,
          color: const Color(0xff202020),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          constraints: const BoxConstraints(minWidth: 220, maxWidth: 260),
          padding: EdgeInsets.zero,
          icon: _commandIcon(
            fingerDrawing ? Icons.pan_tool_outlined : Icons.draw_outlined,
            enabled: true,
          ),
          onSelected: _setFingerDrawing,
          itemBuilder: (context) => [
            for (final (touch, icon, label) in [
              (false, Icons.draw_outlined, context.panelText('Stylus', '手写笔')),
              (true, Icons.pan_tool_outlined, context.panelText('Finger / capacitive stylus', '手指/电容笔')),
            ])
              PopupMenuItem(
                value: touch,
                child: Row(children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label)),
                  if (fingerDrawing == touch) const Icon(Icons.check, size: 18),
                ]),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _buildCommands(BuildContext context, bool overview) {
    final hidden = referenceHiddenToolbarActions;
    final order = referenceToolbarActionOrder.where((action) => !hidden.contains(action));
    const navigation = {'documents', 'grid', 'hand', 'undo', 'redo'};
    final actions = <String, Widget>{
      for (final action in order)
        action: switch (action) {
          'documents' => _editorAction(Icons.view_sidebar_outlined,
            context.panelText('Documents', '文档列表'), () => _workspace._setDocuments(!_workspace._documentsOpen)),
          'grid' => _editorAction(Icons.grid_view, context.panelText('Page tiles', '平铺缩略图'), _showPageManager),
          'hand' => _inputModeButton(),
          'undo' => _editorAction(Icons.undo, t.editor.toolbar.undo, history.canUndo ? undo : null),
          'redo' => _editorAction(Icons.redo, t.editor.toolbar.redo, history.canRedo ? redo : null),
          'pens' => _editorAction(Icons.draw_outlined, context.panelText('Pen dock', '笔盒'),
            _canEdit ? _workspace._togglePens : null),
          'text' => _editorAction(Icons.text_fields, t.editor.toolbar.text, _canEdit ? _toggleText : null,
            selected: currentTool == Tool.textEditing),
          'image' => _editorAction(Icons.add_photo_alternate_outlined, t.editor.toolbar.photo, _canEdit ? _pickPhotos : null),
          'comment' => _editorAction(Icons.chat_bubble_outline,
            context.panelText('Page note', '页面备注'), _canEdit ? _addPageComment : null),
          'fullscreen' => _editorAction(Icons.open_in_full, context.panelText('Fit page width', '适应页面宽度'),
            () => _canvasGestureDetectorKey.currentState?.toggleFitWidth()),
          'split' => _editorAction(Icons.vertical_split_outlined,
            context.panelText('Split view', '分屏'),
            _workspace._canSplit ? _workspace._toggleSplit : null,
            selected: _workspace._isSplit),
          'addPage' => _editorAction(Icons.note_add_outlined, t.editor.menu.insertPage,
            _canEdit ? () => _appendPage(currentPageIndex) : null),
          'paper' => Builder(builder: (anchor) => _editorAction(Icons.texture,
            context.panelText('Paper', '纸张'), _canEdit ? () => _showPaper(anchor) : null)),
          'overview' => _editorAction(Icons.view_sidebar_outlined, context.panelText('Page overview', '页面概览'),
            coreInfo.filePath.isEmpty ? null : () => _workspace._setOverview(!overview), selected: overview),
          'settings' => _editorAction(Icons.settings_outlined, t.home.tabs.settings, _openEditorSettings),
          _ => const SizedBox.shrink(),
        },
    };
    final more = KeyedSubtree(
      key: _moreAnchor,
      child: _editorAction(
        Icons.more_horiz, context.panelText('More editor options', '更多编辑选项'),
        () => this._showMoreOptions(),
      ),
    );
    final media = MediaQuery.of(context);
    final top = math.max(6.0, media.size.height * .035 - media.padding.top);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(8, top, 8, 0),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: 42,
            child: LayoutBuilder(builder: (context, bounds) {
              final compact = bounds.maxWidth < 630;
              final commands = DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0x3d555555),
                  border: Border.all(color: const Color(0x605a5a5a), width: .5),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final entry in actions.entries)
                    if (!navigation.contains(entry.key) && entry.key != 'overview') entry.value,
                ]),
              );
              return Row(children: [
                SizedBox.square(
                  dimension: 40,
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: IconButtonTheme(
                      data: IconButtonThemeData(style: _commandStyle),
                      child: SaveIndicator(savingState: savingState, triggerSave: saveToFile),
                    ),
                  ),
                ),
                for (final id in navigation)
                  if (actions[id] case final button? when !compact || id != 'grid')
                    button,
                Expanded(child: LayoutBuilder(builder: (context, viewport) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: viewport.maxWidth),
                      child: Align(alignment: AlignmentDirectional.centerEnd, child: commands),
                    ),
                  );
                })),
                SizedBox.square(dimension: 40, child: more),
                if (actions['overview'] case final button?) button,
              ]);
            }),
          ),
          if (needsNaming && widget.customTitle == null && coreInfo.filePath.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Material(
                color: const Color(0xff292929),
                borderRadius: BorderRadius.circular(8),
                child: _renameField(autoSave: true),
              ),
            ),
        ]),
      ),
    );
  }

  static final _commandStyle = IconButton.styleFrom(
    backgroundColor: const Color(0xff292929),
    foregroundColor: Colors.white,
    iconSize: 16,
    shape: const CircleBorder(),
    padding: EdgeInsets.zero,
    minimumSize: const Size.square(28),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  Widget _editorAction(IconData icon, String label, VoidCallback? action, {bool selected = false}) =>
      SizedBox.square(
        dimension: 40,
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: label,
          onPressed: action,
          isSelected: selected,
          icon: _commandIcon(icon, enabled: action != null, selected: selected),
        ),
      );

  Widget _commandIcon(IconData icon, {required bool enabled, bool selected = false}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? const Color(0xff24557a) : const Color(0xff292929),
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 2, offset: Offset(0, 1))],
        ),
        child: SizedBox.square(
          dimension: 26,
          child: Icon(icon, size: 16, color: enabled ? Colors.white : Colors.white38),
        ),
      );

  Future<void> _openEditorSettings() async {
    await showReferenceSettings(context);
    if (mounted) setState(() {});
  }

  Widget _renameField({required bool autoSave}) => Form(
    key: _filenameFormKey,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    child: TextFormField(
      decoration: const InputDecoration(
        border: InputBorder.none, contentPadding: EdgeInsets.symmetric(horizontal: 12),
      ),
      controller: filenameTextEditingController,
      onChanged: autoSave ? renameFile : null,
      autofocus: true,
      validator: _validateFilenameTextField,
    ),
  );

  Future<void> _showRename() async {
    if (needsNaming) return;
    final saved = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: Text(context.panelText('Rename', '重命名')),
      content: _renameField(autoSave: false),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
        ),
        TextButton(
          onPressed: () {
            if (_filenameFormKey.currentState?.validate() ?? false) {
              Navigator.of(dialog).pop(true);
            }
          },
          child: Text(MaterialLocalizations.of(dialog).saveButtonLabel),
        ),
      ],
    ));
    if (!mounted) return;
    if (saved == true) {
      _renameTimer?.cancel();
      await _renameFileNow();
      if (mounted) setState(() {});
    } else {
      filenameTextEditingController.text = coreInfo.fileName;
    }
  }

  Future<void> _showExport({int? pageIndex}) async {
    if (coreInfo.pages.isEmpty) return;
    await showEditorExport(context, coreInfo, currentPageIndex: pageIndex ?? currentPageIndex,
      initiallyThisPage: pageIndex != null);
  }

  void _showPageManager() {
    _pageIndex.value = currentPageIndex;
    showEditorPageTiles(context, coreInfo: coreInfo, currentPageIndex: _pageIndex,
      onJumpToPage: _jumpToPage,
      onAddPage: _canEdit ? () => _appendPage(coreInfo.pages.length - 1) : null,
    );
  }

  Future<void> _createFromDocuments({required bool quick}) async {
    final folder = p.posix.dirname(coreInfo.filePath);
    final path = quick
        ? await createQuickReferenceNote(context, folder)
        : await createStandardReferenceNote(context, folder);
    if (mounted && path != null) await _workspace._openDocument(path);
  }

  Future<void> _showPaper(BuildContext anchor) async {
    const advanced = 'advanced';
    final result = await showMenu<Object>(
      context: anchor,
      position: homePopupPosition(anchor),
      color: const Color(0xff252525),
      constraints: const BoxConstraints(minWidth: 180, maxWidth: 240),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      items: [
        for (final pattern in const [
          CanvasBackgroundPattern.none,
          CanvasBackgroundPattern.lined,
          CanvasBackgroundPattern.grid,
          CanvasBackgroundPattern.dots,
        ])
          CheckedPopupMenuItem(
            value: pattern,
            checked: pattern == coreInfo.backgroundPattern,
            child: Text(pattern.localizedName, style: const TextStyle(color: Colors.white)),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: advanced,
          child: Text(context.panelText('More paper options', '更多纸张选项'),
            style: const TextStyle(color: Colors.white)),
        ),
      ],
    );
    if (!mounted || !_canEdit) return;
    if (result case final CanvasBackgroundPattern pattern) {
      _setPaperPattern(pattern);
    } else if (result == advanced) {
      _showPaperOptions();
    }
  }

  void _setPaperPattern(CanvasBackgroundPattern pattern) {
    if (!_canEdit || pattern == coreInfo.backgroundPattern) return;
    setState(() {
      final previous = coreInfo.backgroundPattern;
      coreInfo.backgroundPattern = pattern;
      stows.lastBackgroundPattern.value = pattern;
      history.recordChange(HistoricBackgroundPatternChange(
        pageIndex: currentPageIndex,
        change: Change(previous: previous, current: pattern),
      ));
      autosaveAfterDelay();
    });
  }

  void _showPaperOptions() {
    showModalBottomSheet<void>(context: context, builder: bottomSheet,
      isScrollControlled: true, showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 500));
  }

  Future<void> _addPageComment() async {
    final index = currentPageIndex;
    if (index >= coreInfo.pages.length) return;
    final changed = await editEditorPageComment(
      context,
      page: coreInfo.pages[index],
      pageIndex: index,
      onChanged: (change) {
        history.recordChange(HistoricMetadataChange(change: change));
        autosaveAfterDelay();
      },
    );
    if (mounted && changed) setState(() {});
  }

  void _toggleText() => setState(() {
    if (currentTool == Tool.textEditing) {
      currentTool = Pen.currentPen;
      quillFocus.value?.focusNode.unfocus();
    } else {
      if (currentTool case final Select selection) selection.unselect();
      _workspace._pensOpen = true;
      currentTool = Tool.textEditing;
      quillFocus.value = coreInfo.pages[currentPageIndex].quill
        ..focusNode.requestFocus();
    }
  });

  void snackBarNeedsToSaveBeforeExiting() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(t.editor.needsToSaveBeforeExiting)));
  }

  Widget bottomSheet(BuildContext context) {
    final Brightness brightness = Theme.brightnessOf(context);
    final invert = stows.editorAutoInvert.value && brightness == .dark;
    final int currentPageIndex = this.currentPageIndex;

    return EditorBottomSheet(
      invert: invert,
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      setBackgroundPattern: _setPaperPattern,
      setLineHeight: (lineHeight) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineHeight = lineHeight;
        stows.lastLineHeight.value = lineHeight;
        autosaveAfterDelay();
      }),
      setLineThickness: (lineThickness) => setState(() {
        if (coreInfo.readOnly) return;
        coreInfo.lineThickness = lineThickness;
        stows.lastLineThickness.value = lineThickness;
        autosaveAfterDelay();
      }),
      removeBackgroundImage: () => setState(() {
        if (coreInfo.readOnly) return;

        final page = coreInfo.pages[currentPageIndex];
        if (page.backgroundImage == null) return;
        page.images.add(page.backgroundImage!);
        page.backgroundImage = null;

        autosaveAfterDelay();
      }),
      redrawImage: () => setState(() {}),
      clearPage: () {
        clearPage(currentPageIndex);
      },
      clearAllPages: clearAllPages,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      pickPhotos: _pickPhotos,
      importPdf: importPdf,
      canRasterPdf: Editor.canRasterPdf,
      getIsWatchingServer: () => _watchServerTimer?.isActive ?? false,
      setIsWatchingServer: (bool watch) {
        if (watch) {
          _watchServerTimer ??= Timer.periodic(
            const Duration(seconds: 5),
            (_) => _refreshCurrentNote(),
          );
          if (coreInfo.readOnlyReason != .watchingServer) {
            assert(coreInfo.readOnlyReason == null);
            coreInfo.readOnlyReason = .watchingServer;
            if (mounted) setState(() {});
          }
        } else {
          _watchServerTimer?.cancel();
          _watchServerTimer = null;
          if (coreInfo.readOnlyReason == .watchingServer) {
            coreInfo.readOnlyReason = null;
            if (mounted) setState(() {});
          }
        }
      },
    );
  }

  Widget pageBuilder(BuildContext context, int pageIndex) {
    final page = coreInfo.pages[pageIndex];
    final currentStroke = _drawing && Pen.currentStroke?.pageIndex == pageIndex
        ? Pen.currentStroke : null;
    final hidden = _workspace._hiddenSelection(this, page);
    return Canvas(
      path: coreInfo.filePath,
      page: page,
      pageIndex: pageIndex,
      textEditing: currentTool == Tool.textEditing,
      coreInfo: coreInfo,
      showPageIndicator: false,
      currentStroke: currentStroke,
      hiddenSelection: hidden,
      currentSelection: () {
        if (hidden != null) return null;
        if (currentTool case final Eraser eraser) {
          final outline = eraser.outline;
          return outline?.pageIndex == pageIndex ? outline : null;
        }
        if (currentTool is! Select) return null;
        final selectResult = (currentTool as Select).selectResult;
        if (selectResult.pageIndex != pageIndex) return null;
        return selectResult;
      }(),
      setAsBackground: (EditorImage image) {
        if (page.backgroundImage != null) {
          // restore previous background image as normal image
          page.images.add(page.backgroundImage!);
        }
        page.images.remove(image);
        page.backgroundImage = image;

        CanvasImage.activeListener
            .notifyListenersPlease(); // un-select active image

        autosaveAfterDelay();
        setState(() {});
      },
      currentTool: currentTool,
      currentScale: _transformationController.value.approxScale,
    );
  }

  Widget pageManager(BuildContext context) {
    return EditorPageManager(
      coreInfo: coreInfo,
      currentPageIndex: currentPageIndex,
      redrawAndSave: () => setState(() {
        if (coreInfo.readOnly) return;
        autosaveAfterDelay();
      }),
      insertPageAfter: insertPageAfter,
      duplicatePage: duplicatePage,
      clearPage: clearPage,
      deletePage: deletePage,
      transformationController: _transformationController,
    );
  }

  EditorPage _copyPage(EditorPage page, int index, {required bool newImageIds}) {
    final copy = page.copyWith(
      strokes: page.strokes.map((stroke) => stroke.copy()).toList(),
      images: page.images.map((image) {
        final copy = image.copy();
        if (newImageIds) copy.id = coreInfo.nextImageId++;
        return copy;
      }).toList(),
      quill: QuillStruct(
        controller: flutter_quill.QuillController(
          document: flutter_quill.Document.fromDelta(page.quill.controller.document.toDelta()),
          selection: const TextSelection.collapsed(offset: 0),
        ),
        focusNode: FocusNode(debugLabel: 'Quill Focus Node'),
      ),
      backgroundImage: page.backgroundImage?.copy(),
    );
    copy.updatePageIndex(index);
    for (final stroke in copy.strokes) {
      stroke.page = copy;
    }
    return copy;
  }

  void duplicatePage(int pageIndex) => setState(() {
    if (!_canEdit) return;
    final index = pageIndex + 1;
    final newPage = _copyPage(coreInfo.pages[pageIndex], index, newImageIds: true);
    coreInfo.pages.insert(index, newPage);
    for (var i = index + 1; i < coreInfo.pages.length; i++) {
      coreInfo.pages[i].updatePageIndex(i);
    }
    listenToQuillChanges(newPage.quill, index);
    history.recordChange(HistoricPageInsert(pageIndex: index, page: newPage));
    autosaveAfterDelay();
  });

  Future<void> _trashPage(int index) async {
    if (!_canEdit || coreInfo.pages.length <= 1) return;
    final original = coreInfo.pages[index];
    final base = Editor.isReservedPath(coreInfo.filePath)
        ? '/${p.posix.basename(coreInfo.filePath).replaceFirst(RegExp('^_+'), '')}'
        : coreInfo.filePath;
    final archived = EditorCoreInfo(filePath: '$base · 第 ${index + 1} 页')
      ..backgroundColor = coreInfo.backgroundColor
      ..backgroundPattern = coreInfo.backgroundPattern
      ..lineHeight = coreInfo.lineHeight
      ..lineThickness = coreInfo.lineThickness
      ..nextImageId = coreInfo.nextImageId
      ..pages.add(_copyPage(original, 0, newImageIds: false));
    try {
      await ReferenceNoteStorage.trashPage(archived);
    } catch (error, stack) {
      log.warning('Could not archive page ${index + 1}', error, stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('无法移入回收站')));
      }
      return;
    } finally {
      archived.dispose();
    }
    if (!mounted) return;
    final current = coreInfo.pages.indexOf(original);
    if (current != -1) deletePage(current);
  }

  void deletePage(int pageIndex) => setState(() {
    if (coreInfo.readOnly || coreInfo.pages.length <= 1) return;
    final page = coreInfo.pages.removeAt(pageIndex);
    for (var i = pageIndex; i < coreInfo.pages.length; i++) {
      coreInfo.pages[i].updatePageIndex(i);
    }
    history.recordChange(HistoricPageDelete(pageIndex: pageIndex, page: page));
    autosaveAfterDelay();
  });

  void insertPageAfter(int pageIndex) => setState(() {
    if (coreInfo.readOnly) return;
    final page = EditorPage();
    coreInfo.pages.insert(pageIndex + 1, page);
    for (var i = pageIndex + 2; i < coreInfo.pages.length; i++) {
      coreInfo.pages[i].updatePageIndex(i);
    }
    listenToQuillChanges(page.quill, pageIndex + 1);
    history.recordChange(
      HistoricPageInsert(pageIndex: pageIndex + 1, page: page),
    );
    autosaveAfterDelay();
  });

  void clearPage(int pageIndex) {
    if (coreInfo.readOnly) return;
    final page = coreInfo.pages[pageIndex];
    setState(() {
      final removedStrokes = page.strokes.toList();
      final removedImages = page.images.toList();
      page.strokes.clear();
      page.images.clear();
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
      autosaveAfterDelay();
    });
  }

  void clearAllPages() {
    if (coreInfo.readOnly) return;
    setState(() {
      final removedStrokes = <Stroke>[];
      final removedImages = <EditorImage>[];
      for (final page in coreInfo.pages) {
        removedStrokes.addAll(page.strokes);
        removedImages.addAll(page.images);
        page.strokes.clear();
        page.images.clear();
      }
      removeExcessPages();
      history.recordChange(
        HistoricDelete(strokes: removedStrokes, images: removedImages),
      );
    });
    autosaveAfterDelay();
  }

  Future<void> showVersionTooNewDialog() async {
    final disableReadOnly =
        await showDialog(
          context: context,
          builder: (context) => AdaptiveAlertDialog(
            title: Text(t.editor.versionTooNew.title),
            content: Text(t.editor.versionTooNew.subtitle),
            actions: [
              CupertinoDialogAction(
                child: Text(t.common.cancel),
                onPressed: () => Navigator.pop(context, false),
              ),
              CupertinoDialogAction(
                child: Text(t.editor.versionTooNew.allowEditing),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ) ??
        false;

    if (!mounted) return;
    if (!disableReadOnly) return;

    if (coreInfo.readOnlyReason == .versionTooNew) {
      coreInfo.readOnlyReason = null;
      if (mounted) setState(() {});
    }
  }

  late int _lastCurrentPageIndex = coreInfo.initialPageIndex ?? 0;

  /// The index of the page that is currently centered on screen.
  int get currentPageIndex {
    final visiblePage = _canvasGestureDetectorKey.currentState?.visiblePageIndex;
    if (visiblePage != null) return _lastCurrentPageIndex = visiblePage;
    if (!mounted) return _lastCurrentPageIndex;

    final screenWidth = _canvasGestureDetectorKey.currentState?.containerBounds.maxWidth
        ?? MediaQuery.sizeOf(context).width;

    return _lastCurrentPageIndex = getPageIndexFromScrollPosition(
      scrollY: -scrollY,
      screenWidth: screenWidth,
      pages: coreInfo.pages,
    );
  }

  @visibleForTesting
  static int getPageIndexFromScrollPosition({
    required double scrollY,
    required double screenWidth,
    required List<EditorPage> pages,
  }) {
    for (int pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final bottomOfPage = CanvasGestureDetector.getTopOfPage(
        pageIndex: pageIndex + 1, // top of next page
        pages: pages,
        screenWidth: screenWidth,
      );

      if (scrollY < bottomOfPage) {
        return pageIndex;
      }
    }
    // below the last page
    return pages.length - 1;
  }

  @override
  void dispose() {
    _transformationController.removeListener(_updateOverviewIndex);
    _pageIndex.dispose();
    unawaited(_cleanUpAsync());

    DynamicMaterialApp.removeFullscreenListener(_setState);
    if (_drawing && currentTool is Pen) (currentTool as Pen).onDragEnd();

    _delayedSaveTimer?.cancel();
    _watchServerTimer?.cancel();
    _lastSeenPointerCountTimer?.cancel();

    _removeKeybindings();

    // manually save pen properties since the listeners don't fire if a property is changed
    stows.lastFountainPenOptions.notifyListeners();
    stows.lastBallpointPenOptions.notifyListeners();
    stows.lastHighlighterOptions.notifyListeners();

    super.dispose();
  }

  Future<void> _cleanUpAsync() async {
    try {
      if (_renameTimer?.isActive ?? false) {
        _renameTimer!.cancel();
        await _renameFileNow();
      }
      await saveToFile();
    } finally {
      filenameTextEditingController.dispose();
      if (!identical(coreInfo, EditorCoreInfo.placeholder)) coreInfo.dispose();
    }
  }
}
