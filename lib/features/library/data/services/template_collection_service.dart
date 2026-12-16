import 'dart:io';

import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:ui' as ui;

class TemplateCollectionService {
  final Isar _isar;
  final FileService _fileService;

  TemplateCollectionService(this._isar, this._fileService);

  /// 既存の動画カバー指定をnullに修復する（過去のバグ修正用）
  Future<bool> repairLegacyCovers() async {
    try {
      final targets = _isar.mediaCollections.filter().coverImagePathEqualTo(
        'library/icon_move.mp4',
      );

      if (await targets.count() > 0) {
        AppLogger.i(LogTag.storage, '過去の不正なカバー画像指定を検知しました。修復を開始します。');
        // 書き戻しで別の更新を消さないよう、対象は書き込みの中で読む。
        await _isar.writeTxn(() async {
          for (final col in await targets.findAll()) {
            col.coverImagePath = null;
            col.updatedAt = DateTime.now();
            await _isar.mediaCollections.put(col);
          }
        });
        AppLogger.i(LogTag.storage, 'カバー画像の修復が完了しました。');
      }
      return true;
    } catch (e, st) {
      AppLogger.w(LogTag.storage, 'カバー画像の修復処理中にエラーが発生しました', e, st);
      return false;
    }
  }

  /// 不正にコレクション登録されてしまったルートフォルダ (library) を削除・修復する
  Future<bool> repairInvalidRootCollections() async {
    try {
      final invalidCollections = await _isar.mediaCollections
          .filter()
          .pathEqualTo('library')
          .findAll();

      if (invalidCollections.isNotEmpty) {
        AppLogger.i(
          LogTag.storage,
          '不正なルートコレクション (library) を検知しました。削除を開始します。件数: ${invalidCollections.length}',
        );
        await _isar.writeTxn(() async {
          for (final col in invalidCollections) {
            await _isar.mediaCollections.delete(col.id);
          }
        });
        AppLogger.i(LogTag.storage, '不正なルートコレクションの削除が完了しました。');
      }
      return true;
    } catch (e, st) {
      AppLogger.w(LogTag.storage, '不正なルートコレクションの修復処理中にエラーが発生しました', e, st);
      return false;
    }
  }

