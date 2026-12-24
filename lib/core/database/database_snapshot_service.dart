// audit: allow-file-io
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;

import '../logger/app_logger.dart';
import 'database_open_guard.dart';
import '../logger/log_tag.dart';
import '../providers/isar_provider.dart';
import '../../features/library/domain/models/collection.dart';
import '../../features/library/domain/models/media_item.dart';
import '../../features/library/domain/models/tag.dart';
import '../../features/library/domain/models/tag_facet.dart';
import '../services/private_storage_service.dart';

/// データベースの自動控えを作り、開けなくなったときに控えから戻す。
///
/// 控えは私有領域の [directoryName] に置く（OS の自動バックアップの対象外）。
/// 端末内に置く控えなので、端末の故障や紛失には効かない。それには設定の
/// ライブラリのバックアップを使う。
///
/// - 控えは [Isar.copyToFile] で作る。書き込み中でも一貫した内容になる。
///   一時ファイルに書いてから名前を変えるので、途中で止まっても半端な控えは残らない。
/// - 戻すときは、開けなくなったデータベースを消さずに [damagedDirectoryName] へ
///   移す。控えが開けることを確かめてから入れ替え、失敗したら元に戻す。
/// - すべてのデータの消去と競合しないよう、消去の前に [suspendForErase] を呼ぶ。
///   呼んだ後は、アプリを起動し直すまで控えを作らない。
class DatabaseSnapshotService {
  DatabaseSnapshotService({
    required this.databaseDirectory,
    required this.schemas,
    this.databaseName = Isar.defaultName,
    this.keep = 2,
    this.interval = const Duration(hours: 24),
    DateTime Function()? now,
    Future<void> Function(Isar isar)? readCheck,
  }) : _now = now ?? DateTime.now,
       _readCheck = readCheck ?? _noReadCheck;

  static Future<void> _noReadCheck(Isar isar) async {}

  static const directoryName = '.database-snapshots';
  static const damagedDirectoryName = 'damaged';
  static const _snapshotPrefix = 'snapshot-';
  static const _partialPrefix = '.partial-';
  static const _extension = '.isar';
  static const _checkingFileName = '.checking';

  final Directory databaseDirectory;
  final List<CollectionSchema<dynamic>> schemas;
  final String databaseName;
  final int keep;
  final Duration interval;
  final DateTime Function() _now;

  /// 開いた控えを実際に読めるか確かめる。開くだけでは中身の破損は分からない。
  final Future<void> Function(Isar isar) _readCheck;

  static bool _suspended = false;
  static Future<void>? _running;

  Directory get snapshotDirectory =>
      Directory(p.join(databaseDirectory.path, directoryName));

  File get databaseFile =>
      File(p.join(databaseDirectory.path, '$databaseName$_extension'));

  /// すべてのデータを消す前に呼ぶ。作成中の控えを待ち、以後は作らない。
  static Future<void> suspendForErase() async {
    _suspended = true;
    final running = _running;
    if (running != null) {
      try {
        await running;
      } on Object {
        // 控えの失敗は消去の妨げにしない。
      }
    }
  }

  /// テストのために、[suspendForErase] の状態を戻す。
  static void resetForTest() {
    _suspended = false;
    _running = null;
  }

