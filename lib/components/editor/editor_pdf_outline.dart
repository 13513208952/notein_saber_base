part of 'editor_page_overview.dart';

class _OutlineSource {
  new(this.image);

  final PdfEditorImage image;
  final pageIndices = <int, int>{};
}

class _PageOutline extends StatefulWidget {
  const new({
    super.key,
    required this.pages,
    required this.currentPageIndex,
    required this.query,
    required this.onJumpToPage,
    required this.cachedOutlines,
  });

  final List<EditorPage> pages;
  final ValueListenable<int> currentPageIndex;
  final String query;
  final ValueChanged<int> onJumpToPage;
  final Map<Object, Future<List<PdfOutlineNode>?>> cachedOutlines;

  @override
  State<_PageOutline> createState() => _PageOutlineState();
}

class _PageOutlineState extends State<_PageOutline> {
  final _expanded = Set<PdfOutlineNode>.identity();
  var _sources = <Object, _OutlineSource>{};
  Future<List<List<PdfOutlineNode>?>>? _bookmarks;

  @override
  void initState() {
    super.initState();
    _updateSources();
  }

  @override
  void didUpdateWidget(covariant _PageOutline oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateSources();
  }

  void _updateSources() {
    final sources = <Object, _OutlineSource>{};
    for (var i = 0; i < widget.pages.length; i++) {
      final page = widget.pages[i];
      void addImage(EditorImage? image) {
        if (image is! PdfEditorImage) return;
        final Object sourceKey = image.pdfFile?.path ?? image.pdfBytes ?? image;
        final source = sources.putIfAbsent(sourceKey, () => _OutlineSource(image));
        // pdfrx page numbers are one-based; the Saber page may have moved.
        source.pageIndices.putIfAbsent(image.pdfPage + 1, () => i);
      }

      addImage(page.backgroundImage);
      for (final image in page.images) {
        addImage(image);
      }
    }
    final sameSources = listEquals(_sources.keys.toList(), sources.keys.toList());
    widget.cachedOutlines.removeWhere((key, _) => !sources.containsKey(key));
    _sources = sources;
    if (sameSources) return;
    _bookmarks = Future.wait([
      for (final MapEntry(:key, :value) in sources.entries)
        widget.cachedOutlines.putIfAbsent(key, () => _readOutline(value.image)),
    ]);
  }

  static Future<List<PdfOutlineNode>?> _readOutline(PdfEditorImage image) async {
    try {
      final file = image.pdfFile;
      final bytes = image.pdfBytes;
      final document = bytes != null
          ? await PdfDocument.openData(
              bytes,
              sourceName: file?.path,
              useProgressiveLoading: true,
            )
          : await PdfDocument.openFile(file!.path, useProgressiveLoading: true);
      try {
        return await document.loadOutline();
      } finally {
        await document.dispose();
      }
    } catch (error, stack) {
      PdfEditorImage.log.warning('Could not load PDF bookmarks', error, stack);
      return null;
    }
  }