  /// 既存環境の Welcome_DocBook を新名称（はじめてのCharmShelf）にマイグレーションする
  Future<bool> repairLegacyWelcomeDirectory() async {
    try {
      var succeeded = true;
      final docsDir = await getPrivateStorageDirectory();
      final libraryDir = await _fileService.getLibraryDirectory();

      const oldDirName = 'Welcome_DocBook';
      final oldDirPath = p.join(libraryDir.path, oldDirName);
      final oldRelativeDirPath = p.relative(oldDirPath, from: docsDir.path);

      final oldDir = Directory(oldDirPath);
      // ごみ箱にある旧カタログは移行の対象にしない。実体はごみ箱の退避先にあり、
      // 復元は元のパスを手がかりに戻すため、記録を書き換えたり消したりしない。
      final oldCollection = await _isar.mediaCollections
          .filter()
          .pathEqualTo(oldRelativeDirPath)
          .and()
          .isTrashedEqualTo(false)
          .findFirst();

      final localeCode = await _resolveLocaleCode();
      final isJa = localeCode == 'ja';
      final newDirName = isJa
          ? 'はじめてのCharmShelf'
          : 'Getting Started with CharmShelf';
      final newDirPath = p.join(libraryDir.path, newDirName);
      final newRelativeDirPath = p.relative(newDirPath, from: docsDir.path);

      // ディレクトリもコレクションも存在しない場合はマイグレーション不要。
      // ただし実体だけ移して記録の更新に失敗した場合は、付け替えを再試行する。
      if (!oldDir.existsSync() &&
          oldCollection == null &&
          (!Directory(newDirPath).existsSync() ||
              !await _hasRecordsToRepoint(oldRelativeDirPath))) {
        return true;
      }

      AppLogger.i(
        LogTag.storage,
        '旧ウェルカムディレクトリ ($oldDirName) を検知しました。マイグレーションを開始します: $newDirName',
      );

      // 新しい名前のパスをごみ箱のカタログが持っているときは、旧カタログを
      // 付け替えられない（パスは一意で、付け替えるとごみ箱側が置き換わる）。
      // 何も変えずに保留し、ごみ箱が空になった後の起動で再試行する。
      if (await _hasTrashedCatalogConflict(
        oldCollection,
        oldRelativeDirPath,
        newRelativeDirPath,
      )) {
        AppLogger.w(LogTag.storage, '新しい名前のパスをごみ箱のカタログが使っているため、移行を保留します');
        return false;
      }

      // 1. 物理ディレクトリのリネーム
      // 実体を移せなかったときは、記録を旧パスのまま残して次回再試行する。
      if (oldDir.existsSync()) {
        if (!Directory(newDirPath).existsSync()) {
          final moveResult = await _fileService.moveEntity(
            oldRelativeDirPath,
            newRelativeDirPath,
          );
          if (moveResult.isFailure) {
            AppLogger.w(
              LogTag.storage,
              '物理ディレクトリの移動に失敗しました: ${moveResult.errorOrNull}',
            );
            // 移動先の複製が完成し、元の削除だけが失敗した場合は、
            // 完全な実体がある新パスへ付け替える。
            final error = moveResult.errorOrNull;
            if (error?.additionalData?['moveStarted'] != true) return false;
            succeeded = false;
          }
        } else {
          // 新旧の両方があるときは統合しない。旧パスを指す記録が残る間は
          // 完了扱いにせず、実体と記録をそのまま保つ。
          final oldRecordCount =
              await _isar.mediaCollections
                  .filter()
                  .pathEqualTo(oldRelativeDirPath)
                  .count() +
              await _isar.mediaItems
                  .filter()
                  .pathEqualTo(oldRelativeDirPath)
                  .or()
                  .pathStartsWith('$oldRelativeDirPath/')
                  .count();
          if (oldRecordCount == 0 &&
              !await _hasRecordsToRepoint(oldRelativeDirPath)) {
            return true;
          }
          AppLogger.w(LogTag.storage, '新旧のウェルカムディレクトリが両方あるため、移行を保留します');
          return false;
        }
      }

      // 2. Isar データベースの更新
      await _isar.writeTxn(() async {
        // 実体を移す間に旧カタログが変わっていることがあるので、読み直す。
        // 削除・ごみ箱への移動・パスの変更があったものは対象にしない。
        final found = oldCollection == null
            ? null
            : await _isar.mediaCollections.get(oldCollection.id);
        final currentOld =
            found != null &&
                !found.isTrashed &&
                found.path == oldRelativeDirPath
            ? found
            : null;
        // 移動中に作られたごみ箱のカタログを、付け替えで置き換えない。
        if (await _hasTrashedCatalogConflict(
          currentOld,
          oldRelativeDirPath,
          newRelativeDirPath,
        )) {
          throw StateError('新しい名前のパスをごみ箱のカタログが使っています');
        }
        final movedCollections = <MediaCollection>[];
        final removedCollections = <MediaCollection>[];
        final movedItems = <MediaItem>[];

        // コレクションの更新
        if (currentOld != null) {
          final newCollection = await _isar.mediaCollections
              .filter()
              .pathEqualTo(newRelativeDirPath)
              .findFirst();

          final newDirExists = Directory(newDirPath).existsSync();

          if (newCollection != null && newCollection.id != currentOld.id) {
            // 既に新名称のコレクションが存在する場合は重複した旧コレクションを削除
            await _isar.mediaCollections.delete(currentOld.id);
            removedCollections.add(currentOld);
          } else if (!newDirExists && !oldDir.existsSync()) {
            // 物理フォルダがどちらも存在しない場合は旧コレクションを削除
            await _isar.mediaCollections.delete(currentOld.id);
            removedCollections.add(currentOld);
          } else {
            currentOld.path = newRelativeDirPath;
            if (currentOld.title == oldDirName ||
                currentOld.title == 'はじめてのCharmShelf' ||
                currentOld.title == 'Getting Started with CharmShelf') {
              currentOld.title = newDirName;
            }
            if (currentOld.coverImagePath != null &&
                currentOld.coverImagePath!.startsWith(oldRelativeDirPath)) {
              currentOld.coverImagePath = currentOld.coverImagePath!
                  .replaceFirst(oldRelativeDirPath, newRelativeDirPath);
            }
            // カバー画像の実在確認
            if (currentOld.coverImagePath != null) {
              final coverFile = File(
                p.join(docsDir.path, currentOld.coverImagePath!),
              );
              if (!coverFile.existsSync()) {
                currentOld.coverImagePath = null;
              }
            }
            currentOld.updatedAt = DateTime.now();
            await _isar.mediaCollections.put(currentOld);
            movedCollections.add(currentOld);
          }
        }

        // 子コレクションの更新（親と同じ規則）
        for (final child in await _childCollectionsToRepoint(
          oldRelativeDirPath,
        )) {
          final newPath = _repointed(
            child.path,
            oldRelativeDirPath,
            newRelativeDirPath,
          )!;
          final duplicate = await _isar.mediaCollections
              .filter()
              .pathEqualTo(newPath)
              .findFirst();
          final noDirectory =
              !Directory(newDirPath).existsSync() && !oldDir.existsSync();
          if (duplicate != null || (noDirectory && !child.isTrashed)) {
            await _isar.mediaCollections.delete(child.id);
            removedCollections.add(child);
            continue;
          }
          child.path = newPath;
          if (child.isTrashed && child.trashRootPath != null) {
            child.trashRootPath = _repointed(
              child.trashRootPath!,
              oldRelativeDirPath,
              newRelativeDirPath,
            );
          }
          child.updatedAt = DateTime.now();
          await _isar.mediaCollections.put(child);
          movedCollections.add(child);
        }

        // 表紙の更新。子や、旧フォルダの外のカタログの表紙も対象にする。
        final movedIds = {for (final c in movedCollections) c.id};
        final coverCollections = await _isar.mediaCollections
            .filter()
            .coverImagePathStartsWith('$oldRelativeDirPath/')
            .findAll();
        for (final collection in coverCollections) {
          if (collection.isTrashed &&
              !movedIds.contains(collection.id) &&
              !p.isWithin(
                oldRelativeDirPath,
                collection.trashRootPath ?? collection.path,
              )) {
            continue;
          }
          final cover = _repointed(
            collection.coverImagePath!,
            oldRelativeDirPath,
            newRelativeDirPath,
          );
          if (cover == null) continue;
          // ごみ箱のカタログの表紙は実体が退避先にあるため、実在を確かめない。
          collection.coverImagePath =
              collection.isTrashed ||
                  File(p.join(docsDir.path, cover)).existsSync()
              ? cover
              : null;
          collection.updatedAt = DateTime.now();
          await _isar.mediaCollections.put(collection);
        }

        // MediaItem の更新（フォルダ自身および配下ファイル）
        final items = await _isar.mediaItems
            .filter()
            .pathStartsWith(oldRelativeDirPath)
            .or()
            .parentPathEqualTo(oldRelativeDirPath)
            .findAll();

        for (final item in items) {
          // ごみ箱の項目は、削除操作のルートが旧フォルダの中にあるときだけ
          // 一緒に移し、ルートも書き換える（復元は「ルートとその中」を集める）。
          // ルートが旧フォルダ自身や外にあるごみ箱の項目には触れない。
          final trashRoot = item.trashRootPath ?? item.path;
          if (item.isTrashed && !p.isWithin(oldRelativeDirPath, trashRoot)) {
            continue;
          }
          if (item.isTrashed && item.trashRootPath != null) {
            item.trashRootPath = item.trashRootPath!.replaceFirst(
              oldRelativeDirPath,
              newRelativeDirPath,
            );
          }
          if (item.path == oldRelativeDirPath) {
            item.path = newRelativeDirPath;
          } else if (item.path.startsWith('$oldRelativeDirPath/')) {
            item.path = item.path.replaceFirst(
              oldRelativeDirPath,
              newRelativeDirPath,
            );
          }
          if (item.parentPath != null) {
            item.parentPath =
                _repointed(
                  item.parentPath!,
                  oldRelativeDirPath,
                  newRelativeDirPath,
                ) ??
                item.parentPath;
          }
          item.updatedAt = DateTime.now();
          await _isar.mediaItems.put(item);
          movedItems.add(item);
        }

        // storage ref の更新。付け替えた記録が持つものだけを書き換える。
        for (final collection in movedCollections) {
          await _repointStorageRefs(
            collection.uid,
            StorageOwnerType.collection,
            oldRelativeDirPath,
            newRelativeDirPath,
          );
        }
        for (final item in movedItems) {
          await _repointStorageRefs(
            item.uid,
            StorageOwnerType.item,
            oldRelativeDirPath,
            newRelativeDirPath,
          );
        }
        for (final collection in removedCollections) {
          final uid = collection.uid;
          if (uid == null || uid.isEmpty) continue;
          await _isar.storageRefs
              .filter()
              .ownerUidEqualTo(uid)
              .ownerTypeEqualTo(StorageOwnerType.collection)
              .deleteAll();
        }
      });

      if (succeeded) {
        AppLogger.i(LogTag.storage, '旧ウェルカムディレクトリのマイグレーションが完了しました。');
      } else {
        AppLogger.w(LogTag.storage, '旧ウェルカムディレクトリの修復が一部完了しませんでした。次回再試行します。');
      }
      return succeeded;
    } catch (e, st) {
      AppLogger.w(LogTag.storage, '旧ウェルカムディレクトリの修復処理中にエラーが発生しました', e, st);
      return false;
    }
  }

