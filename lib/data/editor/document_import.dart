import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show Document, QuillController;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:xml/xml.dart';

/// Creates the note at [path] from the picked [files].
///
/// Photos each become a page sized to their aspect ratio. Office documents and
/// EPUBs are converted to plain text, laid out onto A4 pages and stored in the
/// page's rich-text layer. Formats that cannot be read without a converter are
/// rejected with a [FormatException] instead of silently producing a blank note.
Future<void> importReferenceDocument(
  String path,
  List<PlatformFile> files, {
  bool photos = false,
}) async {
  if (files.isEmpty) throw const FormatException('No files were selected');
  final note = await EditorCoreInfo.loadFromFilePath(path);
  try {
    final pages = <EditorPage>[];
    if (photos) {
      for (final file in files) {
        pages.add(await _photoPage(note, file, pageIndex: pages.length));
      }
    } else {
      final file = files.first;
      final extension = (file.extension ?? '').toLowerCase();
      final bytes = await file.readAsBytes();
      if (extension == 'epub') {
        pages.addAll(_textPages(note, _epub([[file.name, bytes]])));
      } else if (extension == 'docx' || extension == 'pptx' ||
          extension == 'xlsx') {
        pages.addAll(_textPages(note, _office(extension, bytes)));
      } else if (extension == 'doc' || extension == 'ppt' ||
          extension == 'xls') {
        throw FormatException(
          'Legacy .$extension files cannot be read. '
          'Save the document as .${extension}x and import it again.',
        );
      } else {
        throw FormatException('Unsupported document type: .$extension');
      }
    }
    if (pages.isEmpty) {
      throw const FormatException('The document contains no readable content');
    }
    note.pages.addAll(pages);
    note.initialPageIndex = 0;
    final (bson, assets) = note.saveToBinary(currentPageIndex: 0);
    await Future.wait([
      for (var i = 0; i < assets.length; i++)
        assets.getBytes(i).then((bytes) => FileManager.writeFile(
              '$path${Editor.extension}.$i',
              bytes,
              awaitWrite: true,
            )),
    ]);
    await FileManager.writeFile('$path${Editor.extension}', bson,
        awaitWrite: true);
  } finally {
    note.dispose();
  }
}

Size get _pageSize => EditorPage.normalizePageSize(210, 297);

const _margin = 15.0;
const _lineHeight = 18.0;
const _columnWidth = 7.2;

EditorPage _textPage(EditorCoreInfo note, String text, int pageIndex) {
  final size = _pageSize;
  return EditorPage(
    size: size,
    quill: QuillStruct(
      controller: QuillController(
        document: Document.fromJson([
          {'insert': text.isEmpty ? '\n' : text},
        ]),
        selection: const TextSelection.collapsed(offset: 0),
      ),
      focusNode: FocusNode(debugLabel: 'Imported page'),
    ),
  )..updatePageIndex(pageIndex);
}

List<EditorPage> _textPages(EditorCoreInfo note, List<String> paragraphs) {
  final size = _pageSize;
  final columns = ((size.width - 2 * _margin) / _columnWidth).floor().clamp(8, 200);
  final linesPerPage =
      ((size.height - 2 * _margin) / _lineHeight).floor().clamp(4, 200);
  final pages = <String>[];
  final current = <String>[];
  var used = 0;
  void flush() {
    if (current.isEmpty) return;
    pages.add('${current.join('\n')}\n');
    current.clear();
    used = 0;
  }

  for (final paragraph in paragraphs) {
    final lines = (_columns(paragraph) / columns).ceil().clamp(1, 10000);
    if (used + lines > linesPerPage && current.isNotEmpty) flush();
    current.add(paragraph);
    used += lines;
    while (used > linesPerPage) {
      // Extremely long paragraphs are split rather than overflowing a page.
      flush();
    }
  }
  flush();
  if (pages.isEmpty) pages.add('\n');
  return [
    for (final (index, text) in pages.indexed) _textPage(note, text, index),
  ];
}

/// Rough display width of [text] in columns; CJK and other wide glyphs count twice.
int _columns(String text) {
  var columns = 0;
  for (final rune in text.runes) {
    if (rune == 0x09) {
      columns += 4;
    } else if (rune >= 0x2e80) {
      columns += 2;
    } else {
      columns += 1;
    }
  }
  return columns;
}

Future<EditorPage> _photoPage(
  EditorCoreInfo note,
  PlatformFile file, {
  required int pageIndex,
}) async {
  final bytes = await file.readAsBytes();
  final extension = '.${file.extension?.toLowerCase() ?? 'png'}';
  final natural = await _decodeSize(bytes);
  final portrait = natural.height >= natural.width;
  final size = portrait
      ? EditorPage.normalizePageSize(210, 210 * natural.height / natural.width)
      : EditorPage.normalizePageSize(210 * natural.width / natural.height, 210);
  final available = Rect.fromLTRB(
    _margin,
    _margin,
    size.width - _margin,
    size.height - _margin,
  );
  final scale = (available.width / natural.width)
      .clamp(0.0, available.height / natural.height);
  final rect = Rect.fromCenter(
    center: available.center,
    width: natural.width * scale,
    height: natural.height * scale,
  );
  final image = PngEditorImage(
    id: note.nextImageId++,
    extension: extension,
    imageProvider: MemoryImage(bytes),
    assetCache: note.assetCache,
    pageIndex: pageIndex,
    pageSize: size,
    naturalSize: natural,
    dstRect: rect,
    srcRect: Offset.zero & natural,
    newImage: false,
    invertible: false,
    onMoveImage: (_, _) {},
    onDeleteImage: (_) {},
    onMiscChange: () {},
  );
  return EditorPage(size: size, images: [image])
    ..updatePageIndex(pageIndex);
}

