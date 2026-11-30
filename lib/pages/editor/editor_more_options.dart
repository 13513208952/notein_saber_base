part of 'editor.dart';

enum _MoreOptionsPage { main, toolbar, template }

extension on EditorState {
  Future<void> _showMoreOptions() async {
    final anchor = _moreAnchor.currentContext?.findRenderObject();
    if (anchor is! RenderBox || !anchor.hasSize) return;
    final corner = anchor.localToGlobal(anchor.size.bottomRight(Offset.zero));
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 80),
      pageBuilder: (context, animation, _) => _EditorMoreOptions(
        anchor: corner,
        editor: this,
        scale: animation.drive(
          Tween(begin: .96, end: 1.0).chain(CurveTween(curve: Curves.easeOut)),
        ),
      ),
      transitionBuilder: (context, animation, _, child) {
        final progress = animation.drive(CurveTween(curve: Curves.easeOut));
        return FadeTransition(opacity: progress, child: child);
      },
    );
  }
}

class _EditorMoreOptions extends StatefulWidget {
  const _EditorMoreOptions({
    required this.anchor,
    required this.editor,
    required this.scale,
  });
  final Offset anchor;
  final EditorState editor;
  final Animation<double> scale;

  @override
  State<_EditorMoreOptions> createState() => _EditorMoreOptionsState();
}

class _EditorMoreOptionsState extends State<_EditorMoreOptions> {
  _MoreOptionsPage _page = .main;
  EditorState get _editor => widget.editor;

  void _show(_MoreOptionsPage page) => setState(() => _page = page);