  /// 旧フォルダの中にあり、フォルダと一緒に付け替える子コレクション。
  ///
  /// ごみ箱のものは、削除操作のルートが旧フォルダの中にあるときだけ含める。
  Future<List<MediaCollection>> _childCollectionsToRepoint(
    String oldPath,
  ) async {
    final children = await _isar.mediaCollections
        .filter()
        .pathStartsWith('$oldPath/')
        .findAll();
    return children
        .where(
          (c) => !c.isTrashed || p.isWithin(oldPath, c.trashRootPath ?? c.path),
        )
        .toList();
  }

  /// 旧フォルダの中を指したまま残っている、付け替えの対象の記録があるか。
  Future<bool> _hasRecordsToRepoint(String oldPath) async {
    if ((await _childCollectionsToRepoint(oldPath)).isNotEmpty) return true;
    final covers = await _isar.mediaCollections
        .filter()
        .coverImagePathStartsWith('$oldPath/')
        .isTrashedEqualTo(false)
        .count();
    if (covers > 0) return true;
    final items = await _isar.mediaItems
        .filter()
        .pathStartsWith('$oldPath/')
        .findAll();
    return items.any(
      (i) => !i.isTrashed || p.isWithin(oldPath, i.trashRootPath ?? i.path),
    );
  }

