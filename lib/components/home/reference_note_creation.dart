import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/components/home/reference_home_style.dart';
import 'package:saber/components/home/reference_note_actions.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/data/editor/document_import.dart';
import 'package:sbn/canvas_background_pattern.dart';

const _blue = Color(0xff0785f4);
const _cream = Color(0xffffe8b8);

enum _CreateAction { standard, folder, pdf, ppt, doc, excel, epub, photo, saber }

enum _TemplateFace { cover, paper }

Future<String?> createStandardReferenceNote(BuildContext context, String folder) async {
  final theme = referenceHomeTheme(context);
  await ReferenceNoteStorage.ready();
  final defaultPath = await FileManager.newFilePath(folder == '/' ? '/' : '$folder/');
  if (!context.mounted) return null;
  final last = ReferenceNoteStorage.lastTemplate;
  final draft = await Navigator.of(context).push<_NoteDraft>(MaterialPageRoute(
    builder: (_) => Theme(
      data: theme,
      child: _TemplatePage(
        defaultTitle: p.posix.basename(defaultPath),
        initial: _NoteDraft(
          title: '', color: last?.paper ?? _cream,
          pattern: last?.pattern ?? .none, landscape: last?.landscape ?? false,
          cover: last?.cover,
        ),
      ),
    ),
    fullscreenDialog: true,
  ));
  if (draft == null) return null;
  final path = await _createNote(folder, draft);
  ReferenceNoteStorage.rememberTemplate(
    paper: draft.color, pattern: draft.pattern,
    landscape: draft.landscape, cover: draft.cover,
  );
  return path;
}

Future<String> createQuickReferenceNote(BuildContext context, String folder) => _createNote(
  folder,
  const _NoteDraft(title: '', color: homePaper),
);

Future<String> _createNote(String folder, _NoteDraft draft) async {
  final prefix = folder == '/' ? '/' : '$folder/';
  final path = draft.title.isEmpty
      ? await FileManager.newFilePath(prefix)
      : await ReferenceNoteStorage.uniquePath('$prefix${draft.title}');
  if (Editor.isReservedPath(path)) throw ArgumentError.value(draft.title);
  final note = await EditorCoreInfo.loadFromFilePath(path);
  try {
    note.backgroundColor = draft.color;
    note.backgroundPattern = draft.pattern;
    note.pages.add(EditorPage(size: EditorPage.normalizePageSize(
      draft.landscape ? 297 : 210, draft.landscape ? 210 : 297,
    )));
    final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
    await FileManager.writeFile('$path${Editor.extension}', bytes, awaitWrite: true);
  } finally {
    note.dispose();
  }
  if (draft.cover != null) await ReferenceNoteStorage.recordCreated(path, cover: draft.cover);
  return path;
}

class HomeCreateButtons extends StatefulWidget {
  const HomeCreateButtons({super.key, required this.folder, required this.onFolder});

  final String folder;
  final Future<void> Function() onFolder;

  @override
  State<HomeCreateButtons> createState() => _HomeCreateButtonsState();
}

