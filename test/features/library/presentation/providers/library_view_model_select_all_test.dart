import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/features/library/application/use_cases/get_media_stream_use_case.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';
import 'package:private_shelf/features/library/presentation/providers/library_selection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_model.dart';
import 'package:private_shelf/features/library/presentation/providers/media_filter_provider.dart';
import 'package:private_shelf/features/settings/presentation/providers/app_mode_provider.dart';

class _Repository extends Mock implements MediaRepository {}

class _Filter extends MediaFilterNotifier {
  @override
  MediaFilter build(AppMode mode) =>
      const MediaFilter(rootOnly: true, sourceType: MediaSourceType.localCopy);
}

void main() {
  setUpAll(() => registerFallbackValue(const MediaFilter()));

  late List<int> requestedLimits;

  ProviderContainer createContainer(
    List<MediaItem> items, {
    Future<void> Function(MediaFilter filter, int offset)? beforePage,
  }) {
    final repository = _Repository();
    requestedLimits = [];
    when(() => repository.watchLibraryChanges(filter: any(named: 'filter')))
        .thenAnswer((_) => const Stream.empty());
    when(
      () => repository.getPage(
        filter: any(named: 'filter'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((invocation) async {
      final filter = invocation.namedArguments[#filter] as MediaFilter;
      final offset = invocation.namedArguments[#offset] as int;
      final limit = invocation.namedArguments[#limit] as int;
      await beforePage?.call(filter, offset);
      requestedLimits.add(limit);
      return Result.success(items.skip(offset).take(limit).toList());
    });
    final container = ProviderContainer(
      overrides: [
        appDocumentsPathSyncProvider.overrideWith((ref) => '/tmp'),
        mediaFilterNotifierProvider(AppMode.internal).overrideWith(_Filter.new),
        getMediaStreamUseCaseProvider.overrideWith(
          (ref) => GetMediaStreamUseCase(Future.value(repository)),
        ),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(libraryViewModelProvider, (_, _) {});
    addTearDown(subscription.close);
    return container;
  }

  List<MediaItem> createItems(int count) => List.generate(
    count,
    (index) => MediaItem()
      ..id = index + 1
      ..path = 'library/item_$index.jpg',
  );

  test('全選択は未読込のページも含め、条件に合うすべての項目を選ぶ', () async {
    final items = createItems(2500);
    final container = createContainer(items);
    expect(
      await container.read(libraryViewModelProvider.future),
      hasLength(80),
    );
    final notifier = container.read(libraryViewModelProvider.notifier);
    expect(notifier.areAllVisibleItemsSelected, isFalse);

    await notifier.selectAllMatchingItems();

    final selection = container.read(librarySelectionNotifierProvider);
    expect(selection.isSelectionMode, isTrue);
    expect(selection.selectedIds, items.map((item) => item.id).toSet());
    expect(container.read(libraryViewModelProvider).value, hasLength(2500));
    // 80件の初期ページの後は、1000件ずつ読み込む。
    expect(requestedLimits, [80, 1000, 1000, 1000]);
    expect(notifier.areAllVisibleItemsSelected, isTrue);
  });

  test('読み込み済みの分だけを選んだ状態は全選択とみなさない', () async {
    final container = createContainer(createItems(450));
    final loaded = await container.read(libraryViewModelProvider.future);
    final notifier = container.read(libraryViewModelProvider.notifier);

    container
        .read(librarySelectionNotifierProvider.notifier)
        .selectAll(loaded.map((item) => item.id));
    expect(notifier.areAllVisibleItemsSelected, isFalse);

    await notifier.selectAllMatchingItems();
    expect(container.read(librarySelectionNotifierProvider).selectedCount, 450);
    expect(notifier.areAllVisibleItemsSelected, isTrue);
  });

  test('1ページに収まる一覧は追加読み込みせずに全選択する', () async {
    final container = createContainer(createItems(30));
    await container.read(libraryViewModelProvider.future);

    await container
        .read(libraryViewModelProvider.notifier)
        .selectAllMatchingItems();

    expect(container.read(librarySelectionNotifierProvider).selectedCount, 30);
    expect(requestedLimits, [80]);
  });

  test('読み込み中に条件が変わったら何も選ばない', () async {
    final gate = Completer<void>();
    final container = createContainer(
      createItems(450),
      beforePage: (filter, offset) async {
        if (offset > 0) await gate.future;
      },
    );
    await container.read(libraryViewModelProvider.future);

    final selecting = container
        .read(libraryViewModelProvider.notifier)
        .selectAllMatchingItems();
    await Future<void>.delayed(Duration.zero);
    container
        .read(mediaFilterNotifierProvider(AppMode.internal).notifier)
        .updateSearchQuery('item');
    gate.complete();
    await selecting.timeout(const Duration(seconds: 2));

    expect(
      container.read(librarySelectionNotifierProvider).selectedIds,
      isEmpty,
    );
  });
}
