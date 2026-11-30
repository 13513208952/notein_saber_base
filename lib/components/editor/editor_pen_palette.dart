import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/components/toolbar/color_bar.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/_tool.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:sbn/tool_id.dart';
import 'package:stow_plain/stow_plain.dart';

class EditorPenPalette extends StatefulWidget {
  const EditorPenPalette({
    super.key,
    required this.tool,
    required this.setTool,
    required this.setColor,
    required this.quillFocus,
    required this.canvasInteractions,
    required this.duplicateSelection,
    required this.deleteSelection,
  });

  final Tool tool;
  final ValueChanged<Tool> setTool;
  final ValueChanged<Color> setColor;
  final ValueListenable<QuillStruct?> quillFocus;
  final Listenable canvasInteractions;
  final VoidCallback duplicateSelection;
  final VoidCallback deleteSelection;

  @override
  State<EditorPenPalette> createState() => _EditorPenPaletteState();
}

class EditorPenPreview extends StatelessWidget {
  const new({super.key, required this.tool});

  final ToolId tool;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 36,
    height: 60,
    child: CustomPaint(painter: _ToolIllustration(tool, false)),
  );
}

const _surface = Color(0xff464646);
const _accent = Color(0xff4ea5ef);

class _EditorPenPaletteState extends State<EditorPenPalette> {
  static const _tools = [
    ToolId.fountainPen,
    ToolId.highlighter,
    ToolId.eraser,
    ToolId.select,
    ToolId.ballpointPen,
  ];
  static const _swatches = [
    Colors.black,
    Color(0xff313f8b),
    Color(0xffe72e39),
    Color(0xff8b5151),
    Color(0xff753ab4),
    Color(0xff149de6),
    Color(0xff21c9b0),
    Color(0xffffcc24),
    Color(0xffff880a),
    Colors.white,
  ];
  final _activeWidths = <ToolId, int>{};
  int? _editingWidth;
  bool _editingDepth = false;
  var _eraserMode = EraserMode.trajectory;
  var _eraserSize = 4.0;

  @override
  void initState() {
    super.initState();
    widget.canvasInteractions.addListener(_dismissDepth);
  }

  void _dismissDepth() {
    if (_editingDepth) setState(() => _editingDepth = false);
  }

