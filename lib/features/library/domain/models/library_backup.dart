import 'dart:io';

/// A validated private staging area. Nothing is imported until [restore] is
/// explicitly requested by the user. Dispose it after cancel, failure or success.
class PreparedLibraryBackup {
  PreparedLibraryBackup({
    required this.directory,
    required this.document,
    required this.createdAt,
    required this.fileCount,
    required this.totalBytes,
    required this._disposeStaging,
  });

  final Directory directory;
  final Map<String, dynamic> document;
  final DateTime createdAt;
  final int fileCount;
  final int totalBytes;
  final Future<void> Function() _disposeStaging;

  int get itemCount => (document['items'] as List).length;
  int get collectionCount => (document['collections'] as List).length;
  int get tagCount => (document['tags'] as List).length;

  Future<void> dispose() => _disposeStaging();
}

class LibraryBackupCancellation {
  bool isCancelled = false;

  void check() {
    if (isCancelled) throw const LibraryBackupCancelled();
  }
}

class LibraryBackupCancelled implements Exception {
  const LibraryBackupCancelled();
}

/// The backup was made by a newer version of the app, in a format this one
/// cannot read yet. Kept apart from [FormatException], so that the user is
/// told to update the app instead of being told the file is unusable.
class LibraryBackupNewerVersion implements Exception {
  const LibraryBackupNewerVersion();

  @override
  String toString() => 'LibraryBackupNewerVersion';
}

/// The library records contradict each other, so no backup can describe them.
/// Raised before any file is written; the library is left unchanged.
class LibraryBackupInconsistent implements Exception {
  const LibraryBackupInconsistent(this.reason);

  final String reason;

  @override
  String toString() => 'LibraryBackupInconsistent: $reason';
}

/// Records on this device already use locations the backup would fill, so
/// nothing was restored. Raised inside the restore transaction, which leaves
/// the library unchanged.
class LibraryRestoreConflict implements Exception {
  const LibraryRestoreConflict(this.entries);

  final List<LibraryRestoreConflictEntry> entries;

  /// Leaves names out, so that logs never carry them.
  @override
  String toString() => 'LibraryRestoreConflict: ${entries.length} record(s)';
}

class LibraryRestoreConflictEntry {
  const LibraryRestoreConflictEntry({
    required this.name,
    this.isHidden = false,
    this.isTrashed = false,
  });

  /// How the record on this device is titled. Never a path.
  final String name;

  /// Show [name] only while hidden content is being shown.
  final bool isHidden;
  final bool isTrashed;
}

class LibraryRestoreResult {
  const LibraryRestoreResult({
    required this.addedItems,
    required this.skippedItems,
    this.cleanupIncomplete = false,
    this.unregisteredFiles = 0,
  });

  final int addedItems;
  final int skippedItems;
  final bool cleanupIncomplete;

  /// Files the backup held without any record. They are restored into a
  /// hidden folder, so that folder sync does not list them as new items.
  final int unregisteredFiles;
}
