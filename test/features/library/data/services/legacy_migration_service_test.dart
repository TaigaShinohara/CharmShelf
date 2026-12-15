import 'package:private_shelf/core/services/storage_operation_gate.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/features/library/data/services/legacy_migration_service.dart';

class MemoryLegacyStorage implements LegacyStorage {
  final files = <String, List<int>>{};
  int deleteCount = 0;
  int? failDeleteAt;
  bool failScan = false;
  bool failCopy = false;
  int copyCount = 0;
  int? failCopyAt;
  bool corruptCopy = false;
  bool leaveDeletedFile = false;
  @override
  Future<List<LegacyEntry>> scan(Uri tree) async {
    if (failScan) throw StateError('Permission lost');
    return files.entries
        .map(
          (e) => LegacyEntry(
            path: e.key,
            directory: false,
            size: e.value.length,
            hash: sha256.convert(e.value).toString(),
          ),
        )
        .toList();
  }

  @override
  Future<void> copy(Uri tree, LegacyEntry entry, File destination) async {
    if (failCopy || copyCount == failCopyAt) {
      throw StateError('Copy interrupted');
    }
    copyCount++;
    await destination.parent.create(recursive: true);
    await destination.writeAsBytes(corruptCopy ? [0] : files[entry.path]!);
  }

  @override
  Future<void> deleteFile(Uri tree, LegacyEntry entry) async {
    if (deleteCount == failDeleteAt) throw StateError('Delete interrupted');
    if (sha256.convert(files[entry.path]!).toString() != entry.hash) {
      throw StateError('Changed');
    }
    if (!leaveDeletedFile) files.remove(entry.path);
    deleteCount++;
  }
}

