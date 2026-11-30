import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bson/bson.dart';
import 'package:crypto/crypto.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/foundation.dart';
import 'dart:ui' show Color;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/is_this_a_test.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:stow_plain/stow_plain.dart';

/// Local library metadata is separate from the synchronized document tree.
class ReferenceNoteStorage {
  static final _prefs = PlainStow<String>(
    'referenceLibraryMetadata',
    '{}',
    volatile: isThisATest,
  );
  static Listenable get changes => _prefs;
  static Future<void> ready() async {
    if (isThisATest || _prefs.loaded) return;
    await _prefs.waitUntilRead();
  }

  static String? _rootPath;
  static late String _rootHash;
  static String get _rootKey {
    final path = FileManager.documentsDirectory;
    if (path != _rootPath) {
      _rootPath = path;
      _rootHash = sha256.convert(utf8.encode(path)).toString();
    }
    return _rootHash;
  }
  static String? _lastValue;
  static Map<String, dynamic> _decoded = {};

  static Map<String, dynamic> get _state {
    final value = _prefs.value;
    if (value != _lastValue) {
      _decoded = (jsonDecode(value) as Map).cast<String, dynamic>();
      _lastValue = value;
    }
    return _decoded;
  }

  static Map<String, dynamic> _table(String name) {
    final state = _state;
    final key = _rootKey;
    final root = state.putIfAbsent(key, () => <String, dynamic>{}) as Map;
    return (root.putIfAbsent(name, () => <String, dynamic>{}) as Map).cast<String, dynamic>();
  }

  static void _persist() {
    final value = jsonEncode(_state);
    _lastValue = value;
    _prefs.value = value;
  }

  static Map<String, dynamic> note(String path) =>
      (_table('notes')[path] as Map?)?.cast<String, dynamic>() ?? const {};

  static int? folderColor(String path) => _table('folders')[path] as int?;

  static Iterable<String> get favorites => _table('notes').entries
      .where((entry) => (entry.value as Map)['favorite'] == true)
      .map((entry) => entry.key);

  static String? get sort => _table('shelf')['sort'] as String?;
  static set sort(String? value) {
    _table('shelf')['sort'] = value;
    _persist();
  }

  static void setFolderColor(String path, int? color) {
    final table = _table('folders');
    if (color == null) {
      table.remove(path);
    } else {
      table[path] = color;
    }
    _persist();
  }

  static List<String> get tags => _table('tags').keys.toList()..sort();
  static void addTag(String tag) {
    final tags = _table('tags');
    if (tags.containsKey(tag)) return;
    tags[tag] = true;
    _persist();
  }

  static Future<void> renameTag(String oldTag, String? newTag) async {
    if (oldTag == newTag) return;
    for (final path in await FileManager.getAllFiles()) {
      final file = await documentFile(path);
      if (file == null || !file.path.endsWith(Editor.extension)) continue;
      final data = await _readBson(file);
      if (data['tag'] == oldTag) await _writeTag(file, data, newTag, path: path);
    }
    for (final id in trashed.toList()) {
      final folder = await _storage(id);
      final file = File(p.join(folder.path, 'trash', 'note${Editor.extension}'));
      if (!await file.exists()) continue;
      final data = await _readBson(file);
      if (data['tag'] == oldTag) await _writeTag(file, data, newTag);
    }
    final tags = _table('tags')..remove(oldTag);
    if (newTag != null) tags[newTag] = true;
    _persist();
  }

  static Future<Map<String, dynamic>> _readBson(File file) async =>
      BsonCodec.deserialize(BsonBinary.from(await file.readAsBytes()));

  static Future<void> _writeTag(File file, Map<String, dynamic> data, String? tag, {String? path}) async {
    if (tag == null) {
      data.remove('tag');
    } else {
      data['tag'] = tag;
    }
    final bytes = BsonCodec.serialize(data).byteList;
    if (path == null) {
      await file.writeAsBytes(bytes);
    } else {
      await snapshot('$path${Editor.extension}');
      await FileManager.writeFile('$path${Editor.extension}', bytes, awaitWrite: true);
    }
  }

  static Future<void> setTag(String path, String? tag) async {
    final file = await documentFile(path);
    if (file == null) throw StateError('Document no longer exists: $path');
    final data = file.path.endsWith(Editor.extension)
        ? await _readBson(file)
        : _legacyTagDocument(jsonDecode(await file.readAsString()));
    if (data['tag'] == tag) return;
    await _writeTag(file, data, tag, path: path);
    if (tag != null) addTag(tag);
  }

  // Old JSON notes may be a stroke list or an object with inline assets.
  static Map<String, dynamic> _legacyTagDocument(dynamic json) => json is List
      ? {'v': 0, 's': json}
      : (json as Map).cast<String, dynamic>();

