import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';
import 'package:private_shelf/core/services/local_storage_manager.dart';
import 'package:private_shelf/core/services/storage_operation_gate.dart';
import 'package:private_shelf/features/library/data/services/data_restore_service.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/data/services/legacy_migration_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/reference_migration.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';
import 'package:private_shelf/features/library/presentation/providers/data_restore_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'legacy_migration_service_test.dart' show MemoryLegacyStorage;

/// 永続権限がなければ、SAFと同じく読み取りも削除も失敗する。
class _GrantedStorage extends MemoryLegacyStorage {
  _GrantedStorage(this.granted);
  final bool Function(Uri tree) granted;

  void _check(Uri tree) {
    if (!granted(tree)) throw StateError('Permission lost');
  }

  @override
  Future<List<LegacyEntry>> scan(Uri tree) {
    _check(tree);
    return super.scan(tree);
  }

  @override
  Future<void> copy(Uri tree, LegacyEntry entry, File destination) {
    _check(tree);
    return super.copy(tree, entry, destination);
  }

  @override
  Future<void> deleteFile(Uri tree, LegacyEntry entry) {
    _check(tree);
    return super.deleteFile(tree, entry);
  }
}

/// ホストでAndroidの解放処理を通す。選択画面だけを差し替える。
class _AndroidStorage extends ExternalStorageService {
  _AndroidStorage(super.prefs) : super(isAndroid: true);
  Uri? picked;

  @override
  Future<Uri?> pickFolder({
    bool persistAccess = true,
    bool readOnly = false,
  }) async => picked;
}

