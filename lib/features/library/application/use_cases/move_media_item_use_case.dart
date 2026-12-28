// Application layer: coordinates domain contracts with repository providers.
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/core/utils/file_name_validator.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/error/app_error.dart';
import '../../../../core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/inherited_visibility.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';

part 'move_media_item_use_case.g.dart';

@Riverpod(keepAlive: true)
MoveMediaItemUseCase moveMediaItemUseCase(Ref ref) {
  return MoveMediaItemUseCase(
    ref.read(mediaRepositoryProvider.future),
    ref.read(fileServiceProvider),
    ref.read(operationJournalServiceProvider),
  );
}

/// 移動に失敗したときに戻す、非表示・アーカイブとその解除元。
typedef _Visibility = ({
  bool hidden,
  String? hiddenBy,
  bool archived,
  String? archivedBy,
});

class MoveMediaItemUseCase {
  final Future<MediaRepository> _mediaRepositoryFuture;
  final FileService _fileService;
  final OperationJournalService? _journal;
  final Uuid _uuid = const Uuid();

  MoveMediaItemUseCase(
    this._mediaRepositoryFuture,
    this._fileService, [
    this._journal,
  ]);

  /// メディア項目を移動する
  /// [item]: 移動対象の MediaItem
  /// [newParentPath]: 新しい親フォルダの相対パス（ルートの場合は null）
  /// [newName]: 新しいファイル/フォルダ名（null の場合は現状の名前を維持）
  Future<Result<void, AppError>> invoke(
    MediaItem item,
    String? newParentPath, {
    String? newName,
  }) async {
    String? operationId;
    try {
      if (item.sourceType != MediaSourceType.localCopy) {
        return Result.failure(
          AppError.validation(
            'External references cannot be moved or renamed by this operation.',
            context: 'MoveMediaItemUseCase.invoke',
          ),
        );
      }
      final repo = await _mediaRepositoryFuture;

      // 1. パスの正規化（library/ プレフィックスを強制）
      String normalize(String path) {
        if (path.isEmpty) return 'library';
        final normalized = p.normalize(path);
        if (p.split(normalized).first == 'library') return normalized;
        return p.normalize(p.join('library', normalized));
      }

      final oldPath = normalize(item.path);
      final normalizedParentPath = newParentPath == null
          ? null
          : normalize(newParentPath);
      if (item.type == MediaType.folder &&
          normalizedParentPath != null &&
          (normalizedParentPath == oldPath ||
              p.isWithin(oldPath, normalizedParentPath))) {
        return Result.failure(
          AppError.validation(
            'Cannot move a folder into itself or its subfolders.',
          ),
        );
      }
      final currentName = p.basename(oldPath);
      final requestedName = newName?.trim();
      final targetName = requestedName == null || requestedName.isEmpty
          ? currentName
          : requestedName;

      final nameValidationError = FileNameValidator.validate(targetName);
      if (nameValidationError != null || p.basename(targetName) != targetName) {
        return Result.failure(
          AppError.validation(
            'Invalid file name: $targetName',
            context: 'MoveMediaItemUseCase.invoke',
          ),
        );
      }

      // 移動先の決定
      final String newRelativePath;
      if (normalizedParentPath == null || newParentPath!.isEmpty) {
        newRelativePath = p.join('library', targetName);
      } else {
        newRelativePath = p.join(normalizedParentPath, targetName);
      }

      if (oldPath == newRelativePath && item.path == oldPath) {
        return Result.success(null);
      }

      // 物理ファイルを動かす前に、移動先をごみ箱のカタログが使っていないか確かめる。
      // カタログの path は一意索引なので、そのまま書き込むとごみ箱の記録が消える。
      final trashedConflicts = await repo.getTrashedCatalogMoveConflicts(
        oldPath,
        newRelativePath,
      );
      if (trashedConflicts.isFailure) {
        return Result.failure(trashedConflicts.errorOrNull!);
      }
      final conflictingPaths = trashedConflicts.dataOrNull ?? const <String>[];
      if (conflictingPaths.isNotEmpty) {
        return Result.failure(
          AppError.trashedCatalogConflict(
            conflictingPaths,
            context: 'MoveMediaItemUseCase.invoke',
          ),
        );
      }

      // 別のフォルダへ移すときは、移動先の非表示・アーカイブを引き継ぐ。
      // 何も変える前に読み、読めなければ移動しない。
      var inherited = InheritedVisibility.none;
      if (p.dirname(oldPath) != p.dirname(newRelativePath)) {
        final visibility = await repo.getInheritedVisibility(
          p.dirname(newRelativePath),
        );
        if (visibility.isFailure) {
          return Result.failure(visibility.errorOrNull!);
        }
        inherited = visibility.dataOrNull!;
      }

      operationId = _uuid.v4();
      var journalEntry = OperationJournalEntry(
        id: operationId,
        kind: OperationKind.move,
        stage: OperationStage.planned,
        payload: {
          'rootItemId': item.id,
          'oldPath': oldPath,
          'newPath': newRelativePath,
          'newParentPath': normalizedParentPath,
          'newTitle': newName?.trim(),
          'isLocal': item.sourceType == MediaSourceType.localCopy,
        },
      );
      await _journal?.write(journalEntry);

      // 2. 物理ファイルの移動 (アプリ内コピーの場合)
      if (item.sourceType == MediaSourceType.localCopy) {
        final moveResult = await _fileService.moveEntity(
          oldPath,
          newRelativePath,
        );
        if (moveResult.isFailure) {
          // 部分移動の可能性があるときは、回復処理のために意図を残す。
          if (moveResult.errorOrNull?.additionalData?['moveStarted'] != true) {
            await _journal?.remove(operationId);
          }
          return moveResult;
        }
      }
      journalEntry = journalEntry.copyWith(stage: OperationStage.staged);
      await _journal?.write(journalEntry);

      // 3. DBの更新
      final originalItemPath = normalize(item.path);
      final originalParentPath = item.parentPath;
      final originalUpdatedAt = item.updatedAt;
      final originalVisibility = _visibilityOf(item);

      // 画面が持つ項目は古いことがあるので、書き戻さずこの移動で変える項目だけを
      // 書く。巻き戻しで戻す値は、書き込む直前に読み直した項目から控える。
      final movedAt = DateTime.now();
      void Function(MediaItem current)? revertItem;
      final saveResult = await repo.updateItem(item.id, (current) {
        final previousParent = current.parentPath;
        final previousUpdate = current.updatedAt;
        final previousVisibility = _visibilityOf(current);

        current
          ..path = newRelativePath
          ..parentPath = normalizedParentPath
          ..updatedAt = movedAt;
        inherited.applyToItem(current);

        revertItem = (latest) {
          latest
            ..path = originalItemPath
            ..parentPath = previousParent
            ..updatedAt = previousUpdate;
          if (inherited.hidden) {
            latest
              ..isHidden = previousVisibility.hidden
              ..hiddenByCatalog = previousVisibility.hiddenBy;
          }
          if (inherited.archived) {
            latest
              ..isArchived = previousVisibility.archived
              ..archivedByCatalog = previousVisibility.archivedBy;
          }
        };
      });
      if (saveResult.isSuccess) {
        item
          ..path = newRelativePath
          ..parentPath = normalizedParentPath
          ..updatedAt = movedAt;
        inherited.applyToItem(item);
      }
      if (saveResult.isFailure) {
        // トランザクションごと失敗しているので、DBには戻すものがない。
        final rollback = await _rollback(
          oldPath: oldPath,
          newPath: newRelativePath,
          movePhysical: item.sourceType == MediaSourceType.localCopy,
        );
        if (rollback.isFailure) return rollback;
        await _journal?.remove(operationId);
        return Result.failure(saveResult.errorOrNull!);
      }

      // 4. 対応するMediaCollectionのパスとタイトルの更新
      // 登録済みのカタログ（フォルダ/ファイル問わず）のメタデータを維持するため
      // 使用中の項目のカタログだけを動かす。削除後に同じ名前で作り直した項目では、
      // 同じパスにごみ箱のカタログが残っており、それを動かすと復元できなくなる。
      final collectionResult = await repo.getCollectionByPath(
        originalItemPath,
        includeTrashed: false,
      );
      if (collectionResult.isFailure) {
        final rollback = await _rollback(
          oldPath: oldPath,
          newPath: newRelativePath,
          movePhysical: item.sourceType == MediaSourceType.localCopy,
          item: item,
          revertItem: revertItem!,
          originalPath: originalItemPath,
          originalParent: originalParentPath,
          originalUpdate: originalUpdatedAt,
          originalVisibility: originalVisibility,
        );
        if (rollback.isFailure) return rollback;
        await _journal?.remove(operationId);
        return Result.failure(collectionResult.errorOrNull!);
      }
      final collection = collectionResult.dataOrNull;
      // 巻き戻しでは、この移動が変えた項目だけを戻す。元の値は、書き込む直前に
      // 読み直した棚から控える。
      void Function(MediaCollection current)? revertCollection;

      if (collection != null) {
        final colSaveResult = await repo.updateCollection(collection.id, (
          current,
        ) {
          final originalTitle = current.title;
          final originalCover = current.coverImagePath;
          final originalUpdate = current.updatedAt;
          final originalCollectionVisibility = (
            hidden: current.isHidden,
            hiddenBy: current.hiddenByCatalog,
            archived: current.isArchived,
            archivedBy: current.archivedByCatalog,
          );

          current.path = newRelativePath;
          inherited.applyToCollection(current);
          final renamed = newName != null && newName.trim().isNotEmpty;
          if (renamed) current.title = newName.trim();
          String? movedCover;
          if (originalCover != null &&
              (originalCover == originalItemPath ||
                  p.isWithin(originalItemPath, originalCover))) {
            movedCover = p.join(
              newRelativePath,
              p.relative(originalCover, from: originalItemPath),
            );
            current.coverImagePath = movedCover;
          }
          current.updatedAt = DateTime.now();

          revertCollection = (latest) {
            latest
              ..path = originalItemPath
              ..updatedAt = originalUpdate;
            if (renamed) latest.title = originalTitle;
            if (movedCover != null && latest.coverImagePath == movedCover) {
              latest.coverImagePath = originalCover;
            }
            if (inherited.hidden) {
              latest
                ..isHidden = originalCollectionVisibility.hidden
                ..hiddenByCatalog = originalCollectionVisibility.hiddenBy;
            }
            if (inherited.archived) {
              latest
                ..isArchived = originalCollectionVisibility.archived
                ..archivedByCatalog = originalCollectionVisibility.archivedBy;
            }
          };
        });

        if (colSaveResult.isFailure) {
          // ロールバック: Itemを元に戻し、物理ファイルも戻す
          final rollback = await _rollback(
            oldPath: oldPath,
            newPath: newRelativePath,
            movePhysical: item.sourceType == MediaSourceType.localCopy,
            item: item,
            revertItem: revertItem!,
            originalPath: originalItemPath,
            originalParent: originalParentPath,
            originalUpdate: originalUpdatedAt,
            originalVisibility: originalVisibility,
          );
          if (rollback.isFailure) return rollback;
          await _journal?.remove(operationId);
          return Result.failure(colSaveResult.errorOrNull!);
        }
      }

      // フォルダ移動の場合、配下にあるアイテムの parentPath も再帰的に更新する
      if (item.type == MediaType.folder) {
        final updateChildrenResult = await repo.updatePathsForMovedDirectory(
          originalItemPath,
          newRelativePath,
        );
        if (updateChildrenResult.isFailure) {
          // ロールバック: 物理ファイル、Item、Collectionを戻す
          if (collection != null) {
            final collectionRollback = await repo.updateCollection(
              collection.id,
              revertCollection!,
            );
            if (collectionRollback.isFailure) {
              return Result.failure(
                AppError.database(
                  'Move failed and collection rollback also failed',
                  context: 'MoveMediaItemUseCase.invoke',
                ).withAdditionalData({
                  'collectionId': collection.id,
                  'oldPath': originalItemPath,
                  'newPath': newRelativePath,
                }),
              );
            }
          }

          final rollback = await _rollback(
            oldPath: oldPath,
            newPath: newRelativePath,
            movePhysical: item.sourceType == MediaSourceType.localCopy,
            item: item,
            revertItem: revertItem!,
            originalPath: originalItemPath,
            originalParent: originalParentPath,
            originalUpdate: originalUpdatedAt,
            originalVisibility: originalVisibility,
          );
          if (rollback.isFailure) return rollback;
          await _journal?.remove(operationId);
          return Result.failure(updateChildrenResult.errorOrNull!);
        }
      } else {
        // 単一ファイルの場合、本ファイルを参照しているコレクションのカバー画像パスを更新
        final updateCoverResult = await repo.updateCoverImagePath(
          originalItemPath,
          newRelativePath,
        );
        if (updateCoverResult.isFailure) {
          if (collection != null) {
            final collectionRollback = await repo.updateCollection(
              collection.id,
              revertCollection!,
            );
            if (collectionRollback.isFailure) {
              return Result.failure(
                AppError.database(
                  'Move failed and collection rollback also failed',
                  context: 'MoveMediaItemUseCase.invoke',
                ).withAdditionalData({
                  'collectionId': collection.id,
                  'oldPath': originalItemPath,
                  'newPath': newRelativePath,
                }),
              );
            }
          }
          final rollback = await _rollback(
            oldPath: oldPath,
            newPath: newRelativePath,
            movePhysical: item.sourceType == MediaSourceType.localCopy,
            item: item,
            revertItem: revertItem!,
            originalPath: originalItemPath,
            originalParent: originalParentPath,
            originalUpdate: originalUpdatedAt,
            originalVisibility: originalVisibility,
            rollbackCoverPath: true,
          );
          if (rollback.isFailure) return rollback;
          await _journal?.remove(operationId);
          return Result.failure(updateCoverResult.errorOrNull!);
        }
      }

      journalEntry = journalEntry.copyWith(stage: OperationStage.committed);
      await _journal?.write(journalEntry);
      await _journal?.remove(operationId);
      return Result.success(null);
    } catch (e, st) {
      return Result.failure(
        AppError.unknown('Move failed: $e', original: e, stackTrace: st),
      );
    }
  }

