import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:saber/components/home/reference_home_style.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

const _blue = Color(0xff0785f4);

enum ReferenceNoteAction { rename, tag, export, move, trash, info, favorite, history, restore }

enum _FolderAction { rename, color, remove }

enum _ExportType { pdf, saber }

String _dateTime(MaterialLocalizations localizations, DateTime date, {bool seconds = false}) {
  final label = localizations.formatCompactDate(date);
  final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: true);
  return seconds ? '$label $time:${date.second.toString().padLeft(2, '0')}' : '$label $time';
}

String referenceChildPath(String folder, String name) => folder == '/' ? '/$name' : '$folder/$name';

String referenceFolderName(BuildContext context, String path) => path == '/'
    ? homeLabel(context, 'Desktop', '桌面')
    : p.posix.basename(path);

Future<void> referenceHomeOperation(BuildContext context, Future<void> Function() operation) async {
  try {
    await operation();
  } catch (error, trace) {
    FileManager.log.warning('Library action failed', error, trace);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(homeLabel(context, 'The document operation failed', '无法完成文档操作')),
      ));
    }
  }
}

class ReferenceNoteActions {
  static Future<void> menu({
    required BuildContext anchor,
    required String path,
    Set<ReferenceNoteAction>? allowed,
    Future<void> Function()? onChanged,
    ReferenceDocument? document,
  }) async {
    final position = homePopupPosition(anchor);
    await referenceHomeOperation(anchor, () async {
      await ReferenceNoteStorage.ready();
      final note = document ?? await ReferenceDocument.load(path);
      if (!anchor.mounted) return;
      final actions = note.inTrash
          ? const [ReferenceNoteAction.restore, ReferenceNoteAction.info]
          : const [
              ReferenceNoteAction.rename,
              ReferenceNoteAction.tag,
              ReferenceNoteAction.export,
              ReferenceNoteAction.move,
              ReferenceNoteAction.trash,
              ReferenceNoteAction.info,
              ReferenceNoteAction.favorite,
              ReferenceNoteAction.history,
            ];
      final items = [
        for (final action in actions)
          if (allowed == null || allowed.contains(action))
            _actionEntry(anchor, action, note.favorite),
      ];
      if (items.isEmpty) return;
      final action = await showMenu<ReferenceNoteAction>(
        context: anchor,
        position: position,
        color: homePanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        constraints: const BoxConstraints.tightFor(width: 245),
        items: items,
      );
      if (action == null || !anchor.mounted) return;
      switch (action) {
        case ReferenceNoteAction.rename:
          await rename(anchor, path);
        case ReferenceNoteAction.tag:
          final value = await showReferenceTextDialog(
            anchor,
            title: homeLabel(anchor, 'Add tag', '添加标签'),
            value: note.tag ?? '',
            allowEmpty: true,
          );
          if (value != null) await ReferenceNoteStorage.setTag(path, value.isEmpty ? null : value);
        case ReferenceNoteAction.export:
          await export(anchor, [path]);
        case ReferenceNoteAction.move:
          await move(anchor, [path]);
        case ReferenceNoteAction.trash:
          await trash(anchor, [path]);
        case ReferenceNoteAction.info:
          await _showInfo(anchor, note);
        case ReferenceNoteAction.favorite:
          ReferenceNoteStorage.setFavorite(path, !note.favorite);
        case ReferenceNoteAction.history:
          await _restoreHistory(anchor, path);
        case ReferenceNoteAction.restore:
          await ReferenceNoteStorage.restoreTrash(note.trashId!);
      }
      await onChanged?.call();
    });
  }

  static PopupMenuItem<ReferenceNoteAction> _actionEntry(BuildContext context, ReferenceNoteAction action, bool favorite) {
    final (icon, english, chinese) = switch (action) {
      ReferenceNoteAction.rename => (Icons.edit_outlined, 'Rename document', '重命名文档'),
      ReferenceNoteAction.tag => (Icons.local_offer_outlined, 'Add tag', '添加标签'),
      ReferenceNoteAction.export => (Icons.ios_share_outlined, 'Export and share', '导出并分享'),
      ReferenceNoteAction.move => (Icons.drive_file_move_outline, 'Move', '移动'),
      ReferenceNoteAction.trash => (Icons.delete_outline, 'Move to trash', '移入回收站'),
      ReferenceNoteAction.info => (Icons.info_outline, 'Document information', '文档信息'),
      ReferenceNoteAction.favorite => favorite
          ? (Icons.favorite, 'Remove from favorites', '取消收藏')
          : (Icons.favorite_border, 'Add to favorites', '添加到收藏'),
      ReferenceNoteAction.history => (Icons.history, 'Restore a revision', '恢复历史版本'),
      ReferenceNoteAction.restore => (Icons.restore, 'Restore from trash', '从回收站还原'),
    };
    return PopupMenuItem(
      value: action,
      height: 52,
      child: Row(children: [
        Icon(icon, size: 22, color: action == ReferenceNoteAction.trash ? Colors.redAccent : null),
        const SizedBox(width: 14),
        Expanded(child: Text(homeLabel(context, english, chinese))),
      ]),
    );
  }

