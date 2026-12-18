import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/features/library/application/use_cases/archive_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/bulk_update_tags_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/bulk_update_tier_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/move_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_facet_repository.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/data/repositories/tag_facet_repository_provider.dart';
import 'package:private_shelf/features/library/data/repositories/tag_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';

class _Files extends Mock implements FileService {}

typedef _Hook = Future<void> Function();

/// 読んでから書くまでの間に、別の処理の更新を差し込める実リポジトリ。
/// 各フックは1回だけ動く。
class _Repository extends IsarMediaRepository {
  _Repository(super.isar);

  _Hook? afterReadByPath;
  _Hook? afterReadDescendants;
  _Hook? beforeSaveCollection;
  _Hook? failCoverUpdateAfter;

  @override
  Future<Result<MediaCollection?, AppError>> getCollectionByPath(
    String path, {
    bool includeTrashed = false,
  }) async {
    final result = await super.getCollectionByPath(
      path,
      includeTrashed: includeTrashed,
    );
    final hook = afterReadByPath;
    afterReadByPath = null;
    await hook?.call();
    return result;
  }

  @override
  Future<Result<List<MediaCollection>, AppError>> getDescendantCollections(
    String path, {
    bool includeTrashed = false,
  }) async {
    final result = await super.getDescendantCollections(
      path,
      includeTrashed: includeTrashed,
    );
    final hook = afterReadDescendants;
    afterReadDescendants = null;
    await hook?.call();
    return result;
  }

