import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_quill/flutter_quill.dart' as flutter_quill;
import 'package:keybinder/keybinder.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/_asset_cache.dart';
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
import 'package:saber/components/editor/editor_pen_palette.dart';
import 'package:saber/components/home/reference_note_creation.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/components/home/reference_home_style.dart' show homePopupPosition;
import 'package:saber/components/settings/reference_settings.dart';
import 'package:saber/components/editor/read_only_banner.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/components/toolbar/color_bar.dart';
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

class const _PhotoInfo(final Uint8List bytes, final String extension);

class Editor extends StatefulWidget {
  new({super.key, String? path, this.customTitle, this.pdfPath})
    : initialPath = path != null
          ? Future.value(path)
          : FileManager.newFilePath('/'),
      needsNaming = path == null;

  final Future<String> initialPath;
  final bool needsNaming;

  final String? customTitle;
  final String? pdfPath;

  /// The file extension used by the app.
  /// Files with this extension are
  /// encoded in BSON format.
  static const extension = '.sbn2';

  /// The old file extension used by the app.
  /// Files with this extension are
  /// encoded in JSON format.
  static const extensionOldJson = '.sbn';

  static const double gapBetweenPages = 16;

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
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final log = Logger('EditorState');

  bool _documentsOpen = false, _overviewOpen = false, _pensOpen = true;
  bool _reading = false;
  bool get _canEdit => !_reading && !coreInfo.readOnly;
  final _pageIndex = ValueNotifier(0);
  final _moreAnchor = GlobalKey();

  void _jumpToPage(int index) {
    final viewport = _canvasGestureDetectorKey.currentState?.containerBounds;
    CanvasGestureDetector.scrollToPage(
      pageIndex: index,
      pages: coreInfo.pages,
      screenWidth: viewport?.maxWidth ?? MediaQuery.sizeOf(context).width,
      transformationController: _transformationController,
    );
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

  Future<void> _openEditor(String? path) async {
    if (savingState.value != .saved) await saveToFile();
    if (!mounted || savingState.value != .saved) return;
    context.pushReplacement(Uri(path: '/edit', queryParameters: path == null ? null : {'path': path}).toString());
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

  late Tool _currentTool = () {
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
        return Select.currentSelect;
      case .textEditing:
        return Tool.textEditing;
    }
  }();
  Tool get currentTool => _currentTool;
  set currentTool(Tool tool) {
    _currentTool = tool;
    if (tool is! Eraser) _lastNonEraserTool = tool;
    stows.lastTool.value = tool.toolId;
  }

  ValueNotifier<SavingState> savingState = ValueNotifier(SavingState.saved);
  Timer? _delayedSaveTimer;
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
    _assignKeybindings();
    _transformationController.addListener(_updateOverviewIndex);

    super.initState();
  }

  void _initAsync() async {
    final filePath = await widget.initialPath;
    filenameTextEditingController.text = p.basename(filePath);

    if (needsNaming) {
      filenameTextEditingController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: filenameTextEditingController.text.length,
      );
    }

    await _loadCoreInfo(filePath);

