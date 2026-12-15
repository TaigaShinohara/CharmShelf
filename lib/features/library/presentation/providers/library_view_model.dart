import 'dart:async';
import 'dart:ui' show Rect;

import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/application/use_cases/get_media_stream_use_case.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_batch_action_controller.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_import_controller.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_item_operation_controller.dart';
import 'package:private_shelf/features/library/presentation/models/import_catalog_options.dart';
import 'package:private_shelf/features/library/presentation/providers/library_selection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/media_filter_provider.dart';

part 'library_view_model.g.dart';

@Riverpod(keepAlive: true)
class LibraryViewModel extends _$LibraryViewModel {
  static const _initialPageSize = 80;
  static const _pageSize = 200;
  // 全選択で残りを読み込むときの1回あたりの件数。大量の項目でも一度に
  // 読み込まず、1回ごとに一覧へ反映して画面を固めない。
  static const _selectAllPageSize = 1000;
  String _appDocumentsPath = '';
  MediaFilter? _lastFilter;
  MediaFilter? _browseFilter;
  int _browseLimit = _initialPageSize;
  int _visibleLimit = _initialPageSize;
  bool _paged = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  bool _selectingAll = false;
  // フィルターが変わって build が走り直すたびに増やし、全選択の途中で
  // 条件が変わったことを検出する。
  int _buildGeneration = 0;
  StreamController<int>? _pageRequests;
  Completer<void>? _loadMoreCompletion;

  bool get isSelectionMode =>
      ref.read(librarySelectionNotifierProvider).isSelectionMode;
  Set<int> get selectedIds =>
      ref.read(librarySelectionNotifierProvider).selectedIds;
  String get appDocumentsPath => _appDocumentsPath;

  @override
  FutureOr<List<MediaItem>> build() async {
    _buildGeneration++;
    // 内部用のフィルタを監視
    final filter = ref.watch(mediaFilterNotifierProvider);
    if (_lastFilter != filter) {
      if (_lastFilter != null && (_lastFilter!.searchQuery?.isEmpty ?? true)) {
        _browseFilter = _lastFilter!.copyWith(searchTarget: null);
        _browseLimit = _visibleLimit;
      }
      _lastFilter = filter;
      // Search has its own 80-item window. Returning to the same browse view
      // restores its loaded window so a retained scroll position is still valid.
      final browseFilter = (filter.searchQuery?.isEmpty ?? true)
          ? filter.copyWith(searchTarget: null)
          : null;
      _visibleLimit = browseFilter != null && browseFilter == _browseFilter
          ? _browseLimit
          : _initialPageSize;
      _hasMore = false;
      _loadingMore = false;
    }
    _paged = filter.limit == null;
    final effectiveFilter = _paged
        ? filter.copyWith(limit: _visibleLimit)
        : filter;
    // パスの初期化
    try {
      _appDocumentsPath = ref.watch(appDocumentsPathSyncProvider);
    } catch (_) {
      final docsDir = await getPrivateStorageDirectory();
      _appDocumentsPath = docsDir.path;
    }
    if (!ref.mounted) return const [];

    // ストリームを購読して最新の状態を維持
    final useCase = ref.read(getMediaStreamUseCaseProvider);
    final requests = StreamController<int>();
    _pageRequests = requests;
    final source = _paged
        ? useCase.invokePaged(effectiveFilter, requests.stream)
        : useCase.invoke(effectiveFilter);
    final itemsStream = source.map((items) {
      _hasMore = _paged && items.length == _visibleLimit;
      return _filterInternalItems(items);
    });

    final completer = Completer<List<MediaItem>>();

    final subscription = itemsStream.listen(
      (items) {
        _loadingMore = false;
        _loadMoreCompletion?.complete();
        _loadMoreCompletion = null;
        if (!completer.isCompleted) {
          completer.complete(items);
        } else {
          state = AsyncValue.data(items);
        }
      },
      onError: (Object err, StackTrace st) {
        _loadingMore = false;
        _loadMoreCompletion?.complete();
        _loadMoreCompletion = null;
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        } else {
          state = AsyncValue.error(err, st);
        }
      },
    );

