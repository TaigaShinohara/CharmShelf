import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

void main() {
  late Directory tempDirectory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('tag_update_repo_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDirectory.path,
      name: 'tag_update_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<MediaCollection> createCollection(String path) async {
    final collection = MediaCollection()
      ..title = path
      ..path = path
      ..type = CollectionType.folder
      ..createdAt = DateTime(2026)
      ..updatedAt = DateTime(2026);
    expect((await repository.saveCollection(collection)).isSuccess, isTrue);
    return collection;
  }

  Future<Tag> createTag(String name) async {
    final tag = Tag()
      ..key = name
      ..name = name;
    await isar.writeTxn(() => isar.tags.put(tag));
    return tag;
  }

  /// 呼び出し側が古いオブジェクトを持っている間の、別の画面からの更新。
  Future<void> updateElsewhere(int collectionId) async {
    final current = (await isar.mediaCollections.get(collectionId))!
      ..isPinned = true
      ..isFavorite = true
      ..notes = '別の画面で書いたメモ'
      ..isTrashed = true;
    await isar.writeTxn(() => isar.mediaCollections.put(current));
  }

  Future<void> expectKeptElsewhereUpdate(int collectionId) async {
    final saved = (await isar.mediaCollections.get(collectionId))!;
    expect(saved.isPinned, isTrue);
    expect(saved.isFavorite, isTrue);
    expect(saved.notes, '別の画面で書いたメモ');
    expect(saved.isTrashed, isTrue);
  }

  Future<List<String>> savedTagNames(int collectionId) async {
    final saved = (await isar.mediaCollections.get(collectionId))!;
    await saved.tags.load();
    return saved.tags.map((tag) => tag.name).toList()..sort();
  }

  Future<int> savedUsageCount(int tagId) async =>
      (await isar.tags.get(tagId))!.usageCount;

  test('タグの同期は、古い棚を持つ呼び出し側で別の更新を消さない', () async {
    final stale = await createCollection('library/a');
    final tag = await createTag('summer');
    await updateElsewhere(stale.id);

    final result = await repository.syncTagsOnCollection(stale, [tag]);

    expect(result.isSuccess, isTrue);
    await expectKeptElsewhereUpdate(stale.id);
    expect(await savedTagNames(stale.id), ['summer']);
    expect(stale.tags.map((t) => t.name), ['summer']);
  });

  test('タグの切り替えは、古い棚を持つ呼び出し側で別の更新を消さない', () async {
    final stale = await createCollection('library/a');
    final tag = await createTag('summer');
    await updateElsewhere(stale.id);

    expect(
      (await repository.toggleTagOnCollection(stale, tag)).isSuccess,
      isTrue,
    );
    await expectKeptElsewhereUpdate(stale.id);
    expect(await savedTagNames(stale.id), ['summer']);
    expect(await savedUsageCount(tag.id), 1);
    expect(stale.tags.map((t) => t.name), ['summer']);

    expect(
      (await repository.toggleTagOnCollection(stale, tag)).isSuccess,
      isTrue,
    );
    expect(await savedTagNames(stale.id), isEmpty);
    expect(await savedUsageCount(tag.id), 0);
    expect(stale.tags, isEmpty);
  });

  test('古いタグを渡しても、タグの変更を戻さず使用数もずれない', () async {
    final first = await createCollection('library/a');
    final second = await createCollection('library/b');
    final created = await createTag('before');
    final staleForSync = (await isar.tags.get(created.id))!;
    final staleForToggle = (await isar.tags.get(created.id))!;

    final renamed = (await isar.tags.get(created.id))!
      ..name = 'after'
      ..isHidden = true
      ..usageCount = 5;
    await isar.writeTxn(() => isar.tags.put(renamed));

    expect(
      (await repository.syncTagsOnCollection(first, [staleForSync])).isSuccess,
      isTrue,
    );
    expect(await savedUsageCount(created.id), 6);
    expect(
      (await repository.toggleTagOnCollection(
        second,
        staleForToggle,
      )).isSuccess,
      isTrue,
    );
    expect(await savedUsageCount(created.id), 7);
    expect(
      (await repository.syncTagsOnCollection(first, [])).isSuccess,
      isTrue,
    );
    expect(await savedUsageCount(created.id), 6);

    final saved = (await isar.tags.get(created.id))!;
    expect(saved.name, 'after');
    expect(saved.isHidden, isTrue);
  });

  test('削除された棚は、タグ操作で復活させず失敗を返す', () async {
    final stale = await createCollection('library/a');
    final tag = await createTag('summer');
    await isar.writeTxn(() => isar.mediaCollections.delete(stale.id));

    final synced = await repository.syncTagsOnCollection(stale, [tag]);
    final toggled = await repository.toggleTagOnCollection(stale, tag);

    expect(synced.isFailure, isTrue);
    expect(toggled.isFailure, isTrue);
    expect(await isar.mediaCollections.count(), 0);
    expect(await savedUsageCount(tag.id), 0);
  });

  test('削除されたタグは復活させず、ほかのタグも変えずに失敗を返す', () async {
    final collection = await createCollection('library/a');
    final kept = await createTag('kept');
    final added = await createTag('added');
    final deleted = await createTag('deleted');
    expect(
      (await repository.syncTagsOnCollection(collection, [kept])).isSuccess,
      isTrue,
    );
    await isar.writeTxn(() => isar.tags.delete(deleted.id));

    final synced = await repository.syncTagsOnCollection(collection, [
      added,
      deleted,
    ]);
    final toggled = await repository.toggleTagOnCollection(collection, deleted);

    expect(synced.isFailure, isTrue);
    expect(toggled.isFailure, isTrue);
    expect(await isar.tags.get(deleted.id), isNull);
    expect(await savedTagNames(collection.id), ['kept']);
    expect(await savedUsageCount(kept.id), 1);
    expect(await savedUsageCount(added.id), 0);
  });
}
