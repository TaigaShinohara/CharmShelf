import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/data/services/library_backup_database.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('backup_database_');
    isar = await Isar.open(
      [
        MediaItemSchema,
        MediaCollectionSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
        ViewingHistorySchema,
      ],
      directory: directory.path,
      name: 'backup_${DateTime.now().microsecondsSinceEpoch}',
    );
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  test('所有リンクが欠けた旧データは同じパスのカタログにだけ結び直す', () async {
    final linked = MediaItem()
      ..uid = 'linked'
      ..path = 'library/linked.jpg'
      ..type = MediaType.file;
    final orphan = MediaItem()
      ..uid = 'orphan'
      ..path = 'library/orphan.jpg'
      ..type = MediaType.file;
    final unmatched = MediaItem()
      ..uid = 'unmatched'
      ..path = 'library/unmatched.jpg'
      ..type = MediaType.file;
    final linkedShelf = MediaCollection()
      ..uid = 'linked-shelf'
      ..path = linked.path
      ..type = CollectionType.file;
    final orphanShelf = MediaCollection()
      ..uid = 'orphan-shelf'
      ..path = orphan.path
      ..type = CollectionType.file;
    await isar.writeTxn(() async {
      await isar.mediaItems.putAll([linked, orphan, unmatched]);
      await isar.mediaCollections.putAll([linkedShelf, orphanShelf]);
      linkedShelf.items.add(linked);
      await linkedShelf.items.save();
    });

    final document = await LibraryBackupDatabase(isar).snapshot();

    final shelves = {
      for (final record in (document['collections'] as List).cast<Map<String, dynamic>>())
        record['uid']: record['itemUids'],
    };
    expect(shelves['linked-shelf'], ['linked']);
    expect(shelves['orphan-shelf'], ['orphan']);
    expect(
      shelves.values.expand((uids) => uids as List),
      isNot(contains('unmatched')),
    );
  });

  test('復元先のまとめ棚と同じパスに棚があれば、置き換えずに中断する', () async {
    final document = <String, dynamic>{
      'format': 'TagShelf library',
      'version': 1,
      'createdAt': DateTime(2026).toIso8601String(),
      'files': <Map<String, dynamic>>[],
      'items': <Map<String, dynamic>>[],
      'collections': <Map<String, dynamic>>[],
      'tags': <Map<String, dynamic>>[],
      'facets': <Map<String, dynamic>>[],
      'history': <Map<String, dynamic>>[],
    };
    const path = 'library/restored';
    final occupant = MediaCollection()
      ..uid = 'occupant'
      ..path = path
      ..title = 'occupant'
      ..alias = '残す棚'
      ..notes = '残すメモ'
      ..isCatalog = true;
    await isar.writeTxn(() => isar.mediaCollections.put(occupant));

    await expectLater(
      LibraryBackupDatabase(isar).merge(
        document,
        (path) => path,
        restoreContainers: const {path: '復元'},
      ),
      throwsStateError,
    );

    final kept = (await isar.mediaCollections.where().findAll()).single;
    expect(kept.id, occupant.id);
    expect(kept.alias, '残す棚');
    expect(kept.notes, '残すメモ');
    expect(await isar.mediaItems.count(), 0);
  });
}
