import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/features/library/application/use_cases/archive_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/move_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_facet_repository.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

class _Files extends Mock implements FileService {}

typedef _Hook = Future<void> Function();

/// 読んでから書くまでの間に、別の処理の更新を差し込める実リポジトリ。
/// 各フックは1回だけ動く。
class _Repository extends IsarMediaRepository {
  _Repository(super.isar);

  _Hook? afterReadItemByPath;
  _Hook? afterReadDescendantItems;
  _Hook? failCoverUpdateAfter;

  @override
  Future<Result<MediaItem?, AppError>> getByPath(
    String path, {
    bool includeTrashed = false,
  }) async {
    final result = await super.getByPath(path, includeTrashed: includeTrashed);
    final hook = afterReadItemByPath;
    afterReadItemByPath = null;
    await hook?.call();
    return result;
  }

  @override
  Future<Result<List<MediaItem>, AppError>> getDescendants(
    String path, {
    bool includeTrashed = false,
  }) async {
    final result = await super.getDescendants(
      path,
      includeTrashed: includeTrashed,
    );
    final hook = afterReadDescendantItems;
    afterReadDescendantItems = null;
    await hook?.call();
    return result;
  }

  @override
  Future<Result<void, AppError>> updateCoverImagePath(
    String oldPath,
    String newPath,
  ) async {
    final hook = failCoverUpdateAfter;
    if (hook == null) return super.updateCoverImagePath(oldPath, newPath);
    failCoverUpdateAfter = null;
    await hook();
    return Result.failure(AppError.database('cover failed'));
  }
}

class _TagRepository extends IsarTagRepository {
  _TagRepository(super.isar);

  _Hook? afterReadAll;
  _Hook? afterReadChildren;

  @override
  Future<Result<List<Tag>, AppError>> getAll() async {
    final result = await super.getAll();
    final hook = afterReadAll;
    afterReadAll = null;
    await hook?.call();
    return result;
  }