  /// 新しい順の控え。
  Future<List<File>> snapshots() async {
    final directory = snapshotDirectory;
    if (!await directory.exists()) return const [];
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is File &&
          name.startsWith(_snapshotPrefix) &&
          name.endsWith(_extension)) {
        files.add(entity);
      }
    }
    // 名前は作成時刻なので、名前の逆順が新しい順になる。
    files.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    return files;
  }

  /// 最後の控えから [interval] 以上たっていれば、新しい控えを作る。
  ///
  /// 作ったら true。失敗しても例外は投げず、記録だけ残して false を返す。
  Future<bool> takeIfDue(Isar isar) async {
    if (_suspended) return false;
    final previous = _running;
    if (previous != null) {
      await previous.catchError((_) {});
    }
    if (_suspended) return false;
    final task = _take(isar);
    _running = task.then((_) {});
    try {
      return await task;
    } on Object catch (e, st) {
      AppLogger.w(LogTag.db, 'データベースの自動控えを作れませんでした', e, st);
      return false;
    } finally {
      _running = null;
    }
  }

  Future<bool> _take(Isar isar) async {
    final existing = await snapshots();
    final now = _now();
    if (existing.isNotEmpty) {
      final newest = _createdAt(existing.first);
      if (newest != null &&
          !newest.isAfter(now) &&
          now.difference(newest) < interval) {
        return false;
      }
    }
    final directory = snapshotDirectory;
    await directory.create(recursive: true);
    await _removePartials();

    final suffix = stamp(now);
    final partial = File(
      p.join(directory.path, '$_partialPrefix$suffix$_extension'),
    );
    final target = File(
      p.join(directory.path, '$_snapshotPrefix$suffix$_extension'),
    );
    try {
      await isar.copyToFile(partial.path);
      // 名前を変える前に書き込みを確定させる。電源が切れても半端な控えを残さない。
      final written = await partial.open(mode: FileMode.append);
      try {
        await written.flush();
      } finally {
        await written.close();
      }
      if (_suspended) {
        await partial.delete();
        return false;
      }
      await partial.rename(target.path);
    } on Object {
      if (await partial.exists()) await partial.delete();
      rethrow;
    }

    // 新しい控えができてから古いものを消す。
    final all = await snapshots();
    for (final old in all.skip(keep)) {
      try {
        await old.delete();
      } on Object catch (e) {
        AppLogger.w(LogTag.db, '古いデータベースの控えを消せませんでした: $e');
      }
    }
    AppLogger.i(LogTag.db, 'データベースの自動控えを作りました');
    return true;
  }

  /// 最新の開ける控えでデータベースを置き換える。
  ///
  /// データベースは閉じた状態で呼ぶ。置き換えた控えの作成時刻を返す。開ける
  /// 控えがなければ null を返し、何も変えない。
  /// 開けなくなったデータベースは [damagedDirectoryName] の下に残す。
  Future<DateTime?> restoreLatest() async {
    // 前回の確認中にアプリが止まった控えは、また止まるので使わない。
    final checking = File(p.join(snapshotDirectory.path, _checkingFileName));
    final crashed = await checking.exists()
        ? (await checking.readAsString()).trim()
        : null;
    for (final snapshot in await snapshots()) {
      final name = p.basename(snapshot.path);
      if (name == crashed) {
        AppLogger.w(LogTag.db, '前回の確認で止まった控えを飛ばします: $name');
        continue;
      }
      await checking.writeAsString(name, flush: true);
      final canOpen = await _canOpen(snapshot);
      await checking.delete();
      if (!canOpen) {
        AppLogger.w(LogTag.db, '開けない控えを飛ばします: $name');
        continue;
      }
      await _replaceDatabaseWith(snapshot);
      return _createdAt(snapshot);
    }
    return null;
  }

  Future<bool> _canOpen(File snapshot) async {
    // 小さすぎるファイルは、Isar が空のデータベースとして開いてしまう。
    if (await snapshot.length() < DatabaseOpenGuard.minimumDatabaseBytes) {
      return false;
    }
    final scratch = await Directory.systemTemp.createTemp('db_snapshot_check_');
    Isar? opened;
    try {
      const name = 'snapshot_check';
      await snapshot.copy(p.join(scratch.path, '$name$_extension'));
      opened = await Isar.open(
        schemas,
        directory: scratch.path,
        name: name,
        inspector: false,
      );
      await _readCheck(opened);
      return true;
    } on Object catch (e) {
      AppLogger.w(LogTag.db, 'データベースの控えを確かめられませんでした: $e');
      return false;
    } finally {
      await opened?.close();
      try {
        await scratch.delete(recursive: true); // audit: allow-file-io
      } on Object {
        // 一時領域は OS が片付ける。
      }
    }
  }

  Future<void> _replaceDatabaseWith(File snapshot) async {
    final damaged = Directory(
      p.join(snapshotDirectory.path, damagedDirectoryName, stamp(_now())),
    );
    await damaged.create(recursive: true);
    final database = databaseFile;
    final lock = File('${database.path}.lock');
    final staged = File('${database.path}.restoring');
    if (await staged.exists()) await staged.delete();

    // 先に控えを隣へ写す。容量が足りなければ、ここで止まり何も変わらない。
    await snapshot.copy(staged.path);

    final moved = <(File, File)>[];
    try {
      for (final file in [database, lock]) {
        if (!await file.exists()) continue;
        final aside = File(p.join(damaged.path, p.basename(file.path)));
        await file.rename(aside.path);
        moved.add((file, aside));
      }
      await staged.rename(database.path);
    } on Object {
      // 入れ替えの途中で止まったら、元のファイルを戻す。
      for (final (original, aside) in moved.reversed) {
        if (await aside.exists() && !await original.exists()) {
          await aside.rename(original.path);
        }
      }
      if (await staged.exists()) await staged.delete();
      rethrow;
    }
    // 戻したデータベースは開き直してよいので、開く試行の記録を消す。
    await DatabaseOpenGuard(
      databaseDirectory: databaseDirectory,
      databaseName: databaseName,
    ).clear();
    AppLogger.w(
      LogTag.db,
      'データベースを控えから戻しました。開けなかったファイルは ${damaged.path} に残しています',
    );
  }

  Future<void> _removePartials() async {
    await for (final entity in snapshotDirectory.list(followLinks: false)) {
      if (entity is File &&
          p.basename(entity.path).startsWith(_partialPrefix)) {
        await entity.delete();
      }
    }
  }

  /// 控えや退避先の名前に使う、UTC の時刻表記。
  static String stamp(DateTime time) {
    final utc = time.toUtc();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${utc.year}${two(utc.month)}${two(utc.day)}'
        'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  }

  static DateTime? _createdAt(File snapshot) {
    final name = p.basenameWithoutExtension(snapshot.path);
    if (!name.startsWith(_snapshotPrefix)) return null;
    final stamp = name.substring(_snapshotPrefix.length);
    final match = RegExp(r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$')
        .firstMatch(stamp);
    if (match == null) return null;
    int at(int index) => int.parse(match.group(index)!);
    return DateTime.utc(at(1), at(2), at(3), at(4), at(5), at(6));
  }
}

/// 私有領域のデータベースに対する [DatabaseSnapshotService]。
final databaseSnapshotServiceProvider = FutureProvider<DatabaseSnapshotService>(
  (ref) async => DatabaseSnapshotService(
    databaseDirectory: await getPrivateStorageDirectory(),
    schemas: isarSchemas,
    readCheck: (isar) async {
      await isar.mediaItems.where().findAll();
      await isar.mediaCollections.where().findAll();
      await isar.tags.where().findAll();
      await isar.tagFacets.where().findAll();
    },
  ),
);

/// データベースを開けないときに戻せる控えがあるか。起動失敗の画面で使う。
final databaseSnapshotAvailableProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  try {
    final service = await ref.watch(databaseSnapshotServiceProvider.future);
    return (await service.snapshots()).isNotEmpty;
  } on Object {
    return false;
  }
});