  static void setFavorite(String path, bool favorite) => _update(path, 'favorite', favorite ? true : null);

  static Set<String> get favoriteTemplates => _table('templates').keys.toSet();
  static void setFavoriteTemplate(String template, bool favorite) {
    final templates = _table('templates');
    if (favorite) {
      templates[template] = true;
    } else {
      templates.remove(template);
    }
    _persist();
  }

  static ({Color paper, CanvasBackgroundPattern pattern, bool landscape, Color? cover})?
  get lastTemplate {
    final value = _table('templateDefaults')['last'] as Map?;
    if (value == null) return null;
    final cover = value['cover'] as int?;
    return (
      paper: Color(value['paper'] as int),
      pattern: CanvasBackgroundPattern.fromName(value['pattern'] as String),
      landscape: value['landscape'] as bool,
      cover: cover == null ? null : Color(cover),
    );
  }

  static void rememberTemplate({
    required Color paper,
    required CanvasBackgroundPattern pattern,
    required bool landscape,
    required Color? cover,
  }) {
    _table('templateDefaults')['last'] = {
      'paper': paper.toARGB32(),
      'pattern': pattern.name,
      'landscape': landscape,
      'cover': cover?.toARGB32(),
    };
    _persist();
  }

  static void _update(String path, String field, Object? value) {
    final table = _table('notes');
    final record = Map<String, dynamic>.of(note(path));
    if (value == null) {
      record.remove(field);
    } else {
      record[field] = value;
    }
    if (record.isEmpty) {
      table.remove(path);
    } else {
      table[path] = record;
    }
    _persist();
  }

  static Future<void> recordCreated(String path, {Color? cover}) async {
    await ready();
    final record = Map<String, dynamic>.of(note(path))
      ..['created'] = DateTime.now().millisecondsSinceEpoch;
    if (cover != null) record['cover'] = cover.toARGB32();
    _table('notes')[path] = record;
    _persist();
  }

  static Future<void> relocate(String from, String to, {bool folder = false}) async {
    if (from == to) return;
    await ready();
    for (final table in [_table('notes'), if (folder) _table('folders')]) {
      for (final oldPath in table.keys.toList()) {
        if (oldPath == from || (folder && oldPath.startsWith('$from/'))) {
          table['$to${oldPath.substring(from.length)}'] = table.remove(oldPath);
        }
      }
    }
    _persist();
  }

  static void forgetFolder(String folder) {
    final folders = _table('folders');
    folders.removeWhere((path, _) => path == folder || path.startsWith('$folder/'));
    _persist();
  }

  static String _makeId() {
    final random = Random.secure();
    return base64Url.encode(List<int>.generate(18, (_) => random.nextInt(256)));
  }