  static Future<bool> rename(BuildContext context, String path) async {
    final folder = p.posix.dirname(path);
    final name = p.posix.basename(path);
    final target = await showReferenceTextDialog(
      context,
      title: homeLabel(context, 'Rename document', '重命名文档'),
      value: name,
      location: referenceFolderName(context, folder),
      validate: (value) => Editor.isReservedPath(referenceChildPath(folder, value))
          ? t.home.renameNote.noteNameReserved
          : FileManager.validateFilename(value),
    );
    if (target == null || target == name) return false;
    await _moveNote(path, referenceChildPath(folder, target));
    return true;
  }

  static Future<void> _moveNote(String path, String target) async {
    final source = await ReferenceNoteStorage.documentFile(path);
    if (source == null) throw StateError('Document no longer exists: $path');
    final extension = p.extension(source.path);
    final moved = await FileManager.moveFile('$path$extension', '$target$extension');
    await ReferenceNoteStorage.relocate(path, moved.substring(0, moved.length - extension.length));
  }

  static Future<bool> move(BuildContext context, List<String> paths) async {
    if (paths.isEmpty) return false;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _MoveDialog(initial: p.posix.dirname(paths.first)),
    );
    if (result == null) return false;
    var changed = false;
    for (final path in paths) {
      final target = referenceChildPath(result, p.posix.basename(path));
      if (target == path) continue;
      await _moveNote(path, target);
      changed = true;
    }
    return changed;
  }

  static Future<bool> trash(BuildContext context, List<String> paths) async {
    if (paths.isEmpty) return false;
    final title = homeLabel(context, 'Move to trash', '移入回收站');
    final name = paths.length == 1 ? p.posix.basename(paths.first) : '${paths.length}';
    if (!await confirmReferenceOperation(
      context,
      title: title,
      message: paths.length == 1
          ? homeLabel(context, 'Move “$name” to the trash?', '将「$name」移入回收站？')
          : homeLabel(context, 'Move $name documents to the trash?', '将 $name 份文档移入回收站？'),
      confirm: homeLabel(context, 'Move', '移入'),
    )) return false;
    for (final path in paths) {
      await ReferenceNoteStorage.trash(path);
    }
    return true;
  }

  static Future<void> export(BuildContext context, List<String> paths, {String? archiveName}) async {
    if (paths.isEmpty) return;
    final type = await showDialog<_ExportType>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        backgroundColor: homePanel,
        title: Text(homeLabel(context, 'Export and share', '导出并分享')),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, _ExportType.pdf),
            child: const ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('PDF')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, _ExportType.saber),
            child: ListTile(leading: const Icon(Icons.description_outlined),
              title: Text(homeLabel(context, 'Native format', '原生格式'))),
          ),
        ],
      ),
    );
    if (!context.mounted || type == null) return;
    await _writeExport(context, paths, type, archiveName: archiveName);
  }

  static Future<void> backup(BuildContext context) async {
    final paths = await FileManager.getAllFiles(includeExtensions: true);
    if (!context.mounted) return;
    if (paths.isEmpty) {
      await confirmReferenceOperation(
        context,
        title: homeLabel(context, 'Manual backup', '手动备份'),
        message: homeLabel(context, 'There are no documents to back up.', '没有可备份的文档。'),
      );
      return;
    }
    final archive = Archive();
    Future<void> addFile(String path, File file) async {
      final bytes = await file.readAsBytes();
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }
    for (final path in paths) {
      if (!context.mounted) return;
      final file = FileManager.getFile(path);
      final name = path.substring(1);
      await addFile(name, file);
      await for (final asset in ReferenceNoteStorage.assetFiles(file, includePreview: true)) {
        await addFile('$name${asset.path.substring(file.path.length)}', asset);
      }
    }
    if (!context.mounted) return;
    final bytes = ZipEncoder().encode(archive);
    await FileManager.exportFile(
      'Saber-backup.zip',
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      context: context,
    );
  }

  static Future<void> _writeExport(BuildContext context, List<String> paths, _ExportType type, {String? archiveName}) async {
    final archive = paths.length > 1 || archiveName != null ? Archive() : null;
    final extension = type == _ExportType.pdf ? 'pdf' : 'sba';
    for (final path in paths) {
      final note = await EditorCoreInfo.loadFromFilePath(path);
      try {
        if (!context.mounted) return;
        final List<int> bytes;
        if (type == _ExportType.pdf) {
          final doc = await EditorExporter.generatePdf(note, context);
          bytes = await doc.save();
        } else {
          bytes = await note.saveToSba(currentPageIndex: null);
        }
        if (archive != null) {
          archive.addFile(ArchiveFile('${path.substring(1)}.$extension', bytes.length, bytes));
        } else if (context.mounted) {
          await FileManager.exportFile(
            '${note.fileName}.$extension',
            bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
            context: context,
          );
        }
      } finally {
        note.dispose();
      }
    }
    if (archive != null && context.mounted) {
      final bytes = ZipEncoder().encode(archive);
      await FileManager.exportFile(
        archiveName ?? 'Saber-documents.zip',
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
        context: context,
      );
    }
  }

  static Future<void> _showInfo(BuildContext context, ReferenceDocument note) async {
    final localizations = MaterialLocalizations.of(context);
    final size = await note.totalSize();
    if (!context.mounted) return;
    String date(DateTime? date) => date == null ? '—' : _dateTime(localizations, date);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: homePanel,
        title: Text(homeLabel(context, 'Document information', '文档信息')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (en, zh, value) in [
              ('Type', '种类', note.pdf ? 'PDF' : homeLabel(context, 'Note', '笔记')),
              ('Size', '大小', size == null ? '—' : size < 1024 ? '$size B' : '${(size / 1024).toStringAsFixed(1)} KB'),
              ('Created', '创建时间', date(note.created)),
              ('Modified', '修改时间', date(note.modified)),
              ('Sync time', '同步时间', stows.loggedIn ? '—' : homeLabel(context, 'Not synced', '未同步')),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Text(homeLabel(context, en, zh)),
                  const SizedBox(width: 18),
                  Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(color: homeMuted))),
                ]),
              ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).closeButtonLabel))],
      ),
    );
  }

  static Future<void> _restoreHistory(BuildContext context, String path) async {
    final revisions = await ReferenceNoteStorage.versions(path);
    if (!context.mounted) return;
    final title = homeLabel(context, 'Restore a revision', '恢复历史版本');
    if (revisions.isEmpty) {
      await confirmReferenceOperation(context, title: title, message: homeLabel(context, 'There are no revisions to restore.', '暂无可恢复的历史版本。'));
      return;
    }
    final localizations = MaterialLocalizations.of(context);
    final picked = await showDialog<Directory>(
      context: context,
      builder: (context) => SimpleDialog(
        backgroundColor: homePanel,
        title: Text(title),
        children: [
          for (final revision in revisions)
            SimpleDialogOption(
              child: Text(_dateTime(localizations, ReferenceNoteStorage.versionTime(revision), seconds: true)),
              onPressed: () => Navigator.pop(context, revision),
            ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    if (await confirmReferenceOperation(
      context,
      title: title,
      message: homeLabel(context, 'Restore this saved version of the document?', '恢复到此版本？'),
      confirm: homeLabel(context, 'Restore', '恢复'),
    )) {
      await ReferenceNoteStorage.restoreVersion(path, picked);
    }
  }
}

class ReferenceFolderActions {
  static Future<String?> create(BuildContext context, String parent) async {
    final name = await showReferenceTextDialog(
      context,
      title: t.home.newFolder.newFolder,
      hint: t.home.newFolder.folderName,
      confirm: t.home.newFolder.create,
      validate: (name) => _validateName(parent, name),
    );
    if (name == null) return null;
    final path = referenceChildPath(parent, name);
    await FileManager.createFolder(path);
    return path;
  }

  static String? _validateName(String parent, String name, {String? unchanged}) {
    final invalid = FileManager.validateFilename(name);
    if (invalid != null) return invalid;
    if (name == unchanged) return null;
    final path = referenceChildPath(parent, name);
    if (Editor.isReservedPath(path)) return t.home.renameNote.noteNameReserved;
    if (FileManager.isDirectory(path) || FileManager.doesFileExist(path)) return t.home.newFolder.folderNameExists;
    return null;
  }

  static Future<void> menu(BuildContext anchor, String path, Future<void> Function() onChanged) async {
    final action = await showMenu<_FolderAction>(
      context: anchor,
      position: homePopupPosition(anchor),
      color: homePanel,
      items: [
        PopupMenuItem(value: _FolderAction.rename, child: Text(homeLabel(anchor, 'Rename folder', '重命名文件夹'))),
        PopupMenuItem(value: _FolderAction.color, child: Text(homeLabel(anchor, 'Folder color', '文件夹颜色'))),
        PopupMenuItem(value: _FolderAction.remove, child: Text(homeLabel(anchor, 'Delete folder', '删除文件夹'))),
      ],
    );
    if (action == null || !anchor.mounted) return;
    await referenceHomeOperation(anchor, () async {
      switch (action) {
        case _FolderAction.rename:
          final folder = p.posix.dirname(path);
          final oldName = p.posix.basename(path);
          final name = await showReferenceTextDialog(
            anchor,
            title: homeLabel(anchor, 'Rename folder', '重命名文件夹'),
            value: oldName,
            validate: (name) => _validateName(folder, name, unchanged: oldName),
          );
          if (name == null || name == oldName) return;
          await FileManager.renameDirectory(path, name);
          await ReferenceNoteStorage.relocate(path, referenceChildPath(folder, name), folder: true);
        case _FolderAction.color:
          await showDialog<void>(
            context: anchor,
            builder: (context) => AlertDialog(
              backgroundColor: homePanel,
              title: Text(homeLabel(context, 'Folder color', '文件夹颜色')),
              content: SizedBox(
                width: 350,
                child: FolderPalette(
                  selected: ReferenceNoteStorage.folderColor(path),
                  onSelect: (color) {
                    ReferenceNoteStorage.setFolderColor(path, color);
                    Navigator.pop(context);
                  },
                ),
              ),
            ),
          );
        case _FolderAction.remove:
          final name = p.posix.basename(path);
          if (!await confirmReferenceOperation(
            anchor,
            title: homeLabel(anchor, 'Delete folder', '删除文件夹'),
            message: homeLabel(anchor, 'Delete “$name” and move its documents to the trash?', '删除「$name」并将其中的文档移入回收站？'),
            confirm: homeLabel(anchor, 'Delete', '删除'),
          )) return;
          for (final document in await FileManager.getAllFiles()) {
            if (document.startsWith('$path/')) await ReferenceNoteStorage.trash(document);
          }
          await FileManager.deleteDirectory(path);
          ReferenceNoteStorage.forgetFolder(path);
      }
      await onChanged();
    });
  }
}

Future<String?> showReferenceTextDialog(
  BuildContext context, {
  required String title,
  String value = '',
  String? hint,
  String? location,
  String? confirm,
  bool allowEmpty = false,
  String? Function(String)? validate,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title: title, value: value, hint: hint, location: location, confirm: confirm, allowEmpty: allowEmpty, validate: validate),
);

Future<bool> confirmReferenceOperation(BuildContext context, {required String title, required String message, String? confirm}) async {
  return await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: homePanel,
      title: Text(title),
      content: Text(message),
      actions: [
        _OutlinePill(
          onPressed: () => Navigator.pop(context),
          label: confirm == null ? MaterialLocalizations.of(context).closeButtonLabel : t.common.cancel,
        ),
        if (confirm != null) _FilledPill(onPressed: () => Navigator.pop(context, true), label: confirm),
      ],
    ),
  ) ?? false;
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.value, this.hint, this.location, this.confirm, this.allowEmpty = false, this.validate});

  final String title, value;
  final String? hint, location, confirm;
  final bool allowEmpty;
  final String? Function(String)? validate;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _form = GlobalKey<FormState>();
  late final _value = TextEditingController(text: widget.value)..selection = TextSelection(baseOffset: 0, extentOffset: widget.value.length);

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _value.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: homeBackground,
    title: Text(widget.title),
    content: SizedBox(
      width: 415,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _value,
              maxLength: 80,
              autofocus: true,
              decoration: InputDecoration(
                labelText: widget.hint ?? widget.title,
                counterText: '',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: homeLabel(context, 'Clear text', '清空文本'),
                  onPressed: _value.clear,
                  icon: const Icon(Icons.cancel_outlined),
                ),
              ),
              textInputAction: TextInputAction.done,
              validator: (value) {
                final trimmed = value?.trim() ?? '';
                if (!widget.allowEmpty && trimmed.isEmpty) return t.home.renameNote.noteNameEmpty;
                return widget.validate?.call(trimmed);
              },
              onFieldSubmitted: (_) => _submit(),
            ),
            if (widget.location case final location?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(children: [
                  Text(homeLabel(context, 'Location:', '位置：')),
                  const SizedBox(width: 8),
                  const Icon(Icons.folder_outlined, size: 18),
                  const SizedBox(width: 6),
                  Flexible(child: Text(location, overflow: TextOverflow.ellipsis)),
                ]),
              ),
          ],
        ),
      ),
    ),
    actions: [
      _OutlinePill(onPressed: () => Navigator.pop(context), label: t.common.cancel),
      _FilledPill(onPressed: _submit, label: widget.confirm ?? MaterialLocalizations.of(context).okButtonLabel),
    ],
  );

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }
}