class _HomeCreateButtonsState extends State<HomeCreateButtons> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await referenceHomeOperation(context, action);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(String path) {
    if (!mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push<void>(RoutePaths.editFilePath(path));
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Editor(path: path)));
    }
  }

  Future<bool> _confirmRenderedPdf({required bool epub}) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(homeLabel(dialog, 'Import with original layout', '保留原排版导入')),
        content: Text(epub
            ? homeLabel(dialog,
                'Export a PDF from your EPUB reader, then select it here. Saber keeps the rendered pages rather than extracting the text.',
                '请先在 EPUB 阅读器中将原书导出为 PDF，再在这里选择该 PDF。Saber 保留渲染后的页面，不提取纯文本。')
            : homeLabel(dialog,
                'Export a PDF from the Office app, then select it here. This device cannot render Office files directly.',
                '此设备暂不能直接渲染 Office 文件。请先在 Office 应用中导出 PDF，再在这里选择该 PDF。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t.common.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(homeLabel(dialog, 'Choose PDF', '选择 PDF')),
          ),
        ],
      ),
    );
    return accepted ?? false;
  }

  Future<void> _import(String folder, _CreateAction action) async {
    final office = action == .ppt || action == .doc || action == .excel;
    final renderedPdf = action == .epub || (office && !canConvertOfficeLocally);
    if (renderedPdf && !await _confirmRenderedPdf(epub: action == .epub)) return;
    if (!mounted) return;
    final extensions = renderedPdf ? const ['pdf'] : switch (action) {
      _CreateAction.pdf => ['pdf'],
      _CreateAction.ppt => ['ppt', 'pptx'],
      _CreateAction.doc => ['doc', 'docx'],
      _CreateAction.excel => ['xls', 'xlsx'],
      _CreateAction.photo => ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
      _CreateAction.saber => ['sba', 'sbn2', 'sbn'],
      _ => throw ArgumentError.value(action),
    };
    final List<PlatformFile> files;
    if (action == .photo) {
      files = await FilePicker.pickFiles(type: .custom, allowedExtensions: extensions);
    } else {
      final picked = await FilePicker.pickFile(type: .custom, allowedExtensions: extensions);
      if (picked == null) return;
      files = [picked];
    }
    if (files.isEmpty || !mounted) return;
    final file = files.first;
    final prefix = folder == '/' ? '/' : '$folder/';
    final name = p.basenameWithoutExtension(file.name);
    if (FileManager.validateFilename(name) != null || Editor.isReservedPath('$prefix$name')) {
      throw ArgumentError.value(name);
    }
    if (action == _CreateAction.saber) {
      final source = file.path;
      if (source == null) throw const FormatException('No local copy of the native note');
      final path = await FileManager.importFile(source, prefix);
      if (path == null) throw const FormatException('Invalid native note');
      _open(path);
    } else {
      final path = await ReferenceNoteStorage.uniquePath('$prefix$name');
      try {
        await importReferenceDocument(path, files, photos: action == .photo);
      } catch (error, trace) {
        FileManager.log.warning('Cannot import ${file.name}', error, trace);
        if (!mounted) return;
        final message = office && !renderedPdf
            ? homeLabel(context, 'Could not render with LibreOffice. Check that it is installed, or export a PDF from Office first.',
                '无法使用 LibreOffice 渲染。请检查是否已安装，或先在 Office 中导出 PDF。')
            : homeLabel(context, 'Could not import file', '无法导入文件');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$message\n${file.name}')));
        return;
      }
      _open(path);
    }
  }

  Future<void> _menu(BuildContext anchor) async {
    final folder = widget.folder;
    final height = MediaQuery.sizeOf(context).height;
    final entryHeight = (height * .063).clamp(39.0, 61.0).toDouble();
    final choice = await showMenu<_CreateAction>(
      context: anchor,
      position: homePopupPosition(anchor),
      color: homePanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      constraints: const BoxConstraints.tightFor(width: 245),
      items: [
        _entry(_CreateAction.standard, Icons.description_outlined, homeLabel(context, 'Standard note', '标准笔记'), entryHeight),
        _entry(_CreateAction.folder, Icons.create_new_folder_outlined, t.home.newFolder.newFolder, entryHeight),
        const PopupMenuDivider(),
        _entry(Editor.canRasterPdf ? _CreateAction.pdf : null, Icons.picture_as_pdf_outlined, homeLabel(context, 'Import PDF', '导入PDF'), entryHeight, iconColor: const Color(0xffb9835e)),
        _entry(_CreateAction.ppt, Icons.slideshow_outlined, homeLabel(context, 'Import PowerPoint', '导入 PPT'), entryHeight, iconColor: const Color(0xffdb6949)),
        _entry(_CreateAction.doc, Icons.article_outlined, homeLabel(context, 'Import Word', '导入 DOC'), entryHeight, iconColor: const Color(0xff4384d8)),
        _entry(_CreateAction.excel, Icons.table_chart_outlined, homeLabel(context, 'Import Excel', '导入 Excel'), entryHeight, iconColor: const Color(0xff489b66)),
        _entry(_CreateAction.epub, Icons.menu_book_outlined, homeLabel(context, 'Import EPUB', '导入 EPUB'), entryHeight, iconColor: const Color(0xff8da72f)),
        _entry(null, Icons.file_present_outlined, homeLabel(context, 'Import CAJ', '导入CAJ'), entryHeight, iconColor: const Color(0xff70a240)),
        _entry(_CreateAction.photo, Icons.image_outlined, homeLabel(context, 'Import photos', '导入照片'), entryHeight),
        _entry(null, Icons.photo_camera_outlined, homeLabel(context, 'Take a photo', '拍照导入'), entryHeight),
        _entry(_CreateAction.saber, Icons.drive_folder_upload_outlined, homeLabel(context, 'Import native note', '导入原生格式'), entryHeight),
      ],
    );
    if (!mounted || choice == null) return;
    await _run(() async {
      switch (choice) {
        case _CreateAction.standard:
          final path = await createStandardReferenceNote(context, folder);
          if (path != null) _open(path);
        case _CreateAction.folder:
          await widget.onFolder();
        case _CreateAction.pdf || _CreateAction.ppt || _CreateAction.doc ||
            _CreateAction.excel || _CreateAction.epub || _CreateAction.photo || _CreateAction.saber:
          await _import(folder, choice);
      }
    });
  }

  PopupMenuItem<_CreateAction> _entry(_CreateAction? action, IconData icon, String label, double height, {Color? iconColor}) => PopupMenuItem(
    value: action,
    enabled: action != null,
    height: height,
    child: Row(children: [Icon(icon, size: 22, color: iconColor), const SizedBox(width: 16), Flexible(child: Text(label))]),
  );

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 52,
          child: FloatingActionButton(
            heroTag: null,
            tooltip: homeLabel(context, 'Quick note', '快速笔记'),
            backgroundColor: const Color(0xffe9e7ff),
            foregroundColor: const Color(0xff151520),
            shape: const CircleBorder(),
            onPressed: _busy ? null : () => _run(() async => _open(await createQuickReferenceNote(context, widget.folder))),
            child: const Icon(Icons.edit_outlined),
          ),
        ),
        SizedBox(height: (height * .052).clamp(18.0, 52.0).toDouble()),
        Builder(builder: (anchor) => SizedBox.square(
          dimension: 71,
          child: FloatingActionButton(
            heroTag: null,
            tooltip: homeLabel(context, 'New', '新建'),
            backgroundColor: const Color(0xff3f50f5),
            foregroundColor: Colors.white,
            shape: const CircleBorder(),
            onPressed: _busy ? null : () => _menu(anchor),
            child: _busy
                ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.add, size: 28),
          ),
        )),
      ],
    );
  }
}