void main() {
  late Directory root;
  late MemoryLegacyStorage storage;
  late LegacyMigrationService service;
  var imports = 0;
  var rejectReferences = false;
  final tree = Uri.parse(
    'content://com.android.externalstorage.documents/tree/primary%3ADocuments',
  );
  Future<void> importFiles(Directory prepared) async {
    imports++;
    await for (final entry in prepared.list(recursive: true)) {
      if (entry is File &&
          !p
              .relative(entry.path, from: prepared.path)
              .startsWith('.tagshelf/')) {
        final target = File(
          p.join(root.path, p.relative(entry.path, from: prepared.path)),
        );
        await target.parent.create(recursive: true);
        await entry.copy(target.path);
      }
    }
  }

  LegacyMigrationService create() => LegacyMigrationService(
    root: root,
    storage: storage,
    restorePrepared: importFiles,
    checkReferences: (_) async {
      if (rejectReferences) {
        throw const LegacyMigrationException(LegacyIssue.linkedFolder);
      }
    },
  );
  setUp(() async {
    StorageOperationGate.recoveryRequired = false;
    root = await Directory.systemTemp.createTemp('legacy_migration_');
    storage = MemoryLegacyStorage();
    imports = 0;
    rejectReferences = false;
    service = create();
  });
  tearDown(() async {
    StorageOperationGate.recoveryRequired = false;
    await root.delete(recursive: true);
  });

  test(
    'full access emptiness check only completes a new, verified empty migration',
    () async {
      expect(await service.completeIfNoLegacyData(() async => false), isNull);
      expect(await service.load(), isNull);
      await expectLater(
        service.completeIfNoLegacyData(
          () async => throw StateError('permission lost'),
        ),
        throwsStateError,
      );
      expect(await service.load(), isNull);
      final result = await service.completeIfNoLegacyData(() async => true);
      expect(result!.phase, LegacyPhase.complete);
      expect((await create().load())!.phase, LegacyPhase.complete);
      expect(storage.deleteCount, 0);
      expect(imports, 0);
    },
  );
  test(
    'full access emptiness check cannot bypass an existing migration decision',
    () async {
      storage.files['library/photo.jpg'] = [1, 2, 3];
      await service.inspect(tree);
      var checked = false;
      final result = await service.completeIfNoLegacyData(() async {
        checked = true;
        return true;
      });
      expect(checked, isFalse);
      expect(result!.phase, LegacyPhase.choice);
      expect(storage.files, isNotEmpty);
      expect(storage.deleteCount, 0);
    },
  );

  test('absence only completes after a successful scan', () async {
    storage.failScan = true;
    await expectLater(service.inspect(tree), throwsStateError);
    expect(await service.load(), isNull);
    storage.failScan = false;
    expect((await service.inspect(tree)).phase, LegacyPhase.complete);
  });
  test('rejects unrelated providers and folders', () async {
    for (final uri in [
      Uri.parse('file:///Documents'),
      Uri.parse('content://evil/tree/primary%3ADocuments'),
      Uri.parse(
        'content://com.android.externalstorage.documents/tree/primary%3ADownload',
      ),
    ]) {
      await expectLater(
        service.inspect(uri),
        throwsA(isA<LegacyMigrationException>()),
      );
    }
    expect(storage.deleteCount, 0);
  });
  test('inspection is read only and survives restart', () async {
    storage.files['library/photo.jpg'] = [1, 2, 3];
    final before = await service.inspect(tree);
    final after = await create().load();
    expect(after!.id, before.id);
    expect(after.phase, LegacyPhase.choice);
    expect(storage.files, hasLength(1));
    expect(imports, 0);
  });
  test(
    'discard deletes only confirmed old files and preserves current app',
    () async {
      storage.files['library/photo.jpg'] = [1, 2, 3];
      final current = File(p.join(root.path, 'library/current.jpg'));
      await current.parent.create(recursive: true);
      await current.writeAsBytes([9]);
      await service.inspect(tree);
      final result = await service.execute(restore: false);
      expect(result.phase, LegacyPhase.complete);
      expect(result.restored, isFalse);
      expect(storage.files, isEmpty);
      expect(await current.readAsBytes(), [9]);
      expect(imports, 0);
    },
  );
  test(
    'a verified restore keeps the originals until deletion is confirmed',
    () async {
      storage.files['library/photo.jpg'] = [1, 2, 3];
      final current = File(p.join(root.path, 'library/photo.jpg'));
      await current.parent.create(recursive: true);
      await current.writeAsBytes([9]);
      final record = await service.inspect(tree);
      final restored = await service.execute(restore: true);
      expect(restored.phase, LegacyPhase.confirmDeletion);
      expect(restored.requiresRecovery, isTrue);
      expect(StorageOperationGate.recoveryRequired, isTrue);
      expect(storage.files, hasLength(1));
      expect(storage.deleteCount, 0);
      expect(await current.readAsBytes(), [9]);
      expect(
        await File(
          p.join(root.path, 'library/Restored-${record.id}/library/photo.jpg'),
        ).readAsBytes(),
        [1, 2, 3],
      );
      // 再起動して「引き継ぐ」をもう一度呼んでも、削除には進まない。
      await create().execute(restore: true);
      expect(storage.deleteCount, 0);
      final deleted = await create().deleteRestoredOriginals();
      expect(deleted.phase, LegacyPhase.complete);
      expect(deleted.completedOutcome, LegacyOutcome.restored);
      expect(StorageOperationGate.recoveryRequired, isFalse);
      expect(storage.files, isEmpty);
      expect(imports, 1);
    },
  );
  test(
    'copy failure retains originals and must resume the same decision',
    () async {
      storage.files['library/photo.jpg'] = [1, 2, 3];
      await service.inspect(tree);
      storage.failCopy = true;
      await expectLater(service.execute(restore: true), throwsStateError);
      expect(storage.files, hasLength(1));
      expect(imports, 0);
      await expectLater(create().execute(restore: false), throwsStateError);
      await expectLater(create().inspect(tree), throwsStateError);
      expect(storage.files, hasLength(1));
      storage.failCopy = false;
      await create().execute(restore: true);
      expect(storage.files, hasLength(1));
      await create().deleteRestoredOriginals();
      expect(storage.files, isEmpty);
    },
  );
  test('corrupt copies never authorize deleting originals', () async {
    storage.files['library/photo.jpg'] = [1, 2, 3];
    await service.inspect(tree);
    storage.corruptCopy = true;
    await expectLater(service.execute(restore: true), throwsStateError);
    expect(storage.deleteCount, 0);
  });
  test('partial discard resumes remaining files after restart', () async {
    storage.files.addAll({
      'library/one.jpg': [1],
      'library/two.jpg': [2],
    });
    await service.inspect(tree);
    storage.failDeleteAt = 1;
    await expectLater(service.execute(restore: false), throwsStateError);
    expect(storage.files.keys, ['library/two.jpg']);
    expect((await service.load())!.phase, LegacyPhase.deleting);
    storage.failDeleteAt = null;
    await create().execute(restore: false);
    expect(storage.files, isEmpty);
    expect(storage.deleteCount, 2);
  });
  test('restore resumes deletion without importing metadata again', () async {
    storage.files.addAll({
      'library/one.jpg': [1],
      'library/two.jpg': [2],
    });
    await service.inspect(tree);
    await service.execute(restore: true);
    storage.failDeleteAt = 1;
    await expectLater(service.deleteRestoredOriginals(), throwsStateError);
    expect((await service.load())!.phase, LegacyPhase.deleting);
    expect((await service.load())!.restored, isTrue);
    // 削除を始めた後は、残す判断に戻れない。
    await expectLater(create().keepOriginals(), throwsStateError);
    storage.failDeleteAt = null;
    await create().execute(restore: true);
    expect(imports, 1);
    expect(storage.files, isEmpty);
  });
  test('a changed or new source file blocks deletion', () async {
    storage.files['library/one.jpg'] = [1];
    await service.inspect(tree);
    storage.files['library/one.jpg'] = [2];
    await expectLater(
      service.execute(restore: false),
      throwsA(isA<LegacyMigrationException>()),
    );
    expect(storage.deleteCount, 0);
    await service.inspect(tree);
    storage.files['library/two.jpg'] = [3];
    await expectLater(
      service.execute(restore: false),
      throwsA(isA<LegacyMigrationException>()),
    );
    expect(storage.deleteCount, 0);
  });
  test('false deletion success is detected by relisting', () async {
    storage.files['library/one.jpg'] = [1];
    await service.inspect(tree);
    storage.leaveDeletedFile = true;
    await expectLater(service.execute(restore: false), throwsStateError);
    expect((await service.load())!.phase, LegacyPhase.deleting);
  });
  test('referenced external folders are never deleted', () async {
    storage.files['library/one.jpg'] = [1];
    await service.inspect(tree);
    rejectReferences = true;
    await expectLater(
      service.execute(restore: false),
      throwsA(isA<LegacyMigrationException>()),
    );
    expect(storage.deleteCount, 0);
  });
  test('unknown files are not silently included', () async {
    storage.files['personal.txt'] = [1];
    await expectLater(
      service.inspect(tree),
      throwsA(isA<LegacyMigrationException>()),
    );
    expect(await service.load(), isNull);
  });
  test(
    'unsupported media can be discarded but cannot be silently lost during restore',
    () async {
      storage.files['library/unknown.xyz'] = [1];
      await service.inspect(tree);
      await expectLater(
        service.execute(restore: true),
        throwsA(isA<LegacyMigrationException>()),
      );
      expect((await service.load())!.phase, LegacyPhase.choice);
      await service.execute(restore: false);
      expect(storage.files, isEmpty);
    },
  );
  test('invalid metadata keeps originals; valid backup may restore', () async {
    storage.files['.tagshelf/metadata.json'] = utf8.encode('broken');
    await service.inspect(tree);
    await expectLater(
      service.execute(restore: true),
      throwsA(isA<LegacyMigrationException>()),
    );
    expect(storage.deleteCount, 0);
  });
  test(
    'metadata path traversal is rejected before DB import or source deletion',
    () async {
      storage.files['.tagshelf/metadata.json'] = utf8.encode(
        jsonEncode({
          'version': 2,
          'tags': [],
          'collections': [],
          'mediaItems': [
            {'relativePath': '../secret.jpg'},
          ],
        }),
      );
      await service.inspect(tree);
      await expectLater(
        service.execute(restore: true),
        throwsA(isA<LegacyMigrationException>()),
      );
      expect(imports, 0);
      expect(storage.deleteCount, 0);
    },
  );
  test('DB verification failure preserves source', () async {
    storage.files['library/photo.jpg'] = [1];
    await service.inspect(tree);
    final checked = LegacyMigrationService(
      root: root,
      storage: storage,
      restorePrepared: importFiles,
      checkReferences: (_) async {},
      verifyDatabase: (_) async => throw StateError('Missing DB item'),
    );
    await expectLater(checked.execute(restore: true), throwsStateError);
    expect(storage.deleteCount, 0);
  });
  test(
    'a completed empty scan can be checked again without losing its history',
    () async {
      final first = await service.inspect(tree);
      expect(first.completedOutcome, LegacyOutcome.notFound);
      storage.files['library/later.jpg'] = [3];
      final next = await create().inspect(tree);
      expect(next.phase, LegacyPhase.choice);
      expect(next.id, isNot(first.id));
      expect(
        await File(
          p.join(root.path, '.tagshelf', 'legacy-history', '${first.id}.json'),
        ).exists(),
        isTrue,
      );
      expect(storage.files, hasLength(1));
    },
  );

  test('load is read only; cleanup is explicit and retryable', () async {
    final record = await service.inspect(tree);
    final stage = Directory(
      p.join(root.path, '.tagshelf', 'legacy-${record.id}', 'prepared'),
    );
    await stage.create(recursive: true);
    await service.load();
    expect(await stage.exists(), isTrue);
    await service.finishCleanup();
    expect(await stage.exists(), isFalse);
    expect((await service.load())!.phase, LegacyPhase.complete);
  });

  test('reconnecting preserves an interrupted deletion manifest', () async {
    storage.files.addAll({
      'library/a.jpg': [1],
      'library/b.jpg': [2],
    });
    final record = await service.inspect(tree);
    storage.failDeleteAt = 1;
    await expectLater(service.execute(restore: false), throwsStateError);
    await service.reconnect(tree);
    final resumed = (await service.load())!;
    expect(resumed.id, record.id);
    expect(resumed.fileCount, 2);
    await expectLater(service.inspect(tree), throwsStateError);
    storage.failDeleteAt = null;
    await service.execute(restore: false);
    expect((await service.load())!.completedOutcome, LegacyOutcome.deleted);
  });

  test('busy storage rejects execution before recording consent', () async {
    storage.files['library/a.jpg'] = [1];
    await service.inspect(tree);
    await StorageOperationGate.run(() async {
      await expectLater(
        service.execute(restore: false),
        throwsA(isA<StorageOperationBusy>()),
      );
    });
    expect((await service.load())!.phase, LegacyPhase.choice);
    expect(storage.files, hasLength(1));
  });

  test('completed decision is idempotent', () async {
    storage.files['library/one.jpg'] = [1];
    await service.inspect(tree);
    await service.execute(restore: false);
    await create().execute(restore: true);
    expect(storage.deleteCount, 1);
    expect(imports, 0);
  });

  group('引き継いだ後の元データは、確認してから削除する', () {
    Future<LegacyMigrationRecord> restoreTwoFiles() async {
      storage.files.addAll({
        'library/one.jpg': [1],
        'library/two.jpg': [2],
      });
      await service.inspect(tree);
      return service.execute(restore: true);
    }

    test('元のデータを残して終えられる', () async {
      final record = await restoreTwoFiles();
      final kept = await create().keepOriginals();
      expect(kept.phase, LegacyPhase.complete);
      expect(kept.completedOutcome, LegacyOutcome.restored);
      expect((await create().load())!.phase, LegacyPhase.complete);
      expect(StorageOperationGate.recoveryRequired, isFalse);
      expect(storage.files, hasLength(2));
      expect(storage.deleteCount, 0);
      final stage = p.join(root.path, '.tagshelf', 'legacy-${record.id}');
      expect(await Directory(p.join(stage, 'prepared')).exists(), isFalse);
      // 残したデータは、確認し直せば改めて選べる。
      expect((await create().inspect(tree)).phase, LegacyPhase.choice);
    });

    test('確認を待つ間は、決定の変更も確認し直しもできない', () async {
      await restoreTwoFiles();
      await expectLater(create().execute(restore: false), throwsStateError);
      await expectLater(create().inspect(tree), throwsStateError);
      await expectLater(create().abandonRestore(), throwsStateError);
      expect(storage.deleteCount, 0);
      expect(imports, 1);
    });

    test('確認を待たない状態では、削除も保持も実行できない', () async {
      storage.files['library/one.jpg'] = [1];
      await service.inspect(tree);
      await expectLater(service.deleteRestoredOriginals(), throwsStateError);
      await expectLater(service.keepOriginals(), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.choice);
      expect(storage.deleteCount, 0);
    });

    test('削除前の検査に失敗したら、残す選択ができる状態に留まる', () async {
      await restoreTwoFiles();
      Future<void> expectStillWaiting() async {
        expect((await service.load())!.phase, LegacyPhase.confirmDeletion);
        expect(storage.deleteCount, 0);
      }

      rejectReferences = true;
      await expectLater(
        service.deleteRestoredOriginals(),
        throwsA(isA<LegacyMigrationException>()),
      );
      await expectStillWaiting();
      rejectReferences = false;
      storage.failScan = true;
      await expectLater(service.deleteRestoredOriginals(), throwsStateError);
      await expectStillWaiting();
      storage.failScan = false;
      storage.files['library/new.jpg'] = [3];
      await expectLater(
        service.deleteRestoredOriginals(),
        throwsA(isA<LegacyMigrationException>()),
      );
      await expectStillWaiting();
      expect((await service.keepOriginals()).phase, LegacyPhase.complete);
      expect(storage.files, hasLength(3));
    });

    test('手で消した元ファイルがあっても、接続し直して残りを削除できる', () async {
      await restoreTwoFiles();
      storage.files.remove('library/one.jpg');
      await create().reconnect(tree);
      await create().deleteRestoredOriginals();
      expect(storage.files, isEmpty);
      expect(storage.deleteCount, 1);
    });
  });

  group('「引き継ぐ」を押した後に抜け出せなくならない', () {
    String metadata(List<Map<String, dynamic>> mediaItems) => jsonEncode({
      'version': 2,
      'tags': [],
      'collections': [],
      'mediaItems': mediaItems,
    });

    for (final (label, content) in [
      ('読み取れない', 'broken'),
      (
        '消えたファイルを参照している',
        metadata([
          {'relativePath': 'library/gone.jpg', 'isFavorite': true},
        ]),
      ),
      (
        '絶対パスを含む',
        metadata([
          {'relativePath': '/storage/emulated/0/photo.jpg'},
        ]),
      ),
    ]) {
      test('旧メタデータが$labelときは、同意を記録する前に知らせる', () async {
        storage.files.addAll({
          'library/photo.jpg': [1, 2, 3],
          '.tagshelf/metadata.json': utf8.encode(content),
        });
        await service.inspect(tree);
        await expectLater(
          service.execute(restore: true),
          throwsA(
            isA<LegacyMigrationException>().having(
              (error) => error.issue,
              'issue',
              LegacyIssue.invalidMetadata,
            ),
          ),
        );
        final record = (await create().load())!;
        expect(record.phase, LegacyPhase.choice);
        expect(record.requiresRecovery, isFalse);
        expect(StorageOperationGate.recoveryRequired, isFalse);
        expect(imports, 0);
        expect(storage.files, hasLength(2));
        // エラー文が勧めるとおり、復元せずに削除することもできる。
        final discarded = await create().execute(restore: false);
        expect(discarded.completedOutcome, LegacyOutcome.deleted);
        expect(storage.files, isEmpty);
      });
    }

    test('ライブラリに取り込む前なら、元を残して中止できる', () async {
      storage.files.addAll({
        'library/one.jpg': [1],
        'library/two.jpg': [2],
      });
      final record = await service.inspect(tree);
      storage.failCopyAt = 1;
      await expectLater(service.execute(restore: true), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.restoring);
      expect(StorageOperationGate.recoveryRequired, isTrue);
      final stage = Directory(
        p.join(root.path, '.tagshelf', 'legacy-${record.id}'),
      );
      expect(await stage.exists(), isTrue);

      final abandoned = await create().abandonRestore();
      expect(abandoned.id, record.id);
      expect(abandoned.phase, LegacyPhase.choice);
      expect((await create().load())!.phase, LegacyPhase.choice);
      expect(StorageOperationGate.recoveryRequired, isFalse);
      expect(await stage.exists(), isFalse);
      expect(storage.files, hasLength(2));
      expect(storage.deleteCount, 0);
      expect(imports, 0);

      // 中止した後は、改めて選び直せる。
      storage.failCopyAt = null;
      final restored = await create().execute(restore: true);
      expect(restored.phase, LegacyPhase.confirmDeletion);
      expect(storage.files, hasLength(2));
    });

    test('ライブラリへの取り込みを始めた後は、中止できない', () async {
      storage.files['library/one.jpg'] = [1];
      await service.inspect(tree);
      final failing = LegacyMigrationService(
        root: root,
        storage: storage,
        restorePrepared: (_) async => throw StateError('Import failed'),
        checkReferences: (_) async {},
      );
      await expectLater(failing.execute(restore: true), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.importing);
      await expectLater(create().abandonRestore(), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.importing);
      expect(StorageOperationGate.recoveryRequired, isTrue);

      await create().execute(restore: true);
      await expectLater(create().abandonRestore(), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.confirmDeletion);
      storage.failDeleteAt = 0;
      await expectLater(create().deleteRestoredOriginals(), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.deleting);
      await expectLater(create().abandonRestore(), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.deleting);
    });

    test('再開時の空き容量の確認は、コピー済みの分を差し引く', () async {
      storage.files.addAll({
        'library/one.jpg': List.filled(100, 1),
        'library/two.jpg': List.filled(100, 2),
      });
      await service.inspect(tree);
      final requested = <int>[];
      LegacyMigrationService measured() => LegacyMigrationService(
        root: root,
        storage: storage,
        restorePrepared: importFiles,
        checkReferences: (_) async {},
        ensureCapacity: (_, bytes) async => requested.add(bytes),
      );
      storage.failCopyAt = 1;
      await expectLater(measured().execute(restore: true), throwsStateError);
      storage.failCopyAt = null;
      await measured().execute(restore: true);
      // 元のコピー・整理用のコピー・ライブラリの3つ分。1件目の元のコピーは済んでいる。
      expect(requested, [600, 500]);
    });
  });
}
