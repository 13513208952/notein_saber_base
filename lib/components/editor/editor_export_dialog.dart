import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:android_file_picker/android_file_picker.dart';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:saber/components/editor/editor_panel_style.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/editor_exporter.dart';
import 'package:saber/i18n/strings.g.dart';

Future<void> showEditorExport(BuildContext context, EditorCoreInfo note,
    {required int currentPageIndex, bool initiallyThisPage = false}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _EditorExportDialog(note, currentPageIndex, initiallyThisPage),
);

enum _Format { pdf, images, native }
enum _ImageMode { long, zip, folder }

class _EditorExportDialog extends StatefulWidget {
  const _EditorExportDialog(this.note, this.page, this.initiallyThisPage);
  final EditorCoreInfo note;
  final int page;
  final bool initiallyThisPage;

  @override
  State<_EditorExportDialog> createState() => _EditorExportDialogState();
}

class _EditorExportDialogState extends State<_EditorExportDialog> {
  late bool _thisPage = widget.initiallyThisPage;
  _Format _format = .pdf;
  _ImageMode _images = .long;
  bool _flatten = false, _exporting = false, _showProgress = false;
  double? _progress;
  String? _error;

  String _label(String en, String zh) => context.panelText(en, zh);

  List<int> get _indexes {
    final note = widget.note;
    if (_thisPage) return [widget.page];
    // The editor maintains one empty trailing page as a writing surface.
    final count = note.pages.length - (note.pages.length > 1 && note.pages.last.isEmpty ? 1 : 0);
    return List.generate(count, (i) => i);
  }

  void _advance(int done, int total) {
    final next = done / (total + 1);
    if (!mounted) return;
    if (_showProgress) {
      setState(() => _progress = next);
    } else {
      _progress = next;
    }
  }

  Future<void> _export() async {
    setState(() {
      _exporting = true;
      _showProgress = false;
      _progress = null;
      _error = null;
    });
    final timer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _showProgress = true);
    });
    Directory? staging;
    try {
      final note = widget.note;
      final indexes = _indexes;
      final stem = note.fileName + (_thisPage ? '_${widget.page + 1}' : '');
      final Uint8List bytes;
      final String extension;
      if (_format == .pdf) {
        final pdf = await EditorExporter.generatePdf(note, context, pageIndexes: indexes,
          flatten: _flatten, onProgress: _advance);
        bytes = await pdf.save();
        extension = 'pdf';
      } else if (_format == .native) {
        final data = await note.saveToSba(currentPageIndex: null, onlyPageIndex: _thisPage ? widget.page : null);
        bytes = data is Uint8List ? data : Uint8List.fromList(data);
        extension = 'sba';
      } else if (_images == .long) {
        bytes = await _longPng(note, indexes, _advance);
        extension = 'png';
      } else {
        staging = await (await getTemporaryDirectory()).createTemp('note-pages-');
        final names = <String>[];
        for (final (position, index) in indexes.indexed) {
          final name = 'page-${(index + 1).toString().padLeft(3, '0')}.png';
          final size = note.pages[index].size;
          final image = await EditorExporter.screenshotPage(coreInfo: note, pageIndex: index,
            rasterizeAllStrokes: true, pixelRatio: math.min(1, 3000 / size.longestSide));
          await File(p.join(staging.path, name)).writeAsBytes(await _pngBytes(image));
          names.add(name);
          _advance(position + 1, indexes.length);
        }
        if (_images == .folder) {
          timer.cancel();
          if (!mounted) return;
          if (_showProgress) setState(() => _progress = 1);
          if (await _exportFolder(staging, stem, names) && mounted) Navigator.pop(context);
          return;
        }
        final zip = p.join(staging.path, '$stem.zip');
        final encoder = ZipFileEncoder()..create(zip);
        try {
          for (final name in names) {
            await encoder.addFile(File(p.join(staging.path, name)), name);
          }
        } finally {
          await encoder.close();
        }
        bytes = await File(zip).readAsBytes();
        extension = 'zip';
      }
      timer.cancel();
      if (!mounted) return;
      if (_showProgress) setState(() => _progress = 1);
      final saved = await FilePicker.saveFile(fileName: '$stem.$extension', bytes: bytes);
      if (saved != null && mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = '${_label('Export failed', '导出失败')}: $error');
    } finally {
      timer.cancel();
      if (staging != null) await staging.delete(recursive: true);
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_exporting,
    child: AlertDialog(
      title: Text(_label('Export document', '导出文档')),
      content: SizedBox(width: 390, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.note.fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(_label('Entire note', '整本'))),
              ButtonSegment(value: true, label: Text(_label('This page', '此页'))),
            ],
            selected: {_thisPage},
            onSelectionChanged: _exporting ? null : (value) => setState(() => _thisPage = value.single),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<_Format>(
            initialValue: _format,
            decoration: InputDecoration(labelText: _label('Format', '导出格式'), border: const OutlineInputBorder()),
            items: [
              const DropdownMenuItem(value: _Format.pdf, child: Text('PDF')),
              DropdownMenuItem(value: _Format.images, child: Text(_label('Images (PNG)', '图片（PNG）'))),
              DropdownMenuItem(value: _Format.native, child: Text(_label('Native format', '原生格式'))),
            ],
            onChanged: _exporting ? null : (value) => setState(() => _format = value!),
          ),
          const SizedBox(height: 12),
          if (_format == .pdf) ...[
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(_label('Standard PDF', '标准 PDF'))),
                ButtonSegment(value: true, label: Text(_label('Flattened PDF', '扁平 PDF'))),
              ],
              selected: {_flatten},
              onSelectionChanged: _exporting ? null : (value) => setState(() => _flatten = value.single),
            ),
            const SizedBox(height: 8),
            Text(_flatten ? _label('Each page becomes an image.', '每页合成为一张图片。')
                : _label('Most handwriting stays vector; the page background is rasterized.', '普通笔迹保留为矢量，纸面背景栅格化。')),
          ] else if (_format == .images)
            DropdownButtonFormField<_ImageMode>(
              initialValue: _images,
              isExpanded: true,
              decoration: InputDecoration(labelText: _label('Image layout', '图片排版'), border: const OutlineInputBorder()),
              items: [
                DropdownMenuItem(value: _ImageMode.long, child: Text(_label('Single long image', '导出长图'))),
                DropdownMenuItem(value: _ImageMode.zip, child: Text(_label('One image per page · ZIP', '每页一张 · ZIP'))),
                DropdownMenuItem(value: _ImageMode.folder, child: Text(_label('One image per page · Folder', '每页一张 · 文件夹'))),
              ],
              onChanged: _exporting ? null : (value) => setState(() => _images = value!),
            ),
          if (_exporting && _showProgress) ...[
            const SizedBox(height: 18),
            LinearProgressIndicator(value: _progress, semanticsLabel: _label('Export progress', '导出进度')),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: TextStyle(color: ColorScheme.of(context).error)),
          ],
        ],
      ))),
      actions: [
        TextButton(onPressed: _exporting ? null : () => Navigator.pop(context), child: Text(t.common.cancel)),
        FilledButton(onPressed: _exporting ? null : _export, child: Text(_label('Export', '导出'))),
      ],
    ),
  );
}