    ref.onDispose(() {
      subscription.cancel();
      _loadMoreCompletion?.complete();
      _loadMoreCompletion = null;
      requests.close();
      if (identical(_pageRequests, requests)) _pageRequests = null;
    });

    return completer.future;
  }

  Future<void> loadMore({int pageSize = _pageSize}) async {
    if (!_paged || _loadingMore || state.isLoading) return;
    if (!_hasMore || state.value == null) return;
    _loadingMore = true;
    _visibleLimit += pageSize;
    final completion = _loadMoreCompletion = Completer<void>();
    // Keep the visible page while loading; Riverpod 3 has no public constructor
    // for a loading AsyncValue that retains data. Covered by paging regressions.
    // ignore: invalid_use_of_internal_member
    state = const AsyncValue<List<MediaItem>>.loading().copyWithPrevious(state);
    _pageRequests?.add(_visibleLimit);
    await completion.future;
  }

  List<MediaItem> _filterInternalItems(List<MediaItem> items) {
    return items
        .where(
          (item) =>
              item.sourceType == MediaSourceType.localCopy &&
              !_isExternalPath(item.path),
        )
        .toList();
  }

  bool _isExternalPath(String rawPath) {
    final uri = Uri.tryParse(rawPath);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme != 'file') return true;
      final filePath = p.normalize(uri.toFilePath());
      if (_appDocumentsPath.isNotEmpty &&
          (filePath == _appDocumentsPath ||
              p.isWithin(_appDocumentsPath, filePath) ||
              filePath.startsWith(_appDocumentsPath))) {
        return false;
      }
      return p.isAbsolute(filePath);
    }
    final normalized = p.normalize(rawPath);
    if (_appDocumentsPath.isNotEmpty &&
        (normalized == _appDocumentsPath ||
            p.isWithin(_appDocumentsPath, normalized) ||
            normalized.startsWith(_appDocumentsPath))) {
      return false;
    }
    return p.isAbsolute(normalized);
  }

  // --- 選択モード関連 (LibrarySelectionNotifier に委譲) ---

  void toggleSelectionMode() {
    ref.read(librarySelectionNotifierProvider.notifier).toggleSelectionMode();
  }

  void toggleSelection(int id) {
    ref.read(librarySelectionNotifierProvider.notifier).toggleSelection(id);
  }

  void clearSelection() {
    ref.read(librarySelectionNotifierProvider.notifier).clearSelection();
  }

  /// 現在のフィルターと並び順に合う項目が、読み込み済みでかつすべて選ばれているか。
  bool get areAllVisibleItemsSelected {
    final items = state.value;
    if (items == null || items.isEmpty || _hasMore) return false;
    final currentSelected = ref
        .read(librarySelectionNotifierProvider)
        .selectedIds;
    return items.every((item) => currentSelected.contains(item.id));
  }

  /// 現在のフィルターと並び順に合うすべての項目を選ぶ。
  ///
  /// 一括操作は読み込み済みの項目から対象を引くため、未読込の項目は先に
  /// 一覧へ読み込んでから選ぶ。選ぶ途中で条件が変わった場合は何も選ばない。
  Future<void> selectAllMatchingItems() async {
    if (_selectingAll) return;
    _selectingAll = true;
    try {
      if (!await _loadAllMatchingItems()) return;
      final items = state.value;
      if (items == null || items.isEmpty) return;
      ref
          .read(librarySelectionNotifierProvider.notifier)
          .selectAll(items.map((item) => item.id));
    } finally {
      _selectingAll = false;
    }
  }

  /// 条件に合う項目を最後まで読み込む。読み切れたときだけ true を返す。
  Future<bool> _loadAllMatchingItems() async {
    final generation = _buildGeneration;
    while (ref.mounted && generation == _buildGeneration) {
      final inFlight = _loadMoreCompletion;
      if (inFlight != null) {
        await inFlight.future;
        continue;
      }
      if (state.hasError || state.isLoading || state.value == null) {
        return false;
      }
      if (!_hasMore) return true;
      final before = _visibleLimit;
      await loadMore(pageSize: _selectAllPageSize);
      if (_visibleLimit == before) return false;
    }
    return false;
  }

  /// 選択中のアイテムが全てカタログであり、タグ付け可能かどうか
  bool get canApplyBulkTags {
    final currentSelectedIds = selectedIds;
    if (currentSelectedIds.isEmpty) return false;
    final items = state.value ?? [];
    final selectedItems = items
        .where((item) => currentSelectedIds.contains(item.id))
        .toList();
    if (selectedItems.isEmpty) return false;
    return selectedItems.every(
      (item) =>
          item.collection.value != null &&
          item.collection.value!.path == item.path &&
          item.collection.value!.isCatalog,
    );
  }

  /// 選択中のアイテムが全てカタログであり、ティア設定可能かどうか
  bool get canApplyBulkTier => canApplyBulkTags;

  // --- 一括操作 (LibraryBatchActionController に委譲) ---

  Future<void> bulkUpdateTags(List<Tag> tags, {required bool add}) async {
    final items = state.value ?? [];
    await ref
        .read(libraryBatchActionControllerProvider.notifier)
        .bulkUpdateTags(items, tags, add: add);
  }

  Future<void> bulkUpdateTier(MediaTier tier) async {
    final items = state.value ?? [];
    await ref
        .read(libraryBatchActionControllerProvider.notifier)
        .bulkUpdateTier(items, tier);
  }

  Future<void> downloadItems(List<int> ids) async {
    final items = state.value ?? [];
    await ref
        .read(libraryBatchActionControllerProvider.notifier)
        .downloadItems(items, ids);
  }

  Future<void> shareItems(List<int> ids, {Rect? sharePositionOrigin}) async {
    final items = state.value ?? [];
    await ref
        .read(libraryBatchActionControllerProvider.notifier)
        .shareItems(items, ids, sharePositionOrigin: sharePositionOrigin);
  }

  Future<void> copyToClipboard(String text) async {
    await ref
        .read(libraryBatchActionControllerProvider.notifier)
        .copyToClipboard(text);
  }

  // --- インポート操作 (LibraryImportController に委譲) ---

  Future<void> importFiles({
    required Future<ImportCatalogOptions?> Function() askCatalogOptions,
  }) async {
    await ref
        .read(libraryImportControllerProvider.notifier)
        .importFiles(askCatalogOptions: askCatalogOptions);
  }

  Future<void> importFolder({
    required Future<ImportCatalogOptions?> Function() askCatalogOptions,
  }) async {
    await ref
        .read(libraryImportControllerProvider.notifier)
        .importFolder(askCatalogOptions: askCatalogOptions);
  }

  // --- アイテム・フォルダ操作 (LibraryItemOperationController に委譲) ---

  Future<void> createFolder(String name) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .createFolder(name);
  }

  Future<void> moveItem(MediaItem item, String? newParentPath) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .moveItem(item, newParentPath);
  }

  Future<void> duplicateItem(MediaItem item, {String? targetParentPath}) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .duplicateItem(item, targetParentPath: targetParentPath);
  }

  Future<void> renameItem(MediaItem item, String newName) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .renameItem(item, newName);
  }

  Future<void> bulkMoveItems(List<int> ids, String? newParentPath) async {
    final items = state.value ?? [];
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .bulkMoveItems(items, ids, newParentPath);
  }

  Future<void> bulkDuplicateItems(
    List<int> ids, {
    String? targetParentPath,
  }) async {
    final items = state.value ?? [];
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .bulkDuplicateItems(items, ids, targetParentPath: targetParentPath);
  }

  Future<void> deleteItem(MediaItem item) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .deleteItem(item);
  }

  Future<void> restoreDeletedItem(int itemId) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .restoreDeletedItem(itemId);
  }

  Future<void> updateItem(MediaItem item) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .updateItem(item);
  }

  Future<void> setAsFolderCover(MediaItem item) async {
    await ref
        .read(libraryItemOperationControllerProvider.notifier)
        .setAsFolderCover(item);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    ref.invalidateSelf();
    await future;
  }
}
