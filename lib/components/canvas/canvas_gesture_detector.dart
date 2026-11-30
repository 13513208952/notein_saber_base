import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:keybinder/keybinder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/hud/canvas_hud.dart';
import 'package:saber/components/canvas/interactive_canvas.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/change_notifier_extensions.dart';
import 'package:saber/data/extensions/matrix4_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:vector_math/vector_math_64.dart' hide Colors;

class CanvasGestureDetector extends StatefulWidget {
  new({
    super.key,
    required this.filePath,
    this.keyboardEnabled = true,
    this.pageFitWidth,
    required this.isDrawGesture,
    this.onInteractionEnd,
    this.onPullAddPage,
    required this.onDrawStart,
    required this.onDrawUpdate,
    required this.onDrawEnd,
    this.onDrawCancel,
    required this.updatePointerData,
    required this.onHovering,
    required this.onHoveringEnd,
    required this.onStylusButtonChanged,
    required this.undo,
    required this.redo,
    required this.pages,
    required this.initialPageIndex,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.isTextEditing,
    TransformationController? transformationController,
  }) : _transformationController =
           transformationController ?? TransformationController();

  final String filePath;
  final bool keyboardEnabled;
  final double? pageFitWidth;

  final bool Function(ScaleStartDetails scaleDetails) isDrawGesture;
  final ValueChanged<ScaleEndDetails>? onInteractionEnd;
  final VoidCallback? onPullAddPage;
  final ValueChanged<ScaleStartDetails> onDrawStart;
  final ValueChanged<ScaleUpdateDetails> onDrawUpdate;
  final ValueChanged<ScaleEndDetails> onDrawEnd;
  final VoidCallback? onDrawCancel;

  /// Called when the pressure of the stylus changes.
  /// The [pressure] value is normalized into a range of 0 to 1.
  final void Function(PointerDeviceKind kind, double? pressure)
  updatePointerData;
  final VoidCallback onHovering;
  final VoidCallback onHoveringEnd;
  final ValueChanged<bool> onStylusButtonChanged;

  final VoidCallback undo;
  final VoidCallback redo;

  final List<EditorPage> pages;
  final int? initialPageIndex;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;

  final bool Function() isTextEditing;

  late final TransformationController _transformationController;

  @override
  State<CanvasGestureDetector> createState() => CanvasGestureDetectorState();

  static const kMinScale = 0.3;
  static const kMaxScale = 10.0;

  static double getTopOfPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
  }) {
    if (pageIndex <= 0) return 0;

    double top = 0;

    for (int i = 0; i < pageIndex && i < pages.length; i++) {
      final pageSize = pages[i].size;

      top += Editor.gapBetweenPages + _fittedPageHeight(pageSize, screenWidth);
    }

    return top;
  }

  static void scrollToPage({
    required int pageIndex,
    required List<EditorPage> pages,
    required double screenWidth,
    required TransformationController transformationController,
  }) {
    final topOfPage = -CanvasGestureDetector.getTopOfPage(
      pageIndex: pageIndex,
      pages: pages,
      screenWidth: screenWidth,
    );
    transformationController.value = Matrix4.translationValues(0, topOfPage, 0);
  }

  static int getPageIndex({
    required double scrollY,
    required List<EditorPage> pages,
    required double screenWidth,
  }) {
    if (scrollY <= 0) return 0;

    double top = 0;

    for (int i = 0; i < pages.length; i++) {
      final pageSize = pages[i].size;

      top += Editor.gapBetweenPages + _fittedPageHeight(pageSize, screenWidth);

      if (top > scrollY) return i;
    }

    return pages.length - 1;
  }
}

double _fittedPageHeight(Size page, double width) =>
    page.height * (min(page.width, width) / page.width);

class CanvasGestureDetectorState extends State<CanvasGestureDetector> {
  var containerBounds = const BoxConstraints();

  static const _pageTurnThreshold = 52.0;
  final _pageIndicatorFocus = FocusNode(debugLabel: 'Canvas page number');
  final _pullDistance = ValueNotifier(0.0);
  final _motionPrefs = Listenable.merge([
    stows.editorFlipPageNumber,
    stows.editorSinglePageScroll,
    stows.editorFreePaper,
    stows.editorPullToAddPage,
  ]);
  List<double> _pageOffsets = const [0];
  int get _pageCount => _pageOffsets.length - 1;
  double get _documentHeight =>
      _pageOffsets.last + Editor.gapBetweenPages;
  bool _singlePageScroll = stows.editorSinglePageScroll.value;
  bool _freePaper = stows.editorFreePaper.value;
  bool get _pullEnabled =>
      widget.onPullAddPage != null && stows.editorPullToAddPage.value;
  bool get _customPan => _singlePageScroll || _freePaper || _pullEnabled;
  double _edgeTravel = 0;
  double _scrubStartY = 0;
  double _scrubStartProgress = 0;
  bool _scrubbing = false;

