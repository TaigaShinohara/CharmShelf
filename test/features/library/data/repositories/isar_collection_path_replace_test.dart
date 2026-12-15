import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

/// path の索引は unique + replace なので、同じパスの棚は2件にならず、後から
/// put した棚が既存の棚を削除して置き換える。新しい棚の保存でこれが起きないこと。
void main() {
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;

  const path = 'library/trip';

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('collection_path_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'collection_path_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  MediaCollection newShelf({String at = path}) => MediaCollection()
    ..path = at
    ..title = 'trip';

  Future<List<MediaCollection>> shelves() =>
      isar.mediaCollections.where().findAll();

  test('DB は同じパスの棚を2件にせず、後から put した棚で置き換える', () async {
    final first = newShelf()..alias = '旅行';
    await isar.writeTxn(() => isar.mediaCollections.put(first));
    final second = newShelf();
    await isar.writeTxn(() => isar.mediaCollections.put(second));

    final saved = await shelves();
    expect(saved.map((shelf) => shelf.id), [second.id]);
    expect(second.id, isNot(first.id));
    expect(saved.single.alias, isNull);
  });

  test('同じパスへ新しい棚を保存しても、既存の棚と中身を消さない', () async {
    final tag = Tag()..name = 'keep';
    final child = MediaItem()
      ..path = '$path/a.jpg'
      ..parentPath = path
      ..type = MediaType.file
      ..sourceType = MediaSourceType.localCopy;
    final existing = newShelf()
      ..uid = 'existing'
      ..alias = '旅行の写真'
      ..notes = '残すメモ'
      ..isFavorite = true
      ..isPinned = true
      ..tier = 4;
    await isar.writeTxn(() async {
      await isar.tags.put(tag);
      await isar.mediaItems.put(child);
      await isar.mediaCollections.put(existing);
      await existing.tags.update(link: [tag]);
      await existing.items.update(link: [child]);
    });

    final result = await repository.saveCollection(
      newShelf()..isCatalog = true,
    );

    expect(result.isFailure, isTrue);
    final kept = (await shelves()).single;
    expect(kept.id, existing.id);
    expect(kept.uid, 'existing');
    expect(kept.isCatalog, isFalse);
    expect(kept.alias, '旅行の写真');
    expect(kept.notes, '残すメモ');
    expect(kept.isFavorite, isTrue);
    expect(kept.isPinned, isTrue);
    expect(kept.tier, 4);
    await kept.tags.load();
    expect(kept.tags.map((tag) => tag.name), ['keep']);
    await kept.items.load();
    expect(kept.items.map((item) => item.id), [child.id]);
    expect(await isar.storageRefs.count(), 0);
  });

  test('消えた棚を読み込み済みのまま保存しても、同じパスの今の棚を消さない', () async {
    final stale = newShelf()..uid = 'stale';
    final current = newShelf()
      ..uid = 'current'
      ..notes = '今のメモ';
    await isar.writeTxn(() async {
      await isar.mediaCollections.put(stale);
      await isar.mediaCollections.delete(stale.id);
      await isar.mediaCollections.put(current);
    });

    final result = await repository.saveCollection(stale);

    expect(result.isFailure, isTrue);
    final kept = (await shelves()).single;
    expect(kept.id, current.id);
    expect(kept.notes, '今のメモ');
  });

  test('同じパスへ新しい棚を同時に保存すると、片方だけが成功する', () async {
    final results = await Future.wait([
      repository.saveCollection(newShelf()),
      repository.saveCollection(newShelf()),
    ]);

    expect(results.where((result) => result.isSuccess), hasLength(1));
    expect(await shelves(), hasLength(1));
  });

  test('空いているパスへの新規保存と、保存済みの棚の更新はできる', () async {
    final other = newShelf(at: 'library/other');
    expect((await repository.saveCollection(other)).isSuccess, isTrue);
    final shelf = newShelf();
    expect((await repository.saveCollection(shelf)).isSuccess, isTrue);

    shelf.alias = '更新後';
    expect((await repository.saveCollection(shelf)).isSuccess, isTrue);

    final saved = await shelves();
    expect(saved.map((shelf) => shelf.id), [other.id, shelf.id]);
    expect(saved.last.alias, '更新後');
  });
}
