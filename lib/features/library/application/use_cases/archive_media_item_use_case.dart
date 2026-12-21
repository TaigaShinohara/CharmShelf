// Application layer: coordinates domain contracts with repository providers.
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';

part 'archive_media_item_use_case.g.dart';

@riverpod
Future<ArchiveMediaItemUseCase> archiveMediaItemUseCase(Ref ref) async {
  final repo = await ref.watch(mediaRepositoryProvider.future);
  return ArchiveMediaItemUseCase(repo);
}

class ArchiveMediaItemUseCase {
  final MediaRepository _repository;

  ArchiveMediaItemUseCase(this._repository);

  Future<Result<void, AppError>> call({
    MediaItem? item,
    MediaCollection? collection,
    required bool isArchived,
  }) async {
    if (collection != null) {
      // 棚・中のすべての棚と項目（ごみ箱の子孫も含む）・同じパスのフォルダ項目を
      // 一度に変える。途中で失敗すると棚だけがアーカイブされ、中身が通常の
      // 一覧に残るので、そろえて書けなければ何も変えない。
      final source = collection.uid ?? 'local:${collection.id}';
      final updated = await _repository.updateCollectionTree(
        collection.id,
        changeCollection: (current) {
          final root = current.path == collection.path;
          if (root ||
              (isArchived
                  ? !current.isArchived
                  : current.archivedByCatalog == source)) {
            current.isArchived = isArchived;
            current.archivedByCatalog = root || !isArchived ? null : source;
          }
        },
        changeItem: (current) {
          final root = current.path == collection.path;
          if (root ||
              (isArchived
                  ? !current.isArchived
                  : current.archivedByCatalog == source)) {
            current.isArchived = isArchived;
            current.archivedByCatalog = root || !isArchived ? null : source;
          }
        },
      );
      if (updated.isFailure) return Result.failure(updated.errorOrNull!);
      collection.isArchived = isArchived;
      return Result.success(null);
    } else if (item != null) {
      // アイテムが属するコレクションも同期させる
      await item.collection.load();
      final parentCollection = item.collection.value;
      if (parentCollection != null &&
          parentCollection.type == CollectionType.file) {
        // 単体ファイルのカタログだけが変わって項目が残る、といった食い違いを
        // 黙って残さない。書けなければ項目も変えずに失敗を返す。
        final updated = await _repository.updateCollectionTree(
          parentCollection.id,
          changeCollection: (current) {
            current.archivedByCatalog = null;
            current.isArchived = isArchived;
          },
          changeItem: (current) {
            current.archivedByCatalog = null;
            current.isArchived = isArchived;
          },
        );
        if (updated.isSuccess) item.isArchived = isArchived;
        return updated;
      }

      // 画面が持つ項目は古いことがあるので、書き戻さずこの項目だけを変える。
      final saved = await _repository.updateItem(item.id, (current) {
        current.archivedByCatalog = null;
        current.isArchived = isArchived;
      });
      if (saved.isFailure) return Result.failure(saved.errorOrNull!);
      item.isArchived = isArchived;
      return Result.success(null);
    }

    return Result.failure(
      AppError.database(
        'Item and Collection cannot both be null',
        context: 'ArchiveMediaItemUseCase',
      ),
    );
  }
}