  @override
  Future<Result<List<Tag>, AppError>> getChildren(int parentId) async {
    final result = await super.getChildren(parentId);
    final hook = afterReadChildren;
    afterReadChildren = null;
    await hook?.call();
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late Isar isar;
  late _Repository repository;
  late _TagRepository tagRepository;

  const path = 'library/a';

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('stale_remaining_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDirectory.path,
      name: 'stale_remaining_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = _Repository(isar);
    tagRepository = _TagRepository(isar);
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<MediaCollection> createCollection(
    String collectionPath, {
    CollectionType type = CollectionType.folder,
    String? cover,
  }) async {
    final collection = MediaCollection()
      ..title = collectionPath
      ..path = collectionPath
      ..type = type
      ..coverImagePath = cover
      ..isCatalog = true
      ..createdAt = DateTime(2026)
      ..updatedAt = DateTime(2026);
    expect((await repository.saveCollection(collection)).isSuccess, isTrue);
    return (await isar.mediaCollections.get(collection.id))!;
  }

  Future<MediaItem> createItem(
    String itemPath, {
    MediaType type = MediaType.file,
  }) async {
    final separator = itemPath.lastIndexOf('/');
    final item = MediaItem()
      ..path = itemPath
      ..parentPath = itemPath.substring(0, separator)
      ..type = type
      ..addedAt = DateTime(2026)
      ..updatedAt = DateTime(2026);
    expect((await repository.save(item)).isSuccess, isTrue);
    return (await isar.mediaItems.get(item.id))!;
  }

  // 別の画面からの更新。どのテストでも、対象の操作はこれらの項目を変えない。
  // トランザクションの中から呼ぶ版と、外から呼ぶ版がある。
  Future<void> changeCollectionInTxn(int id) async {
    final current = (await isar.mediaCollections.get(id))!
      ..lastViewedItemId = 4321
      ..notes = '別の画面のメモ'
      ..defaultViewMode = ViewMode.grid;
    await isar.mediaCollections.put(current);
  }

  Future<MediaCollection> expectKeptCollection(int id) async {
    final saved = (await isar.mediaCollections.get(id))!;
    expect(saved.lastViewedItemId, 4321);
    expect(saved.notes, '別の画面のメモ');
    expect(saved.defaultViewMode, ViewMode.grid);
    return saved;
  }

  Future<void> changeItemInTxn(int id) async {
    final current = (await isar.mediaItems.get(id))!
      ..isFavorite = true
      ..thumbnailPath = 'thumbs/elsewhere.jpg';
    await isar.mediaItems.put(current);
  }

  Future<void> changeItem(int id) => isar.writeTxn(() => changeItemInTxn(id));

  Future<MediaItem> expectKeptItem(int id) async {
    final saved = (await isar.mediaItems.get(id))!;
    expect(saved.isFavorite, isTrue);
    expect(saved.thumbnailPath, 'thumbs/elsewhere.jpg');
    return saved;
  }

  /// 書き込みトランザクションを握ったまま [action] を始め、[concurrent] を書いてから
  /// 手放す。トランザクションの外で読んでから書く実装では、[action] は
  /// [concurrent] より前の内容を読み、書き戻しでそれを消す。
  Future<T> race<T>(
    Future<T> Function() action,
    Future<void> Function() concurrent,
  ) async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final blocker = isar.writeTxn(() async {
      entered.complete();
      await release.future;
      await concurrent();
    });
    await entered.future;
    final running = action();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    release.complete();
    await blocker;
    return running;
  }

  group('棚の書き戻し', () {
    Future<int> createWithoutUid() => isar.writeTxn(
      () => isar.mediaCollections.put(
        MediaCollection()
          ..title = path
          ..path = path
          ..createdAt = DateTime(2026)
          ..updatedAt = DateTime(2026),
      ),
    );

    test('パスで読むときの uid の補完は、読んだ後の更新を消さない', () async {
      final id = await createWithoutUid();

      final result = await race(
        () => repository.getCollectionByPath(path),
        () => changeCollectionInTxn(id),
      );

      expect(result.isSuccess, isTrue);
      final saved = await expectKeptCollection(id);
      expect(saved.uid, isNotEmpty);
      expect(result.dataOrNull!.uid, saved.uid);
    });

    test('パスで読むときの uid の補完は、読んだ後に削除された棚を復活させない', () async {
      final id = await createWithoutUid();

      final result = await race(
        () => repository.getCollectionByPath(path),
        () => isar.mediaCollections.delete(id),
      );

      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNull);
      expect(await isar.mediaCollections.count(), 0);
    });

    test('ごみ箱へ移す間の別の更新を消さない', () async {
      final collection = await createCollection(path);
      final item = await createItem(path, type: MediaType.folder);

      final result = await race(
        () => repository.moveGraphToTrash(
          [item.id],
          [collection.id],
          rootItemId: item.id,
          trashPath: null,
          trashedAt: DateTime(2026, 2),
        ),
        () async {
          await changeCollectionInTxn(collection.id);
          await changeItemInTxn(item.id);
        },
      );

      expect(result.isSuccess, isTrue);
      expect((await expectKeptCollection(collection.id)).isTrashed, isTrue);
      expect((await expectKeptItem(item.id)).isTrashed, isTrue);
    });

    test('ごみ箱へ移す前に削除された棚と子は、復活させない', () async {
      final root = await createItem(path, type: MediaType.folder);
      final child = await createItem('$path/1.jpg');
      final collection = await createCollection(path);

      final result = await race(
        () => repository.moveGraphToTrash(
          [root.id, child.id],
          [collection.id],
          rootItemId: root.id,
          trashPath: null,
          trashedAt: DateTime(2026, 2),
        ),
        () async {
          await isar.mediaItems.delete(child.id);
          await isar.mediaCollections.delete(collection.id);
        },
      );

      expect(result.isSuccess, isTrue);
      expect(await isar.mediaItems.get(child.id), isNull);
      expect(await isar.mediaCollections.count(), 0);
    });

    test('フォルダの移動で、中の棚と項目の別の更新を消さない', () async {
      final collection = await createCollection('library/old/child');
      final item = await createItem('library/old/1.jpg');

      final result = await race(
        () => repository.updatePathsForMovedDirectory(
          'library/old',
          'library/new',
        ),
        () async {
          await changeCollectionInTxn(collection.id);
          await changeItemInTxn(item.id);
        },
      );

      expect(result.isSuccess, isTrue);
      expect(
        (await expectKeptCollection(collection.id)).path,
        'library/new/child',
      );
      expect((await expectKeptItem(item.id)).path, 'library/new/1.jpg');
    });

    test('表紙のパスの付け替えで、別の更新を消さない', () async {
      final collection = await createCollection(path, cover: '$path/1.jpg');

      final result = await race(
        () => repository.updateCoverImagePath('$path/1.jpg', '$path/2.jpg'),
        () => changeCollectionInTxn(collection.id),
      );

      expect(result.isSuccess, isTrue);
      expect(
        (await expectKeptCollection(collection.id)).coverImagePath,
        '$path/2.jpg',
      );
    });

    test('表紙のパスの付け替えは、間に選び直された表紙を戻さない', () async {
      final collection = await createCollection(path, cover: '$path/1.jpg');

      final result = await race(
        () => repository.updateCoverImagePath('$path/1.jpg', '$path/2.jpg'),
        () async {
          final current = (await isar.mediaCollections.get(collection.id))!
            ..coverImagePath = '$path/chosen.jpg';
          await isar.mediaCollections.put(current);
        },
      );

      expect(result.isSuccess, isTrue);
      final saved = (await isar.mediaCollections.get(collection.id))!;
      expect(saved.coverImagePath, '$path/chosen.jpg');
    });

    test('ヘッダーの開閉で、別の更新を消さない', () async {
      final collection = await createCollection(path);

      final result = await race(
        () => repository.updateCollectionHeaderExpanded(collection.id, false),
        () => changeCollectionInTxn(collection.id),
      );

      expect(result.isSuccess, isTrue);
      expect(
        (await expectKeptCollection(collection.id)).isHeaderExpanded,
        isFalse,
      );
    });

    test('ヘッダーの開閉は、削除された棚を復活させない', () async {
      final collection = await createCollection(path);

      final result = await race(
        () => repository.updateCollectionHeaderExpanded(collection.id, false),
        () => isar.mediaCollections.delete(collection.id),
      );

      expect(result.isSuccess, isTrue);
      expect(await isar.mediaCollections.count(), 0);
    });
  });