  /// 付け替え先のパスをごみ箱のカタログが持っているか、ごみ箱の子コレクションの
  /// 付け替え先を別のカタログが持っているか。パスは一意なので、このまま
  /// 書き込むと相手のカタログが置き換わる。
  Future<bool> _hasTrashedCatalogConflict(
    MediaCollection? oldCollection,
    String oldPath,
    String newPath,
  ) async {
    Future<MediaCollection?> at(String path) =>
        _isar.mediaCollections.filter().pathEqualTo(path).findFirst();

    if (oldCollection != null && (await at(newPath))?.isTrashed == true) {
      return true;
    }
    for (final child in await _childCollectionsToRepoint(oldPath)) {
      final existing = await at(_repointed(child.path, oldPath, newPath)!);
      if (existing != null && (existing.isTrashed || child.isTrashed)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _repointStorageRefs(
    String? ownerUid,
    StorageOwnerType ownerType,
    String oldPath,
    String newPath,
  ) async {
    if (ownerUid == null || ownerUid.isEmpty) return;
    final refs = await _isar.storageRefs
        .filter()
        .ownerUidEqualTo(ownerUid)
        .ownerTypeEqualTo(ownerType)
        .findAll();
    for (final ref in refs) {
      final locator = _repointed(ref.locator, oldPath, newPath);
      if (locator == null) continue;
      ref
        ..locator = locator
        ..normalizedLocator = p.normalize(locator)
        ..updatedAt = DateTime.now();
      await _isar.storageRefs.put(ref);
    }
  }
}

/// [path] が [oldPath] 自身かその中なら、[newPath] 側のパスを返す。
String? _repointed(String path, String oldPath, String newPath) {
  if (path == oldPath) return newPath;
  if (path.startsWith('$oldPath/')) {
    return '$newPath${path.substring(oldPath.length)}';
  }
  return null;
}

Future<String> _resolveLocaleCode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('app_locale');
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
  } catch (_) {
    // ignore
  }
  final locale = ui.PlatformDispatcher.instance.locale;
  final code = locale.languageCode.toLowerCase();
  return (code == 'ja') ? 'ja' : 'en';
}
