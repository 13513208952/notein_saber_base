part of 'editor_page_overview.dart';

enum _PageAction {
  outline,
  comment,
  duplicate,
  export,
  tag,
  trash;

  IconData get icon => switch (this) {
    .outline => Icons.format_list_bulleted,
    .comment => Icons.chat_bubble_outline,
    .duplicate => Icons.copy_outlined,
    .export => Icons.ios_share,
    .tag => Icons.new_label_outlined,
    .trash => Icons.delete_outline,
  };

  String label(BuildContext context) => switch (this) {
    .outline => context.panelText('Add to outline', '添加至大纲'),
    .comment => context.panelText('Add note', '添加备注'),
    .duplicate => context.panelText('Duplicate', '复制'),
    .export => context.panelText('Export and share', '导出并分享'),
    .tag => context.panelText('Tag this page', '为本页添加标签'),
    .trash => context.panelText('Move to Trash', '移入回收站'),
  };
}

Future<_PageAction?> _showPageActions(
  BuildContext rowContext, {
  required bool Function(_PageAction) enabled,
}) {
  final navigator = Navigator.of(rowContext, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final row = rowContext.findRenderObject()! as RenderBox;
  final rowTopLeft = row.localToGlobal(Offset.zero, ancestor: overlay);
  final safe = MediaQuery.paddingOf(navigator.context);
  const screenGap = 8.0;
  const panelGap = 14.0;
  final width = (overlay.size.width - safe.horizontal - 2 * screenGap)
      .clamp(0.0, 245.0).toDouble();
  final minLeft = safe.left + screenGap;
  final maxLeft = overlay.size.width - safe.right - screenGap - width;
  // The point of reference is the row, not the button at its bottom. Give
  // the route a full-width anchor so it lands at this x in either grow direction.
  final left = (rowTopLeft.dx - panelGap - width)
      .clamp(minLeft, maxLeft < minLeft ? minLeft : maxLeft).toDouble();
  final position = RelativeRect.fromSize(
    Rect.fromLTWH(left, rowTopLeft.dy, width, 0),
    overlay.size,
  );
  final dark = Theme.brightnessOf(rowContext) == Brightness.dark;
  final trashColor = dark ? const Color(0xffeea2b0) : const Color(0xffa82749);
  return showMenu<_PageAction>(
    context: rowContext,
    useRootNavigator: true,
    position: position,
    constraints: BoxConstraints.tightFor(width: width),
    menuPadding: const EdgeInsets.symmetric(vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    color: rowContext.editorPanelBackground,
    surfaceTintColor: Colors.transparent,
    elevation: 4,
    popUpAnimationStyle: MediaQuery.disableAnimationsOf(rowContext)
        ? AnimationStyle.noAnimation
        : null,
    items: [
      for (final action in _PageAction.values)
        PopupMenuItem(
          value: action,
          enabled: enabled(action),
          height: 61,
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Row(
            children: [
              Icon(
                action.icon,
                size: 22,
                color: action == .trash && enabled(action) ? trashColor : null,
              ),
              const SizedBox(width: 15),
              Expanded(child: Text(
                action.label(rowContext),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: action == .trash && enabled(action)
                    ? TextStyle(color: trashColor)
                    : null,
              )),
            ],
          ),
        ),
    ],
  );
}

Future<bool> editEditorPageComment(
  BuildContext context, {
  required EditorPage page,
  required int pageIndex,
  required ValueChanged<EditorMetadataChange> onChanged,
}) async {
  final result = await _editMetadata(
    context,
    title: context.panelText(
      'Add note · Page ${pageIndex + 1}',
      '添加备注 · 页码 ${pageIndex + 1}',
    ),
    value: page.comment,
    requireValue: true,
  );
  if (result == null || !context.mounted || page.comment == result) return false;
  final edit = EditorMetadataChange(
    before: page.comment,
    after: result,
    apply: (value) => page.comment = value,
  );
  edit.apply(edit.after);
  onChanged(edit);
  return true;
}

Future<String?> _editMetadata(
  BuildContext context, {
  required String title,
  required String? value,
  bool requireValue = false,
}) => showDialog<String>(
  context: context,
  builder: (context) => _MetadataDialog(
    title: title,
    value: value,
    requireValue: requireValue,
  ),
);

class _MetadataDialog extends StatefulWidget {
  const _MetadataDialog({required this.title, this.value, required this.requireValue});

  final String title;
  final String? value;
  final bool requireValue;

  @override
  State<_MetadataDialog> createState() => _MetadataDialogState();
}

class _MetadataDialogState extends State<_MetadataDialog> {
  late final _controller = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (!widget.requireValue || value.isNotEmpty) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: context.editorPanelBackground,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
    actionsPadding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
    title: Text(
      widget.title,
      style: Theme.of(context).textTheme.titleMedium,
    ),
    content: SizedBox(
      width: 410,
      child: TextField(
        autofocus: true,
        controller: _controller,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          hintText: widget.requireValue ? context.panelText('Enter title', '请输入标题') : null,
          isDense: true,
          filled: true,
          fillColor: context.editorPanelInput,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
        ),
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(t.common.cancel)),
      ValueListenableBuilder(
        valueListenable: _controller,
        builder: (context, value, _) => FilledButton(
          onPressed: widget.requireValue && value.text.trim().isEmpty ? null : _submit,
          child: Text(context.panelText('Confirm', '确定')),
        ),
      ),
    ],
  );
}