  static _Visibility _visibilityOf(MediaItem item) => (
    hidden: item.isHidden,
    hiddenBy: item.hiddenByCatalog,
    archived: item.isArchived,
    archivedBy: item.archivedByCatalog,
  );

  /// 物理ファイルとDBレコードのロールバック
  Future<Result<void, AppError>> _rollback({
    required String oldPath,
    required String newPath,
    required bool movePhysical,
    MediaItem? item,
    void Function(MediaItem current)? revertItem,
    String? originalPath,
    String? originalParent,
    DateTime? originalUpdate,
    _Visibility? originalVisibility,
    bool rollbackCoverPath = false,
  }) async {
    // 先にインメモリ状態を戻し、補償処理自体が失敗しても誤状態を残さない。
    if (item != null) {
      item.path = originalPath!;
      item.parentPath = originalParent;
      item.updatedAt = originalUpdate!;
      if (originalVisibility != null) {
        item
          ..isHidden = originalVisibility.hidden
          ..hiddenByCatalog = originalVisibility.hiddenBy
          ..isArchived = originalVisibility.archived
          ..archivedByCatalog = originalVisibility.archivedBy;
      }
    }

    if (movePhysical) {
      final fileRollback = await _fileService.moveEntity(newPath, oldPath);
      if (fileRollback.isFailure) {
        return Result.failure(
          AppError.file(
            'Move failed and physical rollback also failed',
            context: 'MoveMediaItemUseCase._rollback',
          ).withAdditionalData({'oldPath': oldPath, 'newPath': newPath}),
        );
      }
    }

    if (item != null) {
      final repo = await _mediaRepositoryFuture;
      final dbRollback = await repo.updateItem(item.id, revertItem!);
      if (dbRollback.isFailure) {
        return Result.failure(
          AppError.database(
            'Move failed and database rollback also failed',
            context: 'MoveMediaItemUseCase._rollback',
          ).withAdditionalData({'itemId': item.id, 'path': originalPath}),
        );
      }
      if (rollbackCoverPath && originalPath != null) {
        final coverRollback = await repo.updateCoverImagePath(
          newPath,
          originalPath,
        );
        if (coverRollback.isFailure) {
          return Result.failure(
            AppError.database(
              'Move failed and cover image rollback also failed',
              context: 'MoveMediaItemUseCase._rollback',
            ).withAdditionalData({'oldPath': originalPath, 'newPath': newPath}),
          );
        }
      }
    }
    return Result.success(null);
  }
}
