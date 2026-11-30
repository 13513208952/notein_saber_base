import 'dart:async';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

class PdfDocumentCache {
  final Map<String, FutureOr<PdfDocument>> _cache = {};
  bool _disposed = false;

  /// Loads a PDF document from [filePath].
  /// If the bytes are provided, they are used instead of reading from disk.
  FutureOr<PdfDocument> load(String filePath, {Uint8List? pdfBytes}) {
    return _cache[filePath] ??= _loadCacheMiss(filePath, pdfBytes: pdfBytes);
  }

  Future<PdfDocument> _loadCacheMiss(
    String filePath, {
    Uint8List? pdfBytes,
  }) async {
    try {
      final document = await (pdfBytes == null
          ? PdfDocument.openFile(filePath, useProgressiveLoading: true)
          : PdfDocument.openData(
              pdfBytes,
              useProgressiveLoading: true,
              sourceName: filePath,
            ));
      if (_disposed) {
        await document.dispose();
        throw StateError('PDF document cache is disposed');
      }
      _cache[filePath] = document;
      return document;
    } catch (_) {
      _cache.remove(filePath);
      rethrow;
    }
  }

  Future<void> close(String filePath) async {
    final document = _cache.remove(filePath);
    if (document is PdfDocument) await document.dispose();
  }

  void dispose() {
    _disposed = true;
    for (final document in _cache.values.whereType<PdfDocument>()) {
      unawaited(document.dispose());
    }
    _cache.clear();
  }
}
