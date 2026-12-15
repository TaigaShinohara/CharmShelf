import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Null where no cleanup applies. On desktop the picker returns the user's own
/// file, which must never be deleted.
final libraryBackupPickerCopiesProvider =
    FutureProvider<LibraryBackupPickerCopies?>((ref) async {
      if (!Platform.isAndroid) return null;
      return LibraryBackupPickerCopies(await getTemporaryDirectory());
    });

/// Android's file picker copies the chosen backup into
/// `<cache>/file_picker/<time>/<name>` and leaves it there. The copy is not
/// encrypted and includes hidden items, so it has to go once it has been read.
class LibraryBackupPickerCopies {
  LibraryBackupPickerCopies(Directory cache)
    : _root = Directory(p.join(cache.path, 'file_picker'));

  final Directory _root;

  /// Deletes [file] only if it is a picker copy; any other file is left alone.
  Future<void> remove(File file) async {
    if (!p.isWithin(_root.path, file.path)) return;
    if (await file.exists()) await file.delete();
    final folder = file.parent;
    if (p.isWithin(_root.path, folder.path) &&
        await folder.exists() &&
        await folder.list().isEmpty) {
      await folder.delete();
    }
  }

  /// Deletes backup copies left behind, for example when the app was stopped
  /// while the restore preview was open. Copies of other files are not touched.
  Future<void> removeAll() async {
    if (!await _root.exists()) return;
    final entries = await _root
        .list(recursive: true, followLinks: false)
        .toList();
    for (final entry in entries) {
      if (entry is File && entry.path.toLowerCase().endsWith('.tagshelf')) {
        await remove(entry);
      }
    }
  }
}
