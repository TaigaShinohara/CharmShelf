import 'package:private_shelf/core/services/storage_operation_gate.dart';
import '../../../../core/services/library_storage_lock.dart';
import 'reference_migration_service.dart';
import 'library_backup_service.dart';
import 'dart:io';
import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:isar/isar.dart' hide Collection;
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/core/services/local_storage_manager.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/core/services/import_safety_policy.dart';
import 'package:private_shelf/features/library/data/services/sidecar_metadata_service.dart';
import 'package:private_shelf/features/library/data/services/collection_item_link_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_format_utils.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/sync_progress.dart';
import 'package:private_shelf/features/permission/data/repositories/permission_repository_impl.dart';
import 'package:private_shelf/features/permission/domain/repositories/permission_repository.dart';

part 'folder_sync_service.g.dart';

@Riverpod(keepAlive: true)
Future<FolderSyncService> folderSyncService(Ref ref) async {
  final isar = await ref.watch(isarProvider.future);
  final storageManager = ref.watch(localStorageManagerProvider);
  final sidecarService = await ref.watch(sidecarMetadataServiceProvider.future);
  final permissionRepo = ref.watch(permissionRepositoryProvider);
  return FolderSyncService(
    isar,
    storageManager,
    sidecarService,
    permissionRepo,
    reservedPaths: () => ReferenceMigrationService.reservedPaths(isar),
  );
}

/// 専用フォルダ内のメディア実体と DB 間の双方向走査・同期を行うサービス。
class FolderSyncService {
  final Isar _isar;
  final LocalStorageManager _storageManager;
  final SidecarMetadataService _sidecarService;
  final PermissionRepository _permissionRepo;
  final int _maxImportFileCount;
  final int _maxScannedEntryCount;
  final int _maxImportTotalBytes;
  final _uuid = const Uuid();
  final Future<Set<String>> Function()? reservedPaths;

  FolderSyncService(
    this._isar,
    this._storageManager,
    this._sidecarService,
    this._permissionRepo, {
    this.reservedPaths,
    this._maxImportFileCount = ImportSafetyPolicy.maxFileCount,
    this._maxScannedEntryCount = ImportSafetyPolicy.maxScannedEntryCount,
    this._maxImportTotalBytes = ImportSafetyPolicy.maxTotalBytes,
  });

  Future<Result<({int added, int updated, int missing}), AppError>> syncAll({
    void Function(SyncProgress progress)? onProgress,
    bool importMetadata = true,
    bool exportMetadata = true,
    bool importPublicRecoverySource = false,
    Directory? recoverySource,
  }) => StorageOperationGate.runResult(
    () => LibraryStorageLock.run(
      _isar,
      () => _syncAll(
        onProgress: onProgress,
        importMetadata: importMetadata,
        exportMetadata: exportMetadata,
        importPublicRecoverySource: importPublicRecoverySource,
        recoverySource: recoverySource,
      ),
    ),
  );