  List<({PdfOutlineNode node, int depth, int? pageIndex, bool expanded})>
  _visibleNodes(List<PdfOutlineNode> roots, _OutlineSource source) {
    final rows = <({PdfOutlineNode node, int depth, int? pageIndex, bool expanded})>[];
    final query = widget.query;
    bool visit(PdfOutlineNode node, int depth, {required bool ancestorMatches}) {
      final pageIndex = source.pageIndices[node.dest?.pageNumber];
      final hasQuery = query.isNotEmpty;
      final selfMatches = !hasQuery ||
          node.title.toLowerCase().contains(query) ||
          (pageIndex != null && '${pageIndex + 1}'.contains(query));
      final expanded = hasQuery || _expanded.contains(node);
      final start = rows.length;
      rows.add((node: node, depth: depth, pageIndex: pageIndex, expanded: expanded));
      if (expanded) {
        for (final child in node.children) {
          visit(child, depth + 1, ancestorMatches: ancestorMatches || selfMatches);
        }
      }
      if (selfMatches || ancestorMatches || rows.length > start + 1) return true;
      rows.removeLast();
      return false;
    }

    for (final node in roots) {
      visit(node, 0, ancestorMatches: false);
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.query;
    final custom = <({String title, int pageIndex})>[];
    for (var i = 0; i < widget.pages.length; i++) {
      final title = widget.pages[i].outlineTitle;
      if (title != null &&
          (query.isEmpty || title.toLowerCase().contains(query) || '${i + 1}'.contains(query))) {
        custom.add((title: title, pageIndex: i));
      }
    }
    return FutureBuilder(
      future: _sources.isEmpty ? null : _bookmarks,
      builder: (context, snapshot) {
        // Do not reuse old destinations while a changed PDF source is loading.
        final outlines = snapshot.connectionState == ConnectionState.done
            ? snapshot.data ?? const <List<PdfOutlineNode>?>[]
            : const <List<PdfOutlineNode>?>[];
        final rows = <Widget Function(int)>[];
        if (custom.isNotEmpty && _sources.isNotEmpty) {
          rows.add((_) => _groupHeader(context, context.panelText('Page outline', '页面大纲')));
        }
        for (final entry in custom) {
          rows.add((current) => _buildRow(
            context,
            title: entry.title,
            pageIndex: entry.pageIndex,
            current: current,
          ));
        }
        final sources = _sources.values.toList();
        for (var i = 0; i < outlines.length; i++) {
          final outline = outlines[i];
          if (outline == null || outline.isEmpty) continue;
          final nodes = _visibleNodes(outline, sources[i]);
          if (nodes.isEmpty) continue;
          if (outlines.length > 1) {
            final label = 'PDF ${i + 1}';
            rows.add((_) => _groupHeader(context, label));
          } else if (custom.isNotEmpty) {
            rows.add((_) => _groupHeader(context, context.panelText('PDF bookmarks', 'PDF 书签')));
          }
          for (final row in nodes) {
            rows.add((current) => _buildRow(
              context,
              title: row.node.title,
              depth: row.depth,
              pageIndex: row.pageIndex,
              current: current,
              expanded: row.expanded,
              onToggle: row.node.children.isNotEmpty && query.isEmpty
                  ? () => setState(() {
                      if (!_expanded.remove(row.node)) _expanded.add(row.node);
                    })
                  : null,
            ));
          }
        }
        if (outlines.contains(null)) {
          rows.add((_) => Padding(
            padding: const EdgeInsets.all(12),
            child: Text(context.panelText(
              'Some PDF bookmarks could not be loaded.',
              '无法加载部分 PDF 文档书签。',
            )),
          ));
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          rows.add((_) => const Center(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox.square(dimension: 24, child: CircularProgressIndicator()),
            ),
          ));
        }
        if (rows.isEmpty) {
          return EditorPanelEmpty(query.isEmpty
              ? context.panelText('No outline entries.', '暂无大纲')
              : context.panelText('No matching outline entries.', '没有匹配的大纲'));
        }
        return ValueListenableBuilder(
          valueListenable: widget.currentPageIndex,
          builder: (context, current, _) => ListView.builder(
            padding: EdgeInsets.zero,
            itemCount: rows.length,
            itemBuilder: (context, i) => rows[i](current),
          ),
        );
      },
    );
  }

  Widget _groupHeader(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    child: Text(label, style: Theme.of(context).textTheme.labelMedium),
  );

  Widget _buildRow(
    BuildContext context, {
    required String title,
    required int? pageIndex,
    required int current,
    int depth = 0,
    bool expanded = false,
    VoidCallback? onToggle,
  }) {
    final active = pageIndex == current;
    final toggleLabel = expanded
        ? context.panelText('Collapse bookmarks', '收起书签')
        : context.panelText('Expand bookmarks', '展开书签');
    return Column(
      children: [
        Semantics(
          selected: active,
          child: Ink(
            color: active ? context.editorPanelSelected : null,
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: 8 + depth.clamp(0, 4) * 13.0,
                end: 6,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: switch (pageIndex) {
                        final int index => () => widget.onJumpToPage(index),
                        null => onToggle,
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 46),
                        child: Row(
                          children: [
                            Expanded(child: Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            )),
                            if (pageIndex case final index?) ...[
                              const SizedBox(width: 6),
                              Text('${index + 1}', style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (onToggle != null)
                    Semantics(
                      expanded: expanded,
                      child: IconButton(
                        tooltip: toggleLabel,
                        icon: Icon(expanded ? Icons.expand_more : Icons.chevron_right),
                        onPressed: onToggle,
                        style: IconButton.styleFrom(padding: EdgeInsets.zero),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