  group('同じパスの棚の置き換え', () {
    Future<void> expectBothUntouched(int keptId, int movingId) async {
      final kept = (await isar.mediaCollections.get(keptId))!;
      expect(kept.path, path);
      expect(kept.alias, '残す棚');
      expect((await isar.mediaCollections.get(movingId))!.path, 'library/b');
      expect(await isar.mediaCollections.count(), 2);
    }

    Future<MediaCollection> createOccupant(String occupiedPath) async {
      final kept = await createCollection(occupiedPath);
      kept.alias = '残す棚';
      expect((await repository.saveCollection(kept)).isSuccess, isTrue);
      return kept;
    }

    test('保存済みの棚のパスを、ほかの棚のパスへ変える保存は失敗する', () async {
      final kept = await createOccupant(path);
      final moving = await createCollection('library/b');
      moving.path = path;

      final result = await repository.saveCollection(moving);

      expect(result.isFailure, isTrue);
      await expectBothUntouched(kept.id, moving.id);
    });

    test('更新でパスをほかの棚のパスへ変えると失敗する', () async {
      final kept = await createOccupant(path);
      final moving = await createCollection('library/b');

      final result = await repository.updateCollection(
        moving.id,
        (current) => current.path = path,
      );

      expect(result.isFailure, isTrue);
      await expectBothUntouched(kept.id, moving.id);
    });

    test('フォルダの移動先に別の棚があれば、項目も含めて何も書き換えない', () async {
      final kept = await createOccupant('library/new/child');
      final moving = await createCollection('library/old/child');
      final sibling = await createCollection('library/old/other');
      final item = await createItem('library/old/1.jpg');

      final result = await repository.updatePathsForMovedDirectory(
        'library/old',
        'library/new',
      );

      expect(result.isFailure, isTrue);
      expect((await isar.mediaCollections.get(kept.id))!.alias, '残す棚');
      expect(
        (await isar.mediaCollections.get(moving.id))!.path,
        'library/old/child',
      );
      expect(
        (await isar.mediaCollections.get(sibling.id))!.path,
        'library/old/other',
      );
      expect((await isar.mediaItems.get(item.id))!.path, 'library/old/1.jpg');
      expect(await isar.mediaCollections.count(), 3);
    });

    test('パスを変えない保存は、これまでどおり通る', () async {
      final kept = await createOccupant(path);
      kept.notes = 'メモ';

      expect((await repository.saveCollection(kept)).isSuccess, isTrue);
      expect(
        (await repository.updateCollection(
          kept.id,
          (current) => current.isPinned = true,
        )).isSuccess,
        isTrue,
      );
      expect(await isar.mediaCollections.count(), 1);
    });
  });

