import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/application/use_cases/duplicate_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/data/services/operation_recovery_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/legacy_import_labels.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';

class _Files extends Mock implements FileService {}

class _Journal extends Mock implements OperationJournalService {}

class _Entry extends Fake implements OperationJournalEntry {}

/// ごみ箱の記録は元のパスのまま残る。同じ名前でフォルダを作り直したとき、
/// パスで読む操作がごみ箱の記録を取り違えず、使用中の項目だけに効くことを
/// 確かめる。
void main() {
  setUpAll(() => registerFallbackValue(_Entry()));
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;
  late _Journal journal;
  var serial = 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trashed_path_reuse_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'trashed_path_reuse_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    journal = _Journal();
    when(() => journal.write(any())).thenAnswer((_) async {});
    when(() => journal.remove(any())).thenAnswer((_) async {});
    when(() => files.copyEntity(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.deleteFile(any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.managedEntityExists(any()))
        .thenAnswer((_) async => Result.success(false));
    when(() => files.listTrashStagingEntries())
        .thenAnswer((_) async => Result.success(const <TrashStagingEntry>[]));
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  MediaItem item(
    String path, {
    MediaType type = MediaType.folder,
    String? trashRootPath,
  }) {
    final parent = p.dirname(path);
    final isRoot = trashRootPath == path;
    return MediaItem()
      ..uid = 'item-${serial++}'
      ..path = path
      ..parentPath = parent == 'library' ? null : parent
      ..type = type
      ..isTrashed = trashRootPath != null
      ..isTrashRoot = isRoot
      ..trashRootPath = trashRootPath
      ..trashPath = isRoot ? '.trash/op-$serial/${p.basename(path)}' : null;
  }

  MediaCollection catalog(
    String path, {
    String? trashRootPath,
    CollectionType type = CollectionType.folder,
    String? title,
  }) => MediaCollection()
    ..uid = 'catalog-${serial++}'
    ..path = path
    ..title = title ?? p.basename(path)
    ..type = type
    ..isCatalog = true
    ..isTrashed = trashRootPath != null
    ..trashRootPath = trashRootPath;

  Future<void> putAll(
    List<MediaItem> items, [
    List<MediaCollection> catalogs = const [],
  ]) => isar.writeTxn(() async {
    await isar.mediaItems.putAll(items);
    await isar.mediaCollections.putAll(catalogs);
  });

  /// ごみ箱に入れた [path] のフォルダ（中に old.jpg とサブカタログ）と、
  /// 同じ名前で作り直したフォルダ（中に new.jpg）。ごみ箱の記録を先に作るので、
  /// パスの索引ではごみ箱の記録が先に見つかる。
  Future<
    ({
      MediaItem trashedFolder,
      MediaItem trashedFile,
      MediaCollection trashedCatalog,
      MediaCollection trashedSubCatalog,
      MediaItem folder,
      MediaItem file,
    })
  >
  recreated([String path = 'library/A']) async {
    final trashedFolder = item(path, trashRootPath: path);
    final trashedFile = item(
      '$path/old.jpg',
      type: MediaType.file,
      trashRootPath: path,
    );
    final trashedCatalog = catalog(path, trashRootPath: path, title: 'ごみ箱のカタログ')
      ..notes = '復元したいメモ'
      ..isPinned = true
      ..tier = 4;
    final trashedSubCatalog = catalog('$path/Sub', trashRootPath: path);
    await putAll(
      [trashedFolder, trashedFile],
      [trashedCatalog, trashedSubCatalog],
    );
    final folder = item(path);
    final file = item('$path/new.jpg', type: MediaType.file);
    await putAll([folder, file]);
    return (
      trashedFolder: trashedFolder,
      trashedFile: trashedFile,
      trashedCatalog: trashedCatalog,
      trashedSubCatalog: trashedSubCatalog,
      folder: folder,
      file: file,
    );
  }

  Future<void> expectCatalogKept(MediaCollection original) async {
    final current = await isar.mediaCollections.get(original.id);
    expect(current, isNotNull, reason: 'ごみ箱のカタログの記録が消えた');
    expect(current!.isTrashed, isTrue);
    expect(current.path, original.path);
    expect(current.title, original.title);
    expect(current.alias, original.alias);
    expect(current.notes, original.notes);
    expect(current.isPinned, original.isPinned);
    expect(current.isFavorite, original.isFavorite);
    expect(current.lastViewedAt, original.lastViewedAt);
  }

  group('リポジトリ', () {
    test('パスで読むと、ごみ箱の記録ではなく作り直した項目を返す', () async {
      final graph = await recreated();

      final itemResult = await repository.getByPath('library/A');
      final catalogResult = await repository.getCollectionByPath('library/A');

      expect(itemResult.dataOrNull?.id, graph.folder.id);
      expect(catalogResult.isSuccess, isTrue);
      expect(catalogResult.dataOrNull, isNull);
      // ごみ箱の記録が要る処理は、明示すれば読める。
      expect(
        (await repository.getCollectionByPath(
          'library/A',
          includeTrashed: true,
        )).dataOrNull?.id,
        graph.trashedCatalog.id,
      );
    });

    test('子孫の取得は、既定でごみ箱の記録を含めない', () async {
      final graph = await recreated();

      final items = await repository.getDescendants('library/A');
      final catalogs = await repository.getDescendantCollections('library/A');
      final allItems = await repository.getDescendants(
        'library/A',
        includeTrashed: true,
      );
      final allCatalogs = await repository.getDescendantCollections(
        'library/A',
        includeTrashed: true,
      );

      expect(items.dataOrNull!.map((i) => i.id), [graph.file.id]);
      expect(catalogs.dataOrNull, isEmpty);
      expect(
        allItems.dataOrNull!.map((i) => i.id),
        unorderedEquals([graph.file.id, graph.trashedFile.id]),
      );
      expect(allCatalogs.dataOrNull!.map((c) => c.id), [
        graph.trashedSubCatalog.id,
      ]);
    });

    test('一覧の項目に、ごみ箱のカタログの題名やピン留めを付けない', () async {
      final graph = await recreated();

      final result = await repository.getByParentPath(null);

      final listed = result.dataOrNull!.singleWhere(
        (i) => i.id == graph.folder.id,
      );
      expect(listed.collection.value, isNull);
    });

    test('最終閲覧を、ごみ箱のカタログに記録しない', () async {
      final graph = await recreated();

      final result = await repository.updateCollectionLastViewed(
        'library/A',
        itemId: graph.file.id,
        viewedAt: DateTime(2026, 12, 13),
      );

      expect(result.dataOrNull, isFalse);
      await expectCatalogKept(graph.trashedCatalog);
    });

    test('旧ラベルを取り込んでも、ごみ箱のカタログを書き換えない', () async {
      final bin = catalog(
        'library/photo.jpg',
        trashRootPath: 'library/photo.jpg',
        type: CollectionType.file,
        title: 'ごみ箱のカタログ',
      );
      await putAll(
        [
          item(
            'library/photo.jpg',
            type: MediaType.file,
            trashRootPath: 'library/photo.jpg',
          ),
        ],
        [bin],
      );
      final labeled = IsarMediaRepository(
        isar,
        legacyLabels: (_) async => const LegacyImportLabels(
          tags: ['旧タグ'],
          catalog: '旧カタログ',
          favorite: true,
        ),
      );
      final imported = item('library/photo.jpg', type: MediaType.file)
        ..originalPath = '/source/photo.jpg';

      final result = await labeled.save(imported);

      expect(result.isSuccess, isTrue);
      expect((await isar.mediaItems.get(imported.id))!.isFavorite, isTrue);
      await expectCatalogKept(bin);
      expect(await isar.mediaCollections.count(), 1);
      expect(await isar.tags.count(), 0);
    });
  });

  test('カタログ画面は、作り直したフォルダでごみ箱のカタログを出さず、変えもしない', () async {
    final graph = await recreated();
    final container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    addTearDown(container.dispose);
    final provider = collectionNotifierProvider('library/A');
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(subscription.close);

    expect(await container.read(provider.future), isNull);
    await expectLater(
      container.read(provider.notifier).togglePin(),
      throwsA(
        isA<AppError>().having(
          (error) => error.isTrashedCatalogConflict,
          'isTrashedCatalogConflict',
          isTrue,
        ),
      ),
    );

    await expectCatalogKept(graph.trashedCatalog);
  });

  test('作り直したフォルダを複製しても、ごみ箱の子孫を写さない', () async {
    final graph = await recreated();
    final duplicate = DuplicateMediaUseCase(
      Future.value(repository),
      files,
      null,
      () => 'abcd',
    );

    final result = await duplicate.invoke(graph.folder);

    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    final copyPath = result.dataOrNull!.path;
    final copied = await repository.getDescendants(
      copyPath,
      includeTrashed: true,
    );
    expect(copied.dataOrNull!.map((i) => p.basename(i.path)), ['new.jpg']);
    expect(
      (await repository.getDescendantCollections(
        copyPath,
        includeTrashed: true,
      )).dataOrNull,
      isEmpty,
    );
  });

  test('親を非表示にすると、同じパスの使用中の項目を隠し、ごみ箱の子孫もそろえる', () async {
    // 親 P には使用中のカタログがある。P と同じパスに、カタログのない
    // 前のフォルダの記録がごみ箱に残っている。
    final parent = item('library/P');
    final parentCatalog = catalog('library/P');
    final trashedParent = item('library/P', trashRootPath: 'library/P');
    final trashedChild = item(
      'library/P/old.jpg',
      type: MediaType.file,
      trashRootPath: 'library/P',
    );
    await putAll([trashedParent, trashedChild]);
    await putAll([parent], [parentCatalog]);

    final result = await ToggleHiddenUseCase(repository)
        .call(collection: parentCatalog, isHidden: true);

    expect(result.isSuccess, isTrue);
    expect((await isar.mediaItems.get(parent.id))!.isHidden, isTrue);
    // ごみ箱の子孫は、復元すれば P の中に戻るので同じ状態にそろえる。
    expect((await isar.mediaItems.get(trashedChild.id))!.isHidden, isTrue);
    expect((await isar.mediaItems.get(trashedChild.id))!.isTrashed, isTrue);
  });

  test('中断した複製を片付けても、同じパスのごみ箱の記録は消さない', () async {
    final graph = await recreated('library/A_copy_abcd');
    const entry = OperationJournalEntry(
      id: 'duplicate-1',
      kind: OperationKind.duplicate,
      stage: OperationStage.staged,
      payload: {'rootPath': 'library/A_copy_abcd'},
    );
    when(() => journal.readReport()).thenAnswer(
      (_) async => const OperationJournalReadReport(
        entries: [entry],
        quarantinedOperationIds: {},
      ),
    );

    final result = await OperationRecoveryService(
      journal,
      files,
      repository,
    ).recover();

    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    // 途中まで作った複製（使用中の記録）だけを消す。
    expect(await isar.mediaItems.get(graph.folder.id), isNull);
    expect(await isar.mediaItems.get(graph.file.id), isNull);
    expect(await isar.mediaItems.get(graph.trashedFolder.id), isNotNull);
    expect(await isar.mediaItems.get(graph.trashedFile.id), isNotNull);
    await expectCatalogKept(graph.trashedCatalog);
    expect(
      await isar.mediaCollections.get(graph.trashedSubCatalog.id),
      isNotNull,
    );
  });
}
