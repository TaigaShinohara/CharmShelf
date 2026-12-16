import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/application/use_cases/bulk_update_tags_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/delete_media_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_batch_action_controller.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_import_controller.dart';
import 'package:private_shelf/features/library/presentation/controllers/library_item_operation_controller.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/library_selection_provider.dart';

class _MockDeleteMediaUseCase extends Mock implements DeleteMediaUseCase {}

class _MockBulkUpdateTagsUseCase extends Mock
    implements BulkUpdateTagsUseCase {}

class _MockMediaRepository extends Mock implements MediaRepository {}

/// 実際のファイルI/Oと時間経過をはさむ。
///
/// ProviderScope は購読のない autoDispose provider の破棄をタイマーで予約する。
/// マイクロタスクだけで終わるモックでは、この破棄が走らず不具合が隠れる。
Future<void> _realIo() async {
  final dir = await Directory.systemTemp.createTemp('charmshelf_lifetime_');
  await dir.delete(recursive: true);
  await Future<void>.delayed(const Duration(milliseconds: 30));
}

/// 画面と同じく ProviderScope 配下の WidgetRef を用意する。
Future<WidgetRef> _pumpScope(
  WidgetTester tester, {
  List<Override> overrides = const [],
  void Function(WidgetRef ref)? watch,
}) async {
  late WidgetRef widgetRef;
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: Consumer(
        builder: (context, ref, _) {
          widgetRef = ref;
          watch?.call(ref);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return widgetRef;
}

void _noChange(MediaCollection _) {}

void main() {
  setUpAll(() {
    registerFallbackValue(_noChange);
    registerFallbackValue(MediaItem());
    registerFallbackValue(MediaCollection());
  });

  testWidgets('操作コントローラは、呼び出し元が監視していなくても処理中に破棄されない', (tester) async {
    final ref = await _pumpScope(tester);

    await tester.runAsync(() async {
      final item = ref.read(libraryItemOperationControllerProvider.notifier);
      final batch = ref.read(libraryBatchActionControllerProvider.notifier);
      final import = ref.read(libraryImportControllerProvider.notifier);

      await _realIo();

      expect(
        ref.read(libraryItemOperationControllerProvider.notifier),
        same(item),
      );
      expect(
        ref.read(libraryBatchActionControllerProvider.notifier),
        same(batch),
      );
      expect(ref.read(libraryImportControllerProvider.notifier), same(import));
    });
  });

  testWidgets('削除は実I/Oをはさんでも完了し、取り消しの確認もできる', (tester) async {
    final useCase = _MockDeleteMediaUseCase();
    var cancelChecked = false;
    Object? cancelError;
    when(
      () => useCase.invoke(
        any(),
        onProgress: any(named: 'onProgress'),
        isCancelled: any(named: 'isCancelled'),
      ),
    ).thenAnswer((invocation) async {
      await _realIo();
      final isCancelled =
          invocation.namedArguments[#isCancelled] as bool Function()?;
      try {
        expect(isCancelled?.call(), isFalse);
        cancelChecked = true;
      } catch (error) {
        cancelError = error;
      }
      return Result<void, AppError>.success(null);
    });
    final ref = await _pumpScope(
      tester,
      overrides: [deleteMediaUseCaseProvider.overrideWithValue(useCase)],
    );
    final item = MediaItem()
      ..id = 1
      ..path = 'library/a.jpg'
      ..parentPath = 'library'
      ..sourceType = MediaSourceType.localCopy;

    await tester.runAsync(
      () => ref
          .read(libraryItemOperationControllerProvider.notifier)
          .deleteItem(item),
    );

    expect(cancelError, isNull);
    expect(cancelChecked, isTrue);
  });

  testWidgets('一括タグ更新は実I/Oをはさんでも完了し、選択を解除する', (tester) async {
    final useCase = _MockBulkUpdateTagsUseCase();
    when(
      () => useCase.invoke(
        items: any(named: 'items'),
        tags: any(named: 'tags'),
        add: any(named: 'add'),
      ),
    ).thenAnswer((_) async {
      await _realIo();
      return Result<void, AppError>.success(null);
    });
    final ref = await _pumpScope(
      tester,
      overrides: [bulkUpdateTagsUseCaseProvider.overrideWithValue(useCase)],
      // 画面の選択バーと同じく、選択状態は監視されている。
      watch: (ref) => ref.watch(librarySelectionNotifierProvider),
    );
    final item = MediaItem()
      ..id = 7
      ..path = 'library/b.jpg'
      ..parentPath = 'library'
      ..sourceType = MediaSourceType.localCopy;
    ref.read(librarySelectionNotifierProvider.notifier).toggleSelection(7);
    expect(ref.read(librarySelectionNotifierProvider).selectedIds, {7});

    await tester.runAsync(
      () => ref
          .read(libraryBatchActionControllerProvider.notifier)
          .bulkUpdateTags([item], [Tag()..name = 'tag'], add: true),
    );

    expect(ref.read(librarySelectionNotifierProvider).selectedIds, isEmpty);
  });

  testWidgets('画面に出ていない項目の一括カタログ化も、処理中に破棄されず完了する', (tester) async {
    const path = 'library/off_screen';
    final repository = _MockMediaRepository();
    MediaCollection? saved;
    when(() => repository.getCollectionByPath(path)).thenAnswer((_) async {
      await _realIo();
      return Result<MediaCollection?, AppError>.success(null);
    });
    when(() => repository.getByPath(path)).thenAnswer((_) async {
      await _realIo();
      return Result<MediaItem?, AppError>.success(null);
    });
    when(() => repository.getByParentPath(path)).thenAnswer((_) async {
      await _realIo();
      return Result<List<MediaItem>, AppError>.success(const []);
    });
    when(() => repository.saveCollection(any())).thenAnswer((invocation) async {
      await _realIo();
      saved = invocation.positionalArguments.first as MediaCollection;
      return Result<void, AppError>.success(null);
    });
    when(() => repository.updateCollection(any(), any()))
        .thenAnswer((invocation) async {
          await _realIo();
          (invocation.positionalArguments[1] as void Function(MediaCollection))(
            saved!,
          );
          return Result<MediaCollection, AppError>.success(saved!);
        });
    final ref = await _pumpScope(
      tester,
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );

    // 一括カタログ化（LibraryActionHandler）と同じく、監視せずに read して await する。
    await tester.runAsync(
      () => ref.read(collectionNotifierProvider(path).notifier).catalogify(),
    );

    expect(saved?.path, path);
    expect(saved?.isCatalog, isTrue);
  });
}