class _MockRestoreService extends Mock implements DataRestoreService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'io.alexrintt.plugins/sharedstorage/documentfile',
  );
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final tree = Uri.parse(
    'content://com.android.externalstorage.documents/tree/primary%3ADocuments',
  );
  final otherTree = Uri.parse(
    'content://com.android.externalstorage.documents/tree/primary%3ADownload',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;
  late Isar isar;
  late _AndroidStorage external;
  late _GrantedStorage storage;
  late LegacyMigrationService migration;
  late ProviderContainer restoreContainer;
  late Set<String> grants;
  late bool failImport;

  setUp(() async {
    StorageOperationGate.recoveryRequired = false;
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('legacy_grant_sharing_');
    grants = {'$tree'};
    failImport = false;
    messenger.setMockMethodCallHandler(pathChannel, (_) async => root.path);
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
          grants.remove((call.arguments as Map)['uri']);
          return null;
      }
      return null;
    });
    isar = await Isar.open(
      [
        MediaItemSchema,
        MediaCollectionSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
        ViewingHistorySchema,
        ReferenceMigrationSchema,
      ],
      directory: root.path,
      name: 'legacy_grant_sharing_${DateTime.now().microsecondsSinceEpoch}',
    );
    final prefs = await SharedPreferences.getInstance();

    // 共有判定は、アプリが組み立てるものをそのまま使う。
    final appContainer = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWith((ref) async => prefs),
        isarProvider.overrideWith((ref) async => isar),
        localStorageManagerProvider.overrideWithValue(
          LocalStorageManager(privateRootDirectory: root),
        ),
      ],
    );
    addTearDown(appContainer.dispose);
    appContainer.listen(externalStorageServiceProvider, (_, _) {});
    final wired = await appContainer.read(
      externalStorageServiceProvider.future,
    );
    external = _AndroidStorage(prefs)..isAccessInUse = wired.isAccessInUse;

    storage = _GrantedStorage((uri) => grants.contains('$uri'));
    migration = LegacyMigrationService(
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

    final restoreService = _MockRestoreService();
    when(
      () => restoreService.restore(
        sourceUri: any(named: 'sourceUri'),
        onProgress: any(named: 'onProgress'),
      ),
    ).thenAnswer(
      (_) async => Result.success((
        restoredTagsAndCols: 0,
        addedFiles: 1,
        updatedFiles: 0,
      )),
    );
    restoreContainer = ProviderContainer(
      overrides: [
        dataRestoreIsAndroidProvider.overrideWithValue(true),
        externalStorageServiceProvider.overrideWith((ref) async => external),
        dataRestoreServiceProvider.overrideWith((ref) async => restoreService),
      ],
    );
    addTearDown(restoreContainer.dispose);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(pathChannel, null);
    StorageOperationGate.recoveryRequired = false;
    await isar.close();
    await root.delete(recursive: true);
  });

  /// 設定の「フォルダから復元」。選んだフォルダの権限を、終わりに解放しようとする。
  Future<void> restoreFrom(Uri folder) async {
    grants.add('$folder');
    external.picked = folder;
    final result = await restoreContainer
        .read(dataRestoreNotifierProvider.notifier)
        .executeRestore();
    expect(result.isSuccess, isTrue);
  }

  Future<void> inspectTwoFiles() async {
    storage.files.addAll({
      'library/one.jpg': [1],
      'library/two.jpg': [2],
    });
    expect((await migration.inspect(tree)).phase, LegacyPhase.choice);
  }

  Future<void> expectPhase(LegacyPhase phase) async =>
      expect((await migration.load())!.phase, phase);

  File journal() => File('${root.path}/.tagshelf/legacy-migration-v1.json');

  group('移行の待ち中は解放しない', () {
    test('選択待ち: 復元で同じフォルダを選んでも残り、そのまま引き継げる', () async {
      await inspectTwoFiles();
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
      expect(
        (await migration.execute(restore: true)).phase,
        LegacyPhase.confirmDeletion,
      );
    });

    test('コピーの途中: 残り、選び直さずに再試行できる', () async {
      await inspectTwoFiles();
      storage.failCopyAt = 1;
      await expectLater(migration.execute(restore: true), throwsStateError);
      await expectPhase(LegacyPhase.restoring);
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
      storage.failCopyAt = null;
      expect(
        (await migration.execute(restore: true)).phase,
        LegacyPhase.confirmDeletion,
      );
    });

    test('取り込みの途中: 残る', () async {
      await inspectTwoFiles();
      failImport = true;
      await expectLater(migration.execute(restore: true), throwsStateError);
      await expectPhase(LegacyPhase.importing);
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
    });

    test('元ファイルの削除待ち: 残り、削除を完了できる', () async {
      await inspectTwoFiles();
      await migration.execute(restore: true);
      await expectPhase(LegacyPhase.confirmDeletion);
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
      expect(
        (await migration.deleteRestoredOriginals()).phase,
        LegacyPhase.complete,
      );
      expect(storage.files, isEmpty);
    });

    test('削除の途中: 残り、続きを削除できる', () async {
      await inspectTwoFiles();
      storage.failDeleteAt = 1;
      await expectLater(migration.execute(restore: false), throwsStateError);
      await expectPhase(LegacyPhase.deleting);
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
      storage.failDeleteAt = null;
      expect(
        (await migration.execute(restore: false)).phase,
        LegacyPhase.complete,
      );
      expect(storage.files, isEmpty);
    });

    test('復元以外の機能からの解放でも残る', () async {
      await inspectTwoFiles();
      await external.releasePersistedAccess(tree);
      expect(grants, contains('$tree'));
      await external.releaseFolder(tree);
      expect(grants, contains('$tree'));
    });

    test('ジャーナルを読めないときは、待ち中かもしれないので残す', () async {
      await inspectTwoFiles();
      await journal().writeAsString('broken');
      await restoreFrom(tree);
      expect(grants, contains('$tree'));
    });
  });

  group('移行の完了後は解放する', () {
    test('待ち中に残した権限も、元を削除して終えれば解放する', () async {
      await inspectTwoFiles();
      await migration.execute(restore: true);
      await restoreFrom(tree);
      await migration.deleteRestoredOriginals();
      expect(grants, isNot(contains('$tree')));
    });

    test('待ち中に残した権限も、元を残して終えれば解放する', () async {
      await inspectTwoFiles();
      await migration.execute(restore: true);
      await restoreFrom(tree);
      await migration.keepOriginals();
      expect(grants, isNot(contains('$tree')));
    });

    test('待ち中に残した権限も、引き継がずに削除して終えれば解放する', () async {
      await inspectTwoFiles();
      await restoreFrom(tree);
      await migration.execute(restore: false);
      expect(grants, isNot(contains('$tree')));
    });

    test('完了した後に同じフォルダから復元したら、復元後に解放する', () async {
      await inspectTwoFiles();
      await migration.execute(restore: false);
      await restoreFrom(tree);
      expect(grants, isNot(contains('$tree')));
    });
  });

  group('移行と関係のないフォルダは今までどおり', () {
    test('移行の記録がなければ、Documentsでも復元後に解放する', () async {
      expect(await migration.load(), isNull);
      await restoreFrom(tree);
      expect(grants, isNot(contains('$tree')));
    });

    test('待ち中でも、ほかのフォルダは復元後に解放する', () async {
      await inspectTwoFiles();
      await restoreFrom(otherTree);
      expect(grants, {'$tree'});
    });

    test('待ち中でも、Documentsの下のフォルダは別の権限なので解放する', () async {
      await inspectTwoFiles();
      await restoreFrom(
        Uri.parse(
          'content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FBackup',
        ),
      );
      expect(grants, {'$tree'});
    });

    test('待ち中でも、同じ提供元のファイルの権限は解放する', () async {
      await inspectTwoFiles();
      final file = Uri.parse(
        'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fone.jpg',
      );
      grants.add('$file');
      await external.releasePersistedAccess(file);
      expect(grants, {'$tree'});
    });

    test('ジャーナルを読めなくても、ほかのフォルダは解放する', () async {
      await inspectTwoFiles();
      await journal().writeAsString('broken');
      await restoreFrom(otherTree);
      expect(grants, {'$tree'});
    });
  });
}
