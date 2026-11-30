import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/pages/editor/editor.dart';

const _officeImportChannel = MethodChannel('saber/office_import');
const _epubImportChannel = MethodChannel('saber/epub_import');

Future<bool> canConvertOfficeLocally() async {
  if (Platform.isAndroid) {
    return await _officeImportChannel.invokeMethod<bool>('available') ?? false;
  }
  return Platform.isLinux || Platform.isMacOS || Platform.isWindows;
}

Future<List<EditorPage>> readPdfPages(
  EditorCoreInfo note,
  String path, {
  VoidCallback? onLoad,
}) async {
  final pdf = await note.assetCache.pdfDocumentCache.load(path);
  // An unloaded page reports estimated dimensions based on the first page.
  await pdf.loadPagesProgressively<void>();
  if (pdf.pages.isEmpty)
    throw const FormatException('The PDF contains no pages');
  final file = File(path);
  final pages = <EditorPage>[];
  for (final (index, source) in pdf.pages.indexed) {
    final naturalSize = Size(source.width, source.height);
    final size = EditorPage.normalizePageSize(source.width, source.height);
    pages.add(
      EditorPage(
        size: size,
        backgroundImage: PdfEditorImage(
          id: note.nextImageId++,
          assetCache: note.assetCache,
          pdfBytes: null,
          pdfFile: file,
          pdfPage: index,
          pageIndex: index,
          pageSize: size,
          naturalSize: naturalSize,
          invertible: false,
          onMoveImage: null,
          onDeleteImage: null,
          onMiscChange: null,
          onLoad: onLoad,
        ),
      ),
    );
  }
  return pages;
}

/// Imports the rendered pages, preserving the PDF itself as a shared asset.
/// No text extraction or reconstruction is involved.
Future<void> importReferenceDocument(
  String path,
  List<PlatformFile> files, {
  bool photos = false,
}) async {
  if (files.isEmpty) throw const FormatException('No files were selected');
  final note = await EditorCoreInfo.loadFromFilePath(path);
  Directory? staging;
  try {
    if (photos) {
      for (final file in files) {
        note.pages.add(await _photoPage(note, file, note.pages.length));
      }
    } else {
      final file = files.single;
      final extension = file.extension?.toLowerCase();
      final List<String> pdfPaths;
      final localPath = file.path;
      if (extension == 'pdf' && localPath != null) {
        pdfPaths = [localPath];
      } else {
        final temp = await getTemporaryDirectory();
        staging = await temp.createTemp('saber-document-');
        if (extension == 'pdf') {
          final path = p.join(staging.path, 'document.pdf');
          await _copyPickedFile(file, File(path));
          pdfPaths = [path];
        } else if (extension == 'epub' && Platform.isAndroid) {
          final source = File(p.join(staging.path, 'document.epub'));
          await _copyPickedFile(file, source);
          pdfPaths = await _epubImportChannel.invokeListMethod<String>(
            'convert',
            {'input': source.path},
          ) ?? const [];
          if (pdfPaths.isEmpty) throw const FormatException('EPUB has no rendered pages');
        } else if (const {
              'doc',
              'docx',
              'ppt',
              'pptx',
              'xls',
              'xlsx',
            }.contains(extension) &&
            await canConvertOfficeLocally()) {
          pdfPaths = [await _renderOffice(staging, file, extension!)];
        } else {
          throw const FormatException(
            'Export a PDF from the original application to retain the layout',
          );
        }
      }
      for (final pdfPath in pdfPaths) {
        try {
          final pages = await readPdfPages(note, pdfPath);
          for (final page in pages) {
            page.updatePageIndex(note.pages.length);
            note.pages.add(page);
          }
        } finally {
          await note.assetCache.pdfDocumentCache.close(pdfPath);
        }
      }
    }
    final (bson, assets) = note.saveToBinary(currentPageIndex: 0);
    final destination = '$path${Editor.extension}';
    for (var i = 0; i < assets.length; i++) {
      await FileManager.writeFile(
        '$destination.$i',
        await assets.getBytes(i),
        awaitWrite: true,
        atomic: true,
      );
    }
    await FileManager.writeFile(
      destination,
      bson,
      awaitWrite: true,
      atomic: true,
    );
  } finally {
    note.dispose();
    if (staging != null) await staging.delete(recursive: true);
  }
}

Future<String> _renderOffice(
  Directory staging,
  PlatformFile file,
  String extension,
) async {
  final input = File(p.join(staging.path, 'document.$extension'));
  await _copyPickedFile(file, input);
  final output = File(p.join(staging.path, 'document.pdf'));
  if (Platform.isAndroid) {
    await _officeImportChannel.invokeMethod<void>('convert', {
      'input': input.path,
      'output': output.path,
    });
    return output.path;
  }
  final programFiles = Platform.environment['ProgramFiles'];
  final executable = Platform.isMacOS
      ? '/Applications/LibreOffice.app/Contents/MacOS/soffice'
      : Platform.isWindows && programFiles != null
      ? p.join(programFiles, 'LibreOffice', 'program', 'soffice.com')
      : 'soffice';
  final profile = Directory(p.join(staging.path, 'profile'));
  final result = await Process.run(executable, [
    '-env:UserInstallation=${profile.uri}',
    '--headless',
    '--convert-to',
    'pdf',
    '--outdir',
    staging.path,
    input.path,
  ]);
  if (result.exitCode != 0 ||
      !await output.exists() ||
      await output.length() == 0) {
    throw FormatException('LibreOffice could not render ${file.name}');
  }
  return output.path;
}

Future<void> _copyPickedFile(PlatformFile file, File destination) async {
  final sink = destination.openWrite();
  try {
    await sink.addStream(file.readAsByteStream());
  } finally {
    await sink.close();
  }
}

Future<EditorPage> _photoPage(
  EditorCoreInfo note,
  PlatformFile file,
  int index,
) async {
  final bytes = await file.readAsBytes();
  final data = await ui.ImmutableBuffer.fromUint8List(bytes);
  final Size natural;
  try {
    final description = await ui.ImageDescriptor.encoded(data);
    try {
      natural = Size(
        description.width.toDouble(),
        description.height.toDouble(),
      );
    } finally {
      description.dispose();
    }
  } finally {
    data.dispose();
  }
  const margin = 15.0;
  final size = Size(
    EditorPage.defaultWidth,
    math.max(
      2 * margin + 1,
      EditorPage.defaultWidth * natural.height / natural.width,
    ),
  );
  final scale = math.min(
    (size.width - 2 * margin) / natural.width,
    (size.height - 2 * margin) / natural.height,
  );
  return EditorPage(
    size: size,
    images: [
      PngEditorImage(
        id: note.nextImageId++,
        extension: '.${file.extension?.toLowerCase() ?? 'png'}',
        imageProvider: MemoryImage(bytes),
        assetCache: note.assetCache,
        pageIndex: index,
        pageSize: size,
        naturalSize: natural,
        dstRect: Rect.fromCenter(
          center: size.center(Offset.zero),
          width: natural.width * scale,
          height: natural.height * scale,
        ),
        srcRect: Offset.zero & natural,
        invertible: false,
        onMoveImage: null,
        onDeleteImage: null,
        onMiscChange: null,
      ),
    ],
  );
}