  @override
  void dispose() {
    widget.canvasInteractions.removeListener(_dismissDepth);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant EditorPenPalette oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canvasInteractions != widget.canvasInteractions) {
      oldWidget.canvasInteractions.removeListener(_dismissDepth);
      widget.canvasInteractions.addListener(_dismissDepth);
    }
    if (widget.tool.toolId != oldWidget.tool.toolId) {
      _editingWidth = null;
      _editingDepth = false;
    }
  }

  String _toolName(BuildContext context, ToolId id) => switch (id) {
    .fountainPen => t.editor.pens.fountainPen,
    .highlighter => t.editor.pens.highlighter,
    .eraser => context.panelText('Eraser', '橡皮'),
    .select => context.panelText('Lasso', '框选笔'),
    .ballpointPen => t.editor.pens.ballpointPen,
    _ => throw ArgumentError.value(id),
  };

  void _activate(ToolId id) {
    if (widget.tool.toolId == id) return;
    widget.setTool(switch (id) {
      .fountainPen => Pen.fountainPen(),
      .highlighter => Highlighter.currentHighlighter,
      .eraser => Eraser(mode: _eraserMode, size: _eraserSize),
      .select => Select.currentSelect..unselect(),
      .ballpointPen => Pen.ballpointPen(),
      _ => throw ArgumentError.value(id),
    });
  }

  Color? get _ink => switch (widget.tool) {
    final Pen pen => pen.color,
    final Select select => select.getDominantStrokeColor(),
    _ => null,
  };

  PlainStow<List<double>> _widthPrefs(Pen pen) => switch (pen.toolId) {
    .fountainPen => stows.fountainWidthPresets,
    .highlighter => stows.highlighterWidthPresets,
    .ballpointPen => stows.ballpointWidthPresets,
    _ => throw StateError('Unexpected pen: ${pen.toolId}'),
  };

  double _widthScale(Pen pen) => pen is Highlighter ? 50 : 5;

  int _activeWidth(Pen pen, List<double> widths) =>
      _activeWidths[pen.toolId] ??
      widths.indexWhere(
        (factor) => (pen.options.size - _widthScale(pen) * factor).abs() < .01,
      );

  void _chooseWidth(Pen pen, int index, {bool edit = false}) {
    final widths = _widthPrefs(pen).value;
    final selected = _activeWidth(pen, widths) == index;
    setState(() {
      pen.options.size = widths[index] * _widthScale(pen);
      _editingDepth = false;
      _activeWidths[pen.toolId] = index;
      _editingWidth = edit || selected && _editingWidth != index ? index : null;
    });
  }

  Widget _tool(BuildContext context, ToolId id, double width) {
    final selected = widget.tool.toolId == id;
    final label = _toolName(context, id);
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: () => _activate(id),
          child: SizedBox(
            width: width,
            height: 60,
            child: CustomPaint(painter: _ToolIllustration(id, selected)),
          ),
        ),
      ),
    );
  }

  Widget _colorControls(BuildContext context, Color? ink, bool invert) {
    final colors = stows.preferGreyscale.value
        ? ColorBar.greyScaleColorOptions.map((entry) => entry.color)
        : _swatches;
    final opaqueInk = ink?.withAlpha(255);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 100,
          child: Wrap(
            children: [
              for (final color in colors)
                Tooltip(
                  message: ColorBar.findColorName(color),
                  child: Semantics(
                    selected: opaqueInk == color,
                    button: true,
                    child: InkWell(
                      onTap: ink == null ? null : () => widget.setColor(color),
                      child: SizedBox.square(
                        dimension: 20,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: color
                                  .withInversion(invert)
                                  .withValues(alpha: ink == null ? .4 : 1),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.white30),
                            ),
                            child: opaqueInk == color
                                ? Icon(
                                    Icons.check,
                                    size: 12,
                                    color:
                                        color
                                                .withInversion(invert)
                                                .computeLuminance() >
                                            .4
                                        ? Colors.black
                                        : Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (widget.tool is Pen)
          IconButton(
            tooltip: context.panelText('Color depth', '颜色深度'),
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            isSelected: _editingDepth,
            icon: const Icon(Icons.tonality),
            onPressed: () => setState(() {
              _editingDepth = !_editingDepth;
              _editingWidth = null;
            }),
          ),
      ],
    );
  }

  Widget _widthPreset(
    String label,
    double factor,
    bool selected,
    VoidCallback onTap, {
    VoidCallback? onLongPress,
  }) {
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(5),
        child: SizedBox(
          width: 31,
          height: 48,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? _accent : Colors.white38,
                  ),
                ),
                alignment: Alignment.center,
                child: Container(
                  width: (3 + 4 * factor).clamp(3, 14),
                  height: (3 + 4 * factor).clamp(3, 14),
                  decoration: const BoxDecoration(
                    color: Colors.black,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 10,
                      height: 1,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _penWidths(BuildContext context, Pen pen, int index) {
    final scale = _widthScale(pen);
    return _PenAdjustment(
      key: ValueKey((pen.toolId, index)),
      label: context.panelText('Brush width', '笔刷粗细'),
      value: (pen.options.size / scale).clamp(
        pen.sizeMin / scale,
        pen.sizeMax / scale,
      ),
      min: pen.sizeMin / scale,
      max: pen.sizeMax / scale,
      format: (value) => value.toStringAsFixed(2),
      onClose: () => setState(() => _editingWidth = null),
      onChanged: (value) => pen.options.size = value * scale,
      onChangeEnd: (value) {
        final rounded = (value * 100).roundToDouble() / 100;
        pen.options.size = rounded * scale;
        final prefs = _widthPrefs(pen);
        setState(() => prefs.value = [...prefs.value]..[index] = rounded);
      },
    );
  }

  Widget _colorDepth(BuildContext context, Pen pen, bool invert) {
    final tone = HSLColor.fromColor(pen.color.withAlpha(255));
    Color colorAt(double depth) => tone.withLightness(1 - depth).toColor();
    return _PenAdjustment(
      key: const ValueKey('color-depth'),
      value: 1 - tone.lightness,
      label: context.panelText('Color depth', '颜色深度'),
      format: (value) => '${(value * 100).round()}%',
      onClose: () => setState(() => _editingDepth = false),
      colorAt: (value) => colorAt(value).withInversion(invert),
      onChangeEnd: (value) => widget.setColor(colorAt(value)),
    );
  }

  Widget _eraserControls(BuildContext context, Eraser eraser) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _modeButton(
        context.panelText('Partial erase', '轨迹擦除'),
        Icons.motion_photos_on_outlined,
        eraser.mode == .trajectory,
        () => _setEraser(EraserMode.trajectory, eraser.size),
      ),
      _modeButton(
        context.panelText('Erase object', '对象擦除'),
        Icons.circle_outlined,
        eraser.mode == .object,
        () => _setEraser(EraserMode.object, eraser.size),
      ),
      _modeButton(
        context.panelText('Lasso erase', '圈选擦除'),
        Icons.blur_circular,
        eraser.mode == .lasso,
        () => _setEraser(EraserMode.lasso, eraser.size),
      ),
      const SizedBox(width: 12),
      if (eraser.mode != .lasso)
        for (final size in const [2, 5, 8])
          _widthPreset(
            '$size',
            size / 5,
            eraser.size == size * 2,
            () => _setEraser(eraser.mode, size * 2.0),
          ),
    ],
  );

  void _setEraser(EraserMode mode, double size) {
    _eraserMode = mode;
    _eraserSize = size;
    widget.setTool(Eraser(mode: mode, size: size));
  }

  Widget _selectionModes(BuildContext context, Select select) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final shape in SelectionShape.values)
        _modeButton(
          shape == .freehand
              ? context.panelText('Freehand', '自由框选')
              : context.panelText('Rectangle', '矩形框选'),
          shape == .freehand ? Icons.gesture : Icons.crop_free,
          shape == select.shape,
          () => widget.setTool(
            select
              ..unselect()
              ..shape = shape,
          ),
        ),
    ],
  );

  Widget _modeButton(
    String label,
    IconData icon,
    bool selected,
    VoidCallback onPressed,
  ) => SizedBox.square(
    dimension: 38,
    child: IconButton(
      tooltip: label,
      isSelected: selected,
      style: IconButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: selected
            ? const Color(0xff087acf)
            : const Color(0xff333333),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 19),
      onPressed: onPressed,
    ),
  );

  @override
  Widget build(BuildContext context) {
    const toolWidth = 36.0;
    final tool = widget.tool;
    final ink = _ink;
    final invert =
        stows.editorAutoInvert.value && Theme.brightnessOf(context) == .dark;
    final hasSelection =
        tool is Select && tool.doneSelecting && !tool.selectResult.isEmpty;
    final widths = tool is Pen ? _widthPrefs(tool).value : const <double>[];
    final activeWidth = tool is Pen ? _activeWidth(tool, widths) : -1;
    final editingWidth = _editingWidth;
    return LayoutBuilder(
      builder: (context, bounds) {
        final splitRow = bounds.maxWidth < 434;
        final width =
            bounds.maxWidth.clamp(0.0, toolWidth * _tools.length) /
            _tools.length;
        final tools = Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final id in _tools) _tool(context, id, width)],
        );
        final controls = SizedBox(
          width: 241,
          child: Center(
            child: switch (tool) {
              final Pen pen => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _colorControls(context, ink, invert),
                  for (var index = 0; index < widths.length; index++)
                    _widthPreset(
                      widths[index].toStringAsFixed(2),
                      widths[index],
                      activeWidth == index,
                      () => _chooseWidth(pen, index),
                      onLongPress: () => _chooseWidth(pen, index, edit: true),
                    ),
                ],
              ),
              final Eraser eraser => _eraserControls(context, eraser),
              final Select select => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _colorControls(context, ink, invert),
                  const SizedBox(width: 12),
                  _selectionModes(context, select),
                ],
              ),
              _ => null,
            },
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tool == Tool.textEditing)
              ValueListenableBuilder(
                valueListenable: widget.quillFocus,
                builder: (context, quill, _) => quill == null
                    ? const SizedBox.shrink()
                    : _PaletteSurface(
                        child: SizedBox(
                          width: bounds.maxWidth.clamp(0.0, 430),
                          child: QuillSimpleToolbar(
                            controller: quill.controller,
                            config: const QuillSimpleToolbarConfig(
                              multiRowsDisplay: false,
                              showUndo: false,
                              showRedo: false,
                              showFontSize: false,
                              showFontFamily: false,
                              showClearFormat: false,
                            ),
                          ),
                        ),
                      ),
              ),
            if ((editingWidth != null || _editingDepth) && tool is Pen ||
                hasSelection)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _PaletteSurface(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (editingWidth != null && tool is Pen)
                        _penWidths(context, tool, editingWidth),
                      if (_editingDepth && tool is Pen)
                        _colorDepth(context, tool, invert),
                      if (hasSelection) ...[
                        IconButton(
                          tooltip: t.editor.selectionBar.duplicate,
                          icon: const Icon(Icons.copy, size: 18),
                          onPressed: widget.duplicateSelection,
                        ),
                        IconButton(
                          tooltip: t.editor.selectionBar.delete,
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: widget.deleteSelection,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            _PaletteSurface(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      tools,
                      if (!splitRow) ...[
                        Container(width: 1, height: 32, color: Colors.black38),
                        controls,
                      ],
                    ],
                  ),
                  if (splitRow)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: controls,
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PenAdjustment extends StatefulWidget {
  const _PenAdjustment({
    super.key,
    required this.label,
    required this.value,
    required this.format,
    required this.onClose,
    required this.onChangeEnd,
    this.onChanged,
    this.colorAt,
    this.min = 0,
    this.max = 1,
  });

  final String label;
  final double value, min, max;
  final String Function(double) format;
  final VoidCallback onClose;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double> onChangeEnd;
  final Color Function(double)? colorAt;

  @override
  State<_PenAdjustment> createState() => _PenAdjustmentState();
}

class _PenAdjustmentState extends State<_PenAdjustment> {
  double? _live;

  @override
  Widget build(BuildContext context) {
    final value = _live ?? widget.value;
    final shade = widget.colorAt;
    return SizedBox(
      width: 228,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonLabel,
                icon: const Icon(Icons.arrow_drop_down),
                onPressed: widget.onClose,
              ),
              Expanded(child: Text(widget.label)),
              if (shade != null)
                Container(
                  width: 15,
                  height: 15,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: shade(value),
                    border: Border.all(color: Colors.white54),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(widget.format(value)),
              ),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackShape: _PenAdjustmentTrack(shade == null ? null : shade(.5)),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              min: widget.min,
              max: widget.max,
              value: value,
              allowedInteraction: SliderInteraction.tapAndSlide,
              activeColor: Colors.white,
              semanticFormatterCallback: widget.format,
              onChanged: (value) {
                widget.onChanged?.call(value);
                setState(() => _live = value);
              },
              onChangeEnd: (value) {
                widget.onChangeEnd(value);
                setState(() => _live = null);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PenAdjustmentTrack extends RoundedRectSliderTrackShape {
  const _PenAdjustmentTrack(this.tone);
  final Color? tone;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final center = rect.center.dy;
    final rtl = textDirection == TextDirection.rtl;
    final start = rtl ? rect.right : rect.left;
    final end = rtl ? rect.left : rect.right;
    final canvas = context.canvas;
    final paint = Paint()..color = Colors.white;
    if (tone case final color?) {
      paint.shader = LinearGradient(
        begin: rtl ? Alignment.centerRight : Alignment.centerLeft,
        end: rtl ? Alignment.centerLeft : Alignment.centerRight,
        colors: [Colors.white, color, Colors.black],
      ).createShader(rect);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.inflate(1), const Radius.circular(6)),
        paint,
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(start, center - 1)
          ..lineTo(end, center - 5)
          ..lineTo(end, center + 5)
          ..lineTo(start, center + 1)
          ..close(),
        paint,
      );
    }
  }
}

class _PaletteSurface extends StatelessWidget {
  const _PaletteSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: _surface,
    elevation: 4,
    borderRadius: BorderRadius.circular(9),
    clipBehavior: Clip.antiAlias,
    child: IconTheme.merge(
      data: const IconThemeData(color: Colors.white),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: child,
      ),
    ),
  );
}

