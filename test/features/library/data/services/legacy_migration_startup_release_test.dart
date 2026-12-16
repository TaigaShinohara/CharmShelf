import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/app/initialization_flow.dart';
import 'package:private_shelf/core/preferences/app_preferences.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';
import 'package:private_shelf/core/services/local_storage_manager.dart';
import 'package:private_shelf/core/services/storage_operation_gate.dart';
import 'package:private_shelf/features/library/data/repositories/import_source_repository.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/data/services/legacy_migration_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/import_source.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/reference_migration.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';
import 'package:private_shelf/features/library/presentation/providers/data_restore_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/legacy_migration_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'legacy_migration_service_test.dart' show MemoryLegacyStorage;

/// ホストでAndroidの解放処理を通す。
class _AndroidStorage extends ExternalStorageService {
  _AndroidStorage(super.prefs) : super(isAndroid: true);
}

/// 完了時に権限を解放しなかった版で移行を終えた端末の、次の起動を確かめる。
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
  late Isar isar;
  late SharedPreferences prefs;
  late _AndroidStorage external;
  late MemoryLegacyStorage storage;
  late LegacyMigrationService oldMigration;
  late Set<String> grants;
  late int releaseCalls;
  late bool failRelease;
  late bool failImport;

  LegacyMigrationService migration({
    Future<void> Function(Uri tree)? releaseAccess,
  }) => LegacyMigrationService(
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
    releaseAccess: releaseAccess,
    ensureCapacity: (_, _) async {},
  );

  setUp(() async {
    StorageOperationGate.recoveryRequired = false;
    SharedPreferences.setMockInitialValues({
      'tag_presets_initialized': true,
      'template_collection_initialized': true,
      AppPreferences.startupMaintenanceVersionKey:
          currentStartupMaintenanceVersion,
      AppPreferences.onboardingCompletedKey: true,
    });
    prefs = await SharedPreferences.getInstance();
    root = await Directory.systemTemp.createTemp('legacy_startup_release_');
    grants = {'$tree'};
    releaseCalls = 0;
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
          releaseCalls++;
          if (failRelease) throw PlatformException(code: 'release');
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
      name: 'legacy_startup_release_${DateTime.now().microsecondsSinceEpoch}',
    );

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

    storage = MemoryLegacyStorage();
    // 以前の版: 移行が終わっても権限を解放しない。
    oldMigration = migration();
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    StorageOperationGate.recoveryRequired = false;
    await isar.close();
    await root.delete(recursive: true);
  });

  /// 新しいプロセスとして、起動時の初期化フローを最後まで通す。
  Future<InitFlowState> launch() async {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        freshStartRecoveryRunnerProvider.overrideWithValue(() async => false),
        dataRestoreIsAndroidProvider.overrideWithValue(true),
        operationRecoveryEnabledProvider.overrideWithValue(false),
        storageClearRecoveryEnabledProvider.overrideWithValue(false),
        sharedPreferencesProvider.overrideWith((ref) async => prefs),
        legacyMigrationServiceProvider.overrideWith(
          (ref) async =>
              migration(releaseAccess: external.releasePersistedAccess),
        ),
      ],
    );
    try {
      return await container.read(initializationFlowAsyncProvider.future);
    } finally {
      container.dispose();
    }
  }

  Future<void> inspectTwoFiles() async {
    storage.files.addAll({
      'library/one.jpg': [1],
      'library/two.jpg': [2],
    });
    expect((await oldMigration.inspect(tree)).phase, LegacyPhase.choice);
  }

  Future<void> finishOldMigration() async {
    await inspectTwoFiles();
    expect(
      (await oldMigration.execute(restore: false)).phase,
      LegacyPhase.complete,
    );
    expect(grants, contains('$tree'));
  }

  File journal() => File('${root.path}/.tagshelf/legacy-migration-v1.json');

  group('完了済みなら解放する', () {
    final endings = <String, Future<void> Function()>{
      '元データなし': () async {
        expect((await oldMigration.inspect(tree)).phase, LegacyPhase.complete);
      },
      '引き継がずに削除': finishOldMigration,
      '引き継いで元を削除': () async {
        await inspectTwoFiles();
        await oldMigration.execute(restore: true);
        await oldMigration.deleteRestoredOriginals();
      },
      '引き継いで元を残す': () async {
        await inspectTwoFiles();
        await oldMigration.execute(restore: true);
        await oldMigration.keepOriginals();
      },
    };
    for (final MapEntry(key: name, value: finish) in endings.entries) {
      test(name, () async {
        await finish();
        expect((await oldMigration.load())!.phase, LegacyPhase.complete);
        expect(grants, contains('$tree'));
        expect(await launch(), InitFlowState.ready);
        expect(grants, isEmpty);
      });
    }

    test('記録と元ファイルは変えず、ほかのフォルダの権限も残す', () async {
      await inspectTwoFiles();
      await oldMigration.execute(restore: true);
      await oldMigration.keepOriginals();
      final before = await journal().readAsString();
      grants.add('$otherTree');
      await launch();
      expect(grants, {'$otherTree'});
      expect(await journal().readAsString(), before);
      expect(storage.files.keys, ['library/one.jpg', 'library/two.jpg']);
    });
  });

  group('未完了なら解放しない', () {
    final interruptions = <LegacyPhase, Future<void> Function()>{
      LegacyPhase.choice: inspectTwoFiles,
      LegacyPhase.restoring: () async {
        await inspectTwoFiles();
        storage.failCopyAt = 1;
        await expectLater(
          oldMigration.execute(restore: true),
          throwsStateError,
        );
      },
      LegacyPhase.importing: () async {
        await inspectTwoFiles();
        failImport = true;
        await expectLater(
          oldMigration.execute(restore: true),
          throwsStateError,
        );
      },
      LegacyPhase.confirmDeletion: () async {
        await inspectTwoFiles();
        await oldMigration.execute(restore: true);
      },
      LegacyPhase.deleting: () async {
        await inspectTwoFiles();
        storage.failDeleteAt = 1;
        await expectLater(
          oldMigration.execute(restore: false),
          throwsStateError,
        );
      },
    };
    for (final MapEntry(key: phase, value: interrupt)
        in interruptions.entries) {
      test(phase.name, () async {
        await interrupt();
        expect((await oldMigration.load())!.phase, phase);
        await launch();
        // 途中の段階では起動フローが手前で止まることもあるので、処理そのものも通す。
        await migration(releaseAccess: external.releasePersistedAccess)
            .releaseCompletedAccess();
        expect(grants, contains('$tree'));
        expect(releaseCalls, 0);
      });
    }

    test('移行の記録がなければ、何もしない', () async {
      expect(await oldMigration.load(), isNull);
      expect(await launch(), InitFlowState.ready);
      expect(grants, {'$tree'});
      expect(releaseCalls, 0);
    });
  });

  group('共有中なら解放しない', () {
    test('外部フォルダのカタログが使っている', () async {
      await finishOldMigration();
      await isar.writeTxn(
        () => isar.mediaCollections.put(
          MediaCollection()
            ..path = '$tree'
            ..title = 'Documents'
            ..type = CollectionType.externalFolder,
        ),
      );
      expect(await launch(), InitFlowState.ready);
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });

    test('外部参照のファイルが使っている', () async {
      await finishOldMigration();
      await isar.writeTxn(
        () => isar.mediaItems.put(
          MediaItem()
            ..path = '$tree/document/primary%3ADocuments%2Fphoto.jpg'
            ..sourceType = MediaSourceType.externalReference,
        ),
      );
      expect(await launch(), InitFlowState.ready);
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });

    test('取り込み元に登録されている', () async {
      await finishOldMigration();
      await ImportSourceRepository(
        prefs,
      ).save(ImportSource(id: 'documents', name: 'Documents', treeUri: tree));
      expect(await launch(), InitFlowState.ready);
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });

    test('取り込み中', () async {
      await finishOldMigration();
      external.activeImportGrants.add(tree);
      expect(await launch(), InitFlowState.ready);
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });

    test('ほかの保存処理が動いているあいだは触らず、次の起動で解放する', () async {
      await finishOldMigration();
      await StorageOperationGate.run(() async {
        expect(await launch(), InitFlowState.ready);
      });
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
      expect(await launch(), InitFlowState.ready);
      expect(grants, isEmpty);
    });
  });

  group('記録が読めないときは残す', () {
    test('壊れたJSON', () async {
      await finishOldMigration();
      await journal().writeAsString('broken');
      await expectLater(
        migration(releaseAccess: external.releasePersistedAccess)
            .releaseCompletedAccess(),
        throwsFormatException,
      );
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });

    test('起動時の呼び出しは、読めなくても例外を外へ出さない', () async {
      await finishOldMigration();
      await journal().writeAsString('broken');
      final container = ProviderContainer(
        overrides: [
          legacyMigrationServiceProvider.overrideWith(
            (ref) async =>
                migration(releaseAccess: external.releasePersistedAccess),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(completedLegacyAccessReleaseRunnerProvider)();
      expect(grants, contains('$tree'));
      expect(releaseCalls, 0);
    });
  });

  group('繰り返しと失敗', () {
    test('2回目は何もしない', () async {
      await finishOldMigration();
      expect(await launch(), InitFlowState.ready);
      expect(grants, isEmpty);
      expect(releaseCalls, 1);
      final before = await journal().readAsString();

      expect(await launch(), InitFlowState.ready);
      expect(grants, isEmpty);
      expect(releaseCalls, 1);
      expect(await journal().readAsString(), before);
    });

    test('解放に失敗しても起動は止めず、次の起動でやり直す', () async {
      await finishOldMigration();
      failRelease = true;
      expect(await launch(), InitFlowState.ready);
      expect(grants, contains('$tree'));
      expect(releaseCalls, 1);

      failRelease = false;
      expect(await launch(), InitFlowState.ready);
      expect(grants, isEmpty);
      expect(releaseCalls, 2);
    });
  });
}
