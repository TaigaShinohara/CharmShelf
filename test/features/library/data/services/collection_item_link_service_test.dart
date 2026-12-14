import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

import 'package:private_shelf/features/library/data/services/collection_item_link_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late Isar isar;
  late CollectionItemLinkService links;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('item_links_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDirectory.path,
      name: 'links_${DateTime.now().microsecondsSinceEpoch}',
    );
    links = CollectionItemLinkService(isar);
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

  Future<List<String>> ownersOf(MediaItem item) async {
    final owners = await isar.mediaCollections
        .filter()
        .items((query) => query.idEqualTo(item.id))
        .findAll();
    return owners.map((owner) => owner.path).toList()..sort();
  }

  // 保存と同じ書き込みの中で、項目を所有する棚を整える。
  Future<void> saveAndLink(MediaItem item) => isar.writeTxn(() async {
    await isar.mediaItems.put(item);
    await links.linkItemInTransaction(item);
  });

  group('保存した項目を棚につなぐ', () {
    test('どの棚にも入っていなければ、自分の棚につなぐ', () async {
      final own = shelf('library/a.jpg', type: CollectionType.file);
      await isar.writeTxn(() => isar.mediaCollections.put(own));
      final item = file('library/a.jpg', parent: 'library');

      await saveAndLink(item);

      expect(await ownersOf(item), ['library/a.jpg']);
    });

    test('親フォルダの棚だけが持っていれば、自分の棚へ移す', () async {
      final folder = shelf('library/trip');
      final own = shelf('library/trip/a.jpg', type: CollectionType.file);
      final item = file('library/trip/a.jpg', parent: 'library/trip');
      await isar.writeTxn(() async {
        await isar.mediaCollections.putAll([folder, own]);
        await isar.mediaItems.put(item);
        await folder.items.update(link: [item]);
      });

      await saveAndLink(item);

      expect(await ownersOf(item), ['library/trip/a.jpg']);
    });

    test('自分で入れた別の棚は、そのまま残す', () async {
      final own = shelf('library/a.jpg', type: CollectionType.file);
      final custom = shelf('library/favorites');
      final item = file('library/a.jpg', parent: 'library');
      await isar.writeTxn(() async {
        await isar.mediaCollections.putAll([own, custom]);
        await isar.mediaItems.put(item);
        await custom.items.update(link: [item]);
      });

      await saveAndLink(item);

      expect(await ownersOf(item), ['library/favorites']);
    });
  });
}
