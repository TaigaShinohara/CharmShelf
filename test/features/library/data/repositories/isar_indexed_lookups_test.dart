import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

/// 索引を使う検索へ置き換えた経路を、実Isarで結果が変わらないことを確かめる。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('indexed_lookups_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'indexed_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  MediaItem file(String path, {String? parent, String? uid}) => MediaItem()
    ..uid = uid
    ..path = path
    ..parentPath = parent
    ..type = MediaType.file
    ..sourceType = MediaSourceType.localCopy;

  MediaItem folder(String path, {String? parent}) => MediaItem()
    ..path = path
    ..parentPath = parent
    ..type = MediaType.folder
    ..sourceType = MediaSourceType.localCopy;

  Future<List<StorageRef>> refsOf(String ownerUid, StorageOwnerType type) =>
      isar.storageRefs
          .filter()
          .ownerUidEqualTo(ownerUid)
          .ownerTypeEqualTo(type)
          .findAll();

  test('StorageRef は所有者ごとに1件へ更新され、削除で所有者の分だけ消える', () async {
    final moved = file('library/x.jpg', parent: 'library', uid: 'owner-x');
    final other = file('library/z.jpg', parent: 'library', uid: 'owner-z');
    expect((await repository.save(moved)).isSuccess, isTrue);
    expect((await repository.save(other)).isSuccess, isTrue);

    moved.path = 'library/y.jpg';
    expect((await repository.save(moved)).isSuccess, isTrue);

    final movedRefs = await refsOf('owner-x', StorageOwnerType.item);
    expect(movedRefs, hasLength(1));
    expect(movedRefs.single.locator, 'library/y.jpg');
    expect(movedRefs.single.isPrimary, isTrue);
    final byOwner = await repository.getStorageRefsByOwner(
      'owner-x',
      StorageOwnerType.item,
    );
    expect(byOwner.dataOrNull?.map((ref) => ref.id), [movedRefs.single.id]);
    final byUid = await repository.getStorageRefByUid(movedRefs.single.uid!);
    expect(byUid.dataOrNull?.id, movedRefs.single.id);
    expect(
      (await repository.getStorageRefByUid('missing')).dataOrNull,
      isNull,
    );

    expect((await repository.delete(moved.id)).isSuccess, isTrue);
    expect(await refsOf('owner-x', StorageOwnerType.item), isEmpty);
    expect(await refsOf('owner-z', StorageOwnerType.item), hasLength(1));

    expect((await repository.deleteAll([other.id])).isSuccess, isTrue);
    expect(await refsOf('owner-z', StorageOwnerType.item), isEmpty);
  });

  test('カタログ作成は自身と未所属の直下だけを結び、削除で参照も消す', () async {
    final root = folder('library/folder', parent: 'library');
    final first = file('library/folder/a.jpg', parent: 'library/folder');
    final second = file('library/folder/b.jpg', parent: 'library/folder');
    final elsewhere = file('library/other/c.jpg', parent: 'library/other');
    for (final item in [root, first, second, elsewhere]) {
      expect((await repository.save(item)).isSuccess, isTrue);
    }

    final collection = MediaCollection()
      ..path = 'library/folder'
      ..title = 'folder'
      ..type = CollectionType.folder;
    expect((await repository.saveCollection(collection)).isSuccess, isTrue);

    final stored = await isar.mediaCollections.get(collection.id);
    await stored!.items.load();
    expect(stored.items.map((item) => item.path).toSet(), {
      'library/folder',
      'library/folder/a.jpg',
      'library/folder/b.jpg',
    });

    // 子を後から保存しても、索引で親カタログを見つけて結ぶ。
    final late = file('library/folder/d.jpg', parent: 'library/folder');
    expect((await repository.save(late)).isSuccess, isTrue);
    await stored.items.load();
    expect(stored.items.map((item) => item.path), contains(late.path));

    final uid = stored.uid!;
    expect(await refsOf(uid, StorageOwnerType.collection), hasLength(1));
    expect((await repository.deleteCollection(stored.id)).isSuccess, isTrue);
    expect(await refsOf(uid, StorageOwnerType.collection), isEmpty);
  });

  test('ごみ箱グラフの取得・競合確認・復元が索引経由でも同じ結果になる', () async {
    final root = folder('library/folder', parent: 'library');
    final first = file('library/folder/a.jpg', parent: 'library/folder');
    final second = file('library/folder/b.jpg', parent: 'library/folder');
    final unrelated = file('library/keep.jpg', parent: 'library');
    for (final item in [root, first, second, unrelated]) {
      expect((await repository.save(item)).isSuccess, isTrue);
    }
    final collection = MediaCollection()
      ..path = 'library/folder'
      ..title = 'folder'
      ..type = CollectionType.folder;
    expect((await repository.saveCollection(collection)).isSuccess, isTrue);

    final trashed = await repository.moveGraphToTrash(
      [root.id, first.id, second.id],
      [collection.id],
      rootItemId: root.id,
      trashPath: '.trash/op/folder',
      trashedAt: DateTime(2026),
    );
    expect(trashed.isSuccess, isTrue);

    final items = await repository.getTrashedItems('library/folder');
    expect(items.dataOrNull?.map((item) => item.path).toSet(), {
      'library/folder',
      'library/folder/a.jpg',
      'library/folder/b.jpg',
    });
    final collections = await repository.getTrashedCollections(
      'library/folder',
    );
    expect(collections.dataOrNull?.map((c) => c.id), [collection.id]);
    expect(
      (await repository.getTrashRestoreConflicts('library/folder')).dataOrNull,
      isEmpty,
    );

    // ごみ箱にある間に同じパスへ別の有効項目ができたら、競合として拒否する。
    final blocker = file('library/folder/a.jpg', parent: 'library/folder');
    expect((await repository.save(blocker)).isSuccess, isTrue);
    expect(
      (await repository.getTrashRestoreConflicts('library/folder')).dataOrNull,
      ['library/folder/a.jpg'],
    );
    final refused = await repository.restoreGraphFromTrash('library/folder');
    expect(refused.isFailure, isTrue);
    expect((await isar.mediaItems.get(first.id))!.isTrashed, isTrue);

    expect((await repository.delete(blocker.id)).isSuccess, isTrue);
    // 別の削除操作でごみ箱にある同じパスの記録は、復元を妨げない。
    final earlierTrash = file('library/folder/b.jpg', parent: 'library/folder')
      ..isTrashed = true
      ..isTrashRoot = true
      ..trashRootPath = 'library/folder/b.jpg';
    await isar.writeTxn(() => isar.mediaItems.put(earlierTrash));
    expect(
      (await repository.restoreGraphFromTrash('library/folder')).isSuccess,
      isTrue,
    );
    expect((await isar.mediaItems.get(earlierTrash.id))!.isTrashed, isTrue);
    for (final id in [root.id, first.id, second.id]) {
      expect((await isar.mediaItems.get(id))!.isTrashed, isFalse);
    }
    expect((await isar.mediaCollections.get(collection.id))!.isTrashed, false);
    expect((await isar.mediaItems.get(unrelated.id))!.isTrashed, isFalse);
  });
}
