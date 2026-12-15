import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/services/storage_operation_gate.dart';
import 'package:private_shelf/features/library/data/repositories/import_source_repository.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/data/services/legacy_migration_service.dart';
import 'package:private_shelf/features/library/domain/models/import_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'legacy_migration_service_test.dart' show MemoryLegacyStorage;

/// 削除した時点で、永続権限がまだ残っていたかを記録する。
class _ObservingStorage extends MemoryLegacyStorage {
  _ObservingStorage(this.granted);
  final bool Function() granted;
  final grantedAtDelete = <bool>[];

  @override
  Future<void> deleteFile(Uri tree, LegacyEntry entry) {
    grantedAtDelete.add(granted());
    return super.deleteFile(tree, entry);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'io.alexrintt.plugins/sharedstorage/documentfile',
  );
  final tree = Uri.parse(
    'content://com.android.externalstorage.documents/tree/primary%3ADocuments',
  );
  final otherTree = Uri.parse(
    'content://com.android.externalstorage.documents/tree/primary%3ADownload',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;
  late _ObservingStorage storage;
  late ExternalStorageService external;
  late LegacyMigrationService service;
  late Set<String> grants;
  late bool failRelease;
  late bool failImport;

  setUp(() async {
    StorageOperationGate.recoveryRequired = false;
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('legacy_access_');
    grants = {'$tree'};
    failRelease = false;
    failImport = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'persistedUriPermissions':
          return [
            for (final uri in grants)
              {
                'isReadPermission': true,
                'isWritePermission': true,
                'persistedTime': 0,
                'uri': uri,
                'isTreeDocumentFile': true,
              },
          ];
        case 'releasePersistableUriPermission':
          if (failRelease) throw PlatformException(code: 'release');
          grants.remove((call.arguments as Map)['uri']);
          return null;
      }
      return null;
    });
    external = ExternalStorageService(
      await SharedPreferences.getInstance(),
      isAndroid: true,
    );
    storage = _ObservingStorage(() => grants.contains('$tree'));
    service = LegacyMigrationService(
      root: root,
      storage: storage,
      restorePrepared: (prepared) async {
        if (failImport) throw StateError('Import failed');
        final library = Directory('${prepared.path}/library');
        await for (final entry in library.list(recursive: true)) {
          if (entry is! File) continue;
          final target = File(
            '${root.path}/library/${entry.path.substring(library.path.length + 1)}',
          );
          await target.parent.create(recursive: true);
          await entry.copy(target.path);
        }
      },
      checkReferences: (_) async {},
      releaseAccess: external.releasePersistedAccess,
      ensureCapacity: (_, _) async {},
    );
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    StorageOperationGate.recoveryRequired = false;
    await root.delete(recursive: true);
  });

  void expectHeld() => expect(grants, contains('$tree'));
  void expectReleased() => expect(grants, isNot(contains('$tree')));

  Future<void> inspectTwoFiles() async {
    storage.files.addAll({
      'library/one.jpg': [1],
      'library/two.jpg': [2],
    });
    expect((await service.inspect(tree)).phase, LegacyPhase.choice);
  }

  group('成功', () {
    test('元データがなければ、確認を終えた時点で解放する', () async {
      expect((await service.inspect(tree)).phase, LegacyPhase.complete);
      expectReleased();
    });

    test('選択待ちは、あとで決める場合も使うので残す', () async {
      await inspectTwoFiles();
      expectHeld();
    });

    test('引き継がずに削除するときは、全ファイルを消した後に解放する', () async {
      await inspectTwoFiles();
      final record = await service.execute(restore: false);
      expect(record.phase, LegacyPhase.complete);
      expect(storage.grantedAtDelete, [true, true]);
      expectReleased();
    });

    test('引き継いだ後は、元の扱いを決めるまで残す', () async {
      await inspectTwoFiles();
      final record = await service.execute(restore: true);
      expect(record.phase, LegacyPhase.confirmDeletion);
      expectHeld();
    });

    test('元のデータを削除するときは、全ファイルを消した後に解放する', () async {
      await inspectTwoFiles();
      await service.execute(restore: true);
      final record = await service.deleteRestoredOriginals();
      expect(record.phase, LegacyPhase.complete);
      expect(storage.grantedAtDelete, [true, true]);
      expectReleased();
    });

    test('元のデータを残して終えるときも解放する', () async {
      await inspectTwoFiles();
      await service.execute(restore: true);
      expect((await service.keepOriginals()).phase, LegacyPhase.complete);
      expect(storage.files, hasLength(2));
      expectReleased();
    });
  });

  group('失敗と再試行', () {
    test('記録を作る前に確認が失敗したら解放する（選び直す流れ）', () async {
      storage.failScan = true;
      await expectLater(service.inspect(tree), throwsStateError);
      expect(await service.load(), isNull);
      expectReleased();
    });

    test('対象外のフォルダを選んだら、その権限だけ解放する', () async {
      await inspectTwoFiles();
      grants.add('$otherTree');
      await expectLater(
        service.inspect(otherTree),
        throwsA(isA<LegacyMigrationException>()),
      );
      expect(grants, {'$tree'});
    });

    test('選択待ちで確認し直しに失敗しても、記録が使う権限は残す', () async {
      await inspectTwoFiles();
      storage.failScan = true;
      await expectLater(service.inspect(tree), throwsStateError);
      expectHeld();
    });

    test('コピーに失敗したら残し、選び直さずに再試行できる', () async {
      await inspectTwoFiles();
      storage.failCopyAt = 1;
      await expectLater(service.execute(restore: true), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.restoring);
      expectHeld();
      storage.failCopyAt = null;
      expect(
        (await service.execute(restore: true)).phase,
        LegacyPhase.confirmDeletion,
      );
      expectHeld();
    });

    test('取り込み中の例外でも残す', () async {
      await inspectTwoFiles();
      failImport = true;
      await expectLater(service.execute(restore: true), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.importing);
      expectHeld();
    });

    test('元への復帰（中止）後は、選択待ちに戻るので残す', () async {
      await inspectTwoFiles();
      storage.failCopyAt = 1;
      await expectLater(service.execute(restore: true), throwsStateError);
      expect((await service.abandonRestore()).phase, LegacyPhase.choice);
      expectHeld();
    });

    test('削除が途中で止まったら残し、再試行が終わった後に解放する', () async {
      await inspectTwoFiles();
      storage.failDeleteAt = 1;
      await expectLater(service.execute(restore: false), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.deleting);
      expectHeld();
      storage.failDeleteAt = null;
      expect(
        (await service.execute(restore: false)).phase,
        LegacyPhase.complete,
      );
      expect(storage.grantedAtDelete, everyElement(isTrue));
      expect(storage.files, isEmpty);
      expectReleased();
    });

    test('削除後の確認に失敗したら、完了していないので残す', () async {
      await inspectTwoFiles();
      storage.leaveDeletedFile = true;
      await expectLater(service.execute(restore: false), throwsStateError);
      expect((await service.load())!.phase, LegacyPhase.deleting);
      expectHeld();
    });

    test('接続し直しに失敗しても、再開に使う権限は残す', () async {
      await inspectTwoFiles();
      storage.failCopyAt = 1;
      await expectLater(service.execute(restore: true), throwsStateError);
      storage.files['library/new.jpg'] = [3];
      await expectLater(
        service.reconnect(tree),
        throwsA(isA<LegacyMigrationException>()),
      );
      expectHeld();
    });

    test('接続し直しで対象外のフォルダを選んだら、その権限だけ解放する', () async {
      await inspectTwoFiles();
      storage.failCopyAt = 1;
      await expectLater(service.execute(restore: true), throwsStateError);
      grants.add('$otherTree');
      await expectLater(
        service.reconnect(otherTree),
        throwsA(isA<LegacyMigrationException>()),
      );
      expect(grants, {'$tree'});
    });

    test('ジャーナルを読めないときは残す', () async {
      await inspectTwoFiles();
      await File('${root.path}/.tagshelf/legacy-migration-v1.json')
          .writeAsString('broken');
      await expectLater(service.finishCleanup(), throwsFormatException);
      expectHeld();
    });

    test('ほかの保存処理が動いていて始められなかったときは、解放しない', () async {
      final finish = Completer<void>();
      final running = StorageOperationGate.run(() => finish.future);
      await expectLater(
        service.inspect(tree),
        throwsA(isA<StorageOperationBusy>()),
      );
      expectHeld();
      finish.complete();
      await running;
    });

    test('解放に失敗しても結果は変えず、完了画面を閉じるときに解放し直す', () async {
      await inspectTwoFiles();
      failRelease = true;
      expect(
        (await service.execute(restore: false)).phase,
        LegacyPhase.complete,
      );
      expectHeld();
      failRelease = false;
      await service.finishCleanup();
      expectReleased();
    });
  });

  group('共有中', () {
    test('取り込み元が同じフォルダを使っていれば解放しない', () async {
      await ImportSourceRepository(await SharedPreferences.getInstance())
          .save(ImportSource(id: 'source', name: 'Documents', treeUri: tree));
      await inspectTwoFiles();
      expect(
        (await service.execute(restore: false)).phase,
        LegacyPhase.complete,
      );
      expectHeld();
    });

    test('取り込み中のフォルダと重なっていれば解放しない', () async {
      external.activeImportGrants.add(tree);
      expect((await service.inspect(tree)).phase, LegacyPhase.complete);
      expectHeld();
    });

    test('外部参照などが同じフォルダを使っていれば解放しない', () async {
      external.isAccessInUse = (_) async => true;
      await inspectTwoFiles();
      await service.execute(restore: true);
      expect((await service.keepOriginals()).phase, LegacyPhase.complete);
      expectHeld();
    });
  });
}
