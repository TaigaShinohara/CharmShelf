// Application layer: coordinates domain contracts with repository providers.
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';

part 'toggle_hidden_use_case.g.dart';

@riverpod
Future<ToggleHiddenUseCase> toggleHiddenUseCase(Ref ref) async {
  final repo = await ref.watch(mediaRepositoryProvider.future);
  return ToggleHiddenUseCase(repo);
}

class ToggleHiddenUseCase {
  final MediaRepository _repository;

  ToggleHiddenUseCase(this._repository);

  Future<Result<void, AppError>> call({
    MediaItem? item,
    MediaCollection? collection,
    required bool isHidden,
  }) async {
    if (collection != null) {
      // 同じパスを持つMediaItem（フォルダ自身を指すアイテム）
      final itemResult = await _repository.getByPath(collection.path);
      if (itemResult.isFailure) return Result.failure(itemResult.errorOrNull!);
      final mediaItem = itemResult.dataOrNull;
      // 単体ファイルのカタログは、親フォルダの表紙になっていることがある。
      // 先に表紙を外す。外せなければ何も変えず、もう一度試せる状態に残す。
      if (mediaItem != null && isHidden) {
        final released = await _releaseParentCover(mediaItem);
        if (released.isFailure) return released;
      }

      // 棚・中のすべての棚と項目（ごみ箱の子孫も含む）・同じパスのフォルダ項目を
      // 一度に変える。途中で失敗すると棚だけが非表示になり、中身が通常の一覧に
      // 見えたまま残るので、そろえて書けなければ何も変えない。
      final source = collection.uid ?? 'local:${collection.id}';
      final updated = await _repository.updateCollectionTree(
        collection.id,
        changeCollection: (current) {
          final root = current.path == collection.path;
          if (root ||
              (isHidden
                  ? !current.isHidden
                  : current.hiddenByCatalog == source)) {
            current.isHidden = isHidden;
            current.hiddenByCatalog = root || !isHidden ? null : source;
          }
        },
        changeItem: (current) {
          final root = current.path == collection.path;
          if (root ||
              (isHidden
                  ? !current.isHidden
                  : current.hiddenByCatalog == source)) {
            current.isHidden = isHidden;
            current.hiddenByCatalog = root || !isHidden ? null : source;
          }
        },
      );
      if (updated.isFailure) return Result.failure(updated.errorOrNull!);
      collection.isHidden = isHidden;
      return Result.success(null);
    } else if (item != null) {
      // 先に表紙を外す。外せなければ非表示にせず、もう一度試せる状態に残す。
      if (isHidden) {
        final released = await _releaseParentCover(item);
        if (released.isFailure) return released;
      }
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
            current.hiddenByCatalog = null;
            current.isHidden = isHidden;
          },
          changeItem: (current) {
            current.hiddenByCatalog = null;
            current.isHidden = isHidden;
          },
        );
        if (updated.isSuccess) item.isHidden = isHidden;
        return updated;
      }

      // 画面が持つ項目は古いことがあるので、書き戻さずこの項目だけを変える。
      final saved = await _repository.updateItem(item.id, (current) {
        current.hiddenByCatalog = null;
        current.isHidden = isHidden;
      });
      if (saved.isFailure) return Result.failure(saved.errorOrNull!);
      item.isHidden = isHidden;
      return Result.success(null);
    }

    return Result.failure(
      AppError.database(
        'Item and Collection cannot both be null',
        context: 'ToggleHiddenUseCase',
      ),
    );
  }

  /// 非表示にする項目が親フォルダの表紙なら、表紙を外す。
  ///
  /// 表示中のフォルダの表紙は通常モードでも見えるため、非表示の画像を
  /// 表紙に残すと隠した内容が見えてしまう。表紙を外すと、表示中の別の画像が
  /// 表紙の候補になる。親も非表示なら、通常モードでは表紙が見えないので残す。
  Future<Result<void, AppError>> _releaseParentCover(MediaItem item) async {
    final parentPath = item.parentPath;
    if (parentPath == null || parentPath.isEmpty) {
      return Result.success(null);
    }
    final parentResult = await _repository.getCollectionByPath(parentPath);
    if (parentResult.isFailure) {
      return Result.failure(parentResult.errorOrNull!);
    }
    final parent = parentResult.dataOrNull;
    final cover = parent?.coverImagePath;
    if (parent == null ||
        parent.isHidden ||
        cover == null ||
        cover.isEmpty ||
        (cover != item.path && cover != item.thumbnailPath)) {
      return Result.success(null);
    }
    final saved = await _repository.updateCollection(parent.id, (current) {
      if (current.isHidden || current.coverImagePath != cover) return;
      current
        ..coverImagePath = null
        ..updatedAt = DateTime.now();
    });
    if (saved.isFailure) return Result.failure(saved.errorOrNull!);
    return Result.success(null);
  }
}
