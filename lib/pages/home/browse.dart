import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/components/home/home_layout_button.dart';
import 'package:saber/components/home/preview_card.dart';
import 'package:saber/components/home/reference_home_style.dart';
import 'package:saber/components/home/reference_note_actions.dart';
import 'package:saber/components/home/reference_note_creation.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/components/home/syncing_button.dart';
import 'package:saber/components/settings/reference_settings.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/recent_notes.dart';

enum _LibraryView { all, recent, favorites, trash, tag }
enum _Category { all, pdf, notes, folders }

enum _Sort {
  createdNewest,
  createdOldest,
  modifiedNewest,
  modifiedOldest,
  nameAscending,
  nameDescending;

  String label(BuildContext context) => switch (this) {
    createdNewest => homeLabel(context, 'Date created (newest)', '创建日期（最近）'),
    createdOldest => homeLabel(context, 'Date created (oldest)', '创建日期（最早）'),
    modifiedNewest => homeLabel(context, 'Date modified (newest)', '修改日期（最近）'),
    modifiedOldest => homeLabel(context, 'Date modified (oldest)', '修改日期（最早）'),
    nameAscending => homeLabel(context, 'Name (A–Z)', '名称（A-Z）'),
    nameDescending => homeLabel(context, 'Name (Z–A)', '名称（Z-A）'),
  };
}

