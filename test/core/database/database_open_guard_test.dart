import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/database/database_open_guard.dart';
import 'package:private_shelf/core/database/database_snapshot_service.dart';

void main() {
  late Directory directory;

  DatabaseOpenGuard guard() => DatabaseOpenGuard(
    databaseDirectory: directory,
    now: () => DateTime.utc(2026, 12, 24, 3),
  );

  File database() => File(p.join(directory.path, 'default.isar'));

  Directory snapshotDirectory() =>
      Directory(p.join(directory.path, DatabaseSnapshotService.directoryName));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('db_open_guard_');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('allows a first open and clears the record afterwards', () async {
    await guard().beforeOpen();
    expect(
      await File(p.join(directory.path, DatabaseOpenGuard.attemptsFileName))
          .exists(),
      isTrue,
    );

    await guard().afterOpen();
    await guard().beforeOpen();
    await guard().beforeOpen();
  });

  test('stops opening after two interrupted opens until retry', () async {
    await guard().beforeOpen();
    await guard().beforeOpen();

    await expectLater(
      guard().beforeOpen(),
      throwsA(
        isA<DatabaseUnreadableException>().having(
          (e) => e.reason,
          'reason',
          DatabaseUnreadableReason.openInterrupted,
        ),
      ),
    );

    await guard().allowRetry();
    await guard().beforeOpen();
    await expectLater(
      guard().beforeOpen(),
      throwsA(isA<DatabaseUnreadableException>()),
    );
  });

  test('does not open a truncated database when a snapshot exists', () async {
    await database().writeAsBytes(List.filled(100, 1));
    final snapshot = File(
      p.join(snapshotDirectory().path, 'snapshot-20261223T030000Z.isar'),
    );
    await snapshot.create(recursive: true);

    await expectLater(
      guard().beforeOpen(),
      throwsA(
        isA<DatabaseUnreadableException>().having(
          (e) => e.reason,
          'reason',
          DatabaseUnreadableReason.truncated,
        ),
      ),
    );
    expect(await database().length(), 100);
  });

  test('keeps a truncated database aside when no snapshot exists', () async {
    await database().writeAsBytes(List.filled(100, 1));

    await guard().beforeOpen();

    expect(await database().exists(), isFalse);
    final kept = File(
      p.join(
        snapshotDirectory().path,
        DatabaseSnapshotService.damagedDirectoryName,
        '20261224T030000Z',
        'default.isar',
      ),
    );
    expect(await kept.length(), 100);
  });

  test('leaves a database of normal size alone', () async {
    await database().writeAsBytes(
      List.filled(DatabaseOpenGuard.minimumDatabaseBytes, 0),
    );

    await guard().beforeOpen();

    expect(await database().exists(), isTrue);
  });
}
