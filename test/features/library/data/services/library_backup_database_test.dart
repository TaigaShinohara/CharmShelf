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
}