  /// The active page, or null until the canvas has been laid out.
  int? get visiblePageIndex => _pageCount == 0
      ? null
      : _visiblePageAt(widget._transformationController.value);

  int _pageAt(double sceneY) {
    var low = 0;
    var high = _pageCount - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (_pageOffsets[middle] <= sceneY) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  int _singlePageAt(Matrix4 matrix) =>
      _pageAt(-matrix.entry(1, 3) / matrix.approxScale + .001);

  int _visiblePageAt(Matrix4 matrix) {
    final height = containerBounds.maxHeight;
    if (_singlePageScroll) return _singlePageAt(matrix);
    final scale = matrix.approxScale;
    final scroll = -matrix.entry(1, 3);
    if (scroll <= 0) return 0;
    if (scroll >= _documentHeight * scale - height - .01) return _pageCount - 1;
    return _pageAt((scroll + height / 2) / scale);
  }

  ({double min, double max}) _singlePagePanLimits(
    int pageIndex,
    double scale,
    double height,
  ) {
    final top = _pageOffsets[pageIndex] * scale;
    final bottom = (_pageOffsets[pageIndex + 1] - Editor.gapBetweenPages) * scale;
    return (min: min(-top, height - bottom), max: -top);
  }

  Rect _panBounds(Matrix4 before, double scale, Size viewport) {
    final pageIndex = _singlePageScroll
        ? _singlePageAt(before)
        : _visiblePageAt(before);
    return _panBoundsForPage(pageIndex, scale, viewport);
  }

  Rect _panBoundsForPage(int pageIndex, double scale, Size viewport) {
    final width = viewport.width;
    final center = width * (1 - scale) / 2;
    final pageWidth = pageIndex < widget.pages.length
        ? min(widget.pages[pageIndex].size.width, widget.pageFitWidth ?? width) * scale
        : width * scale;
    final double left, right;
    if (_freePaper) {
      final visible = min(72.0, min(width, pageWidth) / 2);
      final range = (width + pageWidth) / 2 - visible;
      left = center - range;
      right = center + range;
    } else {
      final range = widget.pageFitWidth != null && widget.pageFitWidth! > width
          ? max(0.0, pageWidth - width) / 2
          : max(0.0, width * (scale - 1)) / 2;
      left = center - range;
      right = center + range;
    }
    final vertical = _singlePageScroll
        ? _singlePagePanLimits(pageIndex, scale, viewport.height)
        : (min: min(0.0, viewport.height - _documentHeight * scale), max: 0.0);
    return Rect.fromLTRB(left, vertical.min, right, vertical.max);
  }

  Matrix4 _withTranslation(Matrix4 matrix, double x, double y) {
    final dx = x - matrix.entry(0, 3);
    final dy = y - matrix.entry(1, 3);
    if (dx == 0 && dy == 0) return matrix;
    return matrix.clone()..leftTranslateByDouble(dx, dy, 0, 1);
  }

  Matrix4 _withinBounds(Matrix4 matrix, Rect bounds) => _withTranslation(
    matrix,
    clampDouble(matrix.entry(0, 3), bounds.left, bounds.right),
    clampDouble(matrix.entry(1, 3), bounds.top, bounds.bottom),
  );

  void _onMotionPrefsChanged() {
    final single = stows.editorSinglePageScroll.value;
    final free = stows.editorFreePaper.value;
    final modeChanged = single != _singlePageScroll || free != _freePaper;
    final pageIndex = visiblePageIndex;
    setState(() {
      _singlePageScroll = single;
      _freePaper = free;
    });
    _finishVerticalPan(false, false);
    if (modeChanged && pageIndex != null) {
      final controller = widget._transformationController;
      final matrix = controller.value;
      final bounds = _panBoundsForPage(
        pageIndex,
        matrix.approxScale,
        containerBounds.biggest,
      );
      controller.value = _withinBounds(matrix, bounds);
    }
  }

  void jumpToPage(int pageIndex, {bool fromBottom = false}) {
    if (pageIndex < 0 || pageIndex >= _pageCount) return;
    _finishVerticalPan(false, false);
    final controller = widget._transformationController;
    final matrix = controller.value;
    final scale = matrix.approxScale;
    final height = containerBounds.maxHeight;
    final double y;
    if (_singlePageScroll) {
      final limits = _singlePagePanLimits(pageIndex, scale, height);
      y = fromBottom ? limits.min : limits.max;
    } else {
      y = clampDouble(
        -_pageOffsets[pageIndex] * scale,
        min(0.0, height - _documentHeight * scale),
        0,
      );
    }
    controller.value = _withTranslation(matrix, matrix.entry(0, 3), y);
  }

  double get _pullThreshold => min(115.0, containerBounds.maxHeight * .30);

  bool get _atAppendEdge {
    final index = visiblePageIndex;
    if (index == null || index != _pageCount - 1) return false;
    final matrix = widget._transformationController.value;
    final bottom = _panBoundsForPage(
      index,
      matrix.approxScale,
      containerBounds.biggest,
    ).top;
    return matrix.entry(1, 3) <= bottom + .001;
  }

  void _updateVerticalPan(double overscroll) {
    if (_scrubbing) return;
    if (overscroll.abs() < .001) {
      _edgeTravel = 0;
    } else if (overscroll.sign == _edgeTravel.sign) {
      _edgeTravel += overscroll;
    } else {
      _edgeTravel = overscroll;
    }
    if (_pullEnabled &&
        _edgeTravel < 0 &&
        (!_singlePageScroll || visiblePageIndex == _pageCount - 1)) {
      _pullDistance.value = min(
        _edgeTravel.abs() * .72,
        min(290.0, containerBounds.maxHeight * .35),
      );
    } else {
      _pullDistance.value = 0;
    }
  }

  bool _finishVerticalPan(bool commit, bool wheel) {
    final distance = _edgeTravel;
    final pullDistance = _pullDistance.value;
    _edgeTravel = 0;
    _pullDistance.value = 0;
    if (!commit || _scrubbing) return distance != 0;
    if (_pullEnabled &&
        pullDistance > 0 &&
        pullDistance >= _pullThreshold &&
        _atAppendEdge) {
      widget.onPullAddPage?.call();
      return true;
    }
    if (_singlePageScroll &&
        distance.abs() >= (wheel ? 1 : _pageTurnThreshold)) {
      final current = visiblePageIndex;
      if (current != null) {
        final next = distance < 0 ? current + 1 : current - 1;
        if (next >= 0 && next < _pageCount) {
          jumpToPage(next, fromBottom: distance > 0);
          return true;
        }
      }
    }
    return distance != 0;
  }

  /// If zooming is locked, this is the zoom level.
  /// Otherwise, this is null.
  late double? zoomLockedValue = stows.lastZoomLock.value
      ? widget._transformationController.value.approxScale
      : null;

  /// Whether single-finger panning is locked.
  /// Two-finger panning is always enabled.
  late bool singleFingerPanLock = stows.lastSingleFingerPanLock.value;

  /// Whether panning is locked to being horizontal or vertical.
  /// Otherwise, panning can be done in any (i.e. diagonal) direction.
  late bool axisAlignedPanLock = stows.lastAxisAlignedPanLock.value;

  void zoomIn() => _zoomBy(.1);
  void zoomOut() => _zoomBy(-.1);

  void _zoomBy(double delta) {
    final controller = widget._transformationController;
    final before = controller.value;
    final matrix = setZoom(
      scaleDelta: delta,
      transformation: before,
      containerBounds: containerBounds,
    );
    if (matrix == null) return;
    if (_customPan && _pageCount > 0) {
      final bounds = _panBounds(
        before,
        matrix.approxScale,
        containerBounds.biggest,
      );
      controller.value = _withinBounds(matrix, bounds);
    } else {
      controller.value = matrix;
    }
  }

  @visibleForTesting
  static Matrix4? setZoom({
    required double scaleDelta,
    required Matrix4 transformation,
    required BoxConstraints containerBounds,
  }) {
    final oldScale = transformation.approxScale;
    final newScale = oldScale + scaleDelta;

    if (newScale < CanvasGestureDetector.kMinScale) return null;
    if (newScale > CanvasGestureDetector.kMaxScale) return null;

    final center = Vector3(
      containerBounds.maxWidth / 2,
      containerBounds.maxHeight / 2,
      0,
    );
    final translation =
        (transformation.getTranslation() - center) * (newScale / oldScale) +
        center;

    return Matrix4.translation(translation)
      ..scaleByDouble(newScale, newScale, newScale, 1);
  }

  final Map<AxisDirection, Timer> _arrowKeyPanTimers = {};
  void arrowKeyPan(AxisDirection direction, bool pressed) {
    _arrowKeyPanTimers.remove(direction)?.cancel();
    if (!pressed) return;

    // arrow keys are used to navigate around text
    if (widget.isTextEditing() || _pageIndicatorFocus.hasFocus) return;

    _arrowKeyPanNow(direction);

    // Wait for 200ms, then pan every 100ms
    const ms100 = Duration(milliseconds: 100);
    const ms200 = Duration(milliseconds: 200);
    _arrowKeyPanTimers[direction] = Timer(ms200, () {
      _arrowKeyPanTimers[direction] = Timer.periodic(ms100, (_) {
        _arrowKeyPanNow(direction);
      });
    });
  }

  void _arrowKeyPanNow(AxisDirection direction) {
    final transformation = widget._transformationController.value;
    const panAmount = 50.0;
    if (_customPan && _pageCount > 0) {
      final bounds = _panBounds(
        transformation,
        transformation.approxScale,
        containerBounds.biggest,
      );
      final x = transformation.entry(0, 3) +
          (switch (direction) {
            .left => panAmount,
            .right => -panAmount,
            _ => 0.0,
          });
      final y = transformation.entry(1, 3) +
          (switch (direction) {
            .up => panAmount,
            .down => -panAmount,
            _ => 0.0,
          });
      widget._transformationController.value = _withTranslation(
        transformation,
        clampDouble(x, bounds.left, bounds.right),
        clampDouble(y, bounds.top, bounds.bottom),
      );
      return;
    }

    transformation.leftTranslateByDouble(
      switch (direction) {
        .left => panAmount,
        .right => -panAmount,
        .up => 0.0,
        .down => 0.0,
      },
      switch (direction) {
        .left => 0.0,
        .right => 0.0,
        .up => panAmount,
        .down => -panAmount,
      },
      0,
      1,
    );
    widget._transformationController.notifyListenersPlease();
  }

  var _setupKeybindings = false;
  late Keybinding _ctrlPlus, _ctrlEquals, _ctrlMinus;
  late Keybinding _leftKey, _rightKey, _upKey, _downKey;
  void _assignKeybindings() {
    _ctrlPlus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.add),
    ], inclusive: true);
    _ctrlEquals = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.equal),
    ], inclusive: true);
    _ctrlMinus = Keybinding([
      KeyCode.ctrl,
      KeyCode.from(LogicalKeyboardKey.minus),
    ], inclusive: true);
    Keybinder.bind(_ctrlPlus, zoomIn);
    Keybinder.bind(_ctrlEquals, zoomIn);
    Keybinder.bind(_ctrlMinus, zoomOut);

    _leftKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowLeft),
    ], inclusive: true);
    _rightKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowRight),
    ], inclusive: true);
    _upKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowUp),
    ], inclusive: true);
    _downKey = Keybinding([
      KeyCode.from(LogicalKeyboardKey.arrowDown),
    ], inclusive: true);
    Keybinder.bind(_leftKey, (bool pressed) => arrowKeyPan(.left, pressed));
    Keybinder.bind(_rightKey, (bool pressed) => arrowKeyPan(.right, pressed));
    Keybinder.bind(_upKey, (bool pressed) => arrowKeyPan(.up, pressed));
    Keybinder.bind(_downKey, (bool pressed) => arrowKeyPan(.down, pressed));

    _setupKeybindings = true;
  }

  void _removeKeybindings() {
    if (!_setupKeybindings) return;
    _setupKeybindings = false;

    Keybinder.remove(_ctrlPlus);
    Keybinder.remove(_ctrlEquals);
    Keybinder.remove(_ctrlMinus);

    Keybinder.remove(_leftKey);
    Keybinder.remove(_rightKey);
    Keybinder.remove(_upKey);
    Keybinder.remove(_downKey);
    _arrowKeyPanTimers.forEach((_, timer) => timer.cancel());
  }

  @override
  void initState() {
    setInitialTransform();
    widget._transformationController.addListener(onTransformChanged);
    _motionPrefs.addListener(_onMotionPrefsChanged);
    if (widget.keyboardEnabled) _assignKeybindings();
    super.initState();
  }

  /// When the widget is created, we still have an empty coreInfo.
  /// Wait for note to be loaded before setting the initial transform.
  @override
  void didUpdateWidget(CanvasGestureDetector oldWidget) {
    if (oldWidget.keyboardEnabled != widget.keyboardEnabled) {
      if (widget.keyboardEnabled) {
        _assignKeybindings();
      } else {
        _removeKeybindings();
        _arrowKeyPanTimers.clear();
      }
    }
    if (oldWidget.initialPageIndex != widget.initialPageIndex ||
        oldWidget.filePath != widget.filePath) {
      _finishVerticalPan(false, false);
      setInitialTransform();
    }
    super.didUpdateWidget(oldWidget);
  }

  /// Sets the initial transform so that we're scrolled to the correct page.
  /// Has no effect if note hasn't yet loaded or if the user has already scrolled.
  void setInitialTransform() {
    // wait for note to be loaded
    if (widget.filePath.isEmpty) return;

    // don't override user's scroll
    if (!widget._transformationController.value.isIdentity()) return;

    final transformCacheItem = CanvasTransformCache.get(widget.filePath);

    if (transformCacheItem != null) {
      // if we're opening the same note, restore the last transform
      widget._transformationController.value = transformCacheItem.transform;
      if (zoomLockedValue != null) {
        zoomLockedValue = transformCacheItem.transform.approxScale;
      }
    } else if (widget.initialPageIndex != null) {
      // if we're opening a different note, scroll to the last recorded page
      CanvasGestureDetector.scrollToPage(
        pageIndex: widget.initialPageIndex!,
        pages: widget.pages,
        screenWidth: MediaQuery.sizeOf(context).width,
        transformationController: widget._transformationController,
      );
    }
  }

  Timer? _snapZoomTimer;

  /// Corrects the transform if it's out of bounds.
  /// If the scale is less than 1, centers the pages horizontally.
  /// Otherwise, prevents the user from scrolling past the edges.
  void onTransformChanged() {
    final scale = widget._transformationController.value.approxScale;
    final translation = widget._transformationController.value.getTranslation();

    double adjustmentX = 0;
    double adjustmentY = 0;

    // snap to 1.0x zoom
    _snapZoomTimer?.cancel();
    final diffFrom1 = (scale - 1).abs();
    // allow 0.001 leeway for floating point error
    if (diffFrom1 < 0.05 && diffFrom1 > 0.001)
      _snapZoomTimer = Timer(const Duration(milliseconds: 200), resetZoom);

    if (!_freePaper && containerBounds.hasBoundedWidth) {
      if (widget.pageFitWidth case final fitWidth? when fitWidth > containerBounds.maxWidth && _pageCount > 0) {
        final bounds = _panBoundsForPage(_visiblePageAt(widget._transformationController.value),
            scale, containerBounds.biggest);
        adjustmentX = clampDouble(translation.x, bounds.left, bounds.right) - translation.x;
      } else if (scale < 1) {
        final center = containerBounds.maxWidth * (1 - scale) / 2;
        adjustmentX = center - translation.x;
      } else {
        final minX = containerBounds.maxWidth * (1 - scale);
        adjustmentX = clampDouble(translation.x, minX, 0) - translation.x;
      }
    }
    if (!_customPan && scale >= 1 && translation.y > 0) {
      adjustmentY = -translation.y;
    }

    if (adjustmentX.abs() > 0.1 || adjustmentY.abs() > 0.1) {
      widget._transformationController.value.leftTranslateByDouble(
        adjustmentX,
        adjustmentY,
        0,
        1,
      );
    }
  }

  /// Resets the zoom level to 1.0x.
  void resetZoom() {
    final scale = widget._transformationController.value.approxScale;
    if (scale != 1) _zoomBy(1 - scale);
  }

  /// Toggles between actual size and the current page fitted to the viewport.
  void toggleFitWidth() {
    final index = visiblePageIndex;
    if (index == null || zoomLockedValue != null) return;
    final viewport = containerBounds.biggest;
    final width = widget.pages[index].size.width;
    final controller = widget._transformationController;
    final before = controller.value;
    final previousScale = before.approxScale;
    final baseWidth = min(width, widget.pageFitWidth ?? viewport.width);
    final fittedScale = (viewport.width / baseWidth).clamp(
        CanvasGestureDetector.kMinScale, CanvasGestureDetector.kMaxScale);
    final scale = (previousScale - fittedScale).abs() < .01 ? 1.0 : fittedScale;
    if ((previousScale - scale).abs() < .001) return;
    final y = before.entry(1, 3) * scale / previousScale;
    final x = viewport.width * (1 - scale) / 2;
    final after = Matrix4.translationValues(x, y, 0)
      ..scaleByDouble(scale, scale, scale, 1);
    controller.value = _withinBounds(after, _panBoundsForPage(index, scale, viewport));
  }

  void _listenerPointerEvent(PointerEvent event) {
    final isStylus =
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus;
    if (isStylus && event is PointerDownEvent) {
      _detectStylusButton(event);
    }

    final double? pressure;
    if (isStylus) {
      if (event.pressureMin != event.pressureMax) {
        pressure = _inverseLerp(
          event.pressure,
          min: event.pressureMin,
          max: event.pressureMax,
        );
      } else {
        // Detected as stylus, but no pressure values
        pressure = null;
      }
    } else {
      pressure = null;
    }
    widget.updatePointerData(event.kind, pressure);

    if (isStylus &&
        stows.autoDisableFingerDrawingWhenStylusDetected.value &&
        // Don't change if the user has a fixed value for finger drawing
        !stows.hideFingerDrawingToggle.value) {
      stows.editorFingerDrawing.value = false;
    }
  }

  var stylusButtonWasPressed = false;

  void _listenerPointerHoverEvent(PointerEvent event) {
    if (event.kind != .stylus && event.kind != .invertedStylus) return;

    // Apparently flutter synthesizes a hover event on pointer down,
    // so these are used to detect when hovering ends
    if (event.synthesized) {
      widget.onHoveringEnd();
    } else {
      widget.onHovering();
    }

    _detectStylusButton(event);
  }

  void _detectStylusButton(PointerEvent event) {
    final pressed =
        event.buttons == kSecondaryButton || event.kind == .invertedStylus;
    if (stylusButtonWasPressed != pressed) {
      stylusButtonWasPressed = pressed;
      widget.onStylusButtonChanged(pressed);
    }
  }

  void _listenerPointerUpEvent(PointerEvent event) {
    widget.updatePointerData(event.kind, null);
    if (stylusButtonWasPressed) {
      stylusButtonWasPressed = false;
      widget.onStylusButtonChanged(false);
    }
  }

  double get _scrubTrackTop => containerBounds.maxHeight * .0965;
  double get _scrubTrackHeight =>
      max(1.0, containerBounds.maxHeight * (1 - .0965 - .0775) - 32);

  double _pageProgress(Matrix4 matrix, int pageIndex) {
    if (_singlePageScroll) {
      return _pageCount > 1 ? pageIndex / (_pageCount - 1) : 0;
    }
    final maxScroll =
        _documentHeight * matrix.approxScale - containerBounds.maxHeight;
    return maxScroll > 0 ? clampDouble(-matrix.entry(1, 3) / maxScroll, 0, 1) : 0;
  }

  void _startScrub(DragStartDetails details) {
    final index = visiblePageIndex;
    if (index == null) return;
    _pageIndicatorFocus.requestFocus();
    _finishVerticalPan(false, false);
    _scrubStartY = details.globalPosition.dy;
    _scrubStartProgress = _pageProgress(
      widget._transformationController.value,
      index,
    );
    setState(() => _scrubbing = true);
  }

  void _updateScrub(DragUpdateDetails details) {
    if (!_scrubbing || _pageCount == 0) return;
    final progress = clampDouble(
      _scrubStartProgress +
          (details.globalPosition.dy - _scrubStartY) / _scrubTrackHeight,
      0,
      1,
    );
    if (_singlePageScroll) {
      final target = (progress * (_pageCount - 1)).round();
      if (target != visiblePageIndex) jumpToPage(target);
    } else {
      final controller = widget._transformationController;
      final matrix = controller.value;
      final scroll = max(
        0.0,
        _documentHeight * matrix.approxScale - containerBounds.maxHeight,
      );
      controller.value = _withTranslation(
        matrix,
        matrix.entry(0, 3),
        -scroll * progress,
      );
    }
  }

  void _stopScrub() {
    if (_scrubbing) setState(() => _scrubbing = false);
  }

  KeyEventResult _onPageIndicatorKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return .ignored;
    final index = visiblePageIndex;
    if (index == null) return .ignored;
    final target = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowLeft => index - 1,
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.arrowRight => index + 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => _pageCount - 1,
      _ => null,
    };
    if (target != null) {
      jumpToPage(min(max(target, 0), _pageCount - 1));
      return .handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _scrubbing) {
      _stopScrub();
      return .handled;
    }
    return .ignored;
  }

  String _motionLabel(BuildContext context, String en, String zh, String zhHant) {
    final locale = Localizations.localeOf(context);
    if (locale.languageCode != 'zh') return en;
    return locale.scriptCode == 'Hant' ||
            const {'HK', 'MO', 'TW'}.contains(locale.countryCode)
        ? zhHant
        : zh;
  }

  Widget _buildPageIndicator() {
    return AnimatedBuilder(
      animation: widget._transformationController,
      builder: (context, _) {
        final matrix = widget._transformationController.value;
        final index = _visiblePageAt(matrix);
        final flipped = stows.editorFlipPageNumber.value;
        final previous = index > 0 ? () => jumpToPage(index - 1) : null;
        final next = index < _pageCount - 1 ? () => jumpToPage(index + 1) : null;
        return Positioned(
          left: 0,
          right: 0,
          top: (_scrubTrackTop + _pageProgress(matrix, index) * _scrubTrackHeight)
              .clamp(0.0, max(0.0, containerBounds.maxHeight - 28)),
          child: AnimatedAlign(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: flipped ? Alignment.centerLeft : Alignment.centerRight,
            child: Focus(
              focusNode: _pageIndicatorFocus,
              onKeyEvent: _onPageIndicatorKey,
              child: Semantics(
                slider: true,
                label: _motionLabel(
                  context,
                  'Drag the page number to navigate',
                  '拖动页码快速浏览',
                  '拖曳頁碼快速瀏覽',
                ),
                value: '${index + 1} / $_pageCount',
                decreasedValue: previous == null ? null : '$index / $_pageCount',
                increasedValue: next == null ? null : '${index + 2} / $_pageCount',
                onDecrease: previous,
                onIncrease: next,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeUpDown,
                  child: GestureDetector(
                    behavior: .opaque,
                    dragStartBehavior: .down,
                    onTap: _pageIndicatorFocus.requestFocus,
                    onVerticalDragStart: _startScrub,
                    onVerticalDragUpdate: _updateScrub,
                    onVerticalDragEnd: (_) => _stopScrub(),
                    onVerticalDragCancel: _stopScrub,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 46,
                        minHeight: 26,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        color: _scrubbing
                            ? const Color(0xb3151515)
                            : const Color(0x80151515),
                        borderRadius: BorderRadius.horizontal(
                          left: flipped ? Radius.zero : const Radius.circular(7),
                          right: flipped ? const Radius.circular(7) : Radius.zero,
                        ),
                      ),
                      child: ExcludeSemantics(
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPullHint() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 24,
      child: IgnorePointer(
        child: ValueListenableBuilder(
          valueListenable: _pullDistance,
          builder: (context, distance, _) {
            if (distance <= 8) return const SizedBox.shrink();
            final ready = distance >= _pullThreshold;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: .circle,
                    color: ready ? Colors.white : const Color(0xffdddddd),
                  ),
                  child: const Icon(
                    Icons.note_add_outlined,
                    color: Color(0xff242424),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  ready
                      ? _motionLabel(
                          context,
                          'Release to add a page',
                          '松开添加页面',
                          '放開新增頁面',
                        )
                      : _motionLabel(
                          context,
                          'Pull up to add a page',
                          '上滑添加页面',
                          '上滑新增頁面',
                        ),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        containerBounds = bounds;
        final fitWidth = widget.pageFitWidth ?? bounds.maxWidth;
        final offsets = <double>[0];
        for (final page in widget.pages) {
          offsets.add(
            offsets.last +
                _fittedPageHeight(page.size, fitWidth) +
                Editor.gapBetweenPages,
          );
        }
        _pageOffsets = offsets;
        final pullEnabled = _pullEnabled;
        final reportPan = _pageCount > 0 && (_singlePageScroll || pullEnabled);
        final controller = widget._transformationController;

        return Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              onPointerDown: _listenerPointerEvent,
              onPointerMove: _listenerPointerEvent,
              onPointerUp: _listenerPointerUpEvent,
              onPointerCancel: (event) {
                widget.onDrawCancel?.call();
                _listenerPointerUpEvent(event);
              },
              onPointerHover: _listenerPointerHoverEvent,
              child: InteractiveCanvasViewer.builder(
                minScale: zoomLockedValue ?? CanvasGestureDetector.kMinScale,
                maxScale: zoomLockedValue ?? CanvasGestureDetector.kMaxScale,
                panEnabled: !singleFingerPanLock,
                panAxis: axisAlignedPanLock ? .aligned : .free,
                panBounds: _pageCount > 0 && (_customPan || fitWidth > bounds.maxWidth)
                    ? _panBounds : null,
                onVerticalPanUpdate: reportPan ? _updateVerticalPan : null,
                onVerticalPanEnd: reportPan ? _finishVerticalPan : null,

                // Smoother scrolling fling gesture than the default.
                interactionEndFrictionCoefficient: 0.1,
                // Horizontal space is needed to zoom out past the page width.
                boundaryMargin: .symmetric(horizontal: bounds.maxWidth * 2),
                transformationController: controller,

                isDrawGesture: widget.isDrawGesture,
                onInteractionEnd: widget.onInteractionEnd,
                onDrawStart: widget.onDrawStart,
                onDrawUpdate: widget.onDrawUpdate,
                onDrawEnd: widget.onDrawEnd,

                builder: (context, viewport) {
                  final matrix = controller.value;
                  final pages = _PagesBuilder(
                    pages: widget.pages,
                    pageBuilder: widget.pageBuilder,
                    placeholderPageBuilder: widget.placeholderPageBuilder,
                    boundingBox: _axisAlignedBoundingBox(viewport),
                    containerWidth: bounds.maxWidth,
                    fitWidth: fitWidth,
                    pageOffsets: offsets,
                    singlePageIndex: _singlePageScroll && _pageCount > 0
                        ? _singlePageAt(matrix)
                        : null,
                  );
                  if (!pullEnabled) return pages;
                  return ValueListenableBuilder(
                    valueListenable: _pullDistance,
                    child: pages,
                    builder: (context, distance, child) => Transform.translate(
                      offset: Offset(0, -distance / matrix.approxScale),
                      child: child,
                    ),
                  );
                },
              ),
            ),
            CanvasHud(
              transformationController: controller,
              zoomLock: zoomLockedValue != null,
              setZoomLock: (bool zoomLock) => setState(() {
                zoomLockedValue = zoomLock ? controller.value.approxScale : null;
                stows.lastZoomLock.value = zoomLock;
              }),
              resetZoom: zoomLockedValue != null ? null : resetZoom,
              singleFingerPanLock: singleFingerPanLock,
              setSingleFingerPanLock: (bool singleFingerPanLock) => setState(() {
                _finishVerticalPan(false, false);
                this.singleFingerPanLock = singleFingerPanLock;
                stows.lastSingleFingerPanLock.value = singleFingerPanLock;
              }),
              axisAlignedPanLock: axisAlignedPanLock,
              setAxisAlignedPanLock: (bool axisAlignedPanLock) => setState(() {
                this.axisAlignedPanLock = axisAlignedPanLock;
                stows.lastAxisAlignedPanLock.value = axisAlignedPanLock;
              }),
            ),
            if (_pageCount > 0) _buildPageIndicator(),
            if (pullEnabled) _buildPullHint(),
          ],
        );
      },
    );
  }

  @override
  void dispose() {
    _motionPrefs.removeListener(_onMotionPrefsChanged);
    _snapZoomTimer?.cancel();
    for (final timer in _arrowKeyPanTimers.values) {
      timer.cancel();
    }
    _arrowKeyPanTimers.clear();
    _pullDistance.dispose();
    _pageIndicatorFocus.dispose();
    CanvasTransformCache.add(
      widget.filePath,
      widget._transformationController.value,
    );
    widget._transformationController.removeListener(onTransformChanged);
    widget._transformationController.dispose();
    _removeKeybindings();
    super.dispose();
  }

  /// Returns the axis aligned bounding box for the given Quad,
  /// which might not be axis aligned.
  /// From https://api.flutter.dev/flutter/widgets/InteractiveViewer/builder.html
  static Rect _axisAlignedBoundingBox(Quad quad) {
    final List<Vector3> points = [
      quad.point0,
      quad.point1,
      quad.point2,
      quad.point3,
    ];

    final left = points.map((point) => point.x).reduce(min);
    final right = points.map((point) => point.x).reduce(max);
    final top = points.map((point) => point.y).reduce(min);
    final bottom = points.map((point) => point.y).reduce(max);

    return .fromLTRB(left, top, right, bottom);
  }
}

class _PagesBuilder extends StatelessWidget {
  const new({
    required this.pages,
    required this.pageBuilder,
    required this.placeholderPageBuilder,
    required this.boundingBox,
    required this.containerWidth,
    required this.fitWidth,
    required this.pageOffsets,
    required this.singlePageIndex,
  });

  final List<EditorPage> pages;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Widget Function(BuildContext context, int pageIndex)
  placeholderPageBuilder;
  final Rect boundingBox;
  final double containerWidth;
  final double fitWidth;
  final List<double> pageOffsets;
  final int? singlePageIndex;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];

    var hiddenHeight = 0.0;
    for (int pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final page = pages[pageIndex];
      final topOfPage = pageOffsets[pageIndex];
      final bottomOfPage = pageOffsets[pageIndex + 1] - Editor.gapBetweenPages;
      if (singlePageIndex != null && singlePageIndex != pageIndex) {
        page.isRendered = false;
        hiddenHeight += pageOffsets[pageIndex + 1] - pageOffsets[pageIndex];
        continue;
      }
      if (hiddenHeight > 0) {
        children.add(SizedBox(height: hiddenHeight));
        hiddenHeight = 0;
      }
      final isFocused = page.quill.focusNode.hasFocus;
      final isInViewport =
          boundingBox.bottom >= topOfPage && boundingBox.top <= bottomOfPage;
      final shouldRender = isFocused || isInViewport;

      page.isRendered = shouldRender;
      children.add(
        SizedBox(
          height: bottomOfPage - topOfPage,
          width: containerWidth,
          child: OverflowBox(
            minWidth: 0,
            maxWidth: fitWidth,
            child: shouldRender
                ? pageBuilder(context, pageIndex)
                : placeholderPageBuilder(context, pageIndex),
          ),
        ),
      );

      children.add(const SizedBox.square(dimension: Editor.gapBetweenPages));
    }
    if (hiddenHeight > 0) {
      children.add(SizedBox(height: hiddenHeight));
    }

    children.add(const SizedBox.square(dimension: Editor.gapBetweenPages));
    return SizedBox(
      width: containerWidth,
      child: Column(children: children),
    );
  }
}

@visibleForTesting
class CanvasTransformCache {
  static const _maxCacheSize = 5;
  static final _cache = LinkedList<CanvasTransformCacheItem>();

  new _();

  static void add(String filePath, Matrix4 transform) {
    for (final entry in _cache) {
      if (entry.filePath != filePath) continue;
      entry.unlink();
      break;
    }
    _cache.add(CanvasTransformCacheItem(filePath, transform));

    if (_cache.length > _maxCacheSize) {
      _cache.first.unlink();
    }
  }

  static CanvasTransformCacheItem? get(String filePath) {
    try {
      return _cache.firstWhere((item) => item.filePath == filePath);
    } on StateError {
      return null;
    }
  }

  @visibleForTesting
  static void clear() {
    _cache.clear();
  }
}

@visibleForTesting
base class CanvasTransformCacheItem
    extends LinkedListEntry<CanvasTransformCacheItem> {
  final String filePath;
  final Matrix4 transform;

  new(this.filePath, this.transform);
}

double _inverseLerp(num value, {required num min, required num max}) {
  assert(max >= min, 'Max ($max) must be >= min ($min)');
  assert(
    value >= min && value <= max,
    'Value ($value) must be between $min and $max',
  );
  return (value - min) / (max - min);
}