  @override
  Future<Result<void, AppError>> saveCollection(
    MediaCollection collection,
  ) async {
    final hook = beforeSaveCollection;
    beforeSaveCollection = null;
    await hook?.call();
    return super.saveCollection(collection);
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

  _Hook? beforeDelete;

  @override
  Future<Result<void, AppError>> delete(int id) async {
    final hook = beforeDelete;
    beforeDelete = null;
    await hook?.call();
    return super.delete(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late Isar isar;
  late _Repository repository;
  late _TagRepository tagRepository;
  late ProviderContainer container;

  const path = 'library/a';

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('stale_write_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDirectory.path,
      name: 'stale_write_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = _Repository(isar);
    tagRepository = _TagRepository(isar);
    container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
        tagRepositoryProvider.overrideWith((ref) async => tagRepository),
        tagFacetRepositoryProvider.overrideWith(
          (ref) async => IsarTagFacetRepository(isar),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    if (isar.isOpen) await isar.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<MediaCollection> createCollection(
    String collectionPath, {
    CollectionType type = CollectionType.folder,
  }) async {
    final collection = MediaCollection()
      ..title = collectionPath
      ..path = collectionPath
      ..type = type
      ..isCatalog = true
      ..createdAt = DateTime(2026)
      ..updatedAt = DateTime(2026);
    expect((await repository.saveCollection(collection)).isSuccess, isTrue);
    return (await isar.mediaCollections.get(collection.id))!;
  }

  Future<Tag> createTag(String name) async {
    final tag = Tag()
      ..key = name
      ..name = name
      ..facetId = 1;
    await isar.writeTxn(() => isar.tags.put(tag));
    return tag;
  }

  Future<void> attach(int collectionId, Tag tag) => isar.writeTxn(() async {
    final current = (await isar.mediaCollections.get(collectionId))!;
    await current.tags.update(link: [tag]);
    final stored = (await isar.tags.get(tag.id))!..usageCount += 1;
    await isar.tags.put(stored);
  });

  /// 別の画面からの更新。どのテストでも、対象の操作はこの3項目を変えない。
  Future<void> updateElsewhere(int id) async {
    final current = (await isar.mediaCollections.get(id))!
      ..lastViewedItemId = 4321
      ..isHeaderExpanded = false
      ..defaultViewMode = ViewMode.grid;
    await isar.writeTxn(() => isar.mediaCollections.put(current));
  }

  Future<MediaCollection> expectKeptElsewhereUpdate(int id) async {
    final saved = (await isar.mediaCollections.get(id))!;
    expect(saved.lastViewedItemId, 4321);
    expect(saved.isHeaderExpanded, isFalse);
    expect(saved.defaultViewMode, ViewMode.grid);
    return saved;
  }

  Future<List<String>> savedTagNames(int collectionId) async {
    final saved = (await isar.mediaCollections.get(collectionId))!;
    await saved.tags.load();
    return saved.tags.map((tag) => tag.name).toList()..sort();
  }

  group('タグの一括更新', () {
    Future<Result<void, AppError>> run(List<Tag> tags, {required bool add}) =>
        container
            .read(bulkUpdateTagsUseCaseProvider)
            .invoke(
              items: const [],
              tags: tags,
              add: add,
              collectionPaths: const [path],
            );

    test('付ける間に変わった棚の内容を消さない', () async {
      final collection = await createCollection(path);
      final tag = await createTag('summer');
      repository.afterReadByPath = () => updateElsewhere(collection.id);

      expect((await run([tag], add: true)).isSuccess, isTrue);

      await expectKeptElsewhereUpdate(collection.id);
      expect(await savedTagNames(collection.id), ['summer']);
      expect((await isar.tags.get(tag.id))!.usageCount, 1);
    });

    test('外す間に変わった棚の内容を消さない', () async {
      final collection = await createCollection(path);
      final tag = await createTag('summer');
      await attach(collection.id, tag);
      repository.afterReadByPath = () => updateElsewhere(collection.id);

      expect((await run([tag], add: false)).isSuccess, isTrue);

      await expectKeptElsewhereUpdate(collection.id);
      expect(await savedTagNames(collection.id), isEmpty);
      expect((await isar.tags.get(tag.id))!.usageCount, 0);
    });

    test('古いタグを渡しても、タグの変更を戻さず使用数もずれない', () async {
      await createCollection(path);
      final stale = await createTag('before');
      final renamed = (await isar.tags.get(stale.id))!
        ..name = 'after'
        ..isHidden = true
        ..usageCount = 5;
      await isar.writeTxn(() => isar.tags.put(renamed));

      expect((await run([stale], add: true)).isSuccess, isTrue);

      final saved = (await isar.tags.get(stale.id))!;
      expect(saved.name, 'after');
      expect(saved.isHidden, isTrue);
      expect(saved.usageCount, 6);
    });

    test('削除されたタグは復活させず、ほかのタグも変えずに失敗を返す', () async {
      final collection = await createCollection(path);
      final kept = await createTag('kept');
      final deleted = await createTag('deleted');
      await isar.writeTxn(() => isar.tags.delete(deleted.id));

      expect((await run([kept, deleted], add: true)).isFailure, isTrue);

      expect(await isar.tags.get(deleted.id), isNull);
      expect(await savedTagNames(collection.id), isEmpty);
      expect((await isar.tags.get(kept.id))!.usageCount, 0);
    });
  });

  group('タグの削除', () {
    test('削除の間に変わった棚の内容を消さず、棚からは外れる', () async {
      final collection = await createCollection(path);
      final item = MediaItem()
        ..path = '$path/1.jpg'
        ..parentPath = path
        ..type = MediaType.file;
      await isar.writeTxn(() async {
        await isar.mediaItems.put(item);
        await collection.items.update(link: [item]);
      });
      final doomed = await createTag('doomed');
      final kept = await createTag('kept');
      await attach(collection.id, doomed);
      await attach(collection.id, kept);

      // 棚を書き戻す実装では保存の直前、書き戻さない実装ではタグを消す直前に入る。
      var updated = false;
      Future<void> once() async {
        if (updated) return;
        updated = true;
        await updateElsewhere(collection.id);
      }

      repository.beforeSaveCollection = once;
      tagRepository.beforeDelete = once;

      final result = await container
          .read(deleteTagUseCaseProvider)
          .invoke(doomed.id);

      expect(result.isSuccess, isTrue);
      expect(updated, isTrue);
      await expectKeptElsewhereUpdate(collection.id);
      expect(await isar.tags.get(doomed.id), isNull);
      expect(await savedTagNames(collection.id), ['kept']);
    });
  });

  group('棚の画面からの更新', () {
    Future<CollectionNotifier> notifier() async {
      final provider = collectionNotifierProvider(path);
      final subscription = container.listen(provider, (_, _) {});
      addTearDown(subscription.close);
      await container.read(provider.future);
      return container.read(provider.notifier);
    }

    final cases =
        <
          String,
          (
            Future<void> Function(CollectionNotifier),
            void Function(MediaCollection),
          )
        >{
          'ピン留め': ((n) => n.togglePin(), (c) => expect(c.isPinned, isTrue)),
          'お気に入り': (
            (n) => n.toggleFavorite(),
            (c) => expect(c.isFavorite, isTrue),
          ),
          '別名': ((n) => n.updateAlias('別名'), (c) => expect(c.alias, '別名')),
          'メモ': ((n) => n.updateNotes('メモ'), (c) => expect(c.notes, 'メモ')),
          '見開き分割': (
            (n) => n.updateSplitSpreadView(true),
            (c) => expect(c.splitSpreadView, isTrue),
          ),
          'ティア': (
            (n) => n.updateTier(MediaTier.s),
            (c) => expect(c.tier, MediaTier.s.value),
          ),
          'カタログ化': ((n) => n.catalogify(), (c) => expect(c.isCatalog, isTrue)),
        };

    for (final entry in cases.entries) {
      final (act, verifySaved) = entry.value;
      test('${entry.key}は、読んでから保存するまでの別の更新を消さない', () async {
        final collection = await createCollection(path);
        final subject = await notifier();
        repository.afterReadByPath = () => updateElsewhere(collection.id);

        await act(subject);

        verifySaved(await expectKeptElsewhereUpdate(collection.id));
      });
    }

    test('読んだ後に削除された棚は、復活させず失敗する', () async {
      final collection = await createCollection(path);
      final subject = await notifier();
      repository.afterReadByPath = () => isar.writeTxn(
        () async => isar.mediaCollections.delete(collection.id),
      );

      await expectLater(subject.togglePin(), throwsA(isA<AppError>()));

      expect(await isar.mediaCollections.count(), 0);
    });
  });

  group('一括ティア', () {
    test('読んでから保存するまでの別の更新を消さない', () async {
      final collection = await createCollection(path);
      final item = MediaItem()
        ..path = path
        ..type = MediaType.folder;
      await isar.writeTxn(() => isar.mediaItems.put(item));
      repository.afterReadByPath = () => updateElsewhere(collection.id);

      final result = await container
          .read(bulkUpdateTierUseCaseProvider)
          .invoke(items: [item], tier: MediaTier.a);

      expect(result.isSuccess, isTrue);
      final saved = await expectKeptElsewhereUpdate(collection.id);
      expect(saved.tier, MediaTier.a.value);
    });
  });

  group('非表示とアーカイブ', () {
    test('画面が持つ古い棚で非表示にしても、別の更新を消さない', () async {
      final stale = await createCollection(path);
      await updateElsewhere(stale.id);

      final result = await ToggleHiddenUseCase(repository)
          .call(collection: stale, isHidden: true);

      expect(result.isSuccess, isTrue);
      expect((await expectKeptElsewhereUpdate(stale.id)).isHidden, isTrue);
    });

    test('画面が持つ古い棚でアーカイブしても、別の更新を消さない', () async {
      final stale = await createCollection(path);
      await updateElsewhere(stale.id);

      final result = await ArchiveMediaItemUseCase(repository)
          .call(collection: stale, isArchived: true);

      expect(result.isSuccess, isTrue);
      expect((await expectKeptElsewhereUpdate(stale.id)).isArchived, isTrue);
    });

    test('削除済みの棚は、非表示の操作で復活させず失敗を返す', () async {
      final stale = await createCollection(path);
      await isar.writeTxn(() => isar.mediaCollections.delete(stale.id));

      final result = await ToggleHiddenUseCase(repository)
          .call(collection: stale, isHidden: true);

      expect(result.isFailure, isTrue);
      expect(await isar.mediaCollections.count(), 0);
    });

    test('削除済みの棚は、アーカイブの操作で復活させず失敗を返す', () async {
      final stale = await createCollection(path);
      await isar.writeTxn(() => isar.mediaCollections.delete(stale.id));

      final result = await ArchiveMediaItemUseCase(repository)
          .call(collection: stale, isArchived: true);

      expect(result.isFailure, isTrue);
      expect(await isar.mediaCollections.count(), 0);
    });

    test('配下の棚を非表示にする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final child = await createCollection('$path/child');
      // 配下の棚は非表示・アーカイブと同じ書き込みの中で読み直すので、直前の
      // 別の更新もそのまま残る。
      await updateElsewhere(child.id);

      await ToggleHiddenUseCase(repository)
          .call(collection: parent, isHidden: true);

      expect((await expectKeptElsewhereUpdate(child.id)).isHidden, isTrue);
    });

    test('配下の棚をアーカイブする間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      final child = await createCollection('$path/child');
      // 配下の棚は非表示・アーカイブと同じ書き込みの中で読み直すので、直前の
      // 別の更新もそのまま残る。
      await updateElsewhere(child.id);

      await ArchiveMediaItemUseCase(repository)
          .call(collection: parent, isArchived: true);

      expect((await expectKeptElsewhereUpdate(child.id)).isArchived, isTrue);
    });

    test('親の表紙を外す間の別の更新を消さない', () async {
      final parent = await createCollection(path);
      parent.coverImagePath = '$path/1.jpg';
      await isar.writeTxn(() => isar.mediaCollections.put(parent));
      final item = MediaItem()
        ..path = '$path/1.jpg'
        ..parentPath = path
        ..type = MediaType.file;
      await isar.writeTxn(() => isar.mediaItems.put(item));
      repository.afterReadByPath = () => updateElsewhere(parent.id);

      final result = await ToggleHiddenUseCase(repository)
          .call(item: item, isHidden: true);

      expect(result.isSuccess, isTrue);
      final saved = await expectKeptElsewhereUpdate(parent.id);
      expect(saved.coverImagePath, isNull);
    });
  });

  group('移動', () {
    late MoveMediaItemUseCase move;
    late MediaItem item;
    late MediaCollection collection;

    const from = 'library/V/p.jpg';

    setUp(() async {
      final files = _Files();
      when(() => files.moveEntity(any(), any()))
          .thenAnswer((_) async => Result.success(null));
      move = MoveMediaItemUseCase(Future.value(repository), files);
      item = MediaItem()
        ..path = from
        ..parentPath = 'library/V'
        ..sourceType = MediaSourceType.localCopy
        ..type = MediaType.file;
      await isar.writeTxn(() => isar.mediaItems.put(item));
      collection = await createCollection(from, type: CollectionType.file);
    });

    test('カタログのパスを変える間の別の更新を消さない', () async {
      repository.afterReadByPath = () => updateElsewhere(collection.id);

      final result = await move.invoke(item, 'library/W');

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      final saved = await expectKeptElsewhereUpdate(collection.id);
      expect(saved.path, 'library/W/p.jpg');
    });

    test('失敗時の巻き戻しでも、途中の別の更新を消さない', () async {
      repository.failCoverUpdateAfter = () => updateElsewhere(collection.id);

      final result = await move.invoke(item, 'library/W');

      expect(result.isFailure, isTrue);
      final saved = await expectKeptElsewhereUpdate(collection.id);
      expect(saved.path, from);
      expect(saved.updatedAt, DateTime(2026));
    });
  });
}