class _NoteDraft {
  const _NoteDraft({required this.title, required this.color, this.pattern = CanvasBackgroundPattern.none, this.landscape = false, this.cover});

  final String title;
  final Color color;
  final CanvasBackgroundPattern pattern;
  final bool landscape;
  final Color? cover;
}

const _paperColors = [
  ('Cream', '米色', _cream),
  ('White', '白色', homePaper),
  ('Mist', '雾青', Color(0xffe8f0ee)),
  ('Gray', '浅灰', Color(0xffe8e4e5)),
  ('Dark', '深色', Color(0xff292929)),
];

const _patternGroups = [
  ('Basic', '基本', [CanvasBackgroundPattern.none, CanvasBackgroundPattern.lined, CanvasBackgroundPattern.grid, CanvasBackgroundPattern.dots]),
  ('Column and margin', '分栏与页边距', [CanvasBackgroundPattern.collegeLtr, CanvasBackgroundPattern.cornell]),
  ('Music', '乐谱', [CanvasBackgroundPattern.staffs, CanvasBackgroundPattern.tablature]),
];

String _patternName(BuildContext context, CanvasBackgroundPattern pattern) => switch (pattern) {
  CanvasBackgroundPattern.none => homeLabel(context, 'Blank', '空白'),
  CanvasBackgroundPattern.lined => homeLabel(context, 'Ruled', '横线'),
  CanvasBackgroundPattern.grid => homeLabel(context, 'Grid', '方格'),
  CanvasBackgroundPattern.dots => homeLabel(context, 'Dots', '点阵'),
  CanvasBackgroundPattern.collegeLtr => homeLabel(context, 'Margin ruled', '页边横线'),
  CanvasBackgroundPattern.cornell => homeLabel(context, 'Cornell', '康奈尔'),
  CanvasBackgroundPattern.staffs => homeLabel(context, 'Music staff', '五线谱'),
  CanvasBackgroundPattern.tablature => homeLabel(context, 'Tablature', '六线谱'),
  _ => pattern.name,
};