Future<Uint8List> _pngBytes(ui.Image image) async {
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _longPng(EditorCoreInfo note, List<int> indexes, void Function(int, int) progress) async {
  final sizes = indexes.map((i) => note.pages[i].size);
  final naturalWidth = sizes.map((s) => s.width).reduce(math.max);
  final naturalHeight = sizes.fold(0.0, (height, size) => height + size.height);
  final scale = math.min(1.0, math.min(15000 / math.max(naturalWidth, naturalHeight),
    math.sqrt(12000000 / (naturalWidth * naturalHeight))));
  final width = math.max(1, (naturalWidth * scale).ceil());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final held = <ui.Image>[];
  var top = 0;
  try {
    for (final (position, index) in indexes.indexed) {
      final pageSize = note.pages[index].size;
      final size = Size(math.max(1, (pageSize.width * scale).round()).toDouble(),
        math.max(1, (pageSize.height * scale).round()).toDouble());
      final image = await EditorExporter.screenshotPage(coreInfo: note, pageIndex: index,
        rasterizeAllStrokes: true, targetSize: size, pixelRatio: 1);
      held.add(image);
      canvas.drawImage(image, Offset((width - image.width) / 2, top.toDouble()), paint);
      top += image.height;
      progress(position + 1, indexes.length);
    }
    final picture = recorder.endRecording();
    try {
      return await _pngBytes(await picture.toImage(width, top));
    } finally {
      picture.dispose();
    }
  } finally {
    if (recorder.isRecording) recorder.endRecording().dispose();
    for (final image in held) image.dispose();
  }
}

Future<bool> _exportFolder(Directory staging, String folder, List<String> files) async {
  final tree = await FilePicker.pickDirectory(androidOptions: const FilePickerAndroidOptions(
    safOptions: AndroidSAFOptions(accessMode: AndroidSAFAccessMode.readWrite, persistGrant: false),
  ));
  if (tree == null) return false;
  if (Platform.isAndroid && tree.scheme == 'content') {
    const channel = MethodChannel('saber/export_documents');
    await channel.invokeMethod<void>('writeImages', {
      'tree': tree.toString(), 'folder': folder, 'source': staging.path, 'files': files,
    });
  } else {
    final parent = Directory.fromUri(tree);
    var output = Directory(p.join(parent.path, folder));
    for (var i = 2; await output.exists(); i++) {
      output = Directory(p.join(parent.path, '$folder ($i)'));
    }
    await output.create();
    for (final name in files) {
      await File(p.join(staging.path, name)).copy(p.join(output.path, name));
    }
  }
  return true;
}