  /// ルートフォルダ全体をスキャンして DB と同期する。
  Future<Result<({int added, int updated, int missing}), AppError>> _syncAll({
    void Function(SyncProgress progress)? onProgress,
    bool importMetadata = true,
    bool exportMetadata = true,
    bool importPublicRecoverySource = false,
    Directory? recoverySource,
  }) async {
    try {
      final isExternalPublic =
          importPublicRecoverySource &&
          await _storageManager.isExternalPublicDirectory();
      if (isExternalPublic) {
        final permStatus = await _permissionRepo
            .getManageStoragePermissionStatus();
        if (permStatus != PermissionResult.granted) {
          AppLogger.w(LogTag.storage, '外部ストレージ権限が許可されていないため同期を中断します');
          return Result.failure(
            AppError.permission(
              'ストレージのアクセス権限が必要です。設定からすべてのファイルへのアクセスを許可してください。',
            ),
          );
        }
      }

      final sourceRootDir = importPublicRecoverySource
          ? await _storageManager.getRootDirectory()
          : await _storageManager.getPrivateRootDirectory();
      AppLogger.i(LogTag.storage, '専用フォルダのスキャンと同期を開始: ${sourceRootDir.path}');

      onProgress?.call(const SyncProgress(status: SyncStatus.scanning));

      // 1. メタデータファイルが存在すればインポートする。DBにない棚だけを補い、
      // 既存の記録はDBを正とする。サイドカーは編集のたびには書き出されないため、
      // 上書きするとアプリ内の編集が前回の同期の時点に戻ってしまう。
      if (importMetadata) {
        final importResult = await _sidecarService.importMetadata(
          keepExistingRecords: true,
        );
        if (importResult.isFailure) {
          return Result.failure(importResult.errorOrNull!);
        }
      }
      // 止まった復元の非表示・アーカイブは、ここで登録する記録へ最初から付ける。
      final held = await _sidecarService.heldRestoreStates();

      // Androidの公開フォルダは復元元としてのみ扱う。UIが参照する
      // localCopyは必ず私有領域へ原子的にコピーしてからDBに登録する。
      final rootDir = recoverySource != null
          ? await _copyPublicMediaToPrivate(recoverySource)
          : isExternalPublic
          ? await _copyPublicMediaToPrivate(sourceRootDir)
          : sourceRootDir;
      AppLogger.i(LogTag.storage, '同期対象の管理ルート: ${rootDir.path}');

      final reserved = {
        ...await reservedPaths?.call() ?? <String>{},
        // 書き出した後、確定する前に止まった復元のファイルは取り込まない。
        // 非表示などの記録がないまま表に出て、途中の復元が確定してしまう。
        ...await LibraryBackupService.uncommittedRestorePaths(_isar, rootDir),
      };

      // 2. ディレクトリを再帰的に走査
      final foundFiles = <File>[];
      final foundDirs = <Directory>[];

      if (await rootDir.exists()) {
        await for (final entity in rootDir.list(
          recursive: true,
          followLinks: false,
        )) {
          final relPath = p.relative(entity.path, from: rootDir.path);
          if (reserved.any(
            (path) => relPath == path || relPath.startsWith('$path/'),
          )) {
            continue;
          }
          final parts = p.split(relPath);

          // 通常の管理対象は library/ と旧形式の folders/ 配下のみ。
          // ルート直下の診断ファイルや移行確認用フォルダを取り込むと、
          // サイドカーが許可するパス範囲と矛盾して次回同期が失敗する。
          if (parts.isEmpty ||
              (parts.first != 'library' && parts.first != 'folders')) {
            continue;
          }

          // 隠しフォルダ配下の除外
          if (parts.any(MediaFormatUtils.isIgnoredDirectory)) {
            continue;
          }

          if (entity is File) {
            final fileName = p.basename(entity.path);
            if (MediaFormatUtils.isIgnoredFile(fileName)) {
              continue;
            }
            final ext = p.extension(entity.path).toLowerCase();
            if (MediaFormatUtils.allSupportedExtensions.contains(ext)) {
              foundFiles.add(entity);
            }
          } else if (entity is Directory) {
            final dirName = p.basename(entity.path);
            if (!MediaFormatUtils.isIgnoredDirectory(dirName)) {
              foundDirs.add(entity);
            }
          }
        }
      }

      onProgress?.call(
        SyncProgress(
          status: SyncStatus.processing,
          totalItems: foundFiles.length,
        ),
      );

      var addedCount = 0;
      var updatedCount = 0;
      var missingCount = 0;

      // 3. 事前DBデータの一括フェッチ（マップ化によるN+1クエリ解消）
      final existingCollections = await _isar.mediaCollections
          .filter()
          .isTrashedEqualTo(false)
          .findAll();
      final collectionByPath = <String, MediaCollection>{
        for (final c in existingCollections) c.path: c,
      };

      // ごみ箱の項目は元のパスのまま残るが、実体は .trash にある。突き合わせに
      // 含めると、同じ名前で作り直したフォルダやファイルが登録されず、
      // ごみ箱の項目に「見つからない」の印が付く。
      final existingLocalItems = await _isar.mediaItems
          .filter()
          .sourceTypeEqualTo(MediaSourceType.localCopy)
          .isTrashedEqualTo(false)
          .findAll();

      // 過去に誤登録されたシステムファイルや旧クラッシュログのDBレコードをパージ
      // フォルダは走査と同じ判定で見る。`2023.bak` のようなフォルダをファイル用の
      // 判定で消すと、同期のたびに別のuidで作り直され、タグやお気に入りが消える。
      final invalidItemIds = <Id>[];
      for (final item in existingLocalItems) {
        final ignored = item.type == MediaType.folder
            ? MediaFormatUtils.isIgnoredDirectory(item.path)
            : MediaFormatUtils.isIgnoredFile(item.path);
        if (ignored) invalidItemIds.add(item.id);
      }
      if (invalidItemIds.isNotEmpty) {
        final invalidIdSet = invalidItemIds.toSet();
        await _isar.writeTxn(() async {
          await _isar.mediaItems.deleteAll(invalidItemIds);
        });
        existingLocalItems.removeWhere(
          (item) => invalidIdSet.contains(item.id),
        );
        AppLogger.i(
          LogTag.storage,
          '${invalidItemIds.length} 件のシステム/除外ファイルをDBから削除しました',
        );
      }

      final itemByPath = <String, MediaItem>{
        for (final item in existingLocalItems) item.path: item,
      };

      // 4. フォルダ（MediaCollection / 表示用 MediaItem）の同期準備
      // 挿入順を保つ集合。MediaCollection は同一性で比較される。
      final collectionsToPut = <MediaCollection>{};
      final newCollections = <MediaCollection>{};
      final itemsToPut = <MediaItem>[];
      // 既存の項目に加える変更。走査の間に項目が変わることがあるので、読んだ項目を
      // 書き戻さず、書き込みトランザクションの中で読み直した項目にこれを当てる。
      final existingItemChanges = <Id, List<void Function(MediaItem)>>{};
      void changeExisting(MediaItem item, void Function(MediaItem) change) {
        change(item);
        existingItemChanges.putIfAbsent(item.id, () => []).add(change);
      }

      // 読んだ時点の表紙。走査の間に選び直された表紙は変えないために使う。
      final coverWhenRead = <Id, String?>{
        for (final c in existingCollections) c.id: c.coverImagePath,
      };
      // この同期で新しく登録した項目。サイドカーの状態はこれらにだけ反映する。
      final newItemPaths = <String>{};
      final scannedPaths = <String>{};
      for (final dir in foundDirs) {
        final relPath = p.relative(dir.path, from: rootDir.path);
        // 管理用ルートフォルダやカレントパスは項目として登録しない
        if (relPath == 'library' ||
            relPath == 'folders' ||
            relPath == '.' ||
            relPath.isEmpty) {
          continue;
        }
        scannedPaths.add(relPath);
        final dirStat = await dir.stat();
        var col = collectionByPath[relPath];
        if (col == null) {
          col = MediaCollection()
            ..uid = _uuid.v4()
            ..title = p.basename(dir.path)
            ..path = relPath
            ..type = CollectionType.folder
            ..isCatalog = false
            ..isHidden = held.hidden.contains(relPath)
            ..isArchived = held.archived.contains(relPath)
            ..createdAt = dirStat.changed
            ..updatedAt = dirStat.modified;
          collectionsToPut.add(col);
          newCollections.add(col);
          collectionByPath[relPath] = col;
        }

        final parentRelPath = p.dirname(relPath);
        var folderItem = itemByPath[relPath];
        if (folderItem == null) {
          folderItem = MediaItem()
            ..uid = _uuid.v4()
            ..path = relPath
            ..originalPath = dir.path
            ..sourceType = MediaSourceType.localCopy
            ..type = MediaType.folder
            ..parentPath = _isManagedRoot(parentRelPath) ? null : parentRelPath
            ..isMissing = false
            ..isHidden = held.hidden.contains(relPath)
            ..isArchived = held.archived.contains(relPath)
            ..addedAt = dirStat.changed
            ..updatedAt = dirStat.modified;
          itemsToPut.add(folderItem);
          itemByPath[relPath] = folderItem;
          newItemPaths.add(relPath);
          addedCount++;
        } else {
          var modified = false;
          final expectedParent = _isManagedRoot(parentRelPath)
              ? null
              : parentRelPath;
          if (folderItem.type != MediaType.folder) {
            changeExisting(folderItem, (i) => i.type = MediaType.folder);
            modified = true;
          }
          if (folderItem.isMissing) {
            changeExisting(folderItem, (i) => i.isMissing = false);
            modified = true;
          }
          if (folderItem.parentPath != expectedParent) {
            changeExisting(folderItem, (i) => i.parentPath = expectedParent);
            modified = true;
          }
          if (modified) {
            itemsToPut.add(folderItem);
            updatedCount++;
          }
        }
      }

      // 全コレクションのカバー画像の整合性チェック（実在しないカバー画像をクリア）
      final docsDir = await getPrivateStorageDirectory();
      for (final col in existingCollections) {
        if (col.coverImagePath != null) {
          final coverFileInRoot = File(
            p.join(rootDir.path, col.coverImagePath!),
          );
          final coverFileInDocs = File(
            p.join(docsDir.path, col.coverImagePath!),
          );
          final exists =
              await coverFileInRoot.exists() || await coverFileInDocs.exists();
          if (!exists) {
            col.coverImagePath = null;
            collectionsToPut.add(col);
          }
        }
      }

      // 5. メディアファイル（MediaItem）の同期準備
      final newItemsWithParent = <({MediaItem item, String parentRelPath})>[];

      for (var i = 0; i < foundFiles.length; i++) {
        final file = foundFiles[i];
        final relPath = p.relative(file.path, from: rootDir.path);
        scannedPaths.add(relPath);

        final stat = await file.stat();
        final rawParentRelPath = p.dirname(relPath) == '.'
            ? null
            : p.dirname(relPath);
        final parentRelPath =
            rawParentRelPath != null && _isManagedRoot(rawParentRelPath)
            ? null
            : rawParentRelPath;

        var item = itemByPath[relPath];
        if (item == null) {
          // 新規ファイル
          item = MediaItem()
            ..uid = _uuid.v4()
            ..path = relPath
            ..originalPath = file.path
            ..sourceType = MediaSourceType.localCopy
            ..size = stat.size
            ..type = MediaType.file
            ..parentPath = parentRelPath
            ..isMissing = false
            ..isHidden = held.hidden.contains(relPath)
            ..isArchived = held.archived.contains(relPath)
            ..addedAt = stat.changed
            ..updatedAt = stat.modified;

          itemsToPut.add(item);
          itemByPath[relPath] = item;
          newItemPaths.add(relPath);
          if (parentRelPath != null) {
            newItemsWithParent.add((item: item, parentRelPath: parentRelPath));
          }
          addedCount++;
        } else {
          // 既存ファイル：更新チェック
          var modified = false;
          if (item.isMissing) {
            changeExisting(item, (i) => i.isMissing = false);
            modified = true;
          }
          if (item.size != stat.size) {
            changeExisting(
              item,
              (i) => i
                ..size = stat.size
                ..updatedAt = stat.modified,
            );
            modified = true;
          }
          if (item.parentPath != parentRelPath) {
            changeExisting(item, (i) => i.parentPath = parentRelPath);
            modified = true;
          }
          if (modified) {
            itemsToPut.add(item);
            updatedCount++;
          }
        }

        if (i % 50 == 0) {
          onProgress?.call(
            SyncProgress(
              status: SyncStatus.processing,
              totalItems: foundFiles.length,
              processedItems: i,
              currentFileName: p.basename(file.path),
            ),
          );
        }
      }

      // 6. Missing判定（トランザクション外でファイル存在確認）
      for (final dbItem in existingLocalItems) {
        if (!scannedPaths.contains(dbItem.path)) {
          final fullPath = p.join(rootDir.path, dbItem.path);
          final exists = dbItem.type == MediaType.folder
              ? await Directory(fullPath).exists()
              : await File(fullPath).exists();
          if (!exists) {
            if (!dbItem.isMissing) {
              final checkedAt = DateTime.now();
              changeExisting(
                dbItem,
                (i) => i
                  ..isMissing = true
                  ..missingCheckedAt = checkedAt,
              );
              itemsToPut.add(dbItem);
              missingCount++;
            }
          }
        }
      }

      // 7. コレクションのカバー画像を解決・補完（coverImagePath が未設定の場合、配下の先頭画像またはサムネイルを設定）
      // 表示中のフォルダの表紙は通常モードでも見えるので、非表示の項目は選ばない。
      // 以前に非表示の項目が表紙になったままのフォルダも、ここで表示中の画像に替える。
      final firstCoverByParent = <String, MediaItem>{};
      final firstShownCoverByParent = <String, MediaItem>{};
      final hiddenCoversByParent = <String, Set<String>>{};
      void keepFirst(Map<String, MediaItem> map, String key, MediaItem item) {
        final current = map[key];
        if (current == null || compareNatural(item.path, current.path) < 0) {
          map[key] = item;
        }
      }

      for (final item in itemByPath.values) {
        final parentPath = item.parentPath;
        if (parentPath == null) continue;
        if (item.isHidden) {
          final covers = hiddenCoversByParent.putIfAbsent(
            parentPath,
            () => <String>{},
          );
          covers.add(item.path);
          final thumbnail = item.thumbnailPath;
          if (thumbnail != null) covers.add(thumbnail);
        }
        if (item.thumbnailPath == null && !item.isImage) continue;
        keepFirst(firstCoverByParent, parentPath, item);
        if (!item.isHidden) keepFirst(firstShownCoverByParent, parentPath, item);
      }
      for (final col in collectionByPath.values) {
        final cover = col.coverImagePath;
        final hasCover = cover != null && cover.isNotEmpty;
        final showsHiddenItem =
            hasCover &&
            !col.isHidden &&
            (hiddenCoversByParent[col.path]?.contains(cover) ?? false);
        if (hasCover && !showsHiddenItem) continue;
        final candidateItem = col.isHidden
            ? firstCoverByParent[col.path]
            : firstShownCoverByParent[col.path];
        final candidateCover =
            candidateItem?.thumbnailPath ??
            (candidateItem?.isImage == true ? candidateItem!.path : null);
        if (candidateCover != null) {
          col.coverImagePath = candidateCover;
          collectionsToPut.add(col);
        } else if (showsHiddenItem) {
          col.coverImagePath = null;
          collectionsToPut.add(col);
        }
      }

      // 非表示・アーカイブのフォルダの中で見つかった新しい項目とフォルダは、
      // その状態を引き継ぐ。切り替えた時点で中へ写す方式なので、後から入った
      // ものにも付けないと通常の一覧や検索に出てしまう。
      ({bool hidden, bool archived}) inheritedFor(String path) {
        var hidden = false;
        var archived = false;
        var current = p.dirname(path);
        while (current.isNotEmpty && current != '.') {
          final col = collectionByPath[current];
          if (col != null) {
            hidden = hidden || col.isHidden;
            archived = archived || col.isArchived;
          }
          final folder = itemByPath[current];
          if (folder != null &&
              folder.type == MediaType.folder &&
              !folder.isTrashed) {
            hidden = hidden || folder.isHidden;
            archived = archived || folder.isArchived;
          }
          final parent = p.dirname(current);
          if (parent == current) break;
          current = parent;
        }
        return (hidden: hidden, archived: archived);
      }

      for (final item in itemsToPut) {
        if (!newItemPaths.contains(item.path)) continue;
        final inherited = inheritedFor(item.path);
        if (inherited.hidden) item.isHidden = true;
        if (inherited.archived) item.isArchived = true;
      }
      for (final col in newCollections) {
        final inherited = inheritedFor(col.path);
        if (inherited.hidden) col.isHidden = true;
        if (inherited.archived) col.isArchived = true;
      }

      // 8. 一括DBトランザクション書き込み（短時間コミット）
      await _isar.writeTxn(() async {
        if (collectionsToPut.isNotEmpty) {
          await _isar.mediaCollections.putAll([
            ...await _withoutOccupiedCatalogPaths(newCollections),
            ...await _coverChangesInTxn(
              collectionsToPut.difference(newCollections),
              coverWhenRead,
            ),
          ]);
        }
        final writtenItems = await _itemsToWriteInTxn(
          itemsToPut,
          existingItemChanges,
        );
        if (writtenItems.isNotEmpty) {
          await _isar.mediaItems.putAll(writtenItems);
        }
        final linkService = CollectionItemLinkService(_isar);
        for (final item in writtenItems.where(
          (item) => item.type == MediaType.folder,
        )) {
          await linkService.linkItemInTransaction(item);
        }
        for (final entry in newItemsWithParent) {
          await linkService.linkItemInTransaction(entry.item);
        }
      });
      await _sidecarService.releaseRestoreStates();

      // 9. ファイルレコード作成後にアイテム単位の非表示・アーカイブを再適用。
      // 初回インポート時にDBレコードが未作成でも復元を取りこぼさない。
      // 既存の項目は、アプリ内の編集を戻さないよう対象にしない。
      if (importMetadata) {
        final itemMetadataResult = await _sidecarService.importMetadata(
          keepExistingRecords: true,
          restoreItemPaths: newItemPaths,
        );
        if (itemMetadataResult.isFailure) {
          return Result.failure(itemMetadataResult.errorOrNull!);
        }
      }

      // 10. 最新状態を私有サイドカーメタデータに保存
      if (exportMetadata) {
        final exportResult = await _sidecarService.exportMetadata();
        if (exportResult.isFailure) {
          return Result.failure(exportResult.errorOrNull!);
        }
      }

      onProgress?.call(
        SyncProgress(
          status: SyncStatus.completed,
          totalItems: foundFiles.length,
          processedItems: foundFiles.length,
        ),
      );

      AppLogger.i(
        LogTag.storage,
        '同期完了: 追加 $addedCount, 更新 $updatedCount, 不明 $missingCount',
      );

      return Result.success((
        added: addedCount,
        updated: updatedCount,
        missing: missingCount,
      ));
    } catch (e, st) {
      AppLogger.e(LogTag.storage, '専用フォルダの同期処理に失敗しました', e, st);
      return Result.failure(
        AppError.file('フォルダ同期エラー: $e', original: e, stackTrace: st),
      );
    }
  }

