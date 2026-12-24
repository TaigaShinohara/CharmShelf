import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/database/database_snapshot_service.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';

MediaItem _item(String uid) => MediaItem()
  ..uid = uid
  ..path = 'library/$uid.jpg'
  ..sourceType = MediaSourceType.localCopy
  ..type = MediaType.file;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late DateTime now;
  Isar? isar;

  DatabaseSnapshotService service({int keep = 2}) => DatabaseSnapshotService(
    databaseDirectory: directory,
    schemas: isarSchemas,
    keep: keep,
    now: () => now,
    readCheck: (opened) async {
      await opened.mediaItems.where().findAll();
    },
  );

  Future<Isar> open() async {
    final opened = await Isar.open(
      isarSchemas,
      directory: directory.path,
      inspector: false,
    );
    isar = opened;
    return opened;
  }

  Future<void> close() async {
    await isar?.close();
    isar = null;
  }

  Future<void> addItem(String uid) async {
    final opened = isar!;
    await opened.writeTxn(() => opened.mediaItems.put(_item(uid)));
  }

  Future<List<String>> uids() async {
    final items = await isar!.mediaItems.where().findAll();
    return items.map((item) => item.uid!).toList()..sort();
  }

  setUp(() async {
    DatabaseSnapshotService.resetForTest();
    directory = await Directory.systemTemp.createTemp('db_snapshot_');
    now = DateTime.utc(2026, 12, 24, 3);
    await open();
  });

  tearDown(() async {
    await close();
    DatabaseSnapshotService.resetForTest();
    await directory.delete(recursive: true);
  });

  test(
    'takes a snapshot once per interval and keeps only the newest',
    () async {
      final snapshots = service();
      await addItem('a');

      expect(await snapshots.takeIfDue(isar!), isTrue);
      now = now.add(const Duration(hours: 1));
      expect(await snapshots.takeIfDue(isar!), isFalse);

      now = now.add(const Duration(hours: 24));
      expect(await snapshots.takeIfDue(isar!), isTrue);
      now = now.add(const Duration(hours: 24));
      expect(await snapshots.takeIfDue(isar!), isTrue);

      final files = await snapshots.snapshots();
      expect(files.map((f) => p.basename(f.path)), [
        'snapshot-20261226T040000Z.isar',
        'snapshot-20261225T040000Z.isar',
      ]);
    },
  );

  test('removes partial copies left by an interrupted snapshot', () async {
    final snapshots = service();
    final partial = File(
      p.join(
        snapshots.snapshotDirectory.path,
        '.partial-20261201T000000Z.isar',
      ),
    );
    await partial.create(recursive: true);
    await partial.writeAsString('half written');

    expect(await snapshots.takeIfDue(isar!), isTrue);

    expect(await partial.exists(), isFalse);
    expect(await snapshots.snapshots(), hasLength(1));
  });

  test('takes no snapshot after erase has started', () async {
    final snapshots = service();
    await DatabaseSnapshotService.suspendForErase();

    expect(await snapshots.takeIfDue(isar!), isFalse);
    expect(await snapshots.snapshots(), isEmpty);
  });

  test(
    'restores the latest snapshot and keeps the unreadable database',
    () async {
      final snapshots = service();
      await addItem('a');
      expect(await snapshots.takeIfDue(isar!), isTrue);
      await addItem('b');
      await close();

      final database = snapshots.databaseFile;
      final damagedBytes = await database.readAsBytes();
      await database.writeAsBytes(List.filled(4096, 7));
      now = now.add(const Duration(hours: 2));

      final restoredAt = await snapshots.restoreLatest();

      expect(restoredAt, DateTime.utc(2026, 12, 24, 3));
      await open();
      expect(await uids(), ['a']);
      final kept = File(
        p.join(
          snapshots.snapshotDirectory.path,
          DatabaseSnapshotService.damagedDirectoryName,
          '20261224T050000Z',
          p.basename(database.path),
        ),
      );
      expect(await kept.exists(), isTrue);
      expect(await kept.length(), isNot(damagedBytes.length));
      expect(await snapshots.snapshots(), hasLength(1));
    },
  );

  test('skips a snapshot that cannot be opened', () async {
    final snapshots = service();
    await addItem('a');
    expect(await snapshots.takeIfDue(isar!), isTrue);
    await close();
    final broken = File(
      p.join(
        snapshots.snapshotDirectory.path,
        'snapshot-20261224T040000Z.isar',
      ),
    );
    await broken.writeAsBytes(List.filled(4096, 7));

    final restoredAt = await snapshots.restoreLatest();

    expect(restoredAt, DateTime.utc(2026, 12, 24, 3));
    await open();
    expect(await uids(), ['a']);
  });

  test('changes nothing when no snapshot can be opened', () async {
    final snapshots = service();
    await addItem('a');
    await close();
    final before = await snapshots.databaseFile.readAsBytes();
    final broken = File(
      p.join(
        snapshots.snapshotDirectory.path,
        'snapshot-20261224T040000Z.isar',
      ),
    );
    await broken.create(recursive: true);
    await broken.writeAsBytes(List.filled(4096, 7));

    expect(await snapshots.restoreLatest(), isNull);

    expect(await snapshots.databaseFile.readAsBytes(), before);
    expect(
      await Directory(
        p.join(
          snapshots.snapshotDirectory.path,
          DatabaseSnapshotService.damagedDirectoryName,
        ),
      ).exists(),
      isFalse,
    );
  });

  test('skips a large snapshot whose header is damaged', () async {
    final snapshots = service();
    await addItem('a');
    expect(await snapshots.takeIfDue(isar!), isTrue);
    await close();
    final broken = File(
      p.join(
        snapshots.snapshotDirectory.path,
        'snapshot-20261224T040000Z.isar',
      ),
    );
    final bytes = await snapshots.databaseFile.readAsBytes();
    bytes.fillRange(0, 3 * 4096, 7);
    await broken.writeAsBytes(bytes);

    expect(await snapshots.restoreLatest(), DateTime.utc(2026, 12, 24, 3));
    await open();
    expect(await uids(), ['a']);
  });

  test('skips the snapshot whose check stopped the app last time', () async {
    final snapshots = service();
    await addItem('a');
    expect(await snapshots.takeIfDue(isar!), isTrue);
    now = now.add(const Duration(days: 1));
    await addItem('b');
    expect(await snapshots.takeIfDue(isar!), isTrue);
    await close();
    await File(p.join(snapshots.snapshotDirectory.path, '.checking'))
        .writeAsString('snapshot-20261225T030000Z.isar');

    expect(await snapshots.restoreLatest(), DateTime.utc(2026, 12, 24, 3));
    await open();
    expect(await uids(), ['a']);
  });
}
