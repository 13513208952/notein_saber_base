import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/components/home/reference_note_actions.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

class EditorDocumentOverlay extends StatefulWidget {
  const EditorDocumentOverlay({
    super.key,
    required this.open,
    required this.activePaths,
    required this.choosingSecond,
    required this.canvasWidth,
    required this.splitFraction,
    this.onSplitDocument,
    required this.onClose,
    required this.onOpenDocument,
    required this.onCreateStandard,
    required this.onCreateQuick,
  });

  final bool open;
  // FileManager's document paths omit the Saber extension.
  final Set<String> activePaths;
  final bool choosingSecond;
  final double canvasWidth;
  final double splitFraction;
  final void Function(String path, AxisDirection side)? onSplitDocument;
  final VoidCallback onClose;
  final ValueChanged<String> onOpenDocument;
  final VoidCallback onCreateStandard;
  final VoidCallback onCreateQuick;

  @override
  State<EditorDocumentOverlay> createState() => _EditorDocumentOverlayState();
}

enum _DocumentSort { createdNewest, modifiedNewest, nameAscending }

class _EditorDocumentOverlayState extends State<EditorDocumentOverlay> {
  static final _dateFormat = DateFormat('yy/MM/dd');
  final _search = TextEditingController();
  final _focus = FocusScopeNode(debugLabel: 'Editor document list');
  final _documentsByPath = <String, Future<ReferenceDocument>>{};
  Future<List<ReferenceDocument>>? _documents;
  _DocumentSort _sort = .createdNewest;
  late final StreamSubscription<FileOperation> _fileChanges;
  Timer? _refreshTimer;
  bool _showSplitTargets = false;

  @override
  void initState() {
    super.initState();
    _fileChanges = FileManager.fileWriteStream.stream.listen(_onFileChange);
    if (widget.open) _show();
  }