Future<Size> _decodeSize(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      return Size(frame.image.width.toDouble(), frame.image.height.toDouble());
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

// ---------------------------------------------------------------------------
// Container formats

List<String> _office(String extension, Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes);
  switch (extension) {
    case 'docx':
      return _docx(archive);
    case 'pptx':
      return _pptx(archive);
    case 'xlsx':
      return _xlsx(archive);
  }
  throw FormatException('Unsupported document type: .$extension');
}

XmlDocument _xml(Archive archive, String name) {
  final file = archive.files
      .where((file) => file.isFile && file.name.replaceAll('\\', '/') == name)
      .firstOrNull;
  if (file == null) throw FormatException('Missing $name in the archive');
  return XmlDocument.parse(utf8.decode(file.readBytes()!));
}

List<String> _docx(Archive archive) {
  final document = _xml(archive, 'word/document.xml');
  return [
    for (final paragraph in document.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'p'))
      _cleanParagraph(paragraph.descendants.whereType<XmlElement>().where(
            (element) =>
                element.name.local == 't' ||
                element.name.local == 'tab' ||
                element.name.local == 'br',
          ).map((element) => switch (element.name.local) {
            'tab' => '\t',
            'br' => '\n',
            _ => element.innerText,
          }).join()),
  ]..removeWhere((line) => line.isEmpty);
}

List<String> _pptx(Archive archive) {
  final slides = archive.files
      .where((file) =>
          file.isFile && RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(file.name))
      .toList()
    ..sort((a, b) => _slideNumber(a.name).compareTo(_slideNumber(b.name)));
  if (slides.isEmpty) throw const FormatException('The presentation has no slides');
  return [
    for (final slide in slides)
      ...() {
        final xml = XmlDocument.parse(utf8.decode(slide.readBytes()!));
        final paragraph = xml.descendants
            .whereType<XmlElement>()
            .where((element) => element.name.local == 't')
            .map((element) => element.innerText)
            .join(' ');
        return [_cleanParagraph(paragraph)];
      }(),
  ]..removeWhere((line) => line.isEmpty);
}

int _slideNumber(String name) =>
    int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(name)?.group(1) ?? '') ?? 0;

List<String> _xlsx(Archive archive) {
  final shared = _xml(archive, 'xl/sharedStrings.xml')
      .descendants
      .whereType<XmlElement>()
      .where((element) => element.name.local == 'si')
      .map((element) => _cleanParagraph(element.innerText))
      .toList();
  final sheet = _xml(archive, 'xl/worksheets/sheet1.xml');
  return [
    for (final row in sheet.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'row'))
      _cleanParagraph(row.descendants
          .whereType<XmlElement>()
          .where((element) => element.name.local == 'c')
          .map((cell) {
        final value = cell.descendants
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'v')
            .firstOrNull
            ?.innerText;
        if (value == null) return '';
        if (cell.getAttribute('t') == 's') {
          final index = int.tryParse(value);
          return index != null && index < shared.length ? shared[index] : '';
        }
        return value;
      }).join('\t')),
  ]..removeWhere((line) => line.isEmpty);
}

/// Reads the text of an EPUB from `[file name, bytes]` pairs.
///
/// The list contains the `.epub` itself; every xhtml document inside it is
/// appended in reading order.
List<String> _epub(List<List<Object>> sources) {
  final bytes = sources.first[1] as Uint8List;
  final archive = ZipDecoder().decodeBytes(bytes);
  final container = _xml(archive, 'META-INF/container.xml');
  final rootFile = container.descendants
      .whereType<XmlElement>()
      .where((element) => element.name.local == 'rootfile')
      .firstOrNull
      ?.getAttribute('full-path');
  if (rootFile == null) throw const FormatException('Invalid EPUB: no rootfile');
  final rootDir = p.posix.dirname(rootFile.replaceAll('\\', '/'));
  final documents = archive.files
      .where((file) =>
          file.isFile &&
          (file.name.toLowerCase().endsWith('.xhtml') ||
              file.name.toLowerCase().endsWith('.html')) &&
          (rootDir == '.' || file.name.startsWith('$rootDir/')))
      .toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  if (documents.isEmpty) {
    throw const FormatException('The EPUB contains no readable text');
  }
  final paragraphs = <String>[];
  for (final document in documents) {
    final parsed = html_parser.parse(utf8.decode(document.readBytes()!));
    final body = parsed.body;
    if (body == null) continue;
    final blocks = body.querySelectorAll('h1, h2, h3, h4, h5, h6, p, li, blockquote, td');
    if (blocks.isEmpty) {
      final text = body.text.trim();
      if (text.isNotEmpty) paragraphs.add(text);
      continue;
    }
    for (final block in blocks) {
      final text = block.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isNotEmpty) paragraphs.add(text);
    }
  }
  return paragraphs;
}

String _cleanParagraph(String text) =>
    text.replaceAll(RegExp(r'[ \t]+'), ' ').trimRight();
