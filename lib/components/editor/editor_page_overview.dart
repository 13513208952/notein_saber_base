import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/components/canvas/inner_canvas.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_metadata_change.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

part 'editor_page_actions.dart';
part 'editor_pdf_outline.dart';

enum EditorPageOverviewTab { pages, bookmarks, comments }

class EditorPageOverview extends StatefulWidget {
  const EditorPageOverview({
    super.key,
    required this.open,
    required this.coreInfo,
    required this.currentPageIndex,
    required this.onClose,
    required this.onOpenDocuments,
    required this.onJumpToPage,
    this.onDuplicatePage,
    this.onExportPage,
    this.onTrashPage,
    required this.onShowTiles,
    this.onMetadataChanged,
    this.tab,
  });

  final bool open;
  final EditorCoreInfo coreInfo;
  final ValueListenable<int> currentPageIndex;
  final VoidCallback onClose;
  final VoidCallback onOpenDocuments;
  final ValueChanged<int> onJumpToPage;
  final ValueChanged<int>? onDuplicatePage;
  final ValueChanged<int>? onExportPage;
  final ValueChanged<int>? onTrashPage;
  final VoidCallback onShowTiles;
  final ValueChanged<EditorMetadataChange>? onMetadataChanged;
  final ValueNotifier<EditorPageOverviewTab>? tab;

  @override
  State<EditorPageOverview> createState() => _EditorPageOverviewState();
}

class _EditorPageOverviewState extends State<EditorPageOverview> {
  static const _thumbnailRowHeight = 176.0;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusScopeNode(debugLabel: 'Editor page overview');
  final _localTab = ValueNotifier(EditorPageOverviewTab.pages);
  final _cachedOutlines = <Object, Future<List<PdfOutlineNode>?>>{};
  late DateTime? _date;
  late String _path;
  Timer? _hideContent;
  late bool _showContent;

  ValueNotifier<EditorPageOverviewTab> get _tab => widget.tab ?? _localTab;

  @override
  void initState() {
    super.initState();
    _showContent = widget.open;
    _updateDate();
    if (widget.open) _scrollToSelected();
  }

