import 'dart:io';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:ui' as ui;

class TemplateCollectionService {
  final Isar _isar;
  final FileService _fileService;

  TemplateCollectionService(this._isar, this._fileService);

  /// 既存の動画カバー指定をnullに修復する（過去のバグ修正用）
  Future<bool> repairLegacyCovers() async {
    try {
      final collections = await _isar.mediaCollections
          .filter()
          .coverImagePathEqualTo('library/icon_move.mp4')
          .findAll();

      if (collections.isNotEmpty) {
        AppLogger.i(
          LogTag.storage,
          '過去の不正なカバー画像指定を検知しました。修復を開始します。件数: ${collections.length}',
        );
        await _isar.writeTxn(() async {
          for (final col in collections) {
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

      // ディレクトリもコレクションも存在しない場合はマイグレーション不要
      if (!oldDir.existsSync() && oldCollection == null) {
        return true;
      }

      final localeCode = await _resolveLocaleCode();
      final isJa = localeCode == 'ja';
      final newDirName = isJa
          ? 'はじめてのCharmShelf'
          : 'Getting Started with CharmShelf';
      final newDirPath = p.join(libraryDir.path, newDirName);
      final newRelativeDirPath = p.relative(newDirPath, from: docsDir.path);

      AppLogger.i(
        LogTag.storage,
        '旧ウェルカムディレクトリ ($oldDirName) を検知しました。マイグレーションを開始します: $newDirName',
      );

      // 新しい名前のパスをごみ箱のカタログが持っているときは、旧カタログを
      // 付け替えられない（パスは一意で、付け替えるとごみ箱側が置き換わる）。
      // 何も変えずに保留し、ごみ箱が空になった後の起動で再試行する。
      if (oldCollection != null) {
        final trashedAtNewPath = await _isar.mediaCollections
            .filter()
            .pathEqualTo(newRelativeDirPath)
            .and()
            .isTrashedEqualTo(true)
            .findFirst();
        if (trashedAtNewPath != null) {
          AppLogger.w(
            LogTag.storage,
            '新しい名前のパスをごみ箱のカタログが使っているため、移行を保留します',
          );
          return false;
        }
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
          if (oldRecordCount == 0) return true;
          AppLogger.w(
            LogTag.storage,
            '新旧のウェルカムディレクトリが両方あるため、移行を保留します',
          );
          return false;
        }
      }

      // 2. Isar データベースの更新
      await _isar.writeTxn(() async {
        // コレクションの更新
        if (oldCollection != null) {
          final newCollection = await _isar.mediaCollections
              .filter()
              .pathEqualTo(newRelativeDirPath)
              .findFirst();

          final newDirExists = Directory(newDirPath).existsSync();

          if (newCollection != null && newCollection.id != oldCollection.id) {
            // 既に新名称のコレクションが存在する場合は重複した旧コレクションを削除
            await _isar.mediaCollections.delete(oldCollection.id);
          } else if (!newDirExists && !oldDir.existsSync()) {
            // 物理フォルダがどちらも存在しない場合は旧コレクションを削除
            await _isar.mediaCollections.delete(oldCollection.id);
          } else {
            oldCollection.path = newRelativeDirPath;
            if (oldCollection.title == oldDirName ||
                oldCollection.title == 'はじめてのCharmShelf' ||
                oldCollection.title == 'Getting Started with CharmShelf') {
              oldCollection.title = newDirName;
            }
            if (oldCollection.coverImagePath != null &&
                oldCollection.coverImagePath!.startsWith(oldRelativeDirPath)) {
              oldCollection.coverImagePath = oldCollection.coverImagePath!
                  .replaceFirst(oldRelativeDirPath, newRelativeDirPath);
            }
            // カバー画像の実在確認
            if (oldCollection.coverImagePath != null) {
              final coverFile = File(
                p.join(docsDir.path, oldCollection.coverImagePath!),
              );
              if (!coverFile.existsSync()) {
                oldCollection.coverImagePath = null;
              }
            }
            oldCollection.updatedAt = DateTime.now();
            await _isar.mediaCollections.put(oldCollection);
          }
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
          if (item.parentPath == oldRelativeDirPath) {
            item.parentPath = newRelativeDirPath;
          }
          item.updatedAt = DateTime.now();
          await _isar.mediaItems.put(item);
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
