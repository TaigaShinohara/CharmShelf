import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';

/// 一括カタログ化は provider を監視せずに呼ぶので、呼んだ時点の state は空になる。
/// それでも同じパスの未登録の棚を作り直さず、引き継ぐことを実Isarで確かめる。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('catalogify_shelf_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'catalogify_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  test('監視していないカタログ化は、既存の棚の別名・メモ・チャームを残す', () async {
    const path = 'library/a.jpg';
    final item = MediaItem()
      ..path = path
      ..parentPath = 'library'
      ..type = MediaType.file
      ..sourceType = MediaSourceType.localCopy;
    expect((await repository.save(item)).isSuccess, isTrue);
    final tag = Tag()..name = 'keep';
    final shelf = MediaCollection()
      ..path = path
      ..title = 'a.jpg'
      ..type = CollectionType.file
      ..alias = '旅行の写真'
      ..notes = '残すメモ'
      ..isFavorite = true
      ..isPinned = true
      ..lastViewedAt = DateTime(2026);
    await isar.writeTxn(() async {
      await isar.tags.put(tag);
      await isar.mediaCollections.put(shelf);
      shelf.tags.add(tag);
      await shelf.tags.save();
    });
    final container = ProviderContainer(
      overrides: [
        mediaRepositoryProvider.overrideWith((ref) async => repository),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(collectionNotifierProvider(path).notifier)
        .catalogify();

    final saved = await isar.mediaCollections.where().findAll();
    expect(saved, hasLength(1));
    final updated = saved.single;
    expect(
      updated.id,
      shelf.id,
      reason: 'path は unique + replace なので、作り直しは件数でなく id に出る',
    );
    expect(updated.isCatalog, isTrue);
    expect(updated.alias, '旅行の写真');
    expect(updated.notes, '残すメモ');
    expect(updated.isFavorite, isTrue);
    expect(updated.isPinned, isTrue);
    expect(updated.lastViewedAt, DateTime(2026));
    await updated.tags.load();
    expect(updated.tags.map((tag) => tag.name), ['keep']);
  });
}