  @override
  void didUpdateWidget(EditorDocumentOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open && !setEquals(oldWidget.activePaths, widget.activePaths)) {
      _documents = _loadDocuments();
    }
    if (oldWidget.open == widget.open) return;
    if (widget.open) {
      _show();
    } else {
      _showSplitTargets = false;
      _focus.unfocus();
      _search.clear();
      _refreshTimer?.cancel();
    }
  }

  void _show() {
    _documents = _loadDocuments();
    _focus.requestFocus();
  }

  void _onFileChange(FileOperation event) {
    final filePath = event.filePath;
    if (FileManager.assetFileRegex.hasMatch(filePath)) {
      if (!filePath.endsWith('.p')) return;
      final preview = FileManager.getFile(filePath);
      unawaited(ResizeImage.resizeIfNeeded(240, null, FileImage(preview)).evict());
      _documentsByPath.remove(filePath.substring(
        0,
        filePath.length - (filePath.endsWith('${Editor.extension}.p')
            ? Editor.extension.length
            : Editor.extensionOldJson.length) - 2,
      ));
    } else {
      _documentsByPath.remove(filePath);
    }
    if (!widget.open) return;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted && widget.open) setState(() => _documents = _loadDocuments());
    });
  }

  Future<List<ReferenceDocument>> _loadDocuments() async {
    await ReferenceNoteStorage.ready();
    final paths = (await FileManager.getAllFiles()).toSet();
    paths.addAll(widget.activePaths.where((path) => path.isNotEmpty && !Editor.isReservedPath(path)));
    _documentsByPath.removeWhere((path, _) => !paths.contains(path));
    final result = <ReferenceDocument>[];
    final pending = <Future<ReferenceDocument>>[];
    // Keep large manifests from being decoded concurrently across the whole library.
    for (final path in paths) {
      pending.add(_documentsByPath.putIfAbsent(path, () => ReferenceDocument.load(path)));
      if (pending.length == 8) {
        result.addAll(await Future.wait(pending));
        pending.clear();
      }
    }
    result.addAll(await Future.wait(pending));
    return result;
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    unawaited(_fileChanges.cancel());
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  String _sortLabel(_DocumentSort sort) => switch (sort) {
    .createdNewest => context.panelText('Created (newest first)', '创建日期（最近）'),
    .modifiedNewest => t.home.sort.lastModifiedNewToOld,
    .nameAscending => t.home.sort.nameAToZ,
  };

  int _compareDocuments(ReferenceDocument a, ReferenceDocument b) {
    final comparison = switch (_sort) {
      .createdNewest => _compareDates(b.created, a.created),
      .modifiedNewest => _compareDates(b.modified, a.modified),
      .nameAscending => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };
    return comparison == 0 ? a.path.compareTo(b.path) : comparison;
  }

  int _compareDates(DateTime? a, DateTime? b) =>
      a == null ? (b == null ? 0 : -1) : (b == null ? 1 : a.compareTo(b));

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final slideDuration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: widget.open ? 280 : 170);
    final fadeDuration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: widget.open ? 220 : 170);
    final dismissLabel = context.panelText('Close document list', '关闭文档列表');
    return BlockSemantics(
      blocking: widget.open,
      child: IgnorePointer(
        ignoring: !widget.open,
        child: ExcludeSemantics(
          excluding: !widget.open,
          child: ExcludeFocus(
            excluding: !widget.open,
            child: LayoutBuilder(
              builder: (context, constraints) => ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedOpacity(
                      opacity: widget.open && !_showSplitTargets ? 1 : 0,
                      duration: fadeDuration,
                      child: ModalBarrier(
                        color: const Color(0x99000000),
                        dismissible: true,
                        onDismiss: widget.onClose,
                        semanticsLabel: dismissLabel,
                      ),
                    ),
                    if (widget.onSplitDocument != null)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        left: 0,
                        width: widget.canvasWidth,
                        child: Row(children: [
                          SizedBox(
                            width: widget.canvasWidth * widget.splitFraction,
                            child: _splitTarget(AxisDirection.left, fadeDuration),
                          ),
                          Expanded(child: _splitTarget(AxisDirection.right, fadeDuration)),
                        ]),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedSlide(
                        duration: slideDuration,
                        curve: editorPanelMotionCurve,
                        offset: widget.open && !_showSplitTargets ? Offset.zero : const Offset(-1, 0),
                        child: SizedBox(
                          width: editorPanelWidth(constraints.maxWidth),
                          height: double.infinity,
                          child: CallbackShortcuts(
                            bindings: {
                              const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
                            },
                            child: FocusScope(
                              child: Focus(
                                focusNode: _focus,
                                child: TickerMode(
                                  enabled: widget.open,
                                  child: _buildPanel(context, dismissLabel),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _splitTarget(AxisDirection side, Duration duration) => DragTarget<String>(
    onWillAcceptWithDetails: (details) {
      if (!widget.open || widget.activePaths.contains(details.data)) return false;
      if (!_showSplitTargets) setState(() => _showSplitTargets = true);
      return true;
    },
    onAcceptWithDetails: (details) => widget.onSplitDocument?.call(details.data, side),
    builder: (context, candidates, _) {
      final selected = _showSplitTargets && candidates.isNotEmpty;
      return IgnorePointer(
        child: AnimatedContainer(
          duration: duration,
          height: double.infinity,
          decoration: BoxDecoration(
            color: selected
                ? const Color(0x880782fa)
                : _showSplitTargets ? const Color(0x99181818) : Colors.transparent,
            border: Border.all(
              color: selected ? const Color(0xff0782fa) : Colors.transparent,
              width: 2,
            ),
          ),
        ),
      );
    },
  );

  Widget _dragSource(ReferenceDocument document, Widget child) {
    if (widget.onSplitDocument == null || widget.activePaths.contains(document.path)) return child;
    return LongPressDraggable<String>(
      data: document.path,
      maxSimultaneousDrags: 1,
      rootOverlay: true,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Opacity(
        opacity: .86,
        child: SizedBox(width: 92, height: 130, child: _documentPreview(document)),
      ),
      onDragEnd: (_) {
        if (_showSplitTargets) setState(() => _showSplitTargets = false);
      },
      child: child,
    );
  }

  Widget _documentPreview(ReferenceDocument document) {
    final preview = document.preview;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: document.cover ?? document.color ?? const Color(0xfffcfcfc),
        borderRadius: BorderRadius.circular(2),
        boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 4)],
      ),
      child: preview == null ? null : ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: Image.file(
          preview, alignment: Alignment.topCenter, fit: BoxFit.contain,
          cacheWidth: 240, excludeFromSemantics: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _buildPanel(BuildContext context, String dismissLabel) {
    final accent = context.editorPanelAccent;
    return Material(
      color: context.editorPanelBackground,
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            SizedBox(
              height: 65,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  const Icon(Icons.video_library_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.choosingSecond
                          ? context.panelText('Choose a second note', '选择分屏笔记')
                          : context.panelText('Documents', '文档列表'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  SizedBox(width: 34, child: PopupMenuButton<_DocumentSort>(
                    icon: const Icon(Icons.sort, size: 18),
                    tooltip: t.home.sort.sortBy,
                    initialValue: _sort,
                    onSelected: (sort) => setState(() => _sort = sort),
                    itemBuilder: (context) => [
                      for (final sort in _DocumentSort.values)
                        CheckedPopupMenuItem(
                          value: sort,
                          checked: sort == _sort,
                          child: Text(_sortLabel(sort)),
                        ),
                    ],
                  )),
                  SizedBox(width: 34, child: IconButton(
                    tooltip: dismissLabel,
                    icon: const Icon(Icons.close, size: 17),
                    onPressed: widget.onClose,
                  )),
                ],
              ),
            ),
            EditorPanelSearch(
              label: context.panelText('Search documents', '请输入关键字'),
              controller: _search,
              onChanged: (_) => setState(() {}),
            ),
            Expanded(child: _buildDocuments(context)),
            const Divider(height: 1),
            SizedBox(
              height: 60,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: accent),
                      onPressed: widget.onCreateStandard,
                      icon: const Icon(Icons.add_circle_outline, size: 20),
                      label: Text(context.panelText('New note', '创建新笔记')),
                    ),
                  ),
                  PopupMenuButton<bool>(
                    icon: const Icon(Icons.more_vert, size: 18),
                    tooltip: context.panelText('More ways to create', '更多新建方式'),
                    onSelected: (quick) => quick
                        ? widget.onCreateQuick()
                        : widget.onCreateStandard(),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: false,
                        child: Text(context.panelText('Standard note', '标准笔记')),
                      ),
                      PopupMenuItem(
                        value: true,
                        child: Text(context.panelText('Quick note', '快速笔记')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDocuments(BuildContext context) => FutureBuilder(
    future: _documents,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EditorPanelEmpty(context.panelText('Could not load documents.', '无法加载文档。'));
      }
      final result = snapshot.data;
      if (result == null) {
        return const Center(child: CircularProgressIndicator());
      }
      final term = _search.text.trim().toLowerCase();
      final matches = [
        for (final document in result)
          if (term.isEmpty ||
              document.path.toLowerCase().contains(term) ||
              (document.tag?.toLowerCase().contains(term) ?? false))
            document,
      ]..sort(_compareDocuments);
      if (matches.isEmpty) {
        return EditorPanelEmpty(
          term.isEmpty ? t.home.noFiles : context.panelText('No matches.', '没有匹配的文档。'),
        );
      }
      return ListView.separated(
        padding: EdgeInsets.zero,
        itemCount: matches.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) => _buildDocument(context, matches[i]),
      );
    },
  );

  Widget _buildDocument(BuildContext context, ReferenceDocument document) {
    final active = widget.activePaths.contains(document.path);
    final date = document.created;
    final pages = document.pages;
    return Ink(
      key: ValueKey(document.path),
      color: active ? context.editorPanelSelected : null,
      child: Stack(
        children: [
          Semantics(
            selected: active,
            child: _dragSource(document, InkWell(
              onTap: active && widget.choosingSecond ? null : () => widget.onOpenDocument(document.path),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  child: Column(
                    children: [
                      SizedBox(
                        width: 92,
                        height: 130,
                        child: _documentPreview(document),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        document.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                      ),
                      if (pages != null || date != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 3, 18, 0),
                          child: DefaultTextStyle.merge(
                            style: const TextStyle(fontSize: 11, color: Color(0xffa8a8a8)),
                            child: Wrap(
                              spacing: 12,
                              alignment: WrapAlignment.spaceBetween,
                              children: [
                                if (pages != null) Text(context.panelText('$pages pages', '$pages页')),
                                if (date != null) Text(_dateFormat.format(date)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            )),
          ),
          if (document.modified != null) PositionedDirectional(
            end: 0,
            bottom: 6,
            child: Builder(builder: (anchor) => IconButton(
              icon: const Icon(Icons.more_vert, size: 17),
              visualDensity: VisualDensity.compact,
              tooltip: context.panelText(
                '${document.name} · More actions',
                '${document.name} · 更多操作',
              ),
              onPressed: () => ReferenceNoteActions.menu(
                anchor: anchor,
                path: document.path,
                allowed: active ? const {
                  ReferenceNoteAction.info,
                  ReferenceNoteAction.export,
                  ReferenceNoteAction.favorite,
                } : null,
              ),
            )),
          ),
        ],
      ),
    );
  }
}