  Future<Directory> _copyPublicMediaToPrivate(Directory publicRoot) async {
    final privateRoot = await _storageManager.getPrivateRootDirectory();

    final canonicalPublic = p.canonicalize(publicRoot.absolute.path);
    final copies = <({File source, File destination})>[];
    var scannedCount = 0;
    var totalBytes = 0;
    await for (final entity in publicRoot.list(
      recursive: true,
      followLinks: false,
    )) {
      scannedCount++;
      if (scannedCount > _maxScannedEntryCount) {
        throw const FileSystemException('復元元の項目数が安全上限を超えています');
      }
      if (entity is! File) continue;

      final canonicalSource = p.canonicalize(entity.absolute.path);
      if (!p.isWithin(canonicalPublic, canonicalSource)) {
        throw FileSystemException('公開フォルダ外のパスは取り込めません', entity.path);
      }

      final relPath = p.relative(canonicalSource, from: canonicalPublic);
      final parts = p.split(relPath);
      if (parts.length > ImportSafetyPolicy.maxRelativePathDepth) {
        throw FileSystemException('復元元のフォルダ階層が深すぎます', entity.path);
      }
      if (parts.any(MediaFormatUtils.isIgnoredDirectory) ||
          MediaFormatUtils.isIgnoredFile(p.basename(relPath)) ||
          !MediaFormatUtils.allSupportedExtensions.contains(
            p.extension(relPath).toLowerCase(),
          )) {
        continue;
      }

      final destination = File(p.join(privateRoot.path, relPath));
      if (copies.length >= _maxImportFileCount) {
        throw const FileSystemException('復元可能なファイル数が安全上限を超えています');
      }
      totalBytes += await entity.length();
      if (totalBytes > _maxImportTotalBytes) {
        throw const FileSystemException('復元データの合計容量が安全上限を超えています');
      }
      copies.add((source: entity, destination: destination));
    }

    // 1件でも同一相対パスに異なる内容があれば、何もコピーせず停止する。
    // ユーザーが既に私有領域へ取り込んだファイルを公開側の旧コピーで
    // 上書きしないため、更新日時やサイズだけでは同一性を判断しない。
    final missingCopies = <({File source, File destination})>[];
    for (final copy in copies) {
      if (!await copy.destination.exists()) {
        missingCopies.add(copy);
        continue;
      }
      if (!await _filesHaveSameContent(copy.source, copy.destination)) {
        throw FileSystemException(
          '同じ保存先に内容の異なるファイルがあるため復元を中断しました',
          copy.destination.path,
        );
      }
    }

    var requiredBytes = 0;
    for (final copy in missingCopies) {
      requiredBytes += await copy.source.length();
    }
    await ImportSafetyPolicy.ensureAvailableCapacity(
      privateRoot.path,
      requiredBytes,
    );

    for (final copy in missingCopies) {
      await _copyFileAtomically(copy.source, copy.destination);
    }
    return privateRoot;
  }