  static Future<Directory> _storage(String id) async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'reference-notes', _rootKey, id));
  }

  static Future<Directory> _noteStorage(String path) async {
    var id = note(path)['id'] as String?;
    if (id == null) {
      id = _makeId();
      _update(path, 'id', id);
    }
    return _storage(id);
  }

  /// Checks title collisions without treating a title suffix as the extension.
  static Future<String> uniquePath(String path) async {
    final full = await FileManager.suffixFilePathToMakeItUnique('$path${Editor.extension}');
    return full.substring(0, full.length - Editor.extension.length);
  }

  static Future<File?> documentFile(String path) async {
    final current = FileManager.getFile('$path${Editor.extension}');
    if (await current.exists()) return current;
    final legacy = FileManager.getFile('$path${Editor.extensionOldJson}');
    return await legacy.exists() ? legacy : null;
  }

  static Future<String?> _extension(String path) async {
    final file = await documentFile(path);
    return file == null ? null : p.extension(file.path);
  }

  static String _basePath(String path) {
    for (final extension in [Editor.extension, Editor.extensionOldJson]) {
      if (path.endsWith(extension)) return path.substring(0, path.length - extension.length);
    }
    return path;
  }

  static Future<void> _copyBundle(String path, String extension, Directory target) async {
    final staging = Directory('${target.path}.partial');
    await staging.create(recursive: true);
    final source = FileManager.getFile('$path$extension');
    try {
      final copy = await source.copy(p.join(staging.path, 'note$extension'));
      await copy.setLastModified(await source.lastModified());
      await for (final asset in assetFiles(source, includePreview: true)) {
        final suffix = asset.path.substring(source.path.length);
        await asset.copy(p.join(staging.path, 'note$extension$suffix'));
      }
      await staging.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  /// Captures the previous on-disk document and its assets before an editor save.
  static Future<void> snapshot(String filePath, {Directory? retain}) async {
    final path = _basePath(filePath);
    if (Editor.isReservedPath(path)) return;
    try {
      final extension = await _extension(path);
      if (extension == null) return;
      await ready();
      final folder = await _noteStorage(path);
      final source = FileManager.getFile('$path$extension');
      final modified = await source.lastModified();
      if (note(path)['created'] == null) _update(path, 'created', modified.millisecondsSinceEpoch);
      final version = Directory(p.join(folder.path, 'versions', '${modified.microsecondsSinceEpoch}'));
      if (!await version.exists()) await _copyBundle(path, extension, version);
      final versions = await _versions(folder);
      for (final expired in versions.where((version) => version.path != retain?.path).skip(retain == null ? 12 : 11)) {
        await expired.delete(recursive: true);
      }
    } catch (error, trace) {
      FileManager.log.warning('Could not capture revision for $path', error, trace);
    }
  }

  static Future<List<Directory>> _versions(Directory folder) async {
    final versionsFolder = Directory(p.join(folder.path, 'versions'));
    if (!await versionsFolder.exists()) return [];
    final versions = <Directory>[];
    await for (final entity in versionsFolder.list(followLinks: false)) {
      if (entity is Directory && int.tryParse(p.basename(entity.path)) != null) versions.add(entity);
    }
    versions.sort((a, b) => b.path.compareTo(a.path));
    return versions;
  }

  static Future<List<Directory>> versions(String path) async {
    await ready();
    final id = note(path)['id'] as String?;
    return id == null ? [] : _versions(await _storage(id));
  }

  static DateTime versionTime(Directory version) => DateTime.fromMicrosecondsSinceEpoch(int.parse(p.basename(version.path)));

  static Future<void> _writeBundle(Directory source, String path) async {
    final current = File(p.join(source.path, 'note${Editor.extension}'));
    final extension = await current.exists() ? Editor.extension : Editor.extensionOldJson;
    final file = File(p.join(source.path, 'note$extension'));
    final target = '$path$extension';
    final oldExtension = await _extension(path);
    final bytes = await file.readAsBytes();
    var i = 0;
    while (true) {
      final asset = File('${file.path}.$i');
      if (!await asset.exists()) break;
      await FileManager.writeFile('$target.$i', await asset.readAsBytes(), awaitWrite: true);
      i++;
    }
    await FileManager.removeUnusedAssets(target, numAssets: i);
    final preview = File('${file.path}.p');
    if (await preview.exists()) {
      await FileManager.writeFile('$target.p', await preview.readAsBytes(), awaitWrite: true);
    } else {
      await FileManager.deleteFile('$target.p', alsoDeleteAssets: false);
    }
    if (oldExtension != null && oldExtension != extension) {
      await FileManager.deleteFile('$path$oldExtension');
    }
    await FileManager.writeFile(target, bytes, awaitWrite: true);
  }

  static Future<void> restoreVersion(String path, Directory version) async {
    await snapshot('$path${Editor.extension}', retain: version);
    await _writeBundle(version, path);
  }

  static Iterable<String> get trashed => _table('trash').keys;

  static Future<ReferenceDocument?> readTrashed(String id) async {
    final metadata = (_table('trash')[id] as Map?)?.cast<String, dynamic>();
    if (metadata == null) return null;
    final backup = Directory(p.join((await _storage(id)).path, 'trash'));
    final current = File(p.join(backup.path, 'note${Editor.extension}'));
    final file = await current.exists() ? current : File(p.join(backup.path, 'note${Editor.extensionOldJson}'));
    return ReferenceDocument.read(metadata['path'] as String, metadata, file, trashId: id);
  }

  static Future<void> trash(String path) async {
    final extension = await _extension(path);
    if (extension == null) return;
    await ready();
    final folder = await _noteStorage(path);
    final id = p.basename(folder.path);
    final backup = Directory(p.join(folder.path, 'trash'));
    if (!await backup.exists()) await _copyBundle(path, extension, backup);
    final metadata = Map<String, dynamic>.of(note(path))
      ..['path'] = path
      ..['created'] ??= (await FileManager.getFile('$path$extension').lastModified()).millisecondsSinceEpoch;
    await FileManager.deleteFile('$path$extension');
    _table('trash')[id] = metadata;
    _table('notes').remove(path);
    _persist();
  }

  /// Archives a detached page as a document without creating a live note or syncing it.
  static Future<void> trashPage(EditorCoreInfo note) async {
    if (note.pages.length != 1 || !note.filePath.startsWith('/') || Editor.isReservedPath(note.filePath)) {
      throw ArgumentError.value(note.filePath, 'note', 'Expected one page and a restorable document path');
    }
    await ready();
    final id = _makeId();
    final folder = await _storage(id);
    final backup = Directory(p.join(folder.path, 'trash'));
    try {
      final (bytes, assets) = note.saveToBinary(currentPageIndex: 0);
      await backup.create(recursive: true);
      final path = p.join(backup.path, 'note${Editor.extension}');
      for (var i = 0; i < assets.length; i++) {
        await File('$path.$i').writeAsBytes(await assets.getBytes(i));
      }
      await File(path).writeAsBytes(bytes);
    } catch (_) {
      if (await folder.exists()) await folder.delete(recursive: true);
      rethrow;
    }
    _table('trash')[id] = {
      'path': note.filePath,
      'id': id,
      'created': DateTime.now().millisecondsSinceEpoch,
    };
    _persist();
  }

  static Future<void> restoreTrash(String id) async {
    final table = _table('trash');
    final metadata = (table[id] as Map?)?.cast<String, dynamic>();
    if (metadata == null) return;
    final original = metadata['path'] as String;
    final path = await uniquePath(original);
    final folder = Directory(p.join((await _storage(id)).path, 'trash'));
    await _writeBundle(folder, path);
    _table('notes')[path] = Map<String, dynamic>.of(metadata)..remove('path');
    table.remove(id);
    _persist();
    await folder.delete(recursive: true);
  }

  static Stream<File> assetFiles(File document, {bool includePreview = false}) async* {
    for (var i = 0; ; i++) {
      final asset = File('${document.path}.$i');
      if (!await asset.exists()) break;
      yield asset;
    }
    if (includePreview) {
      final preview = File('${document.path}.p');
      if (await preview.exists()) yield preview;
    }
  }
}

class ReferenceDocument {
  const ReferenceDocument({
    required this.path,
    this.trashId,
    this.preview,
    this.created,
    this.modified,
    this.size,
    this.tag,
    bool favorite = false,
    this.pdf = false,
    this.pages,
    Color? cover,
    this.color,
    this.pattern = CanvasBackgroundPattern.none,
    File? source,
  }) : _favorite = favorite,
       _cover = cover,
       _source = source;

  final String path;
  final String? trashId;
  final File? preview;
  final DateTime? created, modified;
  final int? size, pages;
  final String? tag;
  final bool _favorite, pdf;
  final Color? _cover, color;
  final File? _source;
  final CanvasBackgroundPattern pattern;
  String get name => p.posix.basename(path);
  bool get inTrash => trashId != null;
  bool get favorite => inTrash ? _favorite : ReferenceNoteStorage.note(path)['favorite'] == true;
  Color? get cover {
    if (inTrash) return _cover;
    final value = ReferenceNoteStorage.note(path)['cover'] as int?;
    return value == null ? null : Color(value);
  }

  Future<int?> totalSize() async {
    final source = _source;
    if (source == null) return size;
    var total = size ?? 0;
    await for (final asset in ReferenceNoteStorage.assetFiles(source)) {
      total += await asset.length();
    }
    return total;
  }

  static Future<ReferenceDocument> load(String path) async {
    final file = await ReferenceNoteStorage.documentFile(path);
    if (file == null) return ReferenceDocument(path: path);
    return read(path, ReferenceNoteStorage.note(path), file);
  }

  static Future<ReferenceDocument> read(String path, Map<String, dynamic> metadata, File file, {String? trashId}) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) return ReferenceDocument(path: path, trashId: trashId);
    final preview = File('${file.path}.p');
    final cover = metadata['cover'] as int?;
    final recordedCreation = metadata['created'] as int?;
    DateTime? created;
    String? tag;
    int? pages;
    var pdf = false;
    Color? color;
    var pattern = CanvasBackgroundPattern.none;
    try {
      final data = file.path.endsWith(Editor.extension)
          ? await ReferenceNoteStorage._readBson(file)
          : jsonDecode(await file.readAsString());
      if (data is Map) {
        tag = data['tag'] as String?;
        final createdAt = data['createdAt'];
        if (createdAt is String) created = DateTime.tryParse(createdAt)?.toLocal();
        final pageList = data['z'] as List?;
        pages = pageList?.length;
        pdf = pageList?.any((page) => page is Map && page['b'] is Map && (page['b'] as Map).containsKey('pdfi')) ?? false;
        final value = data['b'];
        if (value is int) color = Color(value);
        if (value is Int64) color = Color(value.toInt());
        pattern = CanvasBackgroundPattern.fromName(data['p'] as String?);
      } else if (data is List) {
        pages = 1;
      }
    } catch (error, trace) {
      FileManager.log.fine('Could not read preview details for $path', error, trace);
    }
    return ReferenceDocument(
      source: file,
      path: path,
      trashId: trashId,
      preview: await preview.exists() ? preview : null,
      created: created ?? (recordedCreation == null
          ? stat.modified
          : DateTime.fromMillisecondsSinceEpoch(recordedCreation)),
      modified: stat.modified,
      size: stat.size,
      tag: tag,
      favorite: metadata['favorite'] == true,
      pdf: pdf,
      pages: pages,
      cover: cover == null ? null : Color(cover),
      color: color,
      pattern: pattern,
    );
  }
}
