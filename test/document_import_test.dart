import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/document_import.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/pages/editor/editor.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlavorConfig.setup();
  setupMockPathProvider();
  setUpAll(pdfrxFlutterInitialize);

  test(
    'PDF import keeps mixed page dimensions and one original PDF asset',
    () async {
      final temp = await Directory.systemTemp.createTemp('saber-pdf-import-');
      addTearDown(() => temp.delete(recursive: true));
      await FileManager.init(
        documentsDirectory: temp.path,
        shouldWatchRootDirectory: false,
      );
      final pdf = pw.Document();
      for (final size in const [
        PdfPageFormat(200, 300),
        PdfPageFormat(500, 250),
      ]) {
        pdf.addPage(pw.Page(pageFormat: size, build: (_) => pw.SizedBox()));
      }
      final original = await pdf.save();
      final source = await File('${temp.path}/layout.pdf')
          .writeAsBytes(original);
      const notePath = '/Layout';
      await importReferenceDocument(notePath, [_PickedPdf(source)]);
      await source.delete();

      final note = await EditorCoreInfo.loadFromFilePath(notePath);
      addTearDown(note.dispose);
      expect(note.pages.last.isEmpty, isTrue);
      final imported = note.pages.take(note.pages.length - 1);
      expect(imported.map((page) => page.size.aspectRatio), [
        closeTo(2 / 3, .00001),
        2,
      ]);
      final layers = imported.map((page) => page.backgroundImage! as PdfEditorImage);
      expect(layers.map((layer) => layer.pdfPage), [0, 1]);
      final path = FileManager.getFile('$notePath${Editor.extension}.0').path;
      expect(layers.map((layer) => layer.pdfFile?.path), [path, path]);
      expect(await File(path).readAsBytes(), original);
    },
  );
}

final class _PickedPdf extends PlatformFile {
  _PickedPdf(this.file);
  final File file;

  @override
  String get name => 'layout.pdf';
  @override
  Uri get uri => file.uri;
  @override
  Never get xFile => throw UnsupportedError('Local file used directly');
  @override
  Future<int> length() => file.length();
  @override
  int lengthSync() => file.lengthSync();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() => file.openRead().cast<Uint8List>();
}
