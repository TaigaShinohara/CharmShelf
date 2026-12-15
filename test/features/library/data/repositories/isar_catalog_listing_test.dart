import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

/// カタログ表示と既定の並び順は、カタログの項目を path の索引で引く。
/// 含まれる項目と順序、ページの切れ目を固定する。
void main() {
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('catalog_listing_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'catalog_listing_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);

    MediaItem item(
      String uid,
      String path,
      int added, {
      String? parent,
      MediaType type = MediaType.file,
      bool hidden = false,
      bool trashed = false,
    }) => MediaItem()
      ..uid = uid
      ..path = path
      ..parentPath = parent
      ..type = type
      ..isHidden = hidden
      ..isTrashed = trashed
      ..addedAt = DateTime(2026, 1, added);

    MediaCollection collection(
      String path, {
      bool catalog = true,
      bool trashed = false,
    }) => MediaCollection()
      ..uid = 'collection:$path'
      ..path = path
      ..isCatalog = catalog
      ..isTrashed = trashed;

    const folder = MediaType.folder;
    await isar.writeTxn(() async {
      await isar.mediaItems.putAll([
        item('folder-new', 'library/f1', 5, type: folder),
        item('folder-old', 'library/f0', 1, type: folder),
        item('cat-folder', 'library/cf', 4, type: folder),
        item('cat-file', 'library/cat.jpg', 2),
        item('cat-tie', 'library/aaa.jpg', 2),
        item('file-new', 'library/new.jpg', 9),
        item('trashed-catalog', 'library/t.jpg', 8),
        item('plain-collection', 'library/p.jpg', 7),
        item('variant', 'v.jpg', 6),
        item('inner-cat', 'library/a/in.jpg', 3, parent: 'library/a'),
        item('inner-file', 'library/a/x.jpg', 10, parent: 'library/a'),
        item('trashed-item', 'library/gone.jpg', 11, trashed: true),
        item('hidden-cat', 'library/h.jpg', 12, hidden: true),
      ]);
      await isar.mediaCollections.putAll([
        collection('library/cf'),
        collection('library/cat.jpg'),
        collection('library/aaa.jpg'),
        collection('library/t.jpg', trashed: true),
        collection('library/p.jpg', catalog: false),
        collection('library/v.jpg'),
        collection('library/a/in.jpg'),
        collection('library/gone.jpg'),
        collection('library/h.jpg'),
      ]);
    });
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  Future<List<String?>> all(MediaFilter filter) async {
    final result = await repository.getAll(filter: filter);
    return [for (final item in result.dataOrNull!) item.uid];
  }

  Future<List<String?>> pages(MediaFilter filter, int size) async {
    final uids = <String?>[];
    while (true) {
      final result = await repository.getPage(
        filter: filter,
        offset: uids.length,
        limit: size,
      );
      final page = result.dataOrNull!;
      uids.addAll(page.map((item) => item.uid));
      if (page.length < size) return uids;
    }
  }

  /// 全件取得・件数制限・どのページ幅でも同じ順序になることを確かめる。
  Future<void> expectOrder(MediaFilter filter, List<String> expected) async {
    expect(await all(filter), expected);
    for (var size = 1; size <= expected.length + 1; size++) {
      expect(await pages(filter, size), expected, reason: 'size=$size');
      expect(
        await all(filter.copyWith(limit: size)),
        expected.take(size),
        reason: 'limit=$size',
      );
    }
  }

  test('既定順は通常フォルダ、カタログ、通常ファイルの順', () async {
    await expectOrder(const MediaFilter(), [
      'folder-new',
      'folder-old',
      'cat-folder',
      'inner-cat',
      'cat-tie',
      'cat-file',
      'inner-file',
      'file-new',
      'trashed-catalog',
      'plain-collection',
      'variant',
    ]);
  });

  test('フォルダ内の一覧に、外のカタログは混ざらない', () async {
    await expectOrder(const MediaFilter(parentPath: 'library/a'), [
      'inner-cat',
      'inner-file',
    ]);
  });

  test('カタログ表示は使用中のカタログの項目だけを含む', () async {
    // variant はカタログ側の path にだけ library/ が付く。表示はするが、
    // path が一致しないので既定順では通常ファイルの位置になる。
    await expectOrder(const MediaFilter(onlyCatalogs: true), [
      'cat-folder',
      'inner-cat',
      'cat-tie',
      'cat-file',
      'variant',
    ]);
    await expectOrder(
      const MediaFilter(onlyCatalogs: true, sortOrder: SortOrder.nameAsc),
      ['inner-cat', 'cat-tie', 'cat-file', 'cat-folder', 'variant'],
    );
  });
}