  Future<void> _copyFileAtomically(File source, File destination) async {
    final sourceStat = await source.stat();
    if (await destination.exists()) {
      if (await _filesHaveSameContent(source, destination)) {
        return;
      }
      throw FileSystemException(
        '同じ保存先に内容の異なるファイルがあるため復元を中断しました',
        destination.path,
      );
    }

    await destination.parent.create(recursive: true);
    final partial = File('${destination.path}.tagshelf-part');
    if (await partial.exists()) await partial.delete();

    try {
      await source.openRead().pipe(partial.openWrite());
      final partialStat = await partial.stat();
      if (partialStat.size != sourceStat.size ||
          !await _filesHaveSameContent(source, partial)) {
        throw FileSystemException('コピー後のサイズ検証に失敗しました', source.path);
      }
      await partial.setLastModified(sourceStat.modified);

      if (await destination.exists()) {
        if (await _filesHaveSameContent(source, destination)) {
          await partial.delete();
          return;
        }
        throw FileSystemException(
          'コピー中に同じ保存先へ別のファイルが作成されたため復元を中断しました',
          destination.path,
        );
      }
      await partial.rename(destination.path);
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
  }

  Future<bool> _filesHaveSameContent(File first, File second) async {
    final firstStat = await first.stat();
    final secondStat = await second.stat();
    if (firstStat.size != secondStat.size) return false;
    // ハッシュ計算は CPU を使うため、UI isolate ではなく別 isolate で行う。
    // クロージャが this（Isar などを持つ）を捕まえないよう、パスだけを渡す。
    final firstPath = first.path;
    final secondPath = second.path;
    final digests = await Future.wait([
      Isolate.run(() => _sha256OfFile(firstPath)),
      Isolate.run(() => _sha256OfFile(secondPath)),
    ]);
    return digests[0] == digests[1];
  }

  static bool _isManagedRoot(String path) =>
      path == 'library' || path == 'folders';

  /// 新しく作るカタログのうち、ごみ箱のカタログと同じパスのものを除く。
  ///
  /// ごみ箱のカタログは元のパスのまま残る。path は一意索引（replace）なので、
  /// 同じパスに新しいカタログを作ると、ごみ箱の記録が置き換わり、復元しても
  /// カタログ情報が戻らない。フォルダの項目だけを登録し、カタログは作らない。
  /// 書き込みと同じトランザクションで確かめ、走査中に削除されたものも守る。
  /// この同期で作るカタログのうち、書き込んでよいもの。
  ///
  /// path は一意索引（replace）なので、ごみ箱のカタログや、走査の間に作られた
  /// カタログと同じパスへ書くと、そちらが置き換わる。
  Future<List<MediaCollection>> _withoutOccupiedCatalogPaths(
    Iterable<MediaCollection> collections,
  ) async {
    final kept = <MediaCollection>[];
    var skipped = 0;
    for (final collection in collections) {
      final samePath = await _isar.mediaCollections
          .where()
          .pathEqualTo(collection.path)
          .count();
      if (samePath > 0) {
        skipped++;
        continue;
      }
      kept.add(collection);
    }
    if (skipped > 0) {
      AppLogger.i(
        LogTag.storage,
        'すでにカタログがある場所のフォルダ$skipped件は、カタログを作らずに登録しました',
      );
    }
    return kept;
  }

  /// 保存済みのカタログのうち表紙を変えるものを、読み直して返す。
  ///
  /// 削除・ごみ箱への移動・パスの変更があったものと、走査の間に表紙を選び直された
  /// ものは含めない。
  Future<List<MediaCollection>> _coverChangesInTxn(
    Iterable<MediaCollection> collections,
    Map<Id, String?> coverWhenRead,
  ) async {
    final changed = <MediaCollection>[];
    for (final scanned in collections) {
      final current = await _isar.mediaCollections.get(scanned.id);
      if (current == null ||
          current.isTrashed ||
          current.path != scanned.path ||
          current.coverImagePath != coverWhenRead[scanned.id]) {
        continue;
      }
      current.coverImagePath = scanned.coverImagePath;
      changed.add(current);
    }
    return changed;
  }

  /// [scanned] のうち、書き込む項目。新しい項目はそのまま、保存済みの項目は
  /// 読み直して [changes] だけを当てる。削除・ごみ箱への移動・パスの変更があった
  /// 項目は書かない。
  Future<List<MediaItem>> _itemsToWriteInTxn(
    List<MediaItem> scanned,
    Map<Id, List<void Function(MediaItem)>> changes,
  ) async {
    final items = <MediaItem>[];
    for (final item in scanned) {
      if (item.id == Isar.autoIncrement) {
        items.add(item);
        continue;
      }
      final current = await _isar.mediaItems.get(item.id);
      if (current == null || current.isTrashed || current.path != item.path) {
        continue;
      }
      for (final change in changes[item.id] ?? const []) {
        change(current);
      }
      items.add(current);
    }
    return items;
  }
}

/// ファイル内容の SHA-256 を、ストリームで読みながら計算する。
///
/// `Isolate.run` から呼ぶため、トップレベル関数にしている。
Future<String> _sha256OfFile(String path) async {
  final digest = await sha256.bind(File(path).openRead()).first;
  return digest.toString();
}
