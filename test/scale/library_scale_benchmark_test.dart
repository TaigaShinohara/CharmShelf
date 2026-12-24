// 棚の件数を変えて、一覧・並べ替え・検索・絞り込みなどの時間を測る。
// 既定の1000件はCIでも動作確認として走る。件数を増やして測るときは:
//   flutter test test/scale/library_scale_benchmark_test.dart \
//     --dart-define=SCALE_SIZES=1000,10000,50000,100000
// 結果は `SCALE n=...` の行に出る。ホストでの値なので、実機の速さそのものではない。
@Tags(['scale'])
library;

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

const _sizes = String.fromEnvironment('SCALE_SIZES', defaultValue: '1000');

const _images = ['jpg', 'png', 'webp'];
const _mixed = ['jpg', 'pdf', 'mp4', 'txt', 'md', 'mp3'];

class _Seed {
  final catalogs = <String>[];
  final folders = <String>[];
  final tagIds = <int>[];
}

Future<_Seed> _seed(Isar isar, int n) async {
  final seed = _Seed();
  final base = DateTime(2024);
  final catalogCount = (n ~/ 500).clamp(1, 1 << 30);
  final folderCount = (n ~/ 1000).clamp(1, 1 << 30);
  final perCatalog = (n * 0.6 ~/ catalogCount).clamp(1, 1 << 30);
  final perFolder = (n * 0.3 ~/ folderCount).clamp(1, 1 << 30);
  final rootFiles = n - perCatalog * catalogCount - perFolder * folderCount;
  final tags = [
    for (var i = 0; i < 30; i++)
      Tag()
        ..key = 'tag-$i'
        ..name = 'タグ$i',
  ];
  var seq = 0;
  MediaItem item(String path, String? parent, {MediaType? type}) {
    final i = seq++;
    return MediaItem()
      ..uid = 'u$i'
      ..path = path
      ..parentPath = parent
      ..type = type ?? MediaType.file
      ..size = (i * 7919) % 5000000
      ..isFavorite = i % 97 == 0
      ..isHidden = i % 211 == 0
      ..isArchived = i % 307 == 0
      ..addedAt = base.add(Duration(seconds: i * 13))
      ..updatedAt = base.add(Duration(seconds: i * 17));
  }

  final items = <MediaItem>[];
  final collections = <MediaCollection>[];
  for (var c = 0; c < catalogCount; c++) {
    final path = 'library/catalog_$c';
    seed.catalogs.add(path);
    items.add(item(path, null, type: MediaType.folder));
    collections.add(
      MediaCollection()
        ..uid = 'col-$c'
        ..path = path
        ..title = 'カタログ $c moon'
        ..isCatalog = true
        ..tier = c % 6
        ..isFavorite = c % 5 == 0
        ..isPinned = c < 3
        ..lastViewedAt = c % 4 == 0 ? base.add(Duration(hours: c)) : null
        ..defaultSortOrder = SortOrder.nameAsc,
    );
    for (var k = 0; k < perCatalog; k++) {
      final ext = _images[k % _images.length];
      items.add(item('$path/${k.toString().padLeft(5, '0')}.$ext', path));
    }
  }
  for (var f = 0; f < folderCount; f++) {
    final path = 'library/folder_$f';
    seed.folders.add(path);
    items.add(item(path, null, type: MediaType.folder));
    for (var k = 0; k < perFolder; k++) {
      final ext = _mixed[k % _mixed.length];
      final name = k % 50 == 0 ? 'moon_$k' : 'doc_$k';
      items.add(item('$path/$name.$ext', path));
    }
  }
  for (var r = 0; r < rootFiles; r++) {
    final ext = _mixed[r % _mixed.length];
    items.add(item('library/root_$r.$ext', null));
  }
  await isar.writeTxn(() async {
    await isar.tags.putAll(tags);
    for (var start = 0; start < items.length; start += 5000) {
      await isar.mediaItems.putAll(
        items.sublist(start, (start + 5000).clamp(0, items.length)),
      );
    }
    await isar.mediaCollections.putAll(collections);
    for (var c = 0; c < collections.length; c++) {
      final col = collections[c];
      col.tags.addAll([tags[c % 30], tags[(c * 7 + 3) % 30]]);
      await col.tags.save();
    }
  });
  seed.tagIds.addAll(tags.map((t) => t.id));
  return seed;
}

