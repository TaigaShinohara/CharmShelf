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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('last_viewed_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDirectory.path,
      name: 'last_viewed_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close();
    await tempDirectory.delete(recursive: true);
  });

  MediaCollection shelf(
    String path, {
    CollectionType type = CollectionType.folder,
  }) => MediaCollection()
    ..uid = 'shelf:$path'
    ..path = path
    ..title = path.split('/').last
    ..type = type;

  MediaItem file(String path, {String? parent}) => MediaItem()
    ..uid = 'item:$path'
    ..path = path
    ..parentPath = parent;

  // 保存処理を通さず、リンクの状態をそのまま作る。
  Future<void> seed(
    Map<MediaCollection, List<MediaItem>> shelves, {
    List<MediaItem> loose = const [],
  }) => isar.writeTxn(() async {
    await isar.mediaItems.putAll([
      ...loose,
      for (final items in shelves.values) ...items,
    ]);
    for (final entry in shelves.entries) {
      await isar.mediaCollections.put(entry.key);
      entry.key.items.addAll(entry.value);
      await entry.key.items.save();
    }
  });

  Future<List<String>> ownersOf(MediaItem item) async {
    final owners = await isar.mediaCollections
        .filter()
        .items((query) => query.idEqualTo(item.id))
        .findAll();
    return owners.map((owner) => owner.path).toList()..sort();
  }

  Future<bool?> view(
    MediaCollection collection,
    int itemId, {
    bool repairLinks = true,
  }) async {
    final result = await repository.updateCollectionLastViewed(
      collection.path,
      itemId: itemId,
      viewedAt: DateTime(2026, 5, 1),
      repairLinks: repairLinks,
    );
    return result.dataOrNull;
  }

  Future<MediaCollection> stored(MediaCollection collection) async =>
      (await isar.mediaCollections.get(collection.id))!;

  test('パスが外れていても、棚にリンクされた項目は記録する', () async {
    final catalog = shelf('library/catalog');
    final member = file('library/other/a.jpg', parent: 'library/other');
    await seed({
      catalog: [member],
    });

    expect(await view(catalog, member.id), isTrue);
    expect((await stored(catalog)).lastViewedItemId, member.id);
    expect((await stored(catalog)).lastViewedAt, DateTime(2026, 5, 1));
  });

  test('ほかの棚にも入っている項目は、どちらの棚でも記録する', () async {
    final first = shelf('library/first');
    final second = shelf('library/second');
    final member = file('library/other/a.jpg', parent: 'library/other');
    await seed({
      first: [member],
      second: [member],
    });

    expect(await view(first, member.id), isTrue);
    expect(await view(second, member.id), isTrue);
    expect(await ownersOf(member), ['library/first', 'library/second']);
  });

  test('リンクが無くても、棚の直下の項目は記録する', () async {
    final catalog = shelf('library/catalog');
    final child = file('library/catalog/a.jpg', parent: 'library/catalog');
    await seed({catalog: []}, loose: [child]);

    expect(await view(catalog, child.id), isTrue);
    expect((await stored(catalog)).lastViewedItemId, child.id);
  });

  test('存在しない項目と、棚に関係のない項目は記録しない', () async {
    final catalog = shelf('library/catalog');
    final foreign = file('library/x.jpg', parent: 'library');
    await seed({catalog: []}, loose: [foreign]);

    expect(await view(catalog, foreign.id), isFalse);
    expect(await view(catalog, 999999), isFalse);
    expect((await stored(catalog)).lastViewedAt, isNull);
  });

  test('閲覧した棚の、持ち主のいない直下の項目をまとめてつなぐ', () async {
    final catalog = shelf('library/catalog');
    final viewed = file('library/catalog/a.jpg', parent: 'library/catalog');
    final sibling = file('library/catalog/b.jpg', parent: 'library/catalog');
    await seed({catalog: []}, loose: [viewed, sibling]);

    expect(await view(catalog, viewed.id), isTrue);

    expect(await ownersOf(viewed), ['library/catalog']);
    expect(await ownersOf(sibling), ['library/catalog']);
  });

  test('閲覧した棚と同じパスの項目は、親の棚から移す', () async {
    final parent = shelf('library/folder');
    final own = shelf(
      'library/folder/a.jpg',
      type: CollectionType.file,
    );
    final item = file('library/folder/a.jpg', parent: 'library/folder');
    await seed({
      parent: [item],
      own: [],
    });

    expect(await view(own, item.id), isTrue);

    expect(await ownersOf(item), ['library/folder/a.jpg']);
  });

  test('すでに別の棚に入っている直下の項目は移さない', () async {
    final catalog = shelf('library/catalog');
    final custom = shelf('library/custom');
    final viewed = file('library/catalog/a.jpg', parent: 'library/catalog');
    final kept = file('library/catalog/b.jpg', parent: 'library/catalog');
    await seed({
      catalog: [viewed],
      custom: [kept],
    });

    expect(await view(catalog, viewed.id), isTrue);

    expect(await ownersOf(kept), ['library/custom']);
  });

  test('修復を省いても、つながっている項目の閲覧位置は記録する', () async {
    final catalog = shelf('library/catalog');
    final viewed = file('library/catalog/a.jpg', parent: 'library/catalog');
    final loose = file('library/catalog/b.jpg', parent: 'library/catalog');
    await seed(
      {
        catalog: [viewed],
      },
      loose: [loose],
    );

    expect(await view(catalog, viewed.id, repairLinks: false), isTrue);

    expect((await stored(catalog)).lastViewedItemId, viewed.id);
    expect(await ownersOf(loose), isEmpty);
  });

  test('閲覧中の項目がつながっていなければ、省く指定でも修復する', () async {
    final catalog = shelf('library/catalog');
    final viewed = file('library/catalog/a.jpg', parent: 'library/catalog');
    final sibling = file('library/catalog/b.jpg', parent: 'library/catalog');
    await seed({catalog: []}, loose: [viewed, sibling]);

    expect(await view(catalog, viewed.id, repairLinks: false), isTrue);

    expect(await ownersOf(viewed), ['library/catalog']);
    expect(await ownersOf(sibling), ['library/catalog']);
  });
}
