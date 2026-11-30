import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/home/reference_home_style.dart';
import 'package:saber/components/home/reference_note_creation.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/components/home/sync_indicator.dart';

class PreviewCard extends StatelessWidget {
  const PreviewCard({
    super.key,
    required this.name,
    required this.list,
    required this.onOpen,
    required this.onMore,
    this.onSelect,
    this.selected = false,
    this.selecting = false,
    this.document,
    this.folderColor,
  });

  final String name;
  final bool list, selecting, selected;
  final VoidCallback? onOpen, onSelect;
  final ValueChanged<BuildContext> onMore;
  final ReferenceDocument? document;
  final Color? folderColor;

  static final _dateFormat = DateFormat('yy/MM/dd');

  @override
  Widget build(BuildContext context) {
    final note = document;
    final pageCount = note?.pages;
    final date = note?.created;
    final metadata = [
      if (pageCount != null)
        Text(Localizations.localeOf(context).languageCode == 'zh'
            ? '$pageCount页'
            : '$pageCount ${pageCount == 1 ? 'page' : 'pages'}'),
      if (date != null) Text(_dateFormat.format(date)),
    ];
    final title = Text(name, maxLines: 2, overflow: TextOverflow.ellipsis);
    final more = Builder(builder: (anchor) => IconButton(
      tooltip: homeLabel(anchor, 'More actions for $name', '$name · 更多操作'),
      onPressed: () => onMore(anchor),
      icon: Icon(list ? Icons.more_horiz : Icons.more_vert, size: 17),
    ));
    final checkbox = Checkbox(
      value: selected,
      visualDensity: VisualDensity.compact,
      onChanged: (_) => onSelect?.call(),
    );
    final cover = _Cover(document: note, folderColor: folderColor);
    final style = DefaultTextStyle.of(context).style.copyWith(color: homeMuted, fontSize: 12);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final coverWidth = screenWidth <= 660 ? 92.0 : (screenWidth * .0804).clamp(72.0, 126.0);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
      side: selected ? const BorderSide(color: homeAccent) : BorderSide.none,
    );
    return Builder(builder: (anchor) => Semantics(
      selected: selecting ? selected : null,
      child: Material(
        color: selected ? const Color(0xff23303a) : Colors.transparent,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: selecting ? onSelect : onOpen,
          onLongPress: onSelect,
          onSecondaryTap: () => onMore(anchor),
          child: list
              ? Container(
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: homeDivider))),
                  padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
                  child: Row(children: [
                    if (selecting && onSelect != null) checkbox,
                    SizedBox(width: 34, height: 48, child: cover),
                    const SizedBox(width: 14),
                    Expanded(child: title),
                    if (metadata.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: DefaultTextStyle(
                          style: style,
                          child: Wrap(spacing: 16, runSpacing: 3, alignment: WrapAlignment.end, children: metadata),
                        ),
                      ),
                    if (!selecting || onSelect == null) more,
                  ]),
                )
              : Column(children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: coverWidth, maxHeight: coverWidth * 178 / 126),
                            child: AspectRatio(aspectRatio: 126 / 178, child: cover),
                          ),
                        ),
                        if (selecting && onSelect != null)
                          PositionedDirectional(top: 0, start: 0, child: checkbox),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 42),
                    child: Stack(alignment: Alignment.center, children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center),
                      ),
                      if (!selecting || onSelect == null)
                        PositionedDirectional(
                          end: -7,
                          child: SizedBox.square(dimension: 34, child: more),
                        ),
                    ]),
                  ),
                  SizedBox(
                    height: 27,
                    child: Row(children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          child: DefaultTextStyle(style: style, child: Wrap(
                            spacing: 8,
                            runSpacing: 2,
                            alignment: metadata.length == 1 ? WrapAlignment.center : WrapAlignment.spaceBetween,
                            children: metadata,
                          )),
                        ),
                      ),
                    ]),
                  ),
                ]),
        ),
      ),
    ));
  }
}

class _Cover extends StatelessWidget {
  const _Cover({this.document, this.folderColor});

  final ReferenceDocument? document;
  final Color? folderColor;

  @override
  Widget build(BuildContext context) {
    final note = document;
    if (note == null) {
      return LayoutBuilder(builder: (context, constraints) => ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: ColoredBox(
          color: const Color(0xff323745),
          child: Icon(
            Icons.folder_outlined,
            size: constraints.maxWidth * .53,
            color: folderColor ?? const Color(0xffc9d9ee),
          ),
        ),
      ));
    }
    final cover = note.cover;
    final preview = note.preview;
    final fallback = HomePaperPreview(color: note.color ?? homePaper, pattern: note.pattern);
    return Stack(fit: StackFit.expand, children: [
      if (cover != null)
        ClipRRect(borderRadius: BorderRadius.circular(3), child: ColoredBox(color: cover))
      else if (preview != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: ColoredBox(
            color: note.color ?? homePaper,
            child: Image.file(
              preview,
              key: ObjectKey(note),
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              cacheWidth: 320,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
          ),
        )
      else
        fallback,
      if (note.pdf)
        const PositionedDirectional(
          bottom: 3,
          start: 3,
          child: DecoratedBox(
            decoration: BoxDecoration(color: Color(0xff783e31), borderRadius: BorderRadius.all(Radius.circular(3))),
            child: Padding(padding: EdgeInsets.symmetric(horizontal: 3, vertical: 2), child: Text('PDF', style: TextStyle(fontSize: 9, color: Colors.white))),
          ),
        ),
      if (!note.inTrash) SyncIndicator(filePath: note.path),
    ]);
  }
}