class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key, this.path, this.showRecent = false});

  final String? path;
  final bool showRecent;

  @visibleForTesting
  static DirectoryChildren? overrideChildren;

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  final _selected = <String>{};
  final _documents = <String, ReferenceDocument>{};
  late String _folder = _normalize(widget.path);
  late _LibraryView _view = widget.showRecent ? _LibraryView.recent : _LibraryView.all;
  _Category _category = _Category.all;
  List<ReferenceDocument> _notes = const [];
  List<String> _folders = const [];
  bool _loaded = false;
  bool _loadFailed = false;
  bool _searching = false;
  bool _selecting = false;
  bool _showTags = true;
  int? _color;
  String? _tag;
  /// Each refresh publishes only if its route and data are still current.
  int _generation = 0;
  StreamSubscription<FileOperation>? _writes;
  Timer? _refreshTimer;

  String _normalize(String? path) => p.posix.normalize(
    path != null && path.startsWith('/') ? path : '/${path ?? ''}',
  );

  @override
  void initState() {
    super.initState();
    _writes = FileManager.fileWriteStream.stream.listen(_fileChanged);
    stows.recentFiles.addListener(_recentChanged);
    stows.homeLayout.addListener(_layoutChanged);
    ReferenceNoteStorage.changes.addListener(_scheduleRefresh);
    _refresh();
    unawaited(repairRecentlyImportedNotes());
  }

  @override
  void didUpdateWidget(BrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final path = _normalize(widget.path);
    if (path != _folder) _openFolder(path, updateRoute: false);
  }

  @override
  void dispose() {
    _writes?.cancel();
    _refreshTimer?.cancel();
    stows.recentFiles.removeListener(_recentChanged);
    stows.homeLayout.removeListener(_layoutChanged);
    ReferenceNoteStorage.changes.removeListener(_scheduleRefresh);
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _layoutChanged() => setState(() {});

  void _recentChanged() {
    if (_view == _LibraryView.recent) _scheduleRefresh();
  }

  void _fileChanged(FileOperation operation) {
    var path = operation.filePath;
    if (!path.startsWith('/')) return;
    if (FileManager.assetFileRegex.hasMatch(path)) {
      if (!path.endsWith('.p')) return;
      final owner = path.substring(0, path.lastIndexOf('.'));
      final extension = owner.endsWith(Editor.extension) ? Editor.extension : Editor.extensionOldJson;
      final image = ResizeImage.resizeIfNeeded(320, null, FileImage(FileManager.getFile(path)));
      unawaited(image.evict());
      path = owner.substring(0, owner.length - extension.length);
    }
    _documents.remove(path);
    if (_view == _LibraryView.all && p.posix.dirname(path) != _folder) return;
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    _generation++;
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 48), _refresh);
  }

  Future<ReferenceDocument> _loadNote(String path) async =>
      _documents[path] ?? await ReferenceDocument.load(path);

  Future<List<ReferenceDocument>> _loadNotes(Iterable<String> paths, int generation) async {
    final notes = <ReferenceDocument>[];
    final batch = <Future<ReferenceDocument>>[];
    for (final path in paths) {
      batch.add(_loadNote(path));
      if (batch.length == 16) {
        notes.addAll(await Future.wait(batch));
        if (!mounted || generation != _generation) return notes;
        batch.clear();
      }
    }
    if (batch.isNotEmpty) notes.addAll(await Future.wait(batch));
    return notes;
  }

  Future<void> _refresh() async {
    _refreshTimer?.cancel();
    final generation = ++_generation;
    try {
      await ReferenceNoteStorage.ready();
      if (!mounted || generation != _generation) return;
      final List<String> folders;
      final Iterable<ReferenceDocument> notes;
      switch (_view) {
        case _LibraryView.all:
          final override = BrowsePage.overrideChildren;
          final children = override ?? await FileManager.getChildrenOfDirectory(_folder);
          final prefix = _folder == '/' ? '/' : '$_folder/';
          folders = [for (final name in children?.directories ?? const <String>[]) if (!Editor.isReservedPath('$prefix$name')) '$prefix$name'];
          final paths = {for (final name in children?.files ?? const <String>[]) '$prefix$name'};
          notes = override == null
              ? await _loadNotes(paths, generation)
              : [for (final path in paths) ReferenceDocument(path: path)];
        case _LibraryView.recent:
          folders = const [];
          final paths = (await FileManager.getRecentlyAccessed()).where((path) => path.startsWith('/')).toSet();
          notes = await _loadNotes(paths, generation);
        case _LibraryView.favorites:
          folders = const [];
          notes = (await _loadNotes(ReferenceNoteStorage.favorites.toList(), generation))
              .where((note) => note.modified != null);
        case _LibraryView.trash:
          folders = const [];
          notes = (await Future.wait(ReferenceNoteStorage.trashed.map(ReferenceNoteStorage.readTrashed))).whereType<ReferenceDocument>();
        case _LibraryView.tag:
          folders = const [];
          notes = (await _loadNotes((await FileManager.getAllFiles()).toSet(), generation))
              .where((note) => note.tag == _tag);
      }
      if (!mounted || generation != _generation) return;
      final results = notes.toList();
      final pathSet = results.map((note) => note.path).toSet();
      _documents
        ..clear()
        ..addEntries(results.where((note) => !note.inTrash).map((note) => MapEntry(note.path, note)));
      setState(() {
        _folders = folders;
        _notes = results;
        _selected.retainAll(pathSet);
        _loaded = true;
        _loadFailed = false;
      });
    } catch (error, trace) {
      FileManager.log.warning('Could not read documents', error, trace);
      if (mounted && generation == _generation) setState(() {
        _loaded = true;
        _loadFailed = true;
      });
    }
  }

  void _resetView() {
    _category = _Category.all;
    _query.clear();
    _selected.clear();
    _selecting = false;
    _color = null;
    _loaded = false;
    _notes = const [];
    _folders = const [];
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _openFolder(String path, {bool updateRoute = true}) {
    setState(() {
      _folder = path;
      _view = _LibraryView.all;
      _resetView();
    });
    if (updateRoute) GoRouter.maybeOf(context)?.go(HomeRoutes.browseFilePath(path));
    _refresh();
  }

  void _openView(_LibraryView view, {String? tag}) {
    final wasNested = _folder != '/';
    setState(() {
      _view = view;
      _tag = tag;
      _folder = '/';
      _resetView();
    });
    if (wasNested) GoRouter.maybeOf(context)?.go(HomeRoutes.browseFilePath('/'));
    _refresh();
  }

  void _select(String path) {
    setState(() {
      _selecting = true;
      if (!_selected.remove(path)) _selected.add(path);
    });
  }

  void _openNote(BuildContext context, String path) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push<void>(RoutePaths.editFilePath(path));
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Editor(path: path)));
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final path = await ReferenceFolderActions.create(context, _folder);
    if (path != null) await _refresh();
  }

  Future<void> _editTag(BuildContext context, {String? previous}) async {
    await referenceHomeOperation(context, () async {
      final result = await showReferenceTextDialog(
        context,
        title: previous == null
            ? homeLabel(context, 'Create tag', '创建新标签')
            : homeLabel(context, 'Edit tag', '编辑标签'),
        value: previous ?? '',
        hint: previous == null ? null : homeLabel(context, 'Clear to remove tag', '清空以删除标签'),
        allowEmpty: previous != null,
      );
      if (result == null) return;
      if (previous == null) {
        ReferenceNoteStorage.addTag(result);
      } else {
        await ReferenceNoteStorage.renameTag(previous, result.isEmpty ? null : result);
        if (mounted && _view == _LibraryView.tag && _tag == previous) {
          _openView(result.isEmpty ? _LibraryView.all : _LibraryView.tag, tag: result);
        }
      }
    });
  }

  _Sort get _sort {
    final stored = ReferenceNoteStorage.sort;
    for (final sort in _Sort.values) {
      if (sort.name == stored) return sort;
    }
    return _Sort.createdNewest;
  }

  int _compareDocuments(ReferenceDocument a, ReferenceDocument b, _Sort order) {
    int compareDate(DateTime? a, DateTime? b) => (a?.millisecondsSinceEpoch ?? 0).compareTo(b?.millisecondsSinceEpoch ?? 0);
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    final primary = switch (order) {
      _Sort.createdNewest => compareDate(b.created, a.created),
      _Sort.createdOldest => compareDate(a.created, b.created),
      _Sort.modifiedNewest => compareDate(b.modified, a.modified),
      _Sort.modifiedOldest => compareDate(a.modified, b.modified),
      _Sort.nameAscending => byName,
      _Sort.nameDescending => -byName,
    };
    return primary == 0 ? byName : primary;
  }

  Future<void> _openSort(BuildContext anchor) async {
    final sorted = await showMenu<_Sort>(
      context: anchor,
      position: homePopupPosition(anchor),
      color: homePanel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      constraints: const BoxConstraints.tightFor(width: 245),
      items: [
        for (final option in _Sort.values)
          PopupMenuItem(
            value: option,
            height: 55,
            child: Row(children: [
              Expanded(child: Text(option.label(anchor))),
              if (option == _sort) const Icon(Icons.check, size: 19),
            ]),
          ),
      ],
    );
    if (sorted != null && mounted) setState(() => ReferenceNoteStorage.sort = sorted.name);
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: referenceHomeTheme(context),
    child: Builder(builder: (context) {
      final size = MediaQuery.sizeOf(context);
      final compact = size.width <= 660;
      final list = stows.homeLayout.value == HomeLayout.list;
      return Scaffold(
        body: SafeArea(child: Column(children: [
          _header(context, compact),
          _toolbar(context, compact, list),
          if (_view == _LibraryView.all && _category == _Category.folders)
            FolderPalette(selected: _color, onSelect: (value) => setState(() => _color = value)),
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 3, 16, 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: 360,
                  child: TextField(
                    autofocus: true,
                    controller: _query,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: homeLabel(context, 'Search notes', '搜索笔记'),
                      isDense: true,
                      filled: true,
                      fillColor: homePanel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              ),
            ),
          if (_view == _LibraryView.all && _folder != '/') _breadcrumbs(context)
          else if (_view != _LibraryView.all)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 9, 12, 4),
                child: Text(_viewLabel(context, _view), style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 18)),
              ),
            ),
          Expanded(child: _shelf(context, list, compact)),
        ])),
        floatingActionButton: _selecting || _view == _LibraryView.trash ? null : Padding(
          padding: EdgeInsetsDirectional.only(
            end: (size.width * (compact ? .05 : .03) - 16).clamp(0.0, 40.0),
            bottom: (size.height * (compact ? .05 : .155) - 16 -
                MediaQuery.paddingOf(context).bottom).clamp(0.0, 145.0),
          ),
          child: HomeCreateButtons(folder: _folder, onFolder: () => _createFolder(context)),
        ),
        bottomNavigationBar: _selecting ? _selectionBar(context) : null,
      );
    }),
  );

  Widget _header(BuildContext context, bool compact) => Container(
    height: compact ? 56 : (MediaQuery.sizeOf(context).width * .056 -
        MediaQuery.viewPaddingOf(this.context).top).clamp(42.0, 88.0),
    padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 14),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x0bffffff)))),
    child: Stack(alignment: Alignment.center, children: [
      Semantics(label: t.home.tabs.home, child: const Icon(Icons.home_outlined, size: 24)),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
            icon: const Icon(Icons.menu),
            onPressed: () => _showLibraryMenu(context),
          ),
          IgnorePointer(child: ExcludeSemantics(child: IconButton(
            tooltip: homeLabel(context, 'Notifications', '通知'),
            icon: const Icon(Icons.notifications_none_outlined),
            onPressed: null,
          ))),
          const SyncingButton(),
        ]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: homeLabel(context, 'Select multiple', '多选'),
            isSelected: _selecting,
            onPressed: _view == _LibraryView.trash ? null : () => setState(() {
              _selecting = !_selecting;
              _selected.clear();
            }),
            icon: const Icon(Icons.task_alt),
            selectedIcon: const Icon(Icons.check_circle),
          ),
          IconButton(
            tooltip: homeLabel(context, 'Search', '搜索'),
            isSelected: _searching,
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _query.clear();
            }),
            icon: const Icon(Icons.search),
            selectedIcon: const Icon(Icons.search_off),
          ),
          IconButton(
            tooltip: t.home.tabs.settings,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showReferenceSettings(context),
          ),
        ]),
      ]),
    ]),
  );

  Widget _toolbar(BuildContext context, bool compact, bool list) {
    final categories = Row(mainAxisSize: MainAxisSize.min, children: [
      for (final category in _Category.values)
        Semantics(
          selected: _category == category,
          child: InkWell(
            onTap: () => setState(() {
              _category = category;
              _selected.clear();
              if (_scroll.hasClients) _scroll.jumpTo(0);
            }),
            child: Container(
              constraints: const BoxConstraints(minWidth: 62),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(
                color: _category == category ? const Color(0xffeeeeee) : Colors.transparent,
                width: 3,
              ))),
              child: Text(switch (category) {
                _Category.all => homeLabel(context, 'All', '全部'),
                _Category.pdf => 'PDF',
                _Category.notes => homeLabel(context, 'Notes', '笔记'),
                _Category.folders => homeLabel(context, 'Folders', '文件夹'),
              }, style: TextStyle(color: _category == category ? null : homeMuted)),
            ),
          ),
        ),
    ]);
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: homeLabel(context, 'Filter by folder color', '颜色'),
        onPressed: _view != _LibraryView.all ? null : () => setState(() {
          if (_category == _Category.folders) {
            _category = _Category.all;
            _color = null;
          } else {
            _category = _Category.folders;
          }
        }),
        icon: Container(
          width: 21,
          height: 21,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            gradient: const SweepGradient(colors: [
              Color(0xff7549ff), Color(0xffff1254), Color(0xffffc000), Color(0xff66cd31), Color(0xff3ba5ff), Color(0xff7549ff),
            ]),
          ),
        ),
      ),
      IconButton(
        tooltip: list ? homeLabel(context, 'Grid layout', '网格布局') : homeLabel(context, 'List layout', '列表布局'),
        icon: Icon(list ? Icons.grid_view : Icons.format_list_bulleted),
        onPressed: () => stows.homeLayout.value = list ? HomeLayout.masonryGrid : HomeLayout.list,
      ),
      Builder(builder: (anchor) => TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface),
        onPressed: () => _openSort(anchor),
        icon: const Icon(Icons.sort, size: 22),
        label: Text(homeLabel(context, 'Sort', '排序')),
      )),
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: compact
          ? Column(children: [SizedBox(height: 48, child: categories), Align(alignment: AlignmentDirectional.centerEnd, child: actions)])
          : SizedBox(height: (MediaQuery.sizeOf(context).width * .0485).clamp(48.0, 76.0),
            child: Stack(alignment: Alignment.center, children: [
              Align(alignment: Alignment.center, child: categories),
              Align(alignment: AlignmentDirectional.centerEnd, child: actions),
            ])),
    );
  }

  Widget _breadcrumbs(BuildContext context) {
    final segments = p.posix.split(_folder).where((segment) => segment != '/').toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        IconButton(
          tooltip: homeLabel(context, 'Parent folder', '上一级文件夹'),
          icon: const Icon(Icons.arrow_back, size: 20),
          onPressed: () => _openFolder(p.posix.dirname(_folder)),
        ),
        Expanded(child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            TextButton(onPressed: () => _openFolder('/'), child: Text(referenceFolderName(context, '/'))),
            for (var i = 0; i < segments.length; i++) ...[
              const Icon(Icons.chevron_right, size: 16, color: homeMuted),
              if (i + 1 == segments.length)
                Padding(padding: const EdgeInsets.symmetric(horizontal: 9), child: Text(segments[i]))
              else
                TextButton(
                  onPressed: () => _openFolder('/${segments.take(i + 1).join('/')}'),
                  child: Text(segments[i]),
                ),
            ],
          ]),
        )),
      ]),
    );
  }

  Widget _shelf(BuildContext context, bool list, bool compact) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    if (_loadFailed) return Center(child: Text(homeLabel(context, 'Could not read documents', '无法读取文档')));
    final term = _query.text.trim().toLowerCase();
    final filtered = [
      for (final note in _notes)
        if ((_category == _Category.all || (_category == _Category.pdf && note.pdf) || (_category == _Category.notes && !note.pdf)) &&
            (term.isEmpty || note.name.toLowerCase().contains(term) || (note.tag?.toLowerCase().contains(term) ?? false)))
          note,
    ];
    final sort = _sort;
    if (_view != _LibraryView.recent || ReferenceNoteStorage.sort != null) {
      filtered.sort((a, b) => _compareDocuments(a, b, sort));
    }
    final folders = [
      if (_category == _Category.all || _category == _Category.folders)
        for (final folder in _folders)
          if ((_category != _Category.folders || _color == null || ReferenceNoteStorage.folderColor(folder) == _color) &&
              (term.isEmpty || p.posix.basename(folder).toLowerCase().contains(term)))
            folder,
    ];
    if (sort == _Sort.nameDescending) folders.sort((a, b) => b.toLowerCase().compareTo(a.toLowerCase()));
    if (folders.isEmpty && filtered.isEmpty) {
      return HomeEmptyState(
        bottomInset: MediaQuery.paddingOf(context).bottom,
        filtered: term.isNotEmpty || _color != null || _view != _LibraryView.all,
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    final side = compact ? 12.0 : width * .031;
    final padding = EdgeInsets.fromLTRB(side, compact ? 8 : width * .017, side, 180);
    final count = folders.length + filtered.length;
    Widget buildCard(BuildContext context, int index) {
      if (index < folders.length) {
        final folder = folders[index];
        final color = ReferenceNoteStorage.folderColor(folder);
        return PreviewCard(
          key: ValueKey(folder),
          name: p.posix.basename(folder),
          list: list,
          onOpen: () => _openFolder(folder),
          folderColor: color == null ? null : folderColors[color],
          onMore: (anchor) => ReferenceFolderActions.menu(anchor, folder, _refresh),
        );
      }
      final note = filtered[index - folders.length];
      return PreviewCard(
        key: ValueKey(note.trashId ?? note.path),
        name: note.name,
        list: list,
        document: note,
        onOpen: note.inTrash ? null : () => _openNote(context, note.path),
        onMore: (anchor) => ReferenceNoteActions.menu(anchor: anchor, path: note.path, document: note, onChanged: _refresh),
        selecting: _selecting,
        selected: _selected.contains(note.path),
        onSelect: note.inTrash ? null : () => _select(note.path),
      );
    }

    return list
        ? ListView.builder(controller: _scroll, padding: padding, itemCount: count, itemBuilder: buildCard)
        : GridView.builder(
            controller: _scroll,
            padding: padding,
            itemCount: count,
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: compact ? 145 : (width * .105).clamp(108, 168),
              mainAxisExtent: compact ? 207 : (width * .1135).clamp(100, 178) + 71,
              crossAxisSpacing: compact ? 15 : (width * .018).clamp(12, 26),
              mainAxisSpacing: 14,
            ),
            itemBuilder: buildCard,
          );
  }

  String _viewLabel(BuildContext context, _LibraryView view) => switch (view) {
    _LibraryView.all => homeLabel(context, 'All documents', '所有文档'),
    _LibraryView.recent => homeLabel(context, 'Recently used', '最近使用'),
    _LibraryView.favorites => homeLabel(context, 'My favorites', '我的收藏'),
    _LibraryView.trash => homeLabel(context, 'Trash', '回收站'),
    _LibraryView.tag => _tag ?? '',
  };

  void _showLibraryMenu(BuildContext context) {
    final theme = Theme.of(context);
    Navigator.of(context).push<void>(_LibraryMenuRoute(
      dismissLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      builder: (sheet) => Theme(
        data: theme,
        child: StatefulBuilder(builder: (context, update) => _drawer(
          context,
          () => Navigator.of(sheet).pop(),
          update,
        )),
      ),
    ));
  }

  Widget _drawer(BuildContext context, VoidCallback close, StateSetter update) {
    final tags = {...ReferenceNoteStorage.tags, ..._notes.map((note) => note.tag).whereType<String>()}.toList()..sort();
    Future<void> editTag([String? previous]) async {
      await _editTag(context, previous: previous);
      if (context.mounted) update(() {});
    }
    return Material(
      color: homeBackground,
      elevation: 9,
      child: SafeArea(child: ListView(padding: const EdgeInsets.only(top: 16), children: [
        for (final (view, icon) in const [
          (_LibraryView.all, Icons.apps),
          (_LibraryView.recent, Icons.history),
          (_LibraryView.favorites, Icons.favorite),
          (_LibraryView.trash, Icons.delete_outline),
        ])
          _drawerRow(icon, _viewLabel(context, view), () {
            close();
            _openView(view);
          }),
        const Divider(height: 1),
        _drawerRow(
          _showTags ? Icons.keyboard_arrow_down : Icons.chevron_right,
          homeLabel(context, 'My tags', '我的标签'),
          () => update(() => _showTags = !_showTags),
          trailing: tags.isEmpty ? null : TextButton(
            style: TextButton.styleFrom(foregroundColor: homeMuted, padding: EdgeInsets.zero),
            onPressed: () async {
              final tag = await showDialog<String>(context: context, builder: (dialog) => SimpleDialog(
                backgroundColor: homePanel,
                title: Text(homeLabel(dialog, 'Edit tags', '编辑标签')),
                children: [for (final tag in tags) SimpleDialogOption(onPressed: () => Navigator.pop(dialog, tag), child: Text(tag))],
              ));
              if (tag != null && context.mounted) await editTag(tag);
            },
            child: Text(homeLabel(context, 'Edit tags', '编辑标签')),
          ),
        ),
        if (_showTags) ...[
          for (final tag in tags)
            _drawerRow(Icons.local_offer_outlined, tag, () {
              close();
              _openView(_LibraryView.tag, tag: tag);
            }),
          _drawerRow(Icons.add_circle_outline, homeLabel(context, 'New tag', '创建新标签'), editTag),
        ],
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(27, 22, 12, 4),
          child: Text(homeLabel(context, 'My apps', '我的应用'), style: const TextStyle(color: homeMuted)),
        ),
        _drawerRow(
          Icons.sync,
          stows.loggedIn ? homeLabel(context, 'Cloud sync', '云同步') : homeLabel(context, 'Cloud sync (off)', '云同步（已关闭）'),
          null,
        ),
        _drawerRow(Icons.backup_outlined, homeLabel(context, 'Automatic backup (off)', '自动备份（已关闭）'), null),
        _drawerRow(Icons.sd_storage_outlined, homeLabel(context, 'Manual backup', '手动备份'), () {
          close();
          referenceHomeOperation(this.context, () => ReferenceNoteActions.backup(this.context));
        }),
        _drawerRow(Icons.draw_outlined, t.home.tabs.whiteboard, () {
          final router = GoRouter.maybeOf(this.context);
          close();
          router?.go(HomeRoutes.routes[2].path);
        }),
      ])),
    );
  }

  Widget _drawerRow(IconData icon, String text, VoidCallback? onTap, {Widget? trailing}) => ListTile(
    contentPadding: const EdgeInsetsDirectional.symmetric(horizontal: 26),
    minTileHeight: 52,
    minLeadingWidth: 20,
    horizontalTitleGap: 17,
    leading: Icon(icon, size: 19, color: const Color(0xffeeeeee)),
    title: Text(text, style: const TextStyle(fontSize: 14, color: Color(0xffeeeeee)), overflow: TextOverflow.ellipsis),
    trailing: trailing,
    onTap: onTap,
  );

  Widget _selectionBar(BuildContext context) {
    final paths = _selected.toList(growable: false);
    Future<void> run(Future<bool> Function() action) => referenceHomeOperation(context, () async {
      if (await action() && mounted) {
        setState(() {
          _selecting = false;
          _selected.clear();
        });
        await _refresh();
      }
    });
    return Material(
      color: homePanel,
      child: SafeArea(
        top: false,
        child: Row(children: [
          IconButton(
            tooltip: t.common.cancel,
            icon: const Icon(Icons.close),
            onPressed: () => setState(() {
              _selecting = false;
              _selected.clear();
            }),
          ),
          Expanded(child: Text(homeLabel(context, '${paths.length} selected', '已选择 ${paths.length} 项'))),
          IconButton(
            tooltip: homeLabel(context, 'Rename', '重命名'),
            icon: const Icon(Icons.edit_outlined),
            onPressed: paths.length == 1 ? () => run(() => ReferenceNoteActions.rename(context, paths.single)) : null,
          ),
          IconButton(
            tooltip: homeLabel(context, 'Move', '移动'),
            icon: const Icon(Icons.drive_file_move_outline),
            onPressed: paths.isEmpty ? null : () => run(() => ReferenceNoteActions.move(context, paths)),
          ),
          IconButton(
            tooltip: homeLabel(context, 'Move to trash', '移入回收站'),
            icon: const Icon(Icons.delete_outline),
            onPressed: paths.isEmpty ? null : () => run(() => ReferenceNoteActions.trash(context, paths)),
          ),
          IconButton(
            tooltip: homeLabel(context, 'Export and share', '导出并分享'),
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: paths.isEmpty ? null : () => referenceHomeOperation(context, () => ReferenceNoteActions.export(context, paths)),
          ),
        ]),
      ),
    );
  }
}

class _LibraryMenuRoute extends PopupRoute<void> {
  _LibraryMenuRoute({required this.builder, required this.dismissLabel, required this.reduceMotion});

  final WidgetBuilder builder;
  final String dismissLabel;
  final bool reduceMotion;

  @override
  Color get barrierColor => const Color(0xaa000000);

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => dismissLabel;

  @override
  Duration get transitionDuration => reduceMotion ? Duration.zero : const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      builder(context);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final curve = animation.status == AnimationStatus.reverse
        ? const FlippedCurve(Cubic(.4, 0, 1, 1))
        : const Cubic(.2, 0, 0, 1);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox(
        width: (MediaQuery.sizeOf(context).width * .86).clamp(1.0, 300.0),
        height: double.infinity,
        child: SlideTransition(
          textDirection: Directionality.of(context),
          position: animation.drive(CurveTween(curve: curve))
              .drive(Tween(begin: const Offset(-1, 0), end: Offset.zero)),
          child: child,
        ),
      ),
    );
  }
}