class _MoveDialog extends StatefulWidget {
  const _MoveDialog({required this.initial});

  final String initial;

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  final _children = <String, List<String>>{};
  final _expanded = <String>{'/'};
  String? _loadingError;
  late String _target = widget.initial;

  @override
  void initState() {
    super.initState();
    final folders = <String>['/'];
    var path = '/';
    for (final name in p.posix.split(widget.initial).where((name) => name != '/')) {
      path = referenceChildPath(path, name);
      folders.add(path);
    }
    for (final folder in folders) {
      _expanded.add(folder);
      _load(folder);
    }
  }

  Future<void> _load(String folder) async {
    try {
      final children = await FileManager.getChildrenOfDirectory(folder);
      if (mounted) setState(() {
        _children[folder] = children?.directories ?? [];
        _loadingError = null;
      });
    } catch (error, trace) {
      FileManager.log.warning('Could not open folder $folder', error, trace);
      if (mounted) setState(() => _loadingError = homeLabel(context, 'Could not open the folder', '无法读取文件夹'));
    }
  }

  Iterable<Widget> _rows(String folder, int depth) sync* {
    final children = _children[folder];
    final expanded = _expanded.contains(folder);
    yield Padding(
      padding: EdgeInsetsDirectional.only(start: (depth.clamp(0, 8) * 15).toDouble()),
      child: Material(
        color: _target == folder ? const Color(0xff142c49) : Colors.transparent,
        child: Row(children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: children?.isEmpty ?? false ? null : () {
              setState(() {
                if (expanded) {
                  _expanded.remove(folder);
                } else {
                  _expanded.add(folder);
                }
              });
              if (!expanded && children == null) _load(folder);
            },
            tooltip: expanded ? homeLabel(context, 'Collapse', '收起') : homeLabel(context, 'Expand', '展开'),
            icon: Icon(expanded ? Icons.arrow_drop_down : Icons.arrow_right),
          ),
          Expanded(
            child: ListTile(
              selected: _target == folder,
              leading: Icon(folder == '/' ? Icons.grid_view : Icons.folder_outlined, size: 21),
              title: Text(referenceFolderName(context, folder), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: _target == folder ? const Icon(Icons.check) : null,
              contentPadding: const EdgeInsetsDirectional.only(end: 16),
              onTap: () => setState(() => _target = folder),
            ),
          ),
        ]),
      ),
    );
    if (expanded && children != null) {
      for (final child in children) {
        yield* _rows(referenceChildPath(folder, child), depth + 1);
      }
    }
  }

  Future<void> _create() async {
    final parent = _target;
    await referenceHomeOperation(context, () async {
      final path = await ReferenceFolderActions.create(context, parent);
      if (path == null || !mounted) return;
      setState(() {
        _target = path;
        _expanded.add(parent);
      });
      await _load(parent);
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: homeBackground,
    alignment: Alignment.topCenter,
    insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
    child: SizedBox(
      width: 660,
      height: MediaQuery.sizeOf(context).height * .88,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(children: [
            _OutlinePill(onPressed: () => Navigator.pop(context), label: t.common.cancel),
            Expanded(child: Text(homeLabel(context, 'Folders', '文件夹'), textAlign: TextAlign.center)),
            _FilledPill(onPressed: () => Navigator.pop(context, _target), label: homeLabel(context, 'Move here', '移入')),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(children: [
            ListTile(
              leading: const Icon(Icons.add_circle_outline, color: _blue),
              title: Text(t.home.newFolder.newFolder, style: const TextStyle(color: _blue)),
              onTap: _create,
            ),
            if (_loadingError case final error?) Padding(padding: const EdgeInsets.all(14), child: Text(error)),
            ..._rows('/', 0),
          ]),
        ),
      ]),
    ),
  );
}

class _OutlinePill extends StatelessWidget {
  const _OutlinePill({required this.onPressed, required this.label});
  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(foregroundColor: _blue, side: const BorderSide(color: _blue, width: 2)),
    child: Text(label),
  );
}

class _FilledPill extends StatelessWidget {
  const _FilledPill({required this.onPressed, required this.label});
  final VoidCallback onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: Colors.white),
    child: Text(label),
  );
}
