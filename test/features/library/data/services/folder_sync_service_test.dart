import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/local_storage_manager.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/services/folder_sync_service.dart';
import 'package:private_shelf/features/library/data/services/sidecar_metadata_service.dart';
import 'package:private_shelf/features/library/data/services/template_collection_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/permission/domain/repositories/permission_repository.dart';

class _MockPermissionRepository extends Mock implements PermissionRepository {}

class _MockSidecarMetadataService extends Mock
    implements SidecarMetadataService {}

class _TestLocalStorageManager extends LocalStorageManager {
  final Directory _mockRootDir;
  _TestLocalStorageManager(this._mockRootDir);

  @override
  Future<Directory> getRootDirectory({
    bool forceRefresh = false,
    bool allowPublic = true,
  }) async => _mockRootDir;

  @override
  Future<Directory> getPrivateRootDirectory() async => _mockRootDir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Isar isar;
  late Directory tempDir;
  late _TestLocalStorageManager storageManager;
  late SidecarMetadataService sidecarService;
  late _MockPermissionRepository permissionRepo;
  late FolderSyncService folderSyncService;
  late FileService fileService;
  late TemplateCollectionService templateService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('folder_sync_test_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            if (methodCall.method == 'getApplicationDocumentsDirectory') {
              return tempDir.path;
            }
            return null;
          },
        );

    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: tempDir.path,
      name: 'folder_sync_test_${DateTime.now().microsecondsSinceEpoch}',
    );

    storageManager = _TestLocalStorageManager(tempDir);
    sidecarService = SidecarMetadataService(isar, storageManager);
    permissionRepo = _MockPermissionRepository();
    when(
      () => permissionRepo.getManageStoragePermissionStatus(),
    ).thenAnswer((_) async => PermissionResult.granted);

    folderSyncService = FolderSyncService(
      isar,
      storageManager,
      sidecarService,
      permissionRepo,
    );

    fileService = FileService();
    templateService = TemplateCollectionService(isar, fileService);
  });

  test('未確定の移行コピーと子要素を通常の走査で登録しない', () async {
    final staged = Directory(p.join(tempDir.path, 'library', 'migration'));
    await staged.create(recursive: true);
    await File(p.join(staged.path, 'copy.txt')).writeAsString('pending');
    await File(
      p.join(tempDir.path, 'library', 'normal.txt'),
    ).writeAsString('normal');
    final sync = FolderSyncService(
      isar,
      storageManager,
      sidecarService,
      permissionRepo,
      reservedPaths: () async => {'library/migration'},
    );
    final result = await sync.syncAll(
      importMetadata: false,
      exportMetadata: false,
    );
    expect(result.isSuccess, isTrue);
    final items = await isar.mediaItems.where().findAll();
    expect(items.any((i) => i.path.contains('migration')), isFalse);
    expect(items.any((i) => i.path == 'library/normal.txt'), isTrue);
    expect(
      await File(p.join(staged.path, 'copy.txt')).readAsString(),
      'pending',
    );
  });

  test('非表示のフォルダの中で見つかった新しい項目とフォルダは非表示で登録する', () async {
    final hiddenDir = Directory(p.join(tempDir.path, 'library', 'H'));
    await Directory(p.join(hiddenDir.path, 'Sub')).create(recursive: true);
    await File(p.join(hiddenDir.path, 'new.txt')).writeAsString('new');
    await File(p.join(hiddenDir.path, 'Sub', 'deep.txt')).writeAsString('deep');
    await File(
      p.join(tempDir.path, 'library', 'visible.txt'),
    ).writeAsString('visible');
    // 非表示にした時点で、フォルダ項目とカタログの両方に付いている。
    await isar.writeTxn(() async {
      await isar.mediaItems.put(
        MediaItem()
          ..uid = 'hidden-folder'
          ..path = 'library/H'
          ..sourceType = MediaSourceType.localCopy
          ..type = MediaType.folder
          ..isHidden = true,
      );
      await isar.mediaCollections.put(
        MediaCollection()
          ..uid = 'hidden-collection'
          ..path = 'library/H'
          ..title = 'H'
          ..type = CollectionType.folder
          ..isHidden = true,
      );
    });

    final result = await folderSyncService.syncAll(
      importMetadata: false,
      exportMetadata: false,
    );

    expect(result.isSuccess, isTrue);
    Future<MediaItem?> item(String path) =>
        isar.mediaItems.where().pathEqualTo(path).findFirst();
    expect((await item('library/H/new.txt'))!.isHidden, isTrue);
    expect((await item('library/H/Sub'))!.isHidden, isTrue);
    expect((await item('library/H/Sub/deep.txt'))!.isHidden, isTrue);
    // 棚を解除したときに一緒に戻せるよう、どの棚が隠したかを残す。
    for (final path in ['new.txt', 'Sub', 'Sub/deep.txt']) {
      expect((await item('library/H/$path'))!.hiddenByCatalog, 'hidden-collection');
    }
    expect((await item('library/visible.txt'))!.isHidden, isFalse);
    final sub = await isar.mediaCollections
        .where()
        .pathEqualTo('library/H/Sub')
        .findFirst();
    expect(sub!.isHidden, isTrue);
  });

  group('表紙に非表示の画像を使わない', () {
    /// [folder] に画像を置き、[hidden] の画像は非表示の項目として登録しておく。
    Future<void> prepare(
      String folder, {
      required List<String> shown,
      required List<String> hidden,
      bool folderHidden = false,
      String? cover,
    }) async {
      final dir = Directory(p.join(tempDir.path, 'library', folder))
        ..createSync(recursive: true);
      for (final name in [...shown, ...hidden]) {
        File(p.join(dir.path, name)).writeAsBytesSync([0, 1, 2]);
      }
      await isar.writeTxn(() async {
        await isar.mediaItems.putAll([
          MediaItem()
            ..uid = 'folder-$folder'
            ..path = 'library/$folder'
            ..sourceType = MediaSourceType.localCopy
            ..type = MediaType.folder
            ..isHidden = folderHidden,
          for (final name in hidden)
            MediaItem()
              ..uid = 'hidden-$folder-$name'
              ..path = 'library/$folder/$name'
              ..parentPath = 'library/$folder'
              ..sourceType = MediaSourceType.localCopy
              ..type = MediaType.file
              ..isHidden = true,
        ]);
        await isar.mediaCollections.put(
          MediaCollection()
            ..uid = 'collection-$folder'
            ..path = 'library/$folder'
            ..title = folder
            ..type = CollectionType.folder
            ..isHidden = folderHidden
            ..coverImagePath = cover,
        );
      });
    }

    Future<String?> coverOf(String folder) async => (await isar
            .mediaCollections
            .where()
            .pathEqualTo('library/$folder')
            .findFirst())!
        .coverImagePath;

    Future<void> sync() async {
      final result = await folderSyncService.syncAll(
        importMetadata: false,
        exportMetadata: false,
      );
      expect(result.isSuccess, isTrue);
    }

    test('表示中のフォルダの表紙を選ぶとき、非表示の画像を飛ばす', () async {
      await prepare('F', shown: ['02_shown.jpg'], hidden: ['01_hidden.jpg']);

      await sync();

      expect(await coverOf('F'), 'library/F/02_shown.jpg');
    });

    test('非表示の画像が表紙のままの表示中のフォルダは、表示中の画像に替える', () async {
      await prepare(
        'F',
        shown: ['02_shown.jpg'],
        hidden: ['01_hidden.jpg'],
        cover: 'library/F/01_hidden.jpg',
      );
      await prepare(
        'G',
        shown: const [],
        hidden: ['only.jpg'],
        cover: 'library/G/only.jpg',
      );

      await sync();

      expect(await coverOf('F'), 'library/F/02_shown.jpg');
      // 表示中の画像がなければ、非表示の画像を見せないよう表紙を外す。
      expect(await coverOf('G'), isNull);
    });

    test('非表示のフォルダでは、非表示の画像も表紙にする', () async {
      await prepare(
        'H',
        shown: const [],
        hidden: ['01.jpg'],
        folderHidden: true,
      );

      await sync();

      expect(await coverOf('H'), 'library/H/01.jpg');
    });

    test('表示中の画像を選んだ表紙は、同期で替えない', () async {
      await prepare(
        'F',
        shown: ['01_shown.jpg', '02_shown.jpg'],
        hidden: ['00_hidden.jpg'],
        cover: 'library/F/02_shown.jpg',
      );

      await sync();

      expect(await coverOf('F'), 'library/F/02_shown.jpg');
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await isar.close(deleteFromDisk: true);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FolderSyncService & Root Library Exclusions', () {
    test('library フォルダ自身は MediaCollection として登録されず、配下のフォルダのみが登録される', () async {
      // フォルダ構造の準備:
      // tempDir/library (管理ルート)
      // tempDir/library/MyFolder (カタログフォルダ)
      // tempDir/library/MyFolder/sample.jpg (アイテム)
      // tempDir/library/root_item.jpg (ルート直下アイテム)
      final libraryDir = Directory(p.join(tempDir.path, 'library'))
        ..createSync(recursive: true);
      final catalogDir = Directory(p.join(libraryDir.path, 'MyFolder'))
        ..createSync(recursive: true);
      File(p.join(catalogDir.path, 'sample.jpg')).writeAsBytesSync([0, 1, 2]);
      File(
        p.join(libraryDir.path, 'root_item.jpg'),
      ).writeAsBytesSync([0, 1, 2]);

      final result = await folderSyncService.syncAll();
      expect(result.isSuccess, isTrue);

      final collections = await isar.mediaCollections.where().findAll();
      final collectionPaths = collections.map((c) => c.path).toList();

      // library 自身はコレクションに含まれない
      expect(collectionPaths.contains('library'), isFalse);
      // library/MyFolder はコレクションに含まれる
      expect(collectionPaths.contains('library/MyFolder'), isTrue);
      expect(
        collections.singleWhere((c) => c.path == 'library/MyFolder').isCatalog,
        false,
      );

      final items = await isar.mediaItems.where().findAll();
      final folderItem = items.singleWhere(
        (item) => item.path == 'library/MyFolder',
      );
      expect(folderItem.type, MediaType.folder);
      expect(folderItem.parentPath, isNull);
      expect(folderItem.isMissing, isFalse);
      expect(result.dataOrNull?.added, 3);
      await folderItem.collection.load();
      expect(folderItem.collection.value!.path, 'library/MyFolder');
      final child = items.singleWhere(
        (item) => item.path == 'library/MyFolder/sample.jpg',
      );
      await child.collection.load();
      expect(child.collection.value!.id, folderItem.collection.value!.id);
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);
      final savedFolder = (await isar.mediaItems.get(folderItem.id))!;
      await savedFolder.collection.load();
      expect(savedFolder.collection.value!.id, folderItem.collection.value!.id);
    });

    test('カタログ解除したフォルダはメタデータ読込と再同期後も通常フォルダのまま', () async {
      Directory(
        p.join(tempDir.path, 'library', 'MyFolder'),
      ).createSync(recursive: true);
      const path = 'library/MyFolder';
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      final collection = await isar.mediaCollections
          .filter()
          .pathEqualTo(path)
          .findFirst();
      collection!.isCatalog = true;
      await isar.writeTxn(() => isar.mediaCollections.put(collection));
      expect((await sidecarService.exportMetadata()).isSuccess, isTrue);

      collection.isCatalog = false;
      await isar.writeTxn(() => isar.mediaCollections.put(collection));
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      final restored = await isar.mediaCollections
          .filter()
          .pathEqualTo(path)
          .findFirst();
      expect(restored?.isCatalog, false);
    });

    test('管理ルート直下のフォルダや対応ファイルは同期対象に含めない', () async {
      final unmanagedDir = Directory(p.join(tempDir.path, 'migration_check'))
        ..createSync(recursive: true);
      File(p.join(unmanagedDir.path, 'outside.jpg')).writeAsBytesSync([1]);
      final managedFile = File(p.join(tempDir.path, 'library', 'inside.jpg'));
      await managedFile.parent.create(recursive: true);
      await managedFile.writeAsBytes([2]);

      final result = await folderSyncService.syncAll();

      expect(result.isSuccess, isTrue);
      final items = await isar.mediaItems.where().findAll();
      expect(items.map((item) => item.path), ['library/inside.jpg']);
      expect(await isar.mediaCollections.count(), 0);
    });

    test('子孫のファイルをさらに上のカタログの表紙に設定しない', () async {
      final parentDir = Directory(p.join(tempDir.path, 'library', 'Parent'))
        ..createSync(recursive: true);
      final childDir = Directory(p.join(parentDir.path, 'Child'))
        ..createSync(recursive: true);
      File(p.join(childDir.path, 'cover.jpg')).writeAsBytesSync([0, 1, 2]);

      final result = await folderSyncService.syncAll();

      expect(result.isSuccess, isTrue);
      final parentCollection = await isar.mediaCollections
          .filter()
          .pathEqualTo('library/Parent')
          .findFirst();
      final childCollection = await isar.mediaCollections
          .filter()
          .pathEqualTo('library/Parent/Child')
          .findFirst();
      expect(parentCollection, isNotNull);
      expect(parentCollection!.coverImagePath, isNull);
      expect(childCollection, isNotNull);
      expect(childCollection!.coverImagePath, 'library/Parent/Child/cover.jpg');
    });

    test('既存のフォルダ項目は再スキャン後も未検出扱いにならない', () async {
      final folder = Directory(p.join(tempDir.path, 'library', 'Existing'))
        ..createSync(recursive: true);
      final item = MediaItem()
        ..uid = 'existing-folder'
        ..path = 'library/Existing'
        ..originalPath = folder.path
        ..sourceType = MediaSourceType.localCopy
        ..type = MediaType.folder
        ..isMissing = false;
      await isar.writeTxn(() => isar.mediaItems.put(item));

      final result = await folderSyncService.syncAll();

      expect(result.isSuccess, isTrue);
      final stored = await isar.mediaItems
          .where()
          .uidEqualTo('existing-folder')
          .findFirst();
      expect(stored?.isMissing, isFalse);
      expect(result.dataOrNull?.missing, 0);
    });

    test('repairInvalidRootCollections により不正な library コレクションが削除される', () async {
      // 不正な library コレクションを手動で挿入
      final invalidCol = MediaCollection()
        ..uid = 'invalid-1'
        ..title = 'library'
        ..path = 'library'
        ..isCatalog = true
        ..type = CollectionType.folder;

      final validCol = MediaCollection()
        ..uid = 'valid-1'
        ..title = 'はじめてのCharmShelf'
        ..path = 'library/はじめてのCharmShelf'
        ..isCatalog = true
        ..type = CollectionType.folder;

      await isar.writeTxn(() async {
        await isar.mediaCollections.putAll([invalidCol, validCol]);
      });

      expect(await isar.mediaCollections.count(), equals(2));

      // 修復を実行
      await templateService.repairInvalidRootCollections();

      final remaining = await isar.mediaCollections.where().findAll();
      expect(remaining.length, equals(1));
      expect(remaining.first.path, equals('library/はじめてのCharmShelf'));
    });

    test(
      'crash_reports.json や .DS_Store などのシステムファイルは走査対象外となり、DBからも自動パージされる',
      () async {
        final libraryDir = Directory(p.join(tempDir.path, 'library'))
          ..createSync(recursive: true);
        // 通常ファイル
        File(p.join(libraryDir.path, 'valid.jpg')).writeAsBytesSync([1, 2, 3]);
        // システム・除外ファイル
        File(
          p.join(tempDir.path, 'crash_reports.json'),
        ).writeAsStringSync('{}');
        File(p.join(libraryDir.path, '.DS_Store')).writeAsStringSync('dummy');
        File(p.join(libraryDir.path, 'temp.tmp')).writeAsStringSync('tmp');

        // 過去に誤ってDB登録されていた crash_reports.json と valid.jpg のレコードを準備
        final invalidItem = MediaItem()
          ..uid = 'legacy-crash-log'
          ..path = 'crash_reports.json'
          ..sourceType = MediaSourceType.localCopy
          ..type = MediaType.file;

        await isar.writeTxn(() async {
          await isar.mediaItems.put(invalidItem);
        });

        expect(await isar.mediaItems.count(), equals(1));

        // 同期を実行
        final result = await folderSyncService.syncAll();
        expect(result.isSuccess, isTrue);

        final items = await isar.mediaItems.where().findAll();
        final itemPaths = items.map((i) => i.path).toList();

        // crash_reports.json や .DS_Store は登録されておらず、DBからも削除されている
        expect(itemPaths.contains('crash_reports.json'), isFalse);
        expect(itemPaths.contains('library/.DS_Store'), isFalse);
        expect(itemPaths.contains('library/temp.tmp'), isFalse);
        // 通常ファイルのみ登録されている
        expect(itemPaths.contains('library/valid.jpg'), isTrue);
      },
    );

    test('名前が .bak や .tmp で終わるフォルダは、同期をくり返しても作り直さない', () async {
      final libraryDir = Directory(p.join(tempDir.path, 'library'));
      for (final name in ['2023.bak', 'draft.tmp']) {
        final folder = Directory(p.join(libraryDir.path, name))
          ..createSync(recursive: true);
        File(p.join(folder.path, 'photo.jpg')).writeAsBytesSync([1, 2, 3]);
      }
      // 誤って登録されたファイル名の記録は、これまでどおり消す。
      final legacyBackup = MediaItem()
        ..uid = 'legacy-backup-file'
        ..path = 'library/old.bak'
        ..sourceType = MediaSourceType.localCopy
        ..type = MediaType.file;
      await isar.writeTxn(() => isar.mediaItems.put(legacyBackup));

      expect((await folderSyncService.syncAll()).isSuccess, isTrue);
      final first = <String, MediaItem>{
        for (final path in ['library/2023.bak', 'library/draft.tmp'])
          path: (await isar.mediaItems.filter().pathEqualTo(path).findFirst())!,
      };
      await isar.writeTxn(() async {
        for (final item in first.values) {
          item.isFavorite = true;
          await isar.mediaItems.put(item);
        }
      });

      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      for (final entry in first.entries) {
        final again = await isar.mediaItems
            .filter()
            .pathEqualTo(entry.key)
            .findAll();
        expect(again, hasLength(1), reason: entry.key);
        expect(again.single.uid, entry.value.uid, reason: entry.key);
        expect(again.single.isFavorite, isTrue, reason: entry.key);
        expect(
          await isar.mediaItems
              .filter()
              .pathEqualTo('${entry.key}/photo.jpg')
              .count(),
          1,
          reason: entry.key,
        );
      }
      expect(
        await isar.mediaItems.filter().uidEqualTo('legacy-backup-file').count(),
        0,
      );
    });

    test('Android公開復元のメディアを私有領域へ検証コピーしてから登録する', () async {
      final publicRoot = Directory(p.join(tempDir.path, 'public'));
      final privateRoot = Directory(p.join(tempDir.path, 'private'));
      final source = File(p.join(publicRoot.path, 'library', 'photo.jpg'));
      await source.parent.create(recursive: true);
      await source.writeAsBytes([1, 2, 3, 4]);

      final androidStorage = LocalStorageManager(
        isAndroid: true,
        privateRootDirectory: privateRoot,
        androidPublicRootDirectory: publicRoot,
      );
      final androidSidecar = SidecarMetadataService(isar, androidStorage);
      final service = FolderSyncService(
        isar,
        androidStorage,
        androidSidecar,
        permissionRepo,
      );

      final result = await service.syncAll(importPublicRecoverySource: true);

      expect(result.isSuccess, isTrue);
      final privateCopy = File(
        p.join(privateRoot.path, 'library', 'photo.jpg'),
      );
      expect(await privateCopy.readAsBytes(), [1, 2, 3, 4]);
      final item = await isar.mediaItems.where().findFirst();
      expect(item?.path, 'library/photo.jpg');
      expect(item?.originalPath, privateCopy.path);
      expect(
        await Directory(p.join(publicRoot.path, '.tagshelf')).exists(),
        isFalse,
      );
    });

    test('通常同期はAndroid公開領域や全ファイル権限に触れず私有領域だけを走査する', () async {
      final publicRoot = Directory(p.join(tempDir.path, 'public'));
      final privateRoot = Directory(p.join(tempDir.path, 'private'));
      final publicFile = File(p.join(publicRoot.path, 'library', 'public.jpg'));
      final privateFile = File(
        p.join(privateRoot.path, 'library', 'private.jpg'),
      );
      await publicFile.parent.create(recursive: true);
      await privateFile.parent.create(recursive: true);
      await publicFile.writeAsBytes([1]);
      await privateFile.writeAsBytes([2]);
      final androidStorage = LocalStorageManager(
        isAndroid: true,
        privateRootDirectory: privateRoot,
        androidPublicRootDirectory: publicRoot,
      );
      final service = FolderSyncService(
        isar,
        androidStorage,
        SidecarMetadataService(isar, androidStorage),
        permissionRepo,
      );

      final result = await service.syncAll();

      expect(result.isSuccess, isTrue);
      final items = await isar.mediaItems.where().findAll();
      expect(items.map((item) => item.path), ['library/private.jpg']);
      verifyNever(() => permissionRepo.getManageStoragePermissionStatus());
    });

    test('公開復元元に内容の異なる同名ファイルがある場合は全コピーを開始前に中断する', () async {
      final publicRoot = Directory(p.join(tempDir.path, 'public'));
      final privateRoot = Directory(p.join(tempDir.path, 'private'));
      final publicConflict = File(
        p.join(publicRoot.path, 'library', 'conflict.jpg'),
      );
      final publicNew = File(p.join(publicRoot.path, 'library', 'new.jpg'));
      final privateConflict = File(
        p.join(privateRoot.path, 'library', 'conflict.jpg'),
      );
      await publicConflict.parent.create(recursive: true);
      await privateConflict.parent.create(recursive: true);
      await publicConflict.writeAsBytes([1, 2, 3, 4]);
      await publicNew.writeAsBytes([5, 6, 7, 8]);
      await privateConflict.writeAsBytes([9, 9, 9, 9]);
      final androidStorage = LocalStorageManager(
        isAndroid: true,
        privateRootDirectory: privateRoot,
        androidPublicRootDirectory: publicRoot,
      );
      final service = FolderSyncService(
        isar,
        androidStorage,
        SidecarMetadataService(isar, androidStorage),
        permissionRepo,
      );

      final result = await service.syncAll(
        importMetadata: false,
        exportMetadata: false,
        importPublicRecoverySource: true,
      );

      expect(result.isFailure, isTrue);
      expect(await privateConflict.readAsBytes(), [9, 9, 9, 9]);
      expect(
        await File(p.join(privateRoot.path, 'library', 'new.jpg')).exists(),
        isFalse,
      );
      expect(await isar.mediaItems.count(), 0);
    });

    test('サイドカー読み込み失敗時はスキャンとDB更新を行わない', () async {
      final failingSidecar = _MockSidecarMetadataService();
      when(
        () => failingSidecar.importMetadata(
          keepExistingRecords: any(named: 'keepExistingRecords'),
          restoreItemPaths: any(named: 'restoreItemPaths'),
        ),
      ).thenAnswer((_) async => Result.failure(AppError.file('import failed')));
      final service = FolderSyncService(
        isar,
        storageManager,
        failingSidecar,
        permissionRepo,
      );
      final source = File(p.join(tempDir.path, 'library', 'photo.jpg'));
      await source.parent.create(recursive: true);
      await source.writeAsBytes([1]);

      final result = await service.syncAll();

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 0);
      verify(
        () => failingSidecar.importMetadata(keepExistingRecords: true),
      ).called(1);
      verifyNever(() => failingSidecar.exportMetadata());
    });

    test('サイドカー書き込み失敗を同期成功として返さない', () async {
      final failingSidecar = _MockSidecarMetadataService();
      when(
        () => failingSidecar.importMetadata(
          keepExistingRecords: any(named: 'keepExistingRecords'),
          restoreItemPaths: any(named: 'restoreItemPaths'),
        ),
      ).thenAnswer((_) async => Result.success(0));
      when(
        () => failingSidecar.heldRestoreStates(),
      ).thenAnswer((_) async => (hidden: <String>{}, archived: <String>{}));
      when(
        () => failingSidecar.releaseRestoreStates(),
      ).thenAnswer((_) async {});
      when(
        () => failingSidecar.exportMetadata(),
      ).thenAnswer((_) async => Result.failure(AppError.file('export failed')));
      final service = FolderSyncService(
        isar,
        storageManager,
        failingSidecar,
        permissionRepo,
      );
      final source = File(p.join(tempDir.path, 'library', 'photo.jpg'));
      await source.parent.create(recursive: true);
      await source.writeAsBytes([1]);

      final result = await service.syncAll();

      expect(result.isFailure, isTrue);
      expect(await isar.mediaItems.count(), 1);
      verify(
        () => failingSidecar.importMetadata(keepExistingRecords: true),
      ).called(1);
      verify(
        () => failingSidecar.importMetadata(
          keepExistingRecords: true,
          restoreItemPaths: {'library/photo.jpg'},
        ),
      ).called(1);
      verify(() => failingSidecar.exportMetadata()).called(1);
    });
  });

  group('通常の同期はアプリ内の編集をサイドカーで巻き戻さない', () {
    const shelfPath = 'library/Shelf';
    const photoPath = 'library/Shelf/photo.jpg';

    Future<MediaCollection> collectionAt(String path) async {
      final collection = await isar.mediaCollections
          .filter()
          .pathEqualTo(path)
          .findFirst();
      expect(collection, isNotNull, reason: path);
      await collection!.tags.load();
      return collection;
    }

    Future<MediaItem> itemAt(String path) async {
      final item = await isar.mediaItems.filter().pathEqualTo(path).findFirst();
      expect(item, isNotNull, reason: path);
      return item!;
    }

    Tag newTag(String name, {Tag? parent}) => Tag()
      ..key = Tag.buildKey(1, name)
      ..name = name
      ..facetId = 1
      ..parentId = parent?.id
      ..ancestorIds = parent == null ? [] : [...parent.ancestorIds, parent.id];

    Future<void> createShelfWithPhoto() async {
      final folder = Directory(p.join(tempDir.path, shelfPath))
        ..createSync(recursive: true);
      File(p.join(folder.path, 'photo.jpg')).writeAsBytesSync([1, 2, 3]);
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);
    }

    test('同期後に編集した棚・タグ・項目の状態が、次の同期で元に戻らない', () async {
      await createShelfWithPhoto();

      // 1回目の同期の時点の状態を、同期の最後にサイドカーへ書き出させる。
      final oldTag = newTag('old');
      await isar.writeTxn(() async {
        await isar.tags.put(oldTag);
        final shelf = await collectionAt(shelfPath);
        shelf
          ..alias = '旧名'
          ..isFavorite = false;
        shelf.tags.add(oldTag);
        await isar.mediaCollections.put(shelf);
        await shelf.tags.save();
        await isar.mediaItems.put((await itemAt(photoPath))..isFavorite = true);
      });
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      // アプリ内での編集。サイドカーはまだ古いまま。
      final replacement = newTag('new');
      await isar.writeTxn(() async {
        await isar.tags.put(replacement);
        final shelf = await collectionAt(shelfPath);
        shelf
          ..alias = '新しい名前'
          ..isFavorite = true
          ..isHidden = true;
        shelf.tags
          ..clear()
          ..add(replacement);
        await isar.mediaCollections.put(shelf);
        await shelf.tags.save();
        await isar.tags.delete(oldTag.id);
        await isar.mediaItems.put(
          (await itemAt(photoPath))..isFavorite = false,
        );
      });

      // 引っ張って更新と同じ、既定の引数での同期。
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      final shelf = await collectionAt(shelfPath);
      expect(shelf.alias, '新しい名前');
      expect(shelf.isFavorite, isTrue);
      expect(shelf.isHidden, isTrue);
      expect(shelf.tags.map((tag) => tag.key), [replacement.key]);
      expect(
        await isar.tags.where().keyEqualTo(oldTag.key).findFirst(),
        isNull,
        reason: 'アプリで削除したタグを作り直さない',
      );
      expect((await itemAt(photoPath)).isFavorite, isFalse);
    });

    test('DBの記録を失ったときは、サイドカーから棚・タグ・項目の状態を復元する', () async {
      await createShelfWithPhoto();

      final parent = newTag('parent');
      late Tag child;
      await isar.writeTxn(() async {
        await isar.tags.put(parent);
        child = newTag('child', parent: parent);
        await isar.tags.put(child);
        final shelf = await collectionAt(shelfPath);
        shelf
          ..alias = '別名'
          ..isFavorite = true;
        shelf.tags.add(child);
        await isar.mediaCollections.put(shelf);
        await shelf.tags.save();
        await isar.mediaItems.put((await itemAt(photoPath))..isHidden = true);
      });
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      await isar.writeTxn(() => isar.clear());
      expect((await folderSyncService.syncAll()).isSuccess, isTrue);

      final shelf = await collectionAt(shelfPath);
      expect(shelf.alias, '別名');
      expect(shelf.isFavorite, isTrue);
      expect(shelf.tags.map((tag) => tag.key), [child.key]);
      final restoredChild = shelf.tags.single;
      final restoredParent = await isar.tags
          .where()
          .keyEqualTo(parent.key)
          .findFirst();
      expect(restoredParent, isNotNull);
      expect(restoredChild.parentId, restoredParent!.id);
      expect(restoredChild.ancestorIds, [restoredParent.id]);
      expect((await itemAt(photoPath)).isHidden, isTrue);
    });
  });

  test('ごみ箱のカタログと同じ場所のフォルダを見つけても、ごみ箱のカタログを置き換えない', () async {
    // 削除したフォルダと同じ名前のフォルダを、利用者が外部から作り直した状態。
    // カタログの path は一意索引（replace）なので、新しいカタログを作ると
    // ごみ箱のカタログが消え、復元してもタイトルやメモが戻らない。
    const folderPath = 'library/A/B';
    await Directory(p.join(tempDir.path, 'library', 'A', 'B'))
        .create(recursive: true);
    final trashedRoot = MediaItem()
      ..uid = 'trashed-folder'
      ..path = folderPath
      ..parentPath = 'library/A'
      ..type = MediaType.folder
      ..isTrashed = true
      ..isTrashRoot = true
      ..trashRootPath = folderPath
      ..trashPath = '.trash/op-1/B';
    final trashedCatalog = MediaCollection()
      ..uid = 'trashed-catalog'
      ..path = folderPath
      ..title = 'ごみ箱のカタログ'
      ..notes = '復元したいメモ'
      ..type = CollectionType.folder
      ..isCatalog = true
      ..isTrashed = true
      ..trashRootPath = folderPath;
    await isar.writeTxn(() async {
      await isar.mediaItems.put(trashedRoot);
      await isar.mediaCollections.put(trashedCatalog);
    });

    final result = await folderSyncService.syncAll(
      importMetadata: false,
      exportMetadata: false,
    );

    expect(result.isSuccess, isTrue);
    final atPath = await isar.mediaCollections
        .where()
        .pathEqualTo(folderPath)
        .findAll();
    expect(atPath, hasLength(1));
    final kept = atPath.single;
    expect(kept.id, trashedCatalog.id);
    expect(kept.uid, 'trashed-catalog');
    expect(kept.isTrashed, isTrue);
    expect(kept.trashRootPath, folderPath);
    expect(kept.title, 'ごみ箱のカタログ');
    expect(kept.notes, '復元したいメモ');
    // 親フォルダは通常どおりカタログとして登録する。
    expect(
      await isar.mediaCollections.where().pathEqualTo('library/A').findFirst(),
      isNotNull,
    );
  });

  test('ごみ箱と同じ名前で作り直したフォルダとファイルを登録し、ごみ箱の項目に印を付けない', () async {
    // 削除したフォルダ（実体は .trash にある）と同じ名前のフォルダを、
    // 利用者が外部から作り直し、新しいファイルを置いた状態。
    const folderPath = 'library/A';
    final folderDir = Directory(p.join(tempDir.path, 'library', 'A'));
    await folderDir.create(recursive: true);
    await File(p.join(folderDir.path, 'new.txt')).writeAsString('new');
    final trashedFolder = MediaItem()
      ..uid = 'trashed-folder'
      ..path = folderPath
      ..type = MediaType.folder
      ..isTrashed = true
      ..isTrashRoot = true
      ..trashRootPath = folderPath
      ..trashPath = '.trash/op-1/A';
    final trashedFile = MediaItem()
      ..uid = 'trashed-file'
      ..path = '$folderPath/old.txt'
      ..parentPath = folderPath
      ..type = MediaType.file
      ..isTrashed = true
      ..trashRootPath = folderPath;
    await isar.writeTxn(() async {
      await isar.mediaItems.putAll([trashedFolder, trashedFile]);
    });

    final result = await folderSyncService.syncAll(
      importMetadata: false,
      exportMetadata: false,
    );

    expect(result.isSuccess, isTrue);
    final active = await isar.mediaItems
        .filter()
        .isTrashedEqualTo(false)
        .findAll();
    expect(
      active.map((item) => item.path),
      containsAll([folderPath, '$folderPath/new.txt']),
    );
    for (final original in [trashedFolder, trashedFile]) {
      final kept = (await isar.mediaItems.get(original.id))!;
      expect(kept.isTrashed, isTrue);
      expect(kept.trashRootPath, folderPath);
      expect(kept.isMissing, isFalse, reason: '${kept.path} に印が付いた');
    }
  });

  group('走査の間に別の処理が書いた内容', () {
    /// 同期がDBを読み終え、書き込む前に [change] を1回だけ走らせる。
    Future<void> syncWith(void Function() change) async {
      var changed = false;
      final result = await folderSyncService.syncAll(
        importMetadata: false,
        exportMetadata: false,
        onProgress: (progress) {
          if (changed || progress.currentFileName == null) return;
          changed = true;
          change();
        },
      );
      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect(changed, isTrue);
    }

    int putItem(String path, {int? size}) => isar.writeTxnSync(
      () => isar.mediaItems.putSync(
        MediaItem()
          ..uid = 'item-$path'
          ..path = path
          ..sourceType = MediaSourceType.localCopy
          ..type = MediaType.file
          ..size = size,
      ),
    );

    int putFolder(String path, {String? cover}) => isar.writeTxnSync(() {
      isar.mediaItems.putSync(
        MediaItem()
          ..uid = 'folder-$path'
          ..path = path
          ..sourceType = MediaSourceType.localCopy
          ..type = MediaType.folder,
      );
      return isar.mediaCollections.putSync(
        MediaCollection()
          ..uid = 'collection-$path'
          ..path = path
          ..title = path
          ..type = CollectionType.folder
          ..coverImagePath = cover,
      );
    });

    void changeCollection(int id, void Function(MediaCollection) change) =>
        isar.writeTxnSync(() {
          final current = isar.mediaCollections.getSync(id)!;
          change(current);
          isar.mediaCollections.putSync(current);
        });

    setUp(() {
      File(p.join(tempDir.path, 'library', 'a.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('12345');
    });

    test('既存の項目のサイズを更新しても、別の更新を消さない', () async {
      final id = putItem('library/a.txt', size: 999);

      await syncWith(
        () => isar.writeTxnSync(() {
          final current = isar.mediaItems.getSync(id)!
            ..isFavorite = true
            ..isHidden = true;
          isar.mediaItems.putSync(current);
        }),
      );

      final saved = (await isar.mediaItems.get(id))!;
      expect(saved.size, 5);
      expect(saved.isFavorite, isTrue);
      expect(saved.isHidden, isTrue);
    });

    test('走査の間に削除された項目は、見つからない印を付けて復活させない', () async {
      final id = putItem('library/gone.txt');

      await syncWith(
        () => isar.writeTxnSync(() => isar.mediaItems.deleteSync(id)),
      );

      expect(await isar.mediaItems.get(id), isNull);
    });

    test('走査の間にごみ箱へ移った項目には、見つからない印を付けない', () async {
      final id = putItem('library/gone.txt');

      await syncWith(
        () => isar.writeTxnSync(() {
          final current = isar.mediaItems.getSync(id)!
            ..isTrashed = true
            ..isTrashRoot = true
            ..trashRootPath = 'library/gone.txt';
          isar.mediaItems.putSync(current);
        }),
      );

      final saved = (await isar.mediaItems.get(id))!;
      expect(saved.isTrashed, isTrue);
      expect(saved.isMissing, isFalse);
    });

    test('無くなった表紙を外しても、棚への別の更新を消さない', () async {
      Directory(p.join(tempDir.path, 'library', 'D')).createSync();
      final id = putFolder('library/D', cover: 'library/D/gone.jpg');

      await syncWith(
        () => changeCollection(id, (current) => current.notes = '別の画面のメモ'),
      );

      final saved = (await isar.mediaCollections.get(id))!;
      expect(saved.coverImagePath, isNull);
      expect(saved.notes, '別の画面のメモ');
    });

    test('走査の間に選び直された表紙は外さない', () async {
      Directory(p.join(tempDir.path, 'library', 'D')).createSync();
      final id = putFolder('library/D', cover: 'library/D/gone.jpg');

      await syncWith(
        () => changeCollection(
          id,
          (current) => current.coverImagePath = 'library/D/chosen.jpg',
        ),
      );

      final saved = (await isar.mediaCollections.get(id))!;
      expect(saved.coverImagePath, 'library/D/chosen.jpg');
    });

    test('走査の間に削除された棚は、表紙の修復で復活させない', () async {
      Directory(p.join(tempDir.path, 'library', 'D')).createSync();
      final id = putFolder('library/D', cover: 'library/D/gone.jpg');

      await syncWith(
        () => isar.writeTxnSync(() => isar.mediaCollections.deleteSync(id)),
      );

      expect(await isar.mediaCollections.get(id), isNull);
    });

    test('走査の間に同じ場所にできた棚を、新しい棚で置き換えない', () async {
      Directory(p.join(tempDir.path, 'library', 'N')).createSync();
      late int id;

      await syncWith(
        () => id = isar.writeTxnSync(
          () => isar.mediaCollections.putSync(
            MediaCollection()
              ..uid = 'created-meanwhile'
              ..path = 'library/N'
              ..title = 'N'
              ..alias = '残す棚'
              ..type = CollectionType.folder
              ..isCatalog = true,
          ),
        ),
      );

      final atPath = await isar.mediaCollections
          .where()
          .pathEqualTo('library/N')
          .findAll();
      expect(atPath.single.id, id);
      expect(atPath.single.alias, '残す棚');
      expect(atPath.single.isCatalog, isTrue);
    });
  });
}