class _TemplatePage extends StatefulWidget {
  const _TemplatePage({required this.defaultTitle, required this.initial});

  final String defaultTitle;
  final _NoteDraft initial;

  @override
  State<_TemplatePage> createState() => _TemplatePageState();
}

class _TemplatePageState extends State<_TemplatePage> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _scroll = ScrollController();
  late bool _landscape = widget.initial.landscape;
  late bool _solidCover = widget.initial.cover != null;
  bool _favoritesOnly = false;
  _TemplateFace _face = _TemplateFace.paper;
  late Color _paper = widget.initial.color;
  late Color _cover = widget.initial.cover ?? _cream;
  late CanvasBackgroundPattern _pattern = widget.initial.pattern;

  @override
  void dispose() {
    _title.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, _NoteDraft(title: _title.text.trim(), color: _paper, landscape: _landscape, pattern: _pattern, cover: _solidCover ? _cover : null));
  }

  void _jumpToTemplates() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final favors = ReferenceNoteStorage.favoriteTemplates;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: homeBackground,
        centerTitle: true,
        toolbarHeight: size.width > 660 ? 72 : 54,
        leadingWidth: 88,
        leading: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 0, 16),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: _blue,
              side: const BorderSide(color: _blue, width: 1.5),
              minimumSize: const Size(64, 27), padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: () => Navigator.pop(context),
            child: Text(t.common.cancel, maxLines: 1),
          ),
        ),
        title: Text(homeLabel(context, 'Choose a template', '选择模板'), style: const TextStyle(fontSize: 17)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: Colors.white,
                minimumSize: const Size(64, 27), padding: const EdgeInsets.symmetric(horizontal: 10)),
              onPressed: _submit,
              child: Text(t.home.newFolder.create),
            ),
          ),
        ],
      ),
      body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {
        final height = (constraints.maxHeight * (_landscape ? .20 : .30))
            .clamp(44.0, _landscape ? 165.0 : 225.0);
        return Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final face in _TemplateFace.values)
              Flexible(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 276),
                child: _faceButton(face, height),
              )),
          ]),
          const Divider(height: 1),
          _formBar(size.width),
          const Divider(height: 1),
          Expanded(child: ListView(
            controller: _scroll,
            children: [
              if (_face == _TemplateFace.cover)
                _group(
                  homeLabel(context, 'Covers', '封面'),
                  [
                    for (final solid in const [false, true])
                      if (!_favoritesOnly || favors.contains(solid ? 'cover:solid' : 'cover:blank'))
                        _choice(
                          id: solid ? 'cover:solid' : 'cover:blank',
                          label: solid ? homeLabel(context, 'Solid color cover', '纯色封面') : homeLabel(context, 'Blank cover', '空白封面'),
                          preview: _coverSheet(solid),
                          selected: _solidCover == solid,
                          favorites: favors,
                          onTap: () => setState(() => _solidCover = solid),
                        ),
                  ],
                )
              else
                for (final (english, chinese, patterns) in _patternGroups)
                  _group(homeLabel(context, english, chinese), [
                    for (final pattern in patterns)
                      if (!_favoritesOnly || favors.contains('paper:${pattern.name}'))
                        _choice(
                          id: 'paper:${pattern.name}',
                          label: _patternName(context, pattern),
                          preview: HomePaperPreview(color: _paper, pattern: pattern),
                          selected: _pattern == pattern,
                          favorites: favors,
                          onTap: () => setState(() => _pattern = pattern),
                        ),
                  ]),
              if (_favoritesOnly && !favors.any((id) => id.startsWith('${_face.name}:')))
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(homeLabel(context, 'No favorites yet. Star a standard template to add it here.', '还没有收藏模板。可在标准模板中点 ☆ 收藏。'), style: const TextStyle(color: homeMuted)),
                ),
            ],
          )),
          const Divider(height: 1),
          SizedBox(
            height: 46,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final favorite in const [false, true])
                Flexible(child: TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(126, 44),
                    foregroundColor: _favoritesOnly == favorite ? Colors.white : homeMuted,
                  ),
                  onPressed: () {
                    setState(() => _favoritesOnly = favorite);
                    _jumpToTemplates();
                  },
                  icon: Icon(favorite ? Icons.favorite_border : Icons.description_outlined, size: 20),
                  label: Text(favorite ? homeLabel(context, 'My templates', '我的模板') : homeLabel(context, 'Standard templates', '标准模板'), maxLines: 1, overflow: TextOverflow.ellipsis),
                )),
            ]),
          ),
        ]);
      })),
    );
  }

  Widget _coverSheet(bool solid) => Stack(fit: StackFit.expand, children: [
    HomePaperPreview(color: solid ? _cover : const Color(0xfffafafa), pattern: CanvasBackgroundPattern.none),
    if (!solid)
      const Center(child: Text('BLANK', style: TextStyle(color: Color(0xff393939), letterSpacing: 2, fontWeight: FontWeight.w600))),
  ]);

  Widget _faceButton(_TemplateFace face, double height) {
    final selected = _face == face;
    final cover = face == _TemplateFace.cover;
    final title = cover ? homeLabel(context, 'Cover', '封面') : homeLabel(context, 'Paper', '纸张');
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: () {
          if (selected) return;
          setState(() => _face = face);
          _jumpToTemplates();
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 112,
            margin: const EdgeInsets.only(top: 9),
            padding: const EdgeInsets.only(bottom: 9),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: selected ? Colors.white : Colors.transparent, width: 3))),
            child: Text(title, textAlign: TextAlign.center, style: TextStyle(color: selected ? Colors.white : homeMuted)),
          ),
          ColoredBox(
            color: selected ? const Color(0xff222031) : Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 11),
              child: Center(child: SizedBox(
                width: height * (_landscape ? 297 / 210 : 210 / 297),
                height: height,
                child: cover ? _coverSheet(_solidCover) : HomePaperPreview(color: _paper, pattern: _pattern),
              )),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _formBar(double width) {
    final title = TextFormField(
      controller: _title,
      maxLength: 80,
      decoration: InputDecoration(
        hintText: widget.defaultTitle,
        counterText: '',
        border: const OutlineInputBorder(),
        fillColor: homeBackground,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      textInputAction: TextInputAction.done,
      onFieldSubmitted: (_) => _submit(),
      validator: (value) {
        final title = value?.trim() ?? '';
        if (title.isEmpty) return null;
        if (Editor.isReservedPath('/$title')) return t.home.renameNote.noteNameReserved;
        return FileManager.validateFilename(title);
      },
    );
    final choices = Row(mainAxisSize: MainAxisSize.min, children: [
      SegmentedButton<bool>(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? _blue : homePanel),
          foregroundColor: const WidgetStatePropertyAll(Colors.white),
        ),
        segments: [
          ButtonSegment(value: false, icon: const Icon(Icons.stay_current_portrait, size: 19), tooltip: homeLabel(context, 'Portrait', '竖向')),
          ButtonSegment(value: true, icon: const Icon(Icons.stay_current_landscape, size: 19), tooltip: homeLabel(context, 'Landscape', '横向')),
        ],
        showSelectedIcon: false,
        selected: {_landscape},
        onSelectionChanged: (selection) => setState(() => _landscape = selection.single),
      ),
      const SizedBox(width: 13),
      Text(homeLabel(context, 'Size:', '规格：')),
      const SizedBox(width: 7),
      Container(
        decoration: BoxDecoration(color: _blue, borderRadius: BorderRadius.circular(20)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: const Text('A4', style: TextStyle(color: Colors.white)),
      ),
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
      child: Form(
        key: _form,
        child: width < 500
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [choices, const SizedBox(height: 4), title])
            : Row(children: [choices, const SizedBox(width: 20), Expanded(child: title)]),
      ),
    );
  }

  Widget _group(String name, List<Widget> cards) {
    if (cards.isEmpty) return const SizedBox.shrink();
    final forCover = _face == _TemplateFace.cover;
    final color = forCover ? _cover : _paper;
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: homeDivider))),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 7, end: 12),
              child: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final (english, chinese, swatch) in _paperColors)
              IconButton(
                tooltip: homeLabel(context, english, chinese),
                isSelected: swatch == color && (!forCover || _solidCover),
                visualDensity: VisualDensity.compact,
                icon: _TemplateSwatch(swatch, selected: swatch == color && (!forCover || _solidCover)),
                selectedIcon: _TemplateSwatch(swatch, selected: true),
                onPressed: () => setState(() {
                  if (forCover) {
                    _cover = swatch;
                    _solidCover = true;
                  } else {
                    _paper = swatch;
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(spacing: 20, runSpacing: 10, children: cards),
      ]),
    );
  }

  Widget _choice({required String id, required String label, required Widget preview, required bool selected, required Set<String> favorites, required VoidCallback onTap}) {
    final width = MediaQuery.sizeOf(context).width < 660 ? 89.0 : 128.0;
    final favorite = favorites.contains(id);
    return SizedBox(
      width: width,
      child: Stack(children: [
        Semantics(
          selected: selected,
          child: InkWell(
            onTap: onTap,
            child: Column(children: [
              SizedBox(
                width: width,
                height: width * (_landscape ? 210 / 297 : 297 / 210),
                child: Stack(fit: StackFit.expand, children: [
                  preview,
                  if (selected) const Align(
                    alignment: Alignment(0, .56),
                    child: CircleAvatar(radius: 9, backgroundColor: _blue,
                      child: Icon(Icons.check, color: Colors.white, size: 12)),
                  ),
                ]),
              ),
              const SizedBox(height: 7),
              Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13)),
            ]),
          ),
        ),
        PositionedDirectional(top: 0, end: 0, child: IconButton(
          tooltip: favorite ? homeLabel(context, 'Remove favorite', '取消收藏') : homeLabel(context, 'Favorite template', '收藏模板'),
          isSelected: favorite,
          icon: const Icon(Icons.star_border, color: Color(0xff6a635c), size: 20),
          selectedIcon: const Icon(Icons.star, color: Color(0xffbd7100), size: 20),
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => ReferenceNoteStorage.setFavoriteTemplate(id, !favorite)),
        )),
      ]),
    );
  }
}