    if (widget.pdfPath != null) {
      await importPdfFromFilePath(widget.pdfPath!);
    }
  }

  Future _loadCoreInfo(String filePath) async {
    coreInfo = await EditorCoreInfo.loadFromFilePath(filePath);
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
    bind([KeyCode.ctrl, KeyCode.from(LogicalKeyboardKey.keyC)], () {
      if (_canEdit && currentTool is Pen) _showPenColors();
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
        final select = Select.currentSelect;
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
      Select.currentSelect.unselect();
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
      if (coreInfo.pages[i].renderBox == null) continue;
      final pageBounds = Offset.zero & coreInfo.pages[i].size;
      if (pageBounds.contains(
        coreInfo.pages[i].renderBox!.globalToLocal(focalPoint),
      ))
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
    final page = coreInfo.pages[dragPageIndex!];
    final position = page.renderBox!.globalToLocal(details.focalPoint);
    history.canRedo = false;

    if (currentTool is Pen) {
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
          select.selectResult.path.contains(position)) {
        // drag selection in onDrawUpdate
      } else {
        select.onDragStart(position, dragPageIndex!);
        history.canRedo = true; // selection doesn't affect history
      }
    }

    previousPosition = position;
    moveOffset = .zero;

    if (currentTool is! Select) {
      Select.currentSelect.unselect();
    }

    // setState to let canvas know about currentStroke
    setState(() {});
  }

  void onDrawUpdate(ScaleUpdateDetails details) {
    if (dragPageIndex == null) {
      return;
    }
    final page = coreInfo.pages[dragPageIndex!];
    Offset position = page.renderBox!.globalToLocal(details.focalPoint);
    Offset offset = position - previousPosition;

    if (currentTool is Pen) {
      (currentTool as Pen).onDragUpdate(position, currentPressure);
      page.redrawStrokes();
    } else if (currentTool is Eraser) {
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
    final page = coreInfo.pages[dragPageIndex!];
    bool shouldSave = true;
    setState(() {
      if (currentTool is Pen) {
        final newStroke = (currentTool as Pen).onDragEnd();
        if (newStroke == null) return;
        if (newStroke.isEmpty) return;

        if (stows.autoStraightenLines.value && newStroke.isStraightLine()) {
          newStroke.convertToLine();
        }

        createPage(newStroke.pageIndex);
        page.strokes.add(newStroke);
        history.recordChange(HistoricAdd(strokes: [newStroke], images: []));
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
            Select.currentSelect.unselect();
          }
        }
      }
    });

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

    late final void Function() callback;

    void startTimer() {
      _delayedSaveTimer?.cancel();
      if (stows.autosaveDelay.value < 0) return;
      _delayedSaveTimer = Timer(
        Duration(milliseconds: stows.autosaveDelay.value),
        callback,
      );
    }

    callback = () {
      if (Pen.currentStroke != null) {
        // don't save yet if the pen is currently drawing
        startTimer();
        return;
      }
      saveToFile();
    };

    savingState.value = .waitingToSave;
    startTimer();
  }

  void cancelAutosaveAndMarkSaved() {
    _delayedSaveTimer?.cancel();
    savingState.value = .saved;
    history.markLastChangeAsSaved();
  }

  Future<void> saveToFile() async {
    if (coreInfo.readOnly) return;

    switch (savingState.value) {
      case .saved:
        // avoid saving if nothing has changed
        return;
      case .saving:
        // avoid saving if already saving
        log.warning('saveToFile() called while already saving');
        return;
      case .waitingToSave:
        // continue
        _delayedSaveTimer?.cancel();
        savingState.value = .saving;
    }
    if (history.isCurrentStateSaved) return cancelAutosaveAndMarkSaved();

    await _renameFileNow();

    final filePath = coreInfo.filePath + Editor.extension;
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
        FileManager.writeFile(filePath, bson, awaitWrite: true),
        for (int i = 0; i < assets.length; ++i)
          assets
              .getBytes(i)
              .then(
                (bytes) => FileManager.writeFile(
                  '$filePath.$i',
                  bytes,
                  awaitWrite: true,
                ),
              ),
        FileManager.removeUnusedAssets(filePath, numAssets: assets.length),
      ]);
      savingState.value = .saved;
      history.markLastChangeAsSaved();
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

  void updateColorBar(Color color) {
    if (stows.recentColorsDontSavePresets.value) {
      if (ColorBar.colorPresets.any(
        (colorPreset) => colorPreset.color == color,
      )) {
        return;
      }
    }

    final newColorString = color.toARGB32().toString();

    // migrate from old pref format
    if (stows.recentColorsChronological.value.length !=
        stows.recentColorsPositioned.value.length) {
      log.info(
        'MIGRATING recentColors: ${stows.recentColorsChronological.value.length} vs ${stows.recentColorsPositioned.value.length}',
      );
      stows.recentColorsChronological.value = List.of(
        stows.recentColorsPositioned.value,
      );
    }

    if (stows.pinnedColors.value.contains(newColorString)) {
      // do nothing, color is already pinned
    } else if (stows.recentColorsPositioned.value.contains(newColorString)) {
      // if it's already a recent color, move it to the top
      stows.recentColorsChronological.value.remove(newColorString);
      stows.recentColorsChronological.value.add(newColorString);
      stows.recentColorsChronological.notifyListeners();
    } else {
      if (stows.recentColorsPositioned.value.length >=
          stows.recentColorsLength.value) {
        // if full, replace the oldest color with the new one
        final removedColorString = stows.recentColorsChronological.value
            .removeAt(0);
        stows.recentColorsChronological.value.add(newColorString);
        final int removedColorPosition = stows.recentColorsPositioned.value
            .indexOf(removedColorString);
        stows.recentColorsPositioned.value[removedColorPosition] =
            newColorString;
      } else {
        // if not full, add the new color to the end
        stows.recentColorsChronological.value.add(newColorString);
        stows.recentColorsPositioned.value.insert(0, newColorString);
      }
      stows.recentColorsChronological.notifyListeners();
      stows.recentColorsPositioned.notifyListeners();
    }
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
      currentTool = Select.currentSelect;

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

  Future exportAsPdf(BuildContext context) async {
    final pdf = await EditorExporter.generatePdf(coreInfo, context);
    final bytes = await pdf.save();
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.pdf',
      bytes,
      context: context,
    );
  }

  /// Exports the current note as an SBA (Saber Archive) file.
  Future exportAsSba(BuildContext context) async {
    final sba = await coreInfo.saveToSba(currentPageIndex: currentPageIndex);
    if (!context.mounted) return;
    await FileManager.exportFile(
      '${coreInfo.fileName}.sba',
      Uint8List.fromList(sba),
      context: context,
    );
  }

  /// Exports the current page as a PNG image file.
  ///
  /// This captures the canvas natively via [EditorExporter.screenshotPage],
  /// which guarantees the correct background color and omits UI elements
  /// like selection bounds or the text cursor. It computes a dynamic [pixelRatio]
  /// to ensure high quality while averting Out-Of-Memory exceptions on large canvases.
  Future<void> exportAsPng(BuildContext context, {int? pageIndex}) async {
    final index = pageIndex ?? currentPageIndex;
    final page = coreInfo.pages[index];

    const maxRasterizableSize = 3000.0;
    var targetPixelRatio = maxRasterizableSize / page.size.longestSide;
    if (targetPixelRatio > 1) targetPixelRatio = 1;

    try {
      final image = await EditorExporter.screenshotPage(
        coreInfo: coreInfo,
        pageIndex: index,
        rasterizeAllStrokes: true,
        pixelRatio: targetPixelRatio,
      );
      final pngBytes = await image.toByteData(format: .png);
      image.dispose();

      if (!context.mounted) return;
      await FileManager.exportFile(
        '${coreInfo.fileName}_page_${index + 1}.png',
        pngBytes!.buffer.asUint8List(),
        isImage: true,
        context: context,
      );
    } catch (e, st) {
      log.severe('Failed to export PNG', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fullscreen = DynamicMaterialApp.isFullscreen;
    final showChrome = !fullscreen || stows.editorToolbarShowInFullscreen.value;
    final overview = _overviewOpen && coreInfo.filePath.isNotEmpty;
    final isPdf = coreInfo.pages.any((page) => page.backgroundImage is PdfEditorImage);

    final Widget canvas = CanvasGestureDetector(
      key: _canvasGestureDetectorKey,
      filePath: coreInfo.filePath,
      isDrawGesture: isDrawGesture,
      onInteractionEnd: onInteractionEnd,
      onDrawStart: onDrawStart,
      onDrawUpdate: onDrawUpdate,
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

    final palette = EditorPenPalette(
          setTool: _setTool,
          tool: currentTool,
          showColors: _showPenColors,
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

    final controls = showChrome ? _buildCommands(context, overview) : null;
    final body = LayoutBuilder(builder: (context, constraints) {
      final panelSpace = overview && constraints.maxWidth > 720
          ? editorPanelWidth(constraints.maxWidth)
          : 0.0;
      return Stack(children: [
        Positioned.fill(child: AnimatedPadding(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : editorPageOverviewDuration,
          curve: editorPanelMotionCurve,
          padding: EdgeInsets.only(right: panelSpace),
          child: Stack(children: [
            Positioned.fill(child: ColoredBox(color: const Color(0xff171717), child: canvas)),
            if (showChrome && _pensOpen && _canEdit)
              Positioned.fill(child: SafeArea(
                top: false,
                child: EditorPenDock(
                  initialDock: stows.editorToolbarAlignment.value,
                  onDockChanged: (edge) => stows.editorToolbarAlignment.value = edge,
                  compactChild: EditorPenPreview(
                    tool: currentTool == Tool.textEditing ? Pen.currentPen.toolId : currentTool.toolId,
                  ),
                  child: palette,
                ),
              )),
            if (controls != null) Positioned(top: 0, left: 0, right: 0, child: controls),
            Align(alignment: Alignment.bottomLeft, child: readonlyBanner),
          ]),
        )),
        if (coreInfo.filePath.isNotEmpty)
          Positioned.fill(child: EditorPageOverview(
            open: overview,
            coreInfo: coreInfo,
            currentPageIndex: _pageIndex,
            onClose: () => setState(() => _overviewOpen = false),
            onOpenDocuments: () => setState(() => _documentsOpen = true),
            onJumpToPage: _jumpToPage,
            onShowTiles: _showPageManager,
            onDuplicatePage: _canEdit ? duplicatePage : null,
            onExportPage: (index) => exportAsPng(context, pageIndex: index),
            onTrashPage: _canEdit && coreInfo.pages.length > 1 ? _trashPage : null,
            onMetadataChanged: _canEdit ? (change) {
              history.recordChange(HistoricMetadataChange(change: change));
              autosaveAfterDelay();
            } : null,
          )),
        Positioned.fill(child: EditorDocumentOverlay(
          open: _documentsOpen,
          currentPath: coreInfo.filePath,
          onClose: () => setState(() => _documentsOpen = false),
          onOpenDocument: _openEditor,
          onCreateStandard: () => _createFromDocuments(quick: false),
          onCreateQuick: () => _createFromDocuments(quick: true),
        )),
      ]);
    });

    return ValueListenableBuilder(
      valueListenable: savingState,
      builder: (context, savingState, child) {
        // don't allow user to go back until saving is done
        return PopScope(
          canPop: savingState == .saved,
          onPopInvokedWithResult: (didPop, _) {
            switch (savingState) {
              case .waitingToSave:
                assert(!didPop);
                saveToFile(); // trigger save now
                snackBarNeedsToSaveBeforeExiting();
              case .saving:
                assert(!didPop);
                snackBarNeedsToSaveBeforeExiting();
              case .saved:
                break;
            }
          },
          child: child!,
        );
      },
      child: Scaffold(
        backgroundColor: const Color(0xff171717),
        body: body,
        floatingActionButton: showChrome ? null : _editorAction(
          Icons.fullscreen_exit, t.editor.toolbar.fullscreen, _toggleFullscreen,
        ),
      ),
    );
  }

  void _setTool(Tool tool) => setState(() {
    if (currentTool case final Select selection when tool != selection) selection.unselect();
    if (currentTool == Tool.textEditing && tool != Tool.textEditing) {
      quillFocus.value?.focusNode.unfocus();
    }
    currentTool = tool;
    if (tool is Pen && tool is! Highlighter) Pen.currentPen = tool;
  });

  void _setInkColor(Color color) => setState(() {
    updateColorBar(color);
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
            context.panelText('Documents', '文档列表'), () => setState(() => _documentsOpen = !_documentsOpen)),
          'grid' => _editorAction(Icons.grid_view, context.panelText('Page tiles', '平铺缩略图'), _showPageManager),
          'hand' => _inputModeButton(),
          'undo' => _editorAction(Icons.undo, t.editor.toolbar.undo, history.canUndo ? undo : null),
          'redo' => _editorAction(Icons.redo, t.editor.toolbar.redo, history.canRedo ? redo : null),
          'pens' => _editorAction(Icons.draw_outlined, context.panelText('Pen dock', '笔盒'),
            _canEdit ? () => setState(() => _pensOpen = !_pensOpen) : null),
          'text' => _editorAction(Icons.text_fields, t.editor.toolbar.text, _canEdit ? _toggleText : null,
            selected: currentTool == Tool.textEditing),
          'image' => _editorAction(Icons.add_photo_alternate_outlined, t.editor.toolbar.photo, _canEdit ? _pickPhotos : null),
          'comment' => _editorAction(Icons.chat_bubble_outline,
            context.panelText('Page note', '页面备注'), _canEdit ? _addPageComment : null),
          'fullscreen' => _editorAction(Icons.open_in_full, context.panelText('Fit page width', '适应页面宽度'),
            () => _canvasGestureDetectorKey.currentState?.toggleFitWidth()),
          'addPage' => _editorAction(Icons.note_add_outlined, t.editor.menu.insertPage,
            _canEdit ? () => _appendPage(currentPageIndex) : null),
          'paper' => Builder(builder: (anchor) => _editorAction(Icons.texture,
            context.panelText('Paper', '纸张'), _canEdit ? () => _showPaper(anchor) : null)),
          'overview' => _editorAction(Icons.view_sidebar_outlined, context.panelText('Page overview', '页面概览'),
            coreInfo.filePath.isEmpty ? null : () => setState(() {
              _pageIndex.value = currentPageIndex;
              _overviewOpen = !overview;
            }), selected: overview),
          _ => const SizedBox.shrink(),
        },
    };
    final settings = _editorAction(Icons.settings_outlined, t.home.tabs.settings, _openEditorSettings);
    final more = Theme(
      key: _moreAnchor,
      data: Theme.of(context).copyWith(colorScheme: const ColorScheme.dark(surface: Color(0xff262626))),
      child: PopupMenuButton<String>(
        tooltip: context.panelText('More editor options', '更多编辑选项'),
        constraints: const BoxConstraints(minWidth: 156, maxWidth: 240),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: EdgeInsets.zero,
        icon: _commandIcon(Icons.more_horiz, enabled: true),
        onSelected: (action) {
          switch (action) {
            case 'settings':
              _openEditorSettings();
            case 'toolbar':
              _openToolbarSettings();
            case 'rename':
              _showRename();
            case 'add':
              _appendPage(currentPageIndex);
            case 'paper':
              if (_moreAnchor.currentContext case final anchor?) _showPaper(anchor);
            case 'fullscreen':
              _toggleFullscreen();
            case 'reading':
              if (currentTool == Tool.textEditing) _toggleText();
              setState(() => _reading = true);
            case 'writing':
              setState(() => _reading = false);
            case 'export':
              _showExport();
            case 'paste':
              paste();
            case 'pages':
              _showPageManager();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(value: 'settings', child: Text(t.home.tabs.settings)),
          PopupMenuItem(value: 'toolbar', child: Text(context.panelText('Customize toolbar', '工具栏设置'))),
          if (widget.customTitle == null)
            PopupMenuItem(value: 'rename', enabled: _canEdit && coreInfo.filePath.isNotEmpty,
              child: Text(context.panelText('Rename', '重命名'))),
          const PopupMenuDivider(),
          PopupMenuItem(value: 'add', enabled: _canEdit, child: Text(t.editor.menu.insertPage)),
          PopupMenuItem(value: 'pages', child: Text(t.editor.pages)),
          PopupMenuItem(value: 'paper', enabled: _canEdit, child: Text(context.panelText('Paper template', '修改模板'))),
          PopupMenuItem(value: 'fullscreen', child: Text(t.editor.toolbar.fullscreen)),
          PopupMenuItem(value: 'paste', enabled: _canEdit, child: Text(MaterialLocalizations.of(context).pasteButtonLabel)),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(value: 'writing', enabled: !coreInfo.readOnly, checked: !_reading,
            child: Text(context.panelText('Writing mode', '书写模式'))),
          CheckedPopupMenuItem(value: 'reading', checked: _reading, child: Text(context.panelText('Reading mode', '阅读模式'))),
          PopupMenuItem(value: 'export', child: Text(t.editor.toolbar.export)),
        ],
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
                  settings,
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
                for (final entry in actions.entries)
                  if (navigation.contains(entry.key) &&
                      (!compact || entry.key != 'grid')) entry.value,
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

  Future<void> _openToolbarSettings() async {
    await showReferenceToolbarSettings(context);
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

  Future<void> _showPenColors() async {
    final tool = currentTool;
    final ink = switch (tool) {
      final Pen pen => pen.color,
      final Select select => select.getDominantStrokeColor(),
      _ => null,
    };
    if (ink == null) return;
    await showDialog<void>(context: context, builder: (dialog) => SimpleDialog(
      title: Text(t.editor.toolbar.toggleColors),
      children: [ColorBar(
        axis: Axis.horizontal,
        currentColor: ink,
        invert: stows.editorAutoInvert.value && Theme.brightnessOf(context) == .dark,
        setColor: (color) {
          _setInkColor(color);
          Navigator.of(dialog).pop();
        },
      )],
    ));
  }

  Future<void> _showExport() async {
    final export = await showDialog<Future Function(BuildContext)>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(t.editor.toolbar.export),
        children: [
          for (final (name, export) in [
            ('PDF', exportAsPdf), ('PNG', exportAsPng), ('SBA', exportAsSba),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialog).pop(export),
              child: Text(name),
            ),
        ],
      ),
    );
    if (mounted && export != null) await export(context);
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
    if (mounted && path != null) await _openEditor(path);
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
      _pensOpen = true;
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
    final currentStroke = Pen.currentStroke?.pageIndex == pageIndex
        ? Pen.currentStroke
        : null;
    return Canvas(
      path: coreInfo.filePath,
      page: page,
      pageIndex: pageIndex,
      textEditing: currentTool == Tool.textEditing,
      coreInfo: coreInfo,
      showPageIndicator: false,
      currentStroke: currentStroke,
      currentSelection: () {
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
    if (DynamicMaterialApp.isFullscreen) {
      DynamicMaterialApp.setFullscreen(false, updateSystem: true);
    }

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
        filenameTextEditingController.dispose();
      }
      await saveToFile();
    } finally {
      coreInfo.dispose();
    }
  }
}
