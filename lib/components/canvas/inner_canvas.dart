import 'package:defer_pointer/defer_pointer.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/_canvas_background_painter.dart';
import 'package:saber/components/canvas/_canvas_painter.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/components/canvas/canvas_image.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/extensions/color_extensions.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/tools/select.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/quill_styles.dart';

class InnerCanvas extends StatefulWidget {
  const new({
    super.key,
    required this.pageIndex,
    this.redrawPageListenable,
    required this.width,
    required this.height,
    this.showPageIndicator = true,
    this.textEditing = false,
    required this.coreInfo,
    this.previewQuill,
    required this.currentStroke,
    required this.currentSelection,
    this.hiddenSelection,
    this.setAsBackground,
    this.onRenderObjectChange,
    required this.currentToolIsSelect,
    required this.currentScale,
  });

  final int pageIndex;
  final Listenable? redrawPageListenable;
  final double width;
  final double height;
  final bool showPageIndicator;
  final bool textEditing;
  final EditorCoreInfo coreInfo;
  final QuillStruct? previewQuill;
  final Stroke? currentStroke;
  final SelectResult? currentSelection;
  final SelectResult? hiddenSelection;
  final void Function(EditorImage image)? setAsBackground;
  final ValueChanged<RenderObject>? onRenderObjectChange;

  final bool currentToolIsSelect;

  final double currentScale;

  static const defaultBackgroundColor = Color(0xFFFCFCFC);

  @override
  State<InnerCanvas> createState() => _InnerCanvasState();
}

class _InnerCanvasState extends State<InnerCanvas> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final brightness = theme.brightness;
    final invert = stows.editorAutoInvert.value && brightness == .dark;
    final invertColorScheme =
        !stows.editorAutoInvert.value && brightness == .dark;

    final Color backgroundColor =
        widget.coreInfo.backgroundColor ?? InnerCanvas.defaultBackgroundColor;

    final primaryColor = colorScheme.primary.withInversion(invertColorScheme);
    final secondaryColor = colorScheme.secondary.withInversion(
      invertColorScheme,
    );

    if (widget.coreInfo.pages.isEmpty) {
      return SizedBox(width: widget.width, height: widget.height);
    }

    final page = widget.coreInfo.pages[widget.pageIndex];
    final hidden = widget.hiddenSelection;
    final strokes = hidden == null || hidden.strokes.isEmpty
        ? page.strokes
        : [for (final stroke in page.strokes) if (!hidden.strokes.contains(stroke)) stroke];
    final backgroundImage = page.backgroundImage;
    // Imported PDFs have a single bitmap backdrop, not separate glyphs.
    // Blend into its paper without obscuring dark (or inverted light) text.
    final BlendMode highlightBlendMode = switch (backgroundImage) {
      PdfEditorImage(:final invertible) =>
        invert && invertible ? .lighten : .darken,
      _ => .srcOver,
    };

    final quill = widget.previewQuill ?? page.quill;
    final quillEditor = QuillEditor(
      controller: quill.controller,
      config: QuillEditorConfig(
        customStyles: SaberQuillStyles.get(
          invert: invert,
          secondary: colorScheme.secondary,
          lineHeight: widget.coreInfo.lineHeight,
        ),
        scrollable: false,
        autoFocus: false,
        expands: true,
        placeholder: widget.textEditing ? t.editor.quill.typeSomething : null,
        showCursor: true,
        keyboardAppearance: invert ? .dark : .light,
        padding: .only(
          top: widget.coreInfo.lineHeight * 1.2,
          left: widget.coreInfo.lineHeight * 0.5,
          right: widget.coreInfo.lineHeight * 0.5,
          bottom: widget.coreInfo.lineHeight * 0.5,
        ),
        showCodeBlockLineNumbers: false,
      ),
      scrollController: ScrollController(),
      focusNode: quill.focusNode,
    );

    return RepaintBoundary(
      child: CustomPaint(
        painter: CanvasBackgroundPainter(
          invert: invert,
          backgroundColor: () {
            if (page.backgroundImage != null) {
              return Colors.white;
            } else {
              return backgroundColor;
            }
          }(),
          backgroundPattern: () {
            if (page.backgroundImage != null) {
              return CanvasBackgroundPattern.none;
            } else {
              return widget.coreInfo.backgroundPattern;
            }
          }(),
          lineHeight: widget.coreInfo.lineHeight,
          lineThickness: widget.coreInfo.lineThickness,
          primaryColor: primaryColor,
          secondaryColor: secondaryColor,
        ),
        foregroundPainter: CanvasPainter(
          repaint: widget.redrawPageListenable,
          invert: invert,
          strokes: strokes,
          currentStroke: widget.currentStroke,
          currentSelection: widget.currentSelection,
          primaryColor: primaryColor,
          page: page,
          showPageIndicator: widget.showPageIndicator,
          pageIndex: widget.pageIndex,
          totalPages: widget.coreInfo.pages.length,
          currentScale: widget.currentScale,
          defaultTextStyle: theme.textTheme.bodyMedium!,
        ),
        isComplex: true,
        willChange: true,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: DeferredPointerHandler(
            child: Stack(
              children: [
                if (backgroundImage != null)
                  CanvasImage(
                    filePath: widget.coreInfo.filePath,
                    image: backgroundImage,
                    pageSize: Size(widget.width, widget.height),
                    setAsBackground: null,
                    isBackground: true,
                    readOnly: true,
                  ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      // A PDF's blend mode needs the actual backdrop, not an
                      // independently raster-cached highlight picture.
                      willChange:
                          backgroundImage is PdfEditorImage ||
                          widget.currentStroke?.toolId == .highlighter,
                      painter: CanvasHighlightsPainter(
                        repaint: widget.redrawPageListenable,
                        strokes: strokes,
                        currentStroke: widget.currentStroke,
                        currentSelection: widget.currentSelection,
                        primaryColor: primaryColor,
                        currentScale: widget.currentScale,
                        invert: invert,
                        backgroundBlendMode: highlightBlendMode,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  width: widget.width,
                  height: widget.height,
                  child: IgnorePointer(
                    ignoring: widget.coreInfo.readOnly || !widget.textEditing,
                    child: quillEditor,
                  ),
                ),
                for (final image in page.images)
                  if (!(hidden?.images.contains(image) ?? false))
                    CanvasImage(
                      filePath: widget.coreInfo.filePath,
                      image: image,
                      pageSize: Size(widget.width, widget.height),
                      setAsBackground: widget.setAsBackground,
                      readOnly: widget.coreInfo.readOnly || !widget.currentToolIsSelect ||
                          (widget.currentSelection?.images.contains(image) ?? false),
                      selected: widget.currentSelection?.images.contains(image) ?? false,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