Future<double> _time(Future<Object?> Function() op) async {
  await op(); // warm up
  final samples = <int>[];
  for (var i = 0; i < 5; i++) {
    final w = Stopwatch()..start();
    await op();
    w.stop();
    samples.add(w.elapsedMicroseconds);
  }
  samples.sort();
  return samples[2] / 1000.0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final n in _sizes.split(',').map(int.parse)) {
    test('scale $n', () async {
      final dir = await Directory.systemTemp.createTemp('scale_');
      final isar = await Isar.open(
        [
          MediaCollectionSchema,
          MediaItemSchema,
          TagSchema,
          TagFacetSchema,
          StorageRefSchema,
        ],
        directory: dir.path,
        name: 'scale_$n',
        maxSizeMiB: 4096,
      );
      try {
        final seedWatch = Stopwatch()..start();
        final seed = await _seed(isar, n);
        seedWatch.stop();
        final repo = IsarMediaRepository(isar);
        const root = MediaFilter(
          rootOnly: true,
          sourceType: MediaSourceType.localCopy,
        );
        final results = <String, double>{};
        Future<void> page(String name, MediaFilter f, {int offset = 0}) async {
          results[name] = await _time(() async {
            final r = await repo.getPage(filter: f, offset: offset, limit: 80);
            if (!r.isSuccess) throw StateError('$name failed');
            return r;
          });
        }

        for (final order in [
          SortOrder.addedDesc,
          SortOrder.nameAsc,
          SortOrder.sizeDesc,
          SortOrder.tierDesc,
          SortOrder.favoriteDesc,
          SortOrder.lastViewedDesc,
        ]) {
          await page('root.${order.name}', root.copyWith(sortOrder: order));
        }
        await page('root.addedDesc@2000', root, offset: 2000);
        final cat = seed.catalogs[seed.catalogs.length ~/ 2];
        final catFilter = MediaFilter(
          parentPath: cat,
          sourceType: MediaSourceType.localCopy,
          sortOrder: SortOrder.nameAsc,
        );
        await page('catalog.open', catFilter);
        await page(
          'catalog.sizeDesc',
          catFilter.copyWith(sortOrder: SortOrder.sizeDesc),
        );
        await page(
          'folder.open',
          MediaFilter(
            parentPath: seed.folders.first,
            sourceType: MediaSourceType.localCopy,
          ),
        );
        await page('search.files', root.copyWith(searchQuery: 'moon'));
        await page(
          'search.catalogs',
          root.copyWith(
            searchQuery: 'moon',
            searchTarget: SearchTarget.catalogsOnly,
          ),
        );
        await page('filter.tag', root.copyWith(tagIds: [seed.tagIds[3]]));
        await page('filter.tier', root.copyWith(tiers: [5]));
        await page('filter.favorite', root.copyWith(isFavorite: true));
        await page('filter.hasTags', root.copyWith(hasTags: true));
        results['folderSummary.catalog'] = await _time(
          () => repo.getFolderSummary(cat, isHidden: false),
        );
        results['hasAnyItems'] = await _time(() => repo.hasAnyItems());
        results['recentMedia'] = await _time(() => repo.getRecentMedia());
        results['pinned.first'] = await _time(
          () => repo.watchPinnedCollections().first,
        );
        results['recentCollections.first'] = await _time(
          () => repo.watchRecentlyViewedCollections().first,
        );
        results['getByPath'] = await _time(
          () => repo.getByPath('$cat/00001.png'),
        );
        // write path: one metadata update and a 100-file import into a catalog
        final target = (await repo.getByPath('$cat/00002.webp')).dataOrNull!;
        results['updateItem'] = await _time(
          () =>
              repo.updateItem(target.id, (i) => i..isFavorite = !i.isFavorite),
        );
        var batch = 0;
        results['saveAll100'] = await _time(() {
          final b = batch++;
          return repo.saveAll([
            for (var k = 0; k < 100; k++)
              MediaItem()
                ..uid = 'new-$b-$k'
                ..path = '$cat/new_${b}_$k.jpg'
                ..parentPath = cat
                ..addedAt = DateTime(2030),
          ]);
        });
        final buffer = StringBuffer(
          'SCALE n=$n seed=${seedWatch.elapsedMilliseconds}ms',
        );
        results.forEach((k, v) => buffer.write(' $k=${v.toStringAsFixed(1)}'));
        // ignore: avoid_print
        print(buffer);
      } finally {
        await isar.close(deleteFromDisk: true);
        await dir.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