  VoidCallback _run(VoidCallback action) => () {
    Navigator.of(context).pop();
    if (_editor.mounted) action();
  };

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final width = math.min(
      viewport.width - 16,
      (viewport.width * .1914).clamp(245.0, 300.0),
    );
    final top = widget.anchor.dy + 4;
    final height = math.max(
      0.0,
      math.min(viewport.height * .833, viewport.height - top - safe.bottom - 8),
    );
    final left = (widget.anchor.dx + 4 - width)
        .clamp(8.0, math.max(8.0, viewport.width - width - 8))
        .toDouble();
    final direction = _page == .main ? -1.0 : 1.0;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 94);
    return Stack(
      children: [
        Positioned(
          top: top,
          left: left,
          width: width,
          child: ScaleTransition(
            scale: widget.scale,
            alignment: Alignment.topRight,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height),
              child: Theme(
                data: ThemeData.dark(useMaterial3: true),
                child: Material(
                  color: const Color(0xff1e1e1e),
                  elevation: 7,
                  borderRadius: BorderRadius.circular(9),
                  clipBehavior: Clip.hardEdge,
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_page),
                    tween: Tween(begin: 0, end: 1),
                    duration: _firstFrame ? Duration.zero : duration,
                    curve: Curves.easeOutCubic,
                    builder: (context, progress, child) => Transform.translate(
                      offset: Offset(
                        .55 * width * (1 - progress) * direction,
                        0,
                      ),
                      child: Opacity(opacity: .4 + .6 * progress, child: child),
                    ),
                    child: _page == .main
                        ? _mainOptions(context)
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _option(
                                context,
                                Icons.chevron_left,
                                _page == .toolbar
                                    ? context.panelText(
                                        'Toolbar settings',
                                        '工具栏设置',
                                      )
                                    : context.panelText(
                                        'Change template',
                                        '修改模板',
                                      ),
                                () => _show(.main),
                              ),
                              const Divider(
                                height: 1,
                                color: Color(0xff353535),
                              ),
                              Flexible(
                                child: _page == .toolbar
                                    ? const ReferenceToolbarOptions()
                                    : _templates(context),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  bool _firstFrame = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _firstFrame = false);
  }

  Widget _option(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback? action, {
    IconData? status,
  }) => InkWell(
    onTap: action,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: (MediaQuery.sizeOf(context).height * .064).clamp(44.0, 61.0),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(19, 6, 22, 6),
        child: Row(
          children: [
            Icon(
              icon,
              size: 19,
              color: action == null ? Colors.white38 : Colors.white,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: action == null ? Colors.white38 : Colors.white,
                ),
              ),
            ),
            if (status != null) Icon(status, size: 18, color: Colors.white),
          ],
        ),
      ),
    ),
  );

  Widget _section(String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Divider(height: 1, color: Color(0xff353535)),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 13, 18, 4),
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, color: Colors.white54),
        ),
      ),
    ],
  );

  Widget _mainOptions(BuildContext context) {
    final editable = _editor._canEdit;
    final reading = _editor._reading;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: [
        _option(
          context,
          Icons.tune,
          context.panelText('Toolbar settings', '工具栏设置'),
          () => _show(.toolbar),
          status: Icons.chevron_right,
        ),
        _section(context.panelText('Page', '页面')),
        _option(
          context,
          Icons.note_add_outlined,
          t.editor.menu.insertPage,
          editable
              ? _run(() => _editor._appendPage(_editor.currentPageIndex))
              : null,
        ),
        _option(
          context,
          Icons.texture,
          context.panelText('Change template', '修改模板'),
          editable ? () => _show(.template) : null,
          status: Icons.chevron_right,
        ),
        _option(
          context,
          Icons.grid_view,
          t.editor.pages,
          _run(_editor._showPageManager),
        ),
        _section(context.panelText('View', '视图')),
        _option(
          context,
          Icons.edit_outlined,
          context.panelText('Writing mode', '书写模式'),
          _editor.coreInfo.readOnly
              ? null
              : _run(() {
                  _editor._reading = false;
                  _editor._setState();
                }),
          status: reading ? null : Icons.check,
        ),
        _option(
          context,
          Icons.visibility_outlined,
          context.panelText('Reading mode', '阅读模式'),
          _run(() {
            if (_editor.currentTool == Tool.textEditing) _editor._toggleText();
            _editor._reading = true;
            _editor._setState();
          }),
          status: reading ? Icons.check : null,
        ),
        _option(
          context,
          Icons.vertical_split_outlined,
          context.panelText('Split view', '分屏'),
          _editor._workspace._canSplit
              ? _run(_editor._workspace._toggleSplit)
              : null,
          status: _editor._workspace._isSplit ? Icons.check : null,
        ),
        _option(
          context,
          Icons.fullscreen,
          t.editor.toolbar.fullscreen,
          _run(_editor._toggleFullscreen),
        ),
        _section(context.panelText('Document', '文档')),
        _option(
          context,
          Icons.ios_share,
          context.panelText('Export document', '导出文档'),
          _run(_editor._showExport),
        ),
        if (_editor.widget.customTitle == null)
          _option(
            context,
            Icons.drive_file_rename_outline,
            context.panelText('Rename', '重命名'),
            editable && _editor.coreInfo.filePath.isNotEmpty
                ? _run(_editor._showRename)
                : null,
          ),
        _option(
          context,
          Icons.content_paste,
          MaterialLocalizations.of(context).pasteButtonLabel,
          editable ? _run(_editor.paste) : null,
        ),
        _option(
          context,
          Icons.settings_outlined,
          t.home.tabs.settings,
          _run(_editor._openEditorSettings),
        ),
      ],
    );
  }

  Widget _templates(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.symmetric(vertical: 6),
    children: [
      _section(context.panelText('Paper color', '纸张颜色')),
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
        child: Wrap(
          children: [
            for (final (english, chinese, color) in referencePaperColors)
              IconButton(
                tooltip: context.panelText(english, chinese),
                isSelected: color == _editor.coreInfo.backgroundColor,
                visualDensity: VisualDensity.compact,
                icon: ReferencePaperSwatch(color, selected: false),
                selectedIcon: ReferencePaperSwatch(color, selected: true),
                onPressed: !_editor._canEdit
                    ? null
                    : () {
                        _editor._setPaperColor(color);
                        setState(() {});
                      },
              ),
          ],
        ),
      ),
      for (final pattern in const [
        CanvasBackgroundPattern.none,
        CanvasBackgroundPattern.lined,
        CanvasBackgroundPattern.grid,
        CanvasBackgroundPattern.dots,
      ])
        _option(
          context,
          Icons.texture,
          pattern.localizedName,
          _run(() => _editor._setPaperPattern(pattern)),
          status: pattern == _editor.coreInfo.backgroundPattern
              ? Icons.check
              : null,
        ),
      _option(
        context,
        Icons.tune,
        context.panelText('More paper options', '更多纸张选项'),
        _run(_editor._showPaperOptions),
      ),
    ],
  );
}