  group('項目の書き戻し', () {
    test('サムネイル位置の更新で、別の更新を消さない', () async {
      final item = await createItem('$path/1.mp4');

      final result = await race(
        () => repository.updateThumbnail(item.id, 1000),
        () => changeItemInTxn(item.id),
      );

      expect(result.isSuccess, isTrue);
      await expectKeptItem(item.id);
    });

    test('画面が持つ古い項目でアーカイブしても、別の更新を消さない', () async {
      final stale = await createItem('$path/1.jpg');
      await changeItem(stale.id);

      final result = await ArchiveMediaItemUseCase(repository)
          .call(item: stale, isArchived: true);

      expect(result.isSuccess, isTrue);
      expect((await expectKeptItem(stale.id)).isArchived, isTrue);
    });

    test('削除済みの項目は、アーカイブの操作で復活させず失敗を返す', () async {
      final stale = await createItem('$path/1.jpg');
      await isar.writeTxn(() => isar.mediaItems.delete(stale.id));

      final result = await ArchiveMediaItemUseCase(repository)
          .call(item: stale, isArchived: true);

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 0);
    });

    test('配下の項目をアーカイブする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final child = await createItem('$path/1.jpg');
      await race(
        () =>
            ArchiveMediaItemUseCase(repository)
                .call(collection: parent, isArchived: true),
        () => changeItemInTxn(child.id),
      );

      expect((await expectKeptItem(child.id)).isArchived, isTrue);
    });