  @override
  void didUpdateWidget(covariant EditorPageOverview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coreInfo != widget.coreInfo) _cachedOutlines.clear();
    if (_path != widget.coreInfo.filePath || oldWidget.coreInfo != widget.coreInfo) {
      _updateDate();
    }
    if (oldWidget.open == widget.open) return;
    _hideContent?.cancel();
    if (widget.open) {
      _showContent = true;
      _scrollToSelected();
    } else {
      _focus.unfocus();
      final duration = _duration(context);
      if (duration == Duration.zero) {
        _dropHiddenContent();
      } else {
        _hideContent = Timer(duration, () {
          if (mounted && !widget.open) setState(_dropHiddenContent);
        });
      }
    }
  }

  void _dropHiddenContent() {
    _showContent = false;
    _search.clear();
    _localTab.value = EditorPageOverviewTab.pages;
  }

  void _updateDate() {
    final coreInfo = widget.coreInfo;
    _path = coreInfo.filePath;
    if (coreInfo.createdAt case final date?) {
      _date = date.toLocal();
      return;
    }
    _date = null;
    if (_path.isEmpty) return;
    final path = _path;
    _readModifiedDate(path).then((date) {
      if (mounted && path == _path && identical(coreInfo, widget.coreInfo)) {
        setState(() => _date = date);
      }
    });
  }

  static Future<DateTime?> _readModifiedDate(String notePath) async {
    for (final extension in [Editor.extension, Editor.extensionOldJson]) {
      final stat = await FileManager.getFile(notePath + extension).stat();
      if (stat.type != .notFound) return stat.modified;
    }
    return null;
  }

  Duration _duration(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : editorPageOverviewDuration;

  void _scrollToSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.open || !_scroll.hasClients) return;
      final index = widget.currentPageIndex.value;
      final target = (index * _thumbnailRowHeight)
          .clamp(0.0, _scroll.position.maxScrollExtent);
      _scroll.jumpTo(target);
    });
  }

  @override
  void dispose() {
    _hideContent?.cancel();
    _search.dispose();
    _scroll.dispose();
    _focus.dispose();
    _localTab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !widget.open,
    child: ExcludeFocus(
      excluding: !widget.open,
      child: ExcludeSemantics(
        excluding: !widget.open,
        child: LayoutBuilder(
          builder: (context, constraints) => ClipRect(
            child: Align(
              alignment: Alignment.centerRight,
              child: AnimatedSlide(
                duration: _duration(context),
                curve: editorPanelMotionCurve,
                offset: widget.open ? Offset.zero : const Offset(1, 0),
                child: SizedBox(
                  width: editorPanelWidth(constraints.maxWidth),
                  height: constraints.maxHeight,
                  child: !_showContent ? null : CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
                    },
                    child: FocusScope(node: _focus, child: _buildPanel(context)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  String _tabLabel(BuildContext context, EditorPageOverviewTab tab) => switch (tab) {
    .pages => context.panelText('Pages', '页面'),
    .bookmarks => context.panelText('Document bookmarks', '文档书签'),
    .comments => context.panelText('Comments', '批注'),
  };

  Widget _buildPanel(BuildContext context) => Material(
    color: context.editorPanelBackground,
    elevation: 4,
    child: SafeArea(
      left: false,
      child: ValueListenableBuilder(
        valueListenable: _tab,
        builder: (context, tab, _) => Column(
          children: [
            SizedBox(
              height: 58,
              child: Row(
                children: [
                  const SizedBox(width: 48),
                  Expanded(child: Text(
                    context.panelText('Page overview', '页面概览'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  )),
                  IconButton(
                    tooltip: context.panelText('Close page overview', '关闭页面概览'),
                    icon: const Icon(Icons.close, size: 19),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),
            Row(
              children: [
                for (final (candidate, icon) in const [
                  (EditorPageOverviewTab.pages, Icons.view_agenda_outlined),
                  (EditorPageOverviewTab.bookmarks, Icons.format_list_bulleted),
                  (EditorPageOverviewTab.comments, Icons.chat_bubble_outline),
                ])
                  Expanded(child: Semantics(
                    selected: tab == candidate,
                    child: Ink(
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(
                        width: 2,
                        color: tab == candidate ? ColorScheme.of(context).onSurface : Colors.transparent,
                      ))),
                      child: IconButton(
                        tooltip: _tabLabel(context, candidate),
                        icon: Icon(icon, size: 20),
                        color: tab == candidate ? null : ColorScheme.of(context).onSurfaceVariant,
                        onPressed: () {
                          if (tab == candidate) return;
                          _search.clear();
                          _tab.value = candidate;
                          if (candidate == .pages) _scrollToSelected();
                        },
                      ),
                    ),
                  )),
              ],
            ),
            const Divider(height: 1),
            _buildMetadata(context),
            const Divider(height: 1),
            EditorPanelSearch(
              label: tab == .bookmarks
                  ? context.panelText('Search bookmarks', '搜索文档书签')
                  : context.panelText('Search pages', '搜索页面'),
              controller: _search,
              onChanged: (_) => setState(() {}),
            ),
            Expanded(child: _buildTab(context, tab)),
            const Divider(height: 1),
            SizedBox(
              height: 52,
              child: Center(child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: context.editorPanelAccent),
                onPressed: widget.onShowTiles,
                icon: const Icon(Icons.grid_view, size: 19),
                label: Text(context.panelText('Tiled thumbnails', '平铺缩略图')),
              )),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildMetadata(BuildContext context) {
    final coreInfo = widget.coreInfo;
    final change = widget.onMetadataChanged;
    final date = _date;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 5, 10, 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: context.panelText('Switch document', '切换文档'),
            child: InkWell(
              onTap: widget.onOpenDocuments,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
                child: Row(
                  children: [
                    Flexible(child: Text(coreInfo.fileName, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const Icon(Icons.expand_more, size: 18),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              if (change != null && !coreInfo.readOnly)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: coreInfo.tag ?? context.panelText('Add document tag', '添加文档标签'),
                  icon: const Icon(Icons.local_offer_outlined, size: 17),
                  onPressed: () async {
                    final result = await _editMetadata(
                      context,
                      title: context.panelText('Document tag', '文档标签'),
                      value: coreInfo.tag,
                    );
                    if (result == null || !mounted || coreInfo != widget.coreInfo) return;
                    final tag = _nullable(result);
                    if (coreInfo.tag == tag) return;
                    final edit = EditorMetadataChange(
                      before: coreInfo.tag,
                      after: tag,
                      apply: (value) => coreInfo.tag = value,
                    );
                    setState(() => edit.apply(edit.after));
                    change(edit);
                    if (tag != null) {
                      unawaited(ReferenceNoteStorage.ready().then((_) {
                        ReferenceNoteStorage.addTag(tag);
                      }));
                    }
                  },
                ),
              Expanded(child: Text(
                [
                  if (coreInfo.tag case final tag?) tag,
                  context.panelText('${coreInfo.pages.length} pages', '共${coreInfo.pages.length}页'),
                  if (date != null) MaterialLocalizations.of(context).formatShortDate(date),
                ].join('  ·  '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              )),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTab(BuildContext context, EditorPageOverviewTab tab) {
    final pages = widget.coreInfo.pages;
    final query = _search.text.trim().toLowerCase();
    if (tab == .bookmarks) {
      return _PageOutline(
        key: ObjectKey(widget.coreInfo),
        pages: pages,
        query: query,
        currentPageIndex: widget.currentPageIndex,
        onJumpToPage: widget.onJumpToPage,
        cachedOutlines: _cachedOutlines,
      );
    }
    final indices = query.isEmpty && tab == .pages ? null : [
      for (var i = 0; i < pages.length; i++)
        if ((tab != .comments || pages[i].comment != null) &&
            (query.isEmpty || _matchesPage(pages[i], i, query))) i,
    ];
    final itemCount = indices?.length ?? pages.length;
    if (itemCount == 0) {
      return EditorPanelEmpty(query.isNotEmpty
          ? context.panelText('No matching pages.', '没有匹配的页面')
          : tab == .comments
              ? context.panelText('No comments.', '暂无批注')
              : context.panelText('No pages.', '暂无页面'));
    }
    return ValueListenableBuilder(
      valueListenable: widget.currentPageIndex,
      builder: (context, current, _) => ListView.builder(
        key: ValueKey(tab),
        controller: tab == .pages ? _scroll : null,
        padding: EdgeInsets.zero,
        itemCount: itemCount,
        itemExtent: tab == .pages ? _thumbnailRowHeight : null,
        itemBuilder: (context, i) {
          final index = indices?[i] ?? i;
          final page = pages[index];
          if (tab == .comments) {
            return ListTile(
              key: ObjectKey(page),
              selected: index == current,
              selectedTileColor: context.editorPanelSelected,
              title: Text(_pageLabel(context, index)),
              subtitle: Text(page.comment!),
              onTap: () => widget.onJumpToPage(index),
              trailing: widget.coreInfo.readOnly || widget.onMetadataChanged == null
                  ? null
                  : IconButton(
                      tooltip: context.panelText('Edit page note', '编辑页面备注'),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => editEditorPageComment(
                        context,
                        page: page,
                        pageIndex: index,
                        onChanged: _recordMetadata,
                      ),
                    ),
            );
          }
          return _buildPageRow(context, index, page, active: index == current);
        },
      ),
    );
  }

  bool _matchesPage(EditorPage page, int index, String query) =>
      '${index + 1}'.contains(query) ||
      (page.tag?.toLowerCase().contains(query) ?? false) ||
      (page.comment?.toLowerCase().contains(query) ?? false) ||
      (page.outlineTitle?.toLowerCase().contains(query) ?? false) ||
      (!page.quill.controller.document.isEmpty() &&
          page.quill.controller.document.toPlainText().toLowerCase().contains(query));

  Widget _buildPageRow(BuildContext context, int index, EditorPage page, {required bool active}) {
    final canEditMetadata = _allowsPageAction(.tag);
    final showActions = active && _PageAction.values.any(_allowsPageAction);
    return KeyedSubtree(
      key: ObjectKey(page),
      child: Ink(
        color: active ? context.editorPanelSelected : null,
        child: Builder(builder: (rowContext) => Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              selected: active,
              label: _pageLabel(context, index),
              child: InkWell(
                onTap: () => widget.onJumpToPage(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 8),
                  child: Column(
                    children: [
                      Expanded(child: _PageThumbnail(coreInfo: widget.coreInfo, index: index)),
                      const SizedBox(height: 4),
                      ExcludeSemantics(child: Text('${index + 1}')),
                      if (page.tag case final tag?) Text(
                        tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (canEditMetadata && (active || page.tag != null))
              PositionedDirectional(
                start: 0,
                top: 5,
                child: IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: page.tag ?? context.panelText('Add page tag', '添加页面标签'),
                  icon: const Icon(Icons.local_offer_outlined, size: 17),
                  onPressed: () => _onPageAction(.tag, page),
                ),
              ),
            if (showActions)
              Positioned(
                left: 0,
                bottom: 0,
                child: SizedBox(
                  width: 33,
                  height: 31,
                  child: IconButton(
                    icon: const Icon(Icons.more_vert, size: 20),
                    tooltip: context.panelText('More page actions', '更多页面操作'),
                    style: IconButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () async {
                      final action = await _showPageActions(
                        rowContext,
                        enabled: _allowsPageAction,
                      );
                      if (mounted && action != null) await _onPageAction(action, page);
                    },
                  ),
                ),
              ),
            const Align(alignment: Alignment.bottomCenter, child: Divider(height: 1)),
          ],
        )),
      ),
    );
  }

  bool _allowsPageAction(_PageAction action) {
    if (action == .export) return widget.onExportPage != null;
    if (widget.coreInfo.readOnly) return false;
    return switch (action) {
      .outline || .comment || .tag => widget.onMetadataChanged != null,
      .duplicate => widget.onDuplicatePage != null,
      .trash => widget.onTrashPage != null && widget.coreInfo.pages.length > 1,
      .export => widget.onExportPage != null,
    };
  }

  void _recordMetadata(EditorMetadataChange change) {
    if (!mounted) return;
    setState(() {});
    widget.onMetadataChanged?.call(change);
  }

  Future<void> _onPageAction(_PageAction action, EditorPage page) async {
    final index = widget.coreInfo.pages.indexOf(page);
    if (index < 0 || !_allowsPageAction(action)) return;
    switch (action) {
      case .outline:
        await _editPageField(
          page,
          title: context.panelText(
            'Add outline · Page ${index + 1}',
            '添加大纲 · 页码 ${index + 1}',
          ),
          currentValue: () => page.outlineTitle,
          apply: (value) => page.outlineTitle = value,
          requireValue: true,
        );
      case .comment:
        await editEditorPageComment(
          context,
          page: page,
          pageIndex: index,
          onChanged: _recordMetadata,
        );
      case .duplicate:
        widget.onDuplicatePage?.call(index);
      case .export:
        widget.onExportPage?.call(index);
      case .tag:
        await _editPageField(
          page,
          title: context.panelText('Page tag', '页面标签'),
          currentValue: () => page.tag,
          apply: (value) => page.tag = value,
        );
      case .trash:
        widget.onTrashPage?.call(index);
    }
  }

  Future<void> _editPageField(
    EditorPage page, {
    required String title,
    required String? Function() currentValue,
    required void Function(String?) apply,
    bool requireValue = false,
  }) async {
    final result = await _editMetadata(
      context,
      title: title,
      value: currentValue(),
      requireValue: requireValue,
    );
    if (result == null || !mounted || !widget.coreInfo.pages.contains(page)) return;
    final before = currentValue();
    final after = _nullable(result);
    if (before == after) return;
    final change = EditorMetadataChange(before: before, after: after, apply: apply);
    change.apply(after);
    _recordMetadata(change);
  }
}

String _pageLabel(BuildContext context, int index) =>
    context.panelText('Page ${index + 1}', '第 ${index + 1} 页');

String? _nullable(String input) => input.isEmpty ? null : input;

Future<void> showEditorPageTiles(
  BuildContext context, {
  required EditorCoreInfo coreInfo,
  required ValueListenable<int> currentPageIndex,
  required ValueChanged<int> onJumpToPage,
  required VoidCallback? onAddPage,
}) async {
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => Scaffold(
        backgroundColor: context.editorPanelBackground,
        appBar: AppBar(
          title: Text(context.panelText('Tiled thumbnails', '平铺缩略图')),
          centerTitle: true,
          actions: [
            if (onAddPage != null && !coreInfo.readOnly)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  onPressed: () => setState(onAddPage),
                  icon: const Icon(Icons.add, size: 20),
                  label: Text(context.panelText('Add page', '添加一页')),
                ),
              ),
          ],
        ),
        body: SafeArea(child: ValueListenableBuilder(
          valueListenable: currentPageIndex,
          builder: (context, current, _) => GridView.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 178,
              mainAxisExtent: 202,
              crossAxisSpacing: 12,
              mainAxisSpacing: 14,
            ),
            padding: const EdgeInsets.all(16),
            itemCount: coreInfo.pages.length,
            itemBuilder: (context, index) => Semantics(
              key: ObjectKey(coreInfo.pages[index]),
              selected: index == current,
              label: _pageLabel(context, index),
              child: Ink(
                decoration: BoxDecoration(
                  color: index == current ? context.editorPanelSelected : null,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    Navigator.pop(context);
                    onJumpToPage(index);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(7),
                    child: Column(
                      children: [
                        Expanded(child: _PageThumbnail(coreInfo: coreInfo, index: index)),
                        const SizedBox(height: 4),
                        ExcludeSemantics(child: Text('${index + 1}')),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        )),
      ),
    ),
  ));
}

class _PageThumbnail extends StatefulWidget {
  const _PageThumbnail({required this.coreInfo, required this.index});

  final EditorCoreInfo coreInfo;
  final int index;

  @override
  State<_PageThumbnail> createState() => _PageThumbnailState();
}

class _PageThumbnailState extends State<_PageThumbnail> {
  late EditorPage _page;
  late QuillStruct _quill;
  StreamSubscription<dynamic>? _quillChanges;

  @override
  void initState() {
    super.initState();
    _listenToPage();
  }

  @override
  void didUpdateWidget(covariant _PageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(_page, widget.coreInfo.pages[widget.index])) {
      _releasePage();
      _listenToPage();
    }
  }

  void _listenToPage() {
    _page = widget.coreInfo.pages[widget.index];
    final source = _page.quill.controller;
    _quill = _page.quill.cloneForScreenshot();
    _quillChanges = source.document.changes.listen((_) {
      final previous = _quill;
      setState(() => _quill = _page.quill.cloneForScreenshot());
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    });
  }

  void _releasePage() {
    unawaited(_quillChanges?.cancel());
    _quill.dispose();
  }

  @override
  void dispose() {
    _releasePage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = _page.size;
    return ExcludeSemantics(
      child: ExcludeFocus(
        child: IgnorePointer(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fitted = applyBoxFit(BoxFit.contain, size, constraints.biggest);
              return FittedBox(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: InnerCanvas(
                    key: ObjectKey(_quill),
                    pageIndex: widget.index,
                    redrawPageListenable: _page,
                    width: size.width,
                    height: size.height,
                    coreInfo: widget.coreInfo,
                    currentStroke: null,
                    currentStrokeDetectedShape: null,
                    currentSelection: null,
                    currentToolIsSelect: false,
                    currentScale: fitted.destination.width / size.width,
                    showPageIndicator: false,
                    previewQuill: _quill,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
