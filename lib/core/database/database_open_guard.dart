// audit: allow-file-io
import 'dart:io';

import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;

import '../logger/app_logger.dart';
import '../logger/log_tag.dart';
import 'database_snapshot_service.dart';

/// データベースを開く前に確かめる。開けない状態を、起動失敗の画面へ回す。
///
/// Isar は次の 2 つを自力では知らせない。
/// - 中身のない小さすぎるファイルは、何も言わずに空のデータベースとして作り直す。
///   そのまま使うと一覧が空になり、自動の控えも空のもので上書きされていく。
/// - 途中で切れたファイルは、開く途中でアプリごと止まることがある。毎回の起動で
///   止まり、起動失敗の画面にもたどり着けない。
///
/// そこで、小さすぎるファイルは開かずに失敗として扱い、開く前後に試行回数を
/// 記録して、続けて開き終わらなかったときは開かずに失敗として扱う。
class DatabaseOpenGuard {
  DatabaseOpenGuard({
    required this.databaseDirectory,
    this.databaseName = Isar.defaultName,
    this.maxInterruptedOpens = 2,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const attemptsFileName = '.database-open-attempts';

  /// これより小さいデータベースは成り立たない（管理用の 3 ページ × 4 KiB）。
  static const minimumDatabaseBytes = 3 * 4096;

  final Directory databaseDirectory;
  final String databaseName;
  final int maxInterruptedOpens;
  final DateTime Function() _now;

  File get _databaseFile =>
      File(p.join(databaseDirectory.path, '$databaseName.isar'));

  File get _attemptsFile =>
      File(p.join(databaseDirectory.path, attemptsFileName));

  Directory get _snapshotDirectory => Directory(
    p.join(databaseDirectory.path, DatabaseSnapshotService.directoryName),
  );

  /// 開く直前に呼ぶ。開いてはいけないときは [DatabaseUnreadableException]。
  Future<void> beforeOpen() async {
    final database = _databaseFile;
    if (await database.exists() &&
        await database.length() < minimumDatabaseBytes) {
      if (await _hasSnapshot()) {
        throw const DatabaseUnreadableException(
          DatabaseUnreadableReason.truncated,
        );
      }
      // 戻せる控えがなければ、開けないファイルを残して新しく始める。
      await _setAside(database);
    }

    final attempts = await _readAttempts();
    if (attempts >= maxInterruptedOpens) {
      throw const DatabaseUnreadableException(
        DatabaseUnreadableReason.openInterrupted,
      );
    }
    await _attemptsFile.writeAsString('${attempts + 1}', flush: true);
  }

  /// 開き終わったとき、または開けずに例外で戻ったときに呼ぶ。
  Future<void> afterOpen() => clear();

  /// 起動失敗の画面で「もう一度試す」を選んだときに呼ぶ。もう 1 回だけ開かせる。
  Future<void> allowRetry() async {
    if (await _readAttempts() >= maxInterruptedOpens) {
      await _attemptsFile.writeAsString(
        '${maxInterruptedOpens - 1}',
        flush: true,
      );
    }
  }

  /// 試行回数の記録を消す。控えから戻した後にも呼ぶ。
  Future<void> clear() async {
    try {
      if (await _attemptsFile.exists()) await _attemptsFile.delete();
    } on FileSystemException catch (e) {
      AppLogger.w(LogTag.db, 'データベースを開いた記録を消せませんでした: $e');
    }
  }

  Future<int> _readAttempts() async {
    final file = _attemptsFile;
    if (!await file.exists()) return 0;
    try {
      return int.tryParse((await file.readAsString()).trim()) ?? 0;
    } on FileSystemException {
      return 0;
    }
  }

  Future<bool> _hasSnapshot() async {
    final service = DatabaseSnapshotService(
      databaseDirectory: databaseDirectory,
      schemas: const [],
      databaseName: databaseName,
    );
    return (await service.snapshots()).isNotEmpty;
  }

  Future<void> _setAside(File database) async {
    final aside = Directory(
      p.join(
        _snapshotDirectory.path,
        DatabaseSnapshotService.damagedDirectoryName,
        DatabaseSnapshotService.stamp(_now()),
      ),
    );
    await aside.create(recursive: true);
    for (final file in [database, File('${database.path}.lock')]) {
      if (await file.exists()) {
        await file.rename(p.join(aside.path, p.basename(file.path)));
      }
    }
    AppLogger.w(LogTag.db, '開けないデータベースを ${aside.path} に移して、新しく始めます');
  }
}

enum DatabaseUnreadableReason {
  /// ファイルが小さすぎて、データベースとして成り立たない。
  truncated,

  /// 前の起動で、開く途中のまま続けて止まった。
  openInterrupted,
}

/// データベースを開かずに止めたことを示す。
class DatabaseUnreadableException implements Exception {
  const DatabaseUnreadableException(this.reason);

  final DatabaseUnreadableReason reason;

  @override
  String toString() => 'DatabaseUnreadableException(${reason.name})';
}
