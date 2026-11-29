import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saber/components/home/reference_note_storage.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/pages/editor/editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory testRoot;

  setUp(() async {
    testRoot = await Directory.systemTemp.createTemp('saber-reference-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return '${testRoot.path}/support';
      }
      return null;
    });
    await FileManager.init(
      documentsDirectory: '${testRoot.path}/documents',
      shouldWatchRootDirectory: false,
    );
    await ReferenceNoteStorage.ready();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await testRoot.delete(recursive: true);
  });

  Future<void> writeNote(String path, String tag, DateTime modified) async {
    final note = EditorCoreInfo(filePath: path)
      ..tag = tag
      ..pages.add(EditorPage());
    try {
      final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
      await FileManager.writeFile(
        '$path${Editor.extension}',
        bytes,
        awaitWrite: true,
        lastModified: modified,
      );
    } finally {
      note.dispose();
    }
  }

  test('Revisions track document moves and restore actual prior contents', () async {
    const original = '/First';
    const renamed = '/Folder/Second';
    await writeNote(original, 'before', DateTime(2024));
    await ReferenceNoteStorage.snapshot('$original${Editor.extension}');
    await writeNote(original, 'after', DateTime(2025));
    await FileManager.moveFile('$original${Editor.extension}', '$renamed${Editor.extension}');
    await ReferenceNoteStorage.relocate(original, renamed);

    expect(await ReferenceNoteStorage.versions(original), isEmpty);
    final version = (await ReferenceNoteStorage.versions(renamed)).single;
    await ReferenceNoteStorage.restoreVersion(renamed, version);
    expect((await ReferenceDocument.load(renamed)).tag, 'before');
    expect(await ReferenceNoteStorage.versions(renamed), hasLength(2));
  });

  test('Recycle bin restores notes under a unique name without overwriting', () async {
    const path = '/My note.sbn2';
    await writeNote(path, 'recycled', DateTime(2025));
    ReferenceNoteStorage.setFavorite(path, true);
    await ReferenceNoteStorage.trash(path);
    expect(await ReferenceNoteStorage.documentFile(path), isNull);
    final id = ReferenceNoteStorage.trashed.single;
    final deleted = (await ReferenceNoteStorage.readTrashed(id))!;
    expect(deleted.tag, 'recycled');
    expect(deleted.favorite, isTrue);

    await writeNote(path, 'replacement', DateTime(2026));
    await ReferenceNoteStorage.restoreTrash(id);
    expect(ReferenceNoteStorage.trashed, isEmpty);
    expect((await ReferenceDocument.load(path)).tag, 'replacement');
    final restored = await ReferenceDocument.load('$path (2)');
    expect(restored.tag, 'recycled');
    expect(restored.favorite, isTrue);
  });

  test('An editor page can be recovered without writing a live note first', () async {
    const path = '/Page recovered';
    final page = EditorCoreInfo(filePath: path)..pages.add(EditorPage());
    try {
      await ReferenceNoteStorage.trashPage(page);
    } finally {
      page.dispose();
    }
    expect(await ReferenceNoteStorage.documentFile(path), isNull);
    final id = ReferenceNoteStorage.trashed.single;
    expect((await ReferenceNoteStorage.readTrashed(id))?.pages, 1);
    await ReferenceNoteStorage.restoreTrash(id);
    expect((await ReferenceDocument.load(path)).pages, 1);
  });
}
