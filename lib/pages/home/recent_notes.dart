import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';

/// Repairs legacy imports written into `Documents/Sabernull` (Saber #996).
Future<void> repairRecentlyImportedNotes() async {
  if (!stows.recentFiles.loaded) await stows.recentFiles.waitUntilRead();
  final files = stows.recentFiles.value.where((path) => !path.startsWith('/')).toList();
  for (final path in files) {
    try {
      final target = await FileManager.suffixFilePathToMakeItUnique(
        path.startsWith('null/') ? path.substring('null'.length) : '/$path',
      );
      await FileManager.moveFile(path, target);
    } catch (error, stack) {
      FileManager.log.warning('Could not repair legacy document $path', error, stack);
    }
  }
}
