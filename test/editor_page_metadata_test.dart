import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/flavor_config.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();

  test('SBN round trips document tags, creation time and page annotations', () async {
    final note = EditorCoreInfo(filePath: '/Annotated');
    addTearDown(note.dispose);
    note.tag = 'Project';
    note.pages.addAll([
      EditorPage(tag: 'To review', comment: 'Check the table.\nCompare page 2.'),
      EditorPage(outlineTitle: 'Summary'),
      EditorPage(),
    ]);
    expect(note.pages.first.isEmpty, isFalse);

    final (bytes, _) = note.saveToBinary(currentPageIndex: 0);
    final reopened = await EditorCoreInfo.loadFromFileContents(
      bsonBytes: bytes,
      path: note.filePath,
      onlyFirstPage: false,
    );
    addTearDown(reopened.dispose);

    expect(reopened.tag, 'Project');
    expect(reopened.createdAt!.isAtSameMomentAs(note.createdAt!), isTrue);
    expect(reopened.pages, hasLength(3));
    expect(reopened.pages.first.tag, 'To review');
    expect(reopened.pages.first.comment, 'Check the table.\nCompare page 2.');
    expect(reopened.pages[1].outlineTitle, 'Summary');
    expect(reopened.pages[1].isEmpty, isFalse);
    expect(reopened.pages.last.isEmpty, isTrue);
  });

  test('Existing SBN documents do not acquire invented creation metadata', () {
    final note = EditorCoreInfo.fromJson(
      {'v': EditorCoreInfo.sbnVersion, 'z': [<String, dynamic>{}]},
      filePath: '/Legacy',
      onlyFirstPage: false,
    );
    addTearDown(note.dispose);
    final (json, _) = note.toJson();

    expect(note.createdAt, isNull);
    expect(note.tag, isNull);
    expect(note.pages.single.tag, isNull);
    expect(note.pages.single.comment, isNull);
    expect(note.pages.single.outlineTitle, isNull);
    expect(json, isNot(contains('createdAt')));
  });
}