    test('フォルダ自身の項目をアーカイブする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final own = await createItem(path, type: MediaType.folder);
      await race(
        () =>
            ArchiveMediaItemUseCase(repository)
                .call(collection: parent, isArchived: true),
        () => changeItemInTxn(own.id),
      );

      expect((await expectKeptItem(own.id)).isArchived, isTrue);
    });

    test('画面が持つ古い項目で非表示にしても、別の更新を消さない', () async {
      final stale = await createItem('$path/1.jpg');
      await changeItem(stale.id);

      final result = await ToggleHiddenUseCase(repository)
          .call(item: stale, isHidden: true);

      expect(result.isSuccess, isTrue);
      expect((await expectKeptItem(stale.id)).isHidden, isTrue);
    });

    test('削除済みの項目は、非表示の操作で復活させず失敗を返す', () async {
      final stale = await createItem('$path/1.jpg');
      await isar.writeTxn(() => isar.mediaItems.delete(stale.id));

      final result = await ToggleHiddenUseCase(repository)
          .call(item: stale, isHidden: true);

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 0);
    });

    test('配下の項目を非表示にする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final child = await createItem('$path/1.jpg');
      await race(
        () =>
            ToggleHiddenUseCase(repository)
                .call(collection: parent, isHidden: true),
        () => changeItemInTxn(child.id),
      );

      expect((await expectKeptItem(child.id)).isHidden, isTrue);
    });

    test('フォルダ自身の項目を非表示にする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final own = await createItem(path, type: MediaType.folder);
      await race(
        () =>
            ToggleHiddenUseCase(repository)
                .call(collection: parent, isHidden: true),
        () => changeItemInTxn(own.id),
      );

      expect((await expectKeptItem(own.id)).isHidden, isTrue);
    });
  });

  group('項目の移動', () {
    late MoveMediaItemUseCase move;
    late MediaItem item;

    const from = 'library/V/p.jpg';

    setUp(() async {
      final files = _Files();
      when(() => files.moveEntity(any(), any()))
          .thenAnswer((_) async => Result.success(null));
      move = MoveMediaItemUseCase(Future.value(repository), files);
      item = await createItem(from);
    });

    test('画面が持つ古い項目で移動しても、別の更新を消さない', () async {
      await changeItem(item.id);

      final result = await move.invoke(item, 'library/W');

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await expectKeptItem(item.id)).path, 'library/W/p.jpg');
    });

    test('失敗時の巻き戻しでも、途中の別の更新を消さない', () async {
      repository.failCoverUpdateAfter = () => changeItem(item.id);

      final result = await move.invoke(item, 'library/W');

      expect(result.isFailure, isTrue);
      final saved = await expectKeptItem(item.id);
      expect(saved.path, from);
      expect(saved.parentPath, 'library/V');
      expect(saved.updatedAt, DateTime(2026));
    });

    test('削除済みの項目は、移動で復活させず失敗を返す', () async {
      await isar.writeTxn(() => isar.mediaItems.delete(item.id));

      final result = await move.invoke(item, 'library/W');

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 0);
    });
  });

  group('タグの書き戻し', () {
    Future<int> defaultFacetId() async {
      final facets = IsarTagFacetRepository(isar);
      final facet = TagFacet()
        ..name = 'custom'
        ..createdAt = DateTime(2026);
      expect((await facets.save(facet)).isSuccess, isTrue);
      return facet.id;
    }

    Future<Tag> createTag(String name, int facetId, {Tag? parent}) async {
      final tag = Tag()
        ..key = Tag.buildKey(facetId, name)
        ..name = name
        ..facetId = facetId
        ..parentId = parent?.id
        ..ancestorIds = parent == null ? [] : [parent.id];
      await isar.writeTxn(() => isar.tags.put(tag));
      return (await isar.tags.get(tag.id))!;
    }

    Future<void> changeTag(int id) => isar.writeTxn(() async {
      final current = (await isar.tags.get(id))!
        ..usageCount = 7
        ..colorValue = 0xFF00FF00;
      await isar.tags.put(current);
    });

    Future<Tag> expectKeptTag(int id) async {
      final saved = (await isar.tags.get(id))!;
      expect(saved.usageCount, 7);
      expect(saved.colorValue, 0xFF00FF00);
      return saved;
    }

    Future<Result<void, AppError>> update(
      Tag tag, {
      required String name,
      int? parentId,
    }) => UpdateTagUseCase(
      Future.value(tagRepository),
      Future.value(IsarTagFacetRepository(isar)),
    ).invoke(tag, name: name, parentId: parentId, colorValue: tag.colorValue);

    test('画面が持つ古いタグで改名しても、別の更新を消さない', () async {
      final facetId = await defaultFacetId();
      final stale = await createTag('before', facetId);
      await changeTag(stale.id);

      expect((await update(stale, name: 'after')).isSuccess, isTrue);

      final saved = await expectKeptTag(stale.id);
      expect(saved.name, 'after');
      expect(saved.key, Tag.buildKey(facetId, 'after'));
    });

    test('削除済みのタグは、改名で復活させず失敗を返す', () async {
      final facetId = await defaultFacetId();
      final stale = await createTag('before', facetId);
      await isar.writeTxn(() => isar.tags.delete(stale.id));

      expect((await update(stale, name: 'after')).isFailure, isTrue);

      expect(await isar.tags.count(), 0);
    });

    test('親を変える間に変わった子孫タグの内容を消さない', () async {
      final facetId = await defaultFacetId();
      final newParent = await createTag('new-parent', facetId);
      final tag = await createTag('tag', facetId);
      final child = await createTag('child', facetId, parent: tag);
      tagRepository.afterReadChildren = () => changeTag(child.id);

      expect(
        (await update(tag, name: 'tag', parentId: newParent.id)).isSuccess,
        isTrue,
      );

      final saved = await expectKeptTag(child.id);
      expect(saved.ancestorIds, [tag.id, newParent.id]);
      expect((await isar.tags.get(tag.id))!.parentId, newParent.id);
    });

    test('既定値を補う間に変わったタグの内容を消さない', () async {
      final facetId = await defaultFacetId();
      final tag = await createTag('tag', facetId);
      tag.level = 0;
      await isar.writeTxn(() => isar.tags.put(tag));
      tagRepository.afterReadAll = () => changeTag(tag.id);

      final result = await EnsureTagDefaultsUseCase(
        Future.value(tagRepository),
        Future.value(IsarTagFacetRepository(isar)),
      ).invoke();

      expect(result.isSuccess, isTrue);
      expect((await expectKeptTag(tag.id)).level, 100);
    });

    test('既定値を補う間に削除されたタグは復活させない', () async {
      final facetId = await defaultFacetId();
      final tag = await createTag('tag', facetId);
      tag.level = 0;
      await isar.writeTxn(() => isar.tags.put(tag));
      tagRepository.afterReadAll = () =>
          isar.writeTxn(() async => isar.tags.delete(tag.id));

      final result = await EnsureTagDefaultsUseCase(
        Future.value(tagRepository),
        Future.value(IsarTagFacetRepository(isar)),
      ).invoke();

      expect(result.isSuccess, isTrue);
      expect(await isar.tags.count(), 0);
    });
  });
}
