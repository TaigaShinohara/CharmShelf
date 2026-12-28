import 'package:collection/collection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_model.dart';

part 'collection_provider.g.dart';

@riverpod
class CollectionNotifier extends _$CollectionNotifier {
  @override
  bool updateShouldNotify(
    AsyncValue<MediaCollection?> previous,
    AsyncValue<MediaCollection?> next,
  ) {
    // Isar entities mutate in place. Preserve Riverpod 2's data/error
    // notifications when a save returns the same collection instance.
    if (previous.isLoading || next.isLoading) {
      return previous.isLoading != next.isLoading;
    }
    return true;
  }

  @override
  Future<MediaCollection?> build(String path) async {
    final repository = await ref.watch(mediaRepositoryProvider.future);
    final result = await repository.getCollectionByPath(path);
    final collection = result.dataOrNull;
    if (collection != null &&
        collection.tags.isAttached &&
        !collection.tags.isLoaded) {
      try {
        await collection.tags.load();
      } catch (_) {
        // 未アタッチまたはロード失敗時は無視
      }
    }
    return collection;
  }

  Future<MediaCollection> _ensureCollection() async {
    final current = state.value;
    if (current != null) return current;

    final repository = await ref.read(mediaRepositoryProvider.future);

    // 同じパスを持つ既存のアイテムがあれば、その非表示・アーカイブ状態を引き継ぐ
    final existingItemResult = await repository.getByPath(path);
    final existingItem = existingItemResult.dataOrNull;

    // カバー画像の探索
    String? coverPath;
    if (existingItem != null) {
      coverPath =
          existingItem.thumbnailPath ??
          (existingItem.isImage ? existingItem.path : null);
    }
    if (coverPath == null) {
      final childrenResult = await repository.getByParentPath(path);
      final children = (childrenResult.dataOrNull ?? []).toList()
        ..sort((a, b) => compareNatural(a.path, b.path));
      // 表示中のフォルダの表紙は通常モードでも見えるので、非表示の項目は選ばない。
      final includeHidden = existingItem?.isHidden ?? false;
      final firstCoverItem = children.firstWhereOrNull(
        (item) =>
            (includeHidden || !item.isHidden) &&
            (item.thumbnailPath != null || item.isImage),
      );
      if (firstCoverItem != null) {
        coverPath =
            firstCoverItem.thumbnailPath ??
            (firstCoverItem.isImage ? firstCoverItem.path : null);
      }
    }

    final newCollection = MediaCollection()
      ..title = p.basename(path)
      ..path = path
      ..type = _inferCollectionType(path)
      ..coverImagePath = coverPath
      ..isHidden = existingItem?.isHidden ?? false
      ..hiddenByCatalog = existingItem?.hiddenByCatalog
      ..isArchived = existingItem?.isArchived ?? false
      ..archivedByCatalog = existingItem?.archivedByCatalog
      ..createdAt = DateTime.now()
      ..updatedAt = DateTime.now();

    final result = await repository.saveCollection(newCollection);
    if (result.isFailure) {
      AppLogger.e(
        LogTag.provider,
        '[CollectionNotifier] Failed to create collection for path=$path: ${result.errorOrNull}',
      );
      throw result.errorOrNull!;
    }

    state = AsyncData(newCollection);
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Created new collection: path=$path',
    );
    return newCollection;
  }

  CollectionType _inferCollectionType(String rawPath) {
    final uri = Uri.tryParse(rawPath);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme != 'file') {
        return CollectionType.externalFolder;
      }
      if (p.isAbsolute(uri.toFilePath())) {
        return CollectionType.externalFolder;
      }
    } else if (p.isAbsolute(rawPath)) {
      return CollectionType.externalFolder;
    }
    final targetPath = uri != null && uri.hasScheme && uri.scheme == 'file'
        ? uri.toFilePath()
        : rawPath;
    final ext = p.extension(targetPath);
    return ext.isEmpty ? CollectionType.folder : CollectionType.file;
  }

  /// 更新処理の間だけ、この provider を破棄させない。
  ///
  /// 一括カタログ化やビューアは、この notifier を監視せずに read して await する。
  /// autoDispose の破棄は I/O の途中で走るため、そのままでは後続の ref 操作が
  /// UnmountedRefException になり、棚だけ作られて更新されないなど中途半端に終わる。
  Future<T> _keepAliveDuring<T>(Future<T> Function() operation) async {
    final link = ref.keepAlive();
    try {
      return await operation();
    } finally {
      link.close();
    }
  }

  /// 保存済みの棚を更新する。先に読んだ棚を書き戻すと、その間の別の更新が消えるので、
  /// [change] は保存の直前に読み直した棚へ反映する。
  Future<MediaCollection> _update(
    MediaRepository repository,
    MediaCollection target,
    String action,
    void Function(MediaCollection current) change,
  ) async {
    final result = await repository.updateCollection(target.id, (current) {
      change(current);
      current.updatedAt = DateTime.now();
    });
    if (result.isFailure) {
      AppLogger.e(
        LogTag.provider,
        '[CollectionNotifier] Failed to $action: path=$path, error=${result.errorOrNull}',
      );
      throw result.errorOrNull!;
    }
    final saved = result.dataOrNull!;
    state = AsyncData(saved);
    return saved;
  }

  void _invalidateLibraryLists() {
    ref.invalidate(libraryViewModelProvider);
  }

  Future<void> togglePin() => _keepAliveDuring(() => _togglePin());

  Future<void> _togglePin() async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    // 最新の状態を取得、なければ作成
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    final saved = await _update(
      repository,
      collection,
      'toggle pin',
      (current) => current.isPinned = !current.isPinned,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Toggled pin: path=$path -> isPinned=${saved.isPinned}',
    );

    // リストのソート順に影響するため、主要なライブラリビューモデルを無効化して再取得を促す
    _invalidateLibraryLists();
  }

  Future<void> updateAlias(String? alias) =>
      _keepAliveDuring(() => _updateAlias(alias));

  Future<void> _updateAlias(String? alias) async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    final sanitizedAlias = alias?.trim().isEmpty == true ? null : alias?.trim();
    await _update(
      repository,
      collection,
      'update alias',
      (current) => current.alias = sanitizedAlias,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Updated alias: path=$path, alias=$sanitizedAlias',
    );
    _invalidateLibraryLists();
  }

  Future<void> toggleFavorite() => _keepAliveDuring(() => _toggleFavorite());

  Future<void> _toggleFavorite() async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    final saved = await _update(
      repository,
      collection,
      'toggle favorite',
      (current) => current.isFavorite = !current.isFavorite,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Toggled favorite: path=$path -> isFavorite=${saved.isFavorite}',
    );

    // お気に入りフィルターやソート順に影響するため、主要なライブラリビューモデルを無効化して再取得を促す
    _invalidateLibraryLists();
  }

  Future<void> updateNotes(String? notes) =>
      _keepAliveDuring(() => _updateNotes(notes));

  Future<void> _updateNotes(String? notes) async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    final sanitizedNotes = notes?.trim().isEmpty == true ? null : notes?.trim();
    await _update(
      repository,
      collection,
      'update notes',
      (current) => current.notes = sanitizedNotes,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Updated notes: path=$path, length=${sanitizedNotes?.length ?? 0}',
    );
    _invalidateLibraryLists();
  }

  Future<void> updateSplitSpreadView(bool enabled) =>
      _keepAliveDuring(() => _updateSplitSpreadView(enabled));

  Future<void> _updateSplitSpreadView(bool enabled) async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    await _update(
      repository,
      collection,
      'update splitSpreadView',
      (current) => current.splitSpreadView = enabled,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Updated splitSpreadView: path=$path, enabled=$enabled',
    );
  }

  Future<void> updateTier(MediaTier tier) =>
      _keepAliveDuring(() => _updateTier(tier));

  Future<void> _updateTier(MediaTier tier) async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final collection =
        (await repository.getCollectionByPath(path)).dataOrNull ??
        await _ensureCollection();

    await _update(
      repository,
      collection,
      'update tier',
      (current) => current.tier = tier.value,
    );
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Updated tier: path=$path, tier=${tier.name}',
    );
    _invalidateLibraryLists();
  }

  Future<void> catalogify() => _keepAliveDuring(() => _catalogify());

  Future<void> _catalogify() async {
    // 監視せずに呼ばれると state は空なので、保存済みの棚は DB から読む。
    // 作り直すと、既存の棚の別名やメモ、チャームが引き継がれない。
    final repository = await ref.read(mediaRepositoryProvider.future);
    final existing = await repository.getCollectionByPath(path);
    if (existing.isFailure) throw existing.errorOrNull!;
    final collection = existing.dataOrNull ?? await _ensureCollection();
    String? resolvedCover;
    if (collection.coverImagePath == null &&
        (collection.type == CollectionType.folder ||
            collection.type == CollectionType.externalFolder)) {
      resolvedCover = await _resolveFolderCoverPath(
        repository,
        collection.path,
        includeHidden: collection.isHidden,
      );
    }
    final saved = await _update(repository, collection, 'catalogify', (
      current,
    ) {
      current
        ..isCatalog = true
        ..coverImagePath ??= resolvedCover
        ..tier = MediaTier.none.value;
    });
    AppLogger.i(
      LogTag.provider,
      '[CollectionNotifier] Catalogified: path=$path, isCatalog=${saved.isCatalog}',
    );
    _invalidateLibraryLists();
  }

  Future<void> decatalogify() => _keepAliveDuring(() => _decatalogify());

  Future<void> _decatalogify() async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final result = await repository.getCollectionByPath(path);
    if (result.isFailure) throw result.errorOrNull!;
    final collection = result.dataOrNull;
    if (collection == null) return;

    final saved = await repository.decatalogifyCollection(collection.id);
    if (saved.isFailure) throw saved.errorOrNull!;

    state = AsyncData(saved.dataOrNull);
    _invalidateLibraryLists();
  }

  /// [includeHidden] が false なら、非表示の項目を表紙に選ばない。
  /// 表示中のフォルダの表紙は通常モードでも見えるため。
  Future<String?> _resolveFolderCoverPath(
    MediaRepository repository,
    String folderPath, {
    required bool includeHidden,
  }) async {
    final childrenResult = await repository.getByParentPath(folderPath);
    final children = (childrenResult.dataOrNull ?? const <MediaItem>[]).toList()
      ..sort((a, b) => compareNatural(a.path, b.path));
    for (final item in children) {
      if (item.type != MediaType.file || item.isMissing) continue;
      if (!includeHidden && item.isHidden) continue;
      if (item.thumbnailPath?.isNotEmpty == true) {
        return item.thumbnailPath;
      }
      if (item.isImage) return item.path;
    }
    return null;
  }

  Future<void> delete() => _keepAliveDuring(() => _delete());

  Future<void> _delete() async {
    final repository = await ref.read(mediaRepositoryProvider.future);
    final current = state.value;
    if (current != null) {
      final result = await repository.deleteCollection(current.id);
      if (result.isFailure) {
        AppLogger.e(
          LogTag.provider,
          '[CollectionNotifier] Failed to delete collection: path=$path, error=${result.errorOrNull}',
        );
        throw result.errorOrNull!;
      }
      state = const AsyncData(null);
      AppLogger.i(
        LogTag.provider,
        '[CollectionNotifier] Deleted collection: path=$path, id=${current.id}',
      );
      _invalidateLibraryLists();
    }
  }
}

/// 指定した親パスを辿り、所属するカタログ（MediaCollection）を取得するプロバイダー
@riverpod
Future<MediaCollection?> parentCatalog(
  Ref ref, {
  required String? parentPath,
}) async {
  if (parentPath == null || parentPath.trim().isEmpty) {
    return null;
  }
  final repository = await ref.watch(mediaRepositoryProvider.future);

  String? currentPath = parentPath;
  while (currentPath != null && currentPath.isNotEmpty) {
    final result = await repository.getCollectionByPath(currentPath);
    final collection = result.dataOrNull;
    if (collection != null && collection.isCatalog) {
      return collection;
    }
    final dirname = p.dirname(currentPath);
    if (dirname == currentPath || dirname == '.' || dirname.isEmpty) {
      break;
    }
    currentPath = dirname;
  }
  return null;
}