class _TemplateSwatch extends StatelessWidget {
  const _TemplateSwatch(this.color, {required this.selected});
  final Color color;
  final bool selected;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 20,
    child: DecoratedBox(decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(3),
      border: Border.all(color: selected ? _blue : Colors.white24, width: selected ? 1.5 : 1),
    )),
  );
}

class HomePaperPreview extends StatelessWidget {
  const HomePaperPreview({super.key, required this.color, required this.pattern});

  final Color color;
  final CanvasBackgroundPattern pattern;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(3),
    child: ColoredBox(
      color: color,
      child: CustomPaint(
        painter: _PaperLines(pattern, color.computeLuminance() < .2 ? const Color(0x42ffffff) : const Color(0x38383225)),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

class _PaperLines extends CustomPainter {
  const _PaperLines(this.pattern, this.color);
  final CanvasBackgroundPattern pattern;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (pattern == CanvasBackgroundPattern.none) return;
    final pen = Paint()..color = color..strokeWidth = 1;
    final spacing = (size.width / 10).clamp(3.0, 16.0).toDouble();
    if (pattern == CanvasBackgroundPattern.dots) {
      for (var y = spacing; y < size.height; y += spacing) {
        for (var x = spacing; x < size.width; x += spacing) {
          canvas.drawCircle(Offset(x, y), .7, pen);
        }
      }
      return;
    }
    if (pattern == CanvasBackgroundPattern.staffs || pattern == CanvasBackgroundPattern.tablature) {
      final lines = pattern == CanvasBackgroundPattern.staffs ? 5 : 6;
      for (var top = spacing; top < size.height; top += spacing * 2.6) {
        for (var i = 0; i < lines; i++) {
          final y = top + i * spacing / 4;
          if (y < size.height) canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
        }
      }
      return;
    }
    for (var y = spacing; y < size.height; y += spacing) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), pen);
    }
    if (pattern == CanvasBackgroundPattern.grid) {
      for (var x = spacing; x < size.width; x += spacing) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
      }
    } else if (pattern == CanvasBackgroundPattern.collegeLtr || pattern == CanvasBackgroundPattern.cornell) {
      canvas.drawLine(Offset(spacing * 2, 0), Offset(spacing * 2, size.height), pen);
    }
  }

  @override
  bool shouldRepaint(_PaperLines oldDelegate) => oldDelegate.pattern != pattern || oldDelegate.color != color;
}