class _ToolIllustration extends CustomPainter {
  const _ToolIllustration(this.tool, this.selected);

  final ToolId tool;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height);
    final paint = Paint();
    void body(
      double width,
      double top,
      Color left,
      Color right, {
      double radius = 2,
    }) {
      final rect = Rect.fromLTRB(-width / 2, top, width / 2, 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        paint
          ..shader = LinearGradient(colors: [left, right, left])
              .createShader(rect),
      );
      paint.shader = null;
    }

    void shape(Color color, Path path) =>
        canvas.drawPath(path, paint..color = color);
    void line(double x1, double y1, double x2, double y2, Color color) =>
        canvas.drawLine(
          Offset(x1, y1),
          Offset(x2, y2),
          paint
            ..color = color
            ..strokeWidth = 1,
        );

    if (selected) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(-size.width / 2 + 2, -59, size.width - 4, 59),
          const Radius.circular(7),
        ),
        paint..color = const Color(0xff373737),
      );
    }
    final top = selected ? -54.0 : -47.0;
    switch (tool) {
      case .fountainPen:
        body(14, top + 28, const Color(0xff121212), const Color(0xff383838));
        shape(
          const Color(0xffdddddf),
          Path()
            ..moveTo(0, top)
            ..lineTo(5, top + 17)
            ..lineTo(4, top + 28)
            ..lineTo(-4, top + 28)
            ..lineTo(-5, top + 17)
            ..close(),
        );
        shape(
          const Color(0xff90949b),
          Path()
            ..moveTo(0, top)
            ..lineTo(5, top + 17)
            ..lineTo(4, top + 28)
            ..lineTo(0, top + 28)
            ..close(),
        );
        line(0, top + 3, 0, top + 16, const Color(0xff26292d));
        canvas.drawCircle(
          Offset(0, top + 16),
          1.3,
          paint..color = const Color(0xff26292d),
        );
        line(-5, top + 32, 5, top + 32, const Color(0xff6b6b6b));
      case .highlighter:
        body(8, top, const Color(0xffd1ac42), const Color(0xfffbe990));
        body(14, top + 8, const Color(0xff1b1b1a), const Color(0xff4a4942));
        canvas.drawRect(
          Rect.fromLTWH(-7, -12, 14, 4),
          paint..color = const Color(0xfff5d567),
        );
      case .eraser:
        body(15, top + 18, const Color(0xff242424), const Color(0xff565455), radius: 3);
        final tip = Rect.fromLTWH(-7.5, top, 15, 24);
        canvas.drawRRect(
          RRect.fromRectAndCorners(tip, topLeft: const Radius.circular(5), topRight: const Radius.circular(5)),
          paint..shader = const LinearGradient(colors: [Color(0xffa04f60), Color(0xffeda0a9), Color(0xffb96173)]).createShader(tip),
        );
        paint.shader = null;
        line(-7, top + 24, 7, top + 24, const Color(0xff171717));
      case .select:
        body(13, top + 20, const Color(0xff17191b), const Color(0xff3f4346));
        shape(
          const Color(0xffa8a9a8),
          Path()
            ..moveTo(0, top)
            ..lineTo(5, top + 21)
            ..lineTo(-5, top + 21)
            ..close(),
        );
        for (var y = 7; y < 19; y += 4) {
          line(
            -y / 5,
            top + y + 2,
            y / 5,
            top + y - 2,
            const Color(0xff353839),
          );
        }
        canvas.drawOval(
          Rect.fromCenter(center: Offset(0, top + 27), width: 7, height: 5),
          paint
            ..color = const Color(0xffa8a9a8)
            ..style = PaintingStyle.stroke,
        );
        paint.style = PaintingStyle.fill;
      case .ballpointPen:
        shape(
          const Color(0xffdedfe0),
          Path()
            ..moveTo(0, top)
            ..lineTo(4, top + 15)
            ..lineTo(-4, top + 15)
            ..close(),
        );
        body(14, top + 13, const Color(0xff3d434b), const Color(0xffadb6bf));
        line(-6, -19, 6, -19, const Color(0xff27292e));
        line(3, -17, 3, -6, const Color(0xff262a2d));
      default:
        break;
    }
    if (selected) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-7, -3, 14, 2),
          const Radius.circular(1),
        ),
        paint..color = _accent,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ToolIllustration oldDelegate) =>
      oldDelegate.tool != tool || oldDelegate.selected != selected;
}
