import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// An overlay for a horizontal pen palette. Give it the editor's available
/// work area; only the palette and its grip participate in hit testing.
class EditorPenDock extends StatefulWidget {
  const EditorPenDock({
    super.key,
    required this.child,
    required this.compactChild,
    required this.onDockChanged,
    required this.initialDock,
  });

  final Widget child;

  /// The pen preview in the floating grip. The grip owns tap and drag gestures.
  final Widget compactChild;

  /// Reports a newly selected edge. Floating retains the last docked edge.
  final ValueChanged<AxisDirection> onDockChanged;
  final AxisDirection initialDock;

  @override
  State<EditorPenDock> createState() => _EditorPenDockState();
}

class _EditorPenDockState extends State<EditorPenDock>
    with SingleTickerProviderStateMixin {
  static const _handleLength = 110.0;
  static const _handleThickness = 30.0;
  static const _compactSize = 68.0;

  final _stageKey = GlobalKey();
  final _paletteKey = GlobalKey();
  final _handleFocus = FocusNode(debugLabel: 'Pen dock grip');
  late final _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _motion = _settle.drive(
    CurveTween(curve: const Cubic(.2, .72, .2, 1)),
  );
  late AxisDirection _dock = widget.initialDock;
  Offset? _floatingAnchor;
  Offset? _dragCenter;
  Offset? _settleFrom;

  bool get _isCompact => _dragCenter != null || _floatingAnchor != null;
  bool get _isSide => _dock == AxisDirection.left || _dock == AxisDirection.right;

  RenderBox? get _stage => _stageKey.currentContext?.findRenderObject() as RenderBox?;

  @override
  void didUpdateWidget(covariant EditorPenDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialDock != oldWidget.initialDock && widget.initialDock != _dock) {
      _settleTo(widget.initialDock, notify: false);
    }
  }

  @override
  void dispose() {
    _settle.dispose();
    _handleFocus.dispose();
    super.dispose();
  }

  Offset? _renderedCenter() {
    final stage = _stage;
    final palette = _paletteKey.currentContext?.findRenderObject() as RenderBox?;
    if (stage == null || palette == null || !stage.hasSize || !palette.hasSize) {
      return null;
    }
    return stage.globalToLocal(palette.localToGlobal(palette.size.center(Offset.zero)));
  }

  void _settleTo(AxisDirection edge, {Offset? floatingAnchor, bool notify = true}) {
    final changedEdge = edge != _dock;
    if (!changedEdge && _dragCenter == null && floatingAnchor == _floatingAnchor) {
      return;
    }
    final from = _renderedCenter();
    setState(() {
      _dock = edge;
      _dragCenter = null;
      _floatingAnchor = floatingAnchor;
      _settleFrom = from;
    });
    if (from == null || MediaQuery.disableAnimationsOf(context)) {
      _settle.value = 1;
    } else {
      _settle.forward(from: 0);
    }
    if (changedEdge && notify) widget.onDockChanged(edge);
  }

  void _startDrag(DragStartDetails details) {
    final stage = _stage;
    if (stage == null) return;
    _settle.value = 1;
    setState(() => _dragCenter = stage.globalToLocal(details.globalPosition));
  }

  void _updateDrag(DragUpdateDetails details) {
    final stage = _stage;
    if (_dragCenter == null || stage == null) return;
    setState(() => _dragCenter = stage.globalToLocal(details.globalPosition));
  }

  void _finishDrag(DragEndDetails details) {
    final stage = _stage;
    if (_dragCenter == null || stage == null) return;
    final size = stage.size;
    if (size.isEmpty) {
      _cancelDrag();
      return;
    }
    final point = stage.globalToLocal(details.globalPosition);
    var edge = AxisDirection.up;
    var distance = point.dy;
    void consider(AxisDirection candidate, double gap) {
      if (gap < distance) {
        edge = candidate;
        distance = gap;
      }
    }

    consider(AxisDirection.right, size.width - point.dx);
    consider(AxisDirection.down, size.height - point.dy);
    consider(AxisDirection.left, point.dx);
    final reach = (size.shortestSide * .115).clamp(50.0, 92.0);
    if (distance <= reach) {
      _settleTo(edge);
    } else {
      _settleTo(_dock, floatingAnchor: Offset(point.dx / size.width, point.dy / size.height));
    }
  }

  void _cancelDrag() {
    if (_dragCenter != null) _settleTo(_dock, floatingAnchor: _floatingAnchor);
  }

  void _redock() => _settleTo(_dock);

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_dragCenter != null) {
      if (key != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
      _cancelDrag();
      return KeyEventResult.handled;
    }
    final edge = switch (key) {
      LogicalKeyboardKey.arrowUp => AxisDirection.up,
      LogicalKeyboardKey.arrowRight => AxisDirection.right,
      LogicalKeyboardKey.arrowDown => AxisDirection.down,
      LogicalKeyboardKey.arrowLeft => AxisDirection.left,
      _ => null,
    };
    if (edge != null) {
      _settleTo(edge);
      return KeyEventResult.handled;
    }
    if (_isCompact &&
        (key == LogicalKeyboardKey.space ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _redock();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildGrip(BuildContext context) {
    final scheme = ColorScheme.of(context);
    final canRedock = _floatingAnchor != null && _dragCenter == null;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final gripAlignment = switch (_dock) {
      AxisDirection.up => Alignment.topCenter,
      AxisDirection.right => Alignment.centerRight,
      AxisDirection.down => Alignment.bottomCenter,
      AxisDirection.left => Alignment.centerLeft,
    };
    final tabRadius = switch (_dock) {
      AxisDirection.up => const BorderRadius.vertical(bottom: Radius.circular(5)),
      AxisDirection.right => const BorderRadius.horizontal(left: Radius.circular(5)),
      AxisDirection.down => const BorderRadius.vertical(top: Radius.circular(5)),
      AxisDirection.left => const BorderRadius.horizontal(right: Radius.circular(5)),
    };
    return Focus(
      focusNode: _handleFocus,
      onKeyEvent: _handleKey,
      child: Semantics(
        label: chinese ? '笔盒拖动手柄' : 'Pen dock grip',
        hint: canRedock
            ? (chinese ? '轻触返回停靠位置' : 'Tap to return to the last edge')
            : (chinese ? '拖动或使用方向键停靠' : 'Drag or use the arrow keys to dock'),
        button: canRedock,
        onTap: canRedock ? _redock : null,
        child: MouseRegion(
          cursor: _dragCenter == null ? SystemMouseCursors.grab : SystemMouseCursors.grabbing,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: canRedock ? _redock : null,
            onPanDown: (_) => _handleFocus.requestFocus(),
            onPanStart: _startDrag,
            onPanUpdate: _updateDrag,
            onPanEnd: _finishDrag,
            onPanCancel: _cancelDrag,
            child: ListenableBuilder(
              listenable: _handleFocus,
              builder: (context, _) {
                final focused = _handleFocus.hasFocus &&
                    FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
                if (_isCompact) {
                  return SizedBox.square(
                    dimension: _compactSize,
                    child: Material(
                      color: scheme.surfaceContainerHighest,
                      elevation: _dragCenter == null ? 4 : 8,
                      shape: RoundedRectangleBorder(
                        borderRadius: const BorderRadius.all(Radius.circular(12)),
                        side: focused ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Center(child: ExcludeSemantics(child: IgnorePointer(child: widget.compactChild))),
                    ),
                  );
                }
                return SizedBox(
                  width: _isSide ? _handleThickness : _handleLength,
                  height: _isSide ? _handleLength : _handleThickness,
                  child: Align(
                    alignment: gripAlignment,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: focused ? scheme.primary : scheme.onSurfaceVariant.withValues(alpha: .36),
                        borderRadius: tabRadius,
                      ),
                      child: SizedBox(
                        width: _isSide ? 14 : _handleLength,
                        height: _isSide ? _handleLength : 14,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: CustomSingleChildLayout(
      key: _stageKey,
      delegate: _PenDockLayout(
        dock: _dock,
        floatingAnchor: _floatingAnchor,
        dragCenter: _dragCenter,
        settleFrom: _settleFrom,
        motion: _motion,
      ),
      child: Flex(
        key: _paletteKey,
        mainAxisSize: MainAxisSize.min,
        direction: _isSide ? Axis.horizontal : Axis.vertical,
        textDirection: _dock == AxisDirection.right ? TextDirection.rtl : TextDirection.ltr,
        verticalDirection: _dock == AxisDirection.down ? VerticalDirection.up : VerticalDirection.down,
        children: [
          Flexible(
            child: Offstage(
              offstage: _isCompact,
              child: ExcludeFocus(
                excluding: _isCompact,
                child: FadeTransition(
                  opacity: _motion,
                  child: RotatedBox(quarterTurns: _isSide ? 1 : 0, child: widget.child),
                ),
              ),
            ),
          ),
          _buildGrip(context),
        ],
      ),
    ),
  );
}

class _PenDockLayout extends SingleChildLayoutDelegate {
  _PenDockLayout({
    required this.dock,
    required this.floatingAnchor,
    required this.dragCenter,
    required this.settleFrom,
    required this.motion,
  }) : super(relayout: motion);

  final AxisDirection dock;
  final Offset? floatingAnchor;
  final Offset? dragCenter;
  final Offset? settleFrom;
  final Animation<double> motion;

  double _inset(Size size) => math.min(12, size.shortestSide * .1);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final padding = _inset(size) * 2;
    return BoxConstraints.loose(Size(size.width - padding, size.height - padding));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final half = childSize.center(Offset.zero);
    final inset = _inset(size);
    final left = inset + half.dx;
    final top = inset + half.dy;
    // Allow for rounding when the child fills the available space exactly.
    final right = math.max(left, size.width - left);
    final bottom = math.max(top, size.height - top);
    final anchor = floatingAnchor;
    final point = dragCenter ??
        (anchor == null
            ? switch (dock) {
                AxisDirection.up => Offset(size.width / 2, top),
                AxisDirection.right => Offset(right, size.height / 2),
                AxisDirection.down => Offset(size.width / 2, bottom),
                AxisDirection.left => Offset(left, size.height / 2),
              }
            : Offset(anchor.dx * size.width, anchor.dy * size.height));
    final target = Offset(point.dx.clamp(left, right), point.dy.clamp(top, bottom));
    final start = settleFrom;
    final center = dragCenter == null && start != null && motion.value < 1
        ? Offset.lerp(start, target, motion.value)!
        : target;
    return center - half;
  }

  @override
  bool shouldRelayout(covariant _PenDockLayout oldDelegate) =>
      dock != oldDelegate.dock ||
      floatingAnchor != oldDelegate.floatingAnchor ||
      dragCenter != oldDelegate.dragCenter ||
      settleFrom != oldDelegate.settleFrom ||
      motion != oldDelegate.motion;
}
