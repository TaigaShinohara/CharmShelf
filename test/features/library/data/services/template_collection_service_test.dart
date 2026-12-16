import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/data/services/template_collection_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Legacy welcome directory repair', () {
    const oldPath = 'library/Welcome_DocBook';
    const newPath = 'library/はじめてのCharmShelf';
    late Directory directory;
    late Isar isar;
    late TemplateCollectionService templates;

    File fileAt(String relativePath) => File('${directory.path}/$relativePath');

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('welcome_repair_');
      PrivateStorageService.resetForTesting();
      SharedPreferences.setMockInitialValues({'app_locale': 'ja'});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => directory.path,
          );
      isar = await Isar.open(
        [
          MediaCollectionSchema,
          MediaItemSchema,
          TagSchema,
          TagFacetSchema,
          StorageRefSchema,
        ],
        directory: directory.path,
        name: 'welcome_repair_${DateTime.now().microsecondsSinceEpoch}',
      );
      templates = TemplateCollectionService(isar, FileService());

      await fileAt('$oldPath/icon.png').create(recursive: true);
      await fileAt('$oldPath/icon.png').writeAsString('welcome');
      final collection = MediaCollection()
        ..uid = 'welcome-catalog'
        ..path = oldPath
        ..title = 'Welcome_DocBook'
        ..isCatalog = true
        ..coverImagePath = '$oldPath/icon.png';
      final item = MediaItem()
        ..uid = 'welcome-item'
        ..path = '$oldPath/icon.png'
        ..parentPath = oldPath
        ..originalPath = 'template://welcome/icon'
        ..sourceType = MediaSourceType.localCopy;
      await isar.writeTxn(() async {
        await isar.mediaCollections.put(collection);
        await isar.mediaItems.put(item);
        collection.items.add(item);
        await collection.items.save();
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      PrivateStorageService.resetForTesting();
      await isar.close(deleteFromDisk: true);
      if (directory.existsSync()) await directory.delete(recursive: true);
    });

    Future<void> expectRecordsAt(String path) async {
      final collection = (await isar.mediaCollections.where().findAll()).single;
      expect(collection.uid, 'welcome-catalog');
      expect(collection.path, path);
      expect(collection.coverImagePath, '$path/icon.png');
      final item = (await isar.mediaItems.where().findAll()).single;
      expect(item.path, '$path/icon.png');
      expect(item.parentPath, path);
    }

    test('moves the directory and repoints the records', () async {
      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

      expect(fileAt('$newPath/icon.png').readAsStringSync(), 'welcome');
      expect(Directory(fileAt(oldPath).path).existsSync(), isFalse);
      await expectRecordsAt(newPath);
    });

    test('keeps the records when the move fails and retries later', () async {
      // A file at the destination makes the real move fail.
      await fileAt(newPath).writeAsString('blocker');

      expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

      await expectRecordsAt(oldPath);
      expect(fileAt('$oldPath/icon.png').readAsStringSync(), 'welcome');
      expect(fileAt(newPath).readAsStringSync(), 'blocker');

      await fileAt(newPath).delete();
      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);
      await expectRecordsAt(newPath);
      expect(fileAt('$newPath/icon.png').readAsStringSync(), 'welcome');
    });

    test('keeps the records when both directories exist', () async {
      await fileAt('$newPath/other.txt').create(recursive: true);

      expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

      await expectRecordsAt(oldPath);
      expect(fileAt('$oldPath/icon.png').existsSync(), isTrue);
      expect(fileAt('$newPath/other.txt').existsSync(), isTrue);
    });

    test('keeps the old catalog while its files remain unmoved', () async {
      await Directory(fileAt(newPath).path).create(recursive: true);
      final other = MediaCollection()
        ..uid = 'new-catalog'
        ..path = newPath
        ..title = 'New';
      await isar.writeTxn(() => isar.mediaCollections.put(other));

      expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

      final old = await isar.mediaCollections
          .filter()
          .uidEqualTo('welcome-catalog')
          .findFirst();
      expect(old?.path, oldPath);
      final item = (await isar.mediaItems.where().findAll()).single;
      expect(item.path, '$oldPath/icon.png');
    });

    test('repoints to the complete copy after a partial move', () async {
      templates = TemplateCollectionService(
        isar,
        _PartialMoveFileService(directory.path),
      );

      expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

      await expectRecordsAt(newPath);
      expect(fileAt('$newPath/icon.png').existsSync(), isTrue);
      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);
      await expectRecordsAt(newPath);
    });

    test('repoints the records when only the new directory exists', () async {
      await Directory(fileAt(oldPath).path).rename(fileAt(newPath).path);

      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

      await expectRecordsAt(newPath);
    });

    MediaItem trashedItem(String uid, String path, {String? root}) =>
        MediaItem()
          ..uid = uid
          ..path = path
          ..parentPath = p.dirname(path)
          ..originalPath = 'template://welcome/$uid'
          ..sourceType = MediaSourceType.localCopy
          ..isTrashed = true
          ..isTrashRoot = root == null
          ..trashRootPath = root ?? path
          ..trashPath = root == null ? 'trash/$uid' : null;

    test('leaves a trashed legacy catalog untouched', () async {
      // ごみ箱へ移した後は、実体が旧フォルダにない。
      await Directory(fileAt(oldPath).path).delete(recursive: true);
      final collection = (await isar.mediaCollections.where().findAll()).single;
      final child = (await isar.mediaItems.where().findAll()).single;
      collection
        ..isTrashed = true
        ..trashRootPath = oldPath;
      child
        ..isTrashed = true
        ..trashRootPath = oldPath;
      await isar.writeTxn(() async {
        await isar.mediaCollections.put(collection);
        await isar.mediaItems.put(child);
        await isar.mediaItems.put(trashedItem('welcome-root', oldPath));
      });

      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

      final kept = (await isar.mediaCollections.where().findAll()).single;
      expect(kept.path, oldPath);
      expect(kept.isTrashed, isTrue);
      expect(kept.trashRootPath, oldPath);
      final items = await isar.mediaItems.where().findAll();
      expect(items.map((i) => i.path).toSet(), {oldPath, '$oldPath/icon.png'});
      expect(items.every((i) => i.trashRootPath == oldPath), isTrue);
    });

    test('moves a trashed item together with its trash root', () async {
      await isar.writeTxn(
        () => isar.mediaItems.put(
          trashedItem('trashed-child', '$oldPath/gone.png'),
        ),
      );

      expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

      final trashed = await isar.mediaItems
          .filter()
          .uidEqualTo('trashed-child')
          .findFirst();
      expect(trashed?.path, '$newPath/gone.png');
      expect(trashed?.parentPath, newPath);
      expect(trashed?.trashRootPath, '$newPath/gone.png');
    });

    test('keeps the old catalog beside a trashed new one', () async {
      final trashed = MediaCollection()
        ..uid = 'trashed-new-catalog'
        ..path = newPath
        ..title = 'Trashed'
        ..isTrashed = true
        ..trashRootPath = newPath;
      await isar.writeTxn(() => isar.mediaCollections.put(trashed));

      expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

      final all = await isar.mediaCollections.where().findAll();
      expect(all.map((c) => c.uid).toSet(), {
        'welcome-catalog',
        'trashed-new-catalog',
      });
      final old = all.firstWhere((c) => c.uid == 'welcome-catalog');
      expect(old.path, oldPath);
      expect(fileAt('$oldPath/icon.png').existsSync(), isTrue);
      expect(Directory(fileAt(newPath).path).existsSync(), isFalse);
    });

    group('writes made by other operations meanwhile', () {
      Future<MediaCollection> stored() async => (await isar.mediaCollections
          .filter()
          .uidEqualTo('welcome-catalog')
          .findFirst())!;

      test('keeps them when repointing the catalog after the move', () async {
        templates = TemplateCollectionService(
          isar,
          _MoveThenFileService(() async {
            final current = (await stored())
              ..notes = 'edited meanwhile'
              ..lastViewedItemId = 4321;
            await isar.writeTxn(() => isar.mediaCollections.put(current));
          }),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        await expectRecordsAt(newPath);
        final saved = await stored();
        expect(saved.notes, 'edited meanwhile');
        expect(saved.lastViewedItemId, 4321);
      });

      test('does not revive a catalog deleted during the move', () async {
        templates = TemplateCollectionService(
          isar,
          _MoveThenFileService(() async {
            final id = (await stored()).id;
            await isar.writeTxn(() => isar.mediaCollections.delete(id));
          }),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        expect(await isar.mediaCollections.count(), 0);
      });

      test('leaves a catalog trashed during the move untouched', () async {
        templates = TemplateCollectionService(
          isar,
          _MoveThenFileService(() async {
            final current = (await stored())
              ..isTrashed = true
              ..trashRootPath = oldPath;
            await isar.writeTxn(() => isar.mediaCollections.put(current));
          }),
        );

        await templates.repairLegacyWelcomeDirectory();

        final saved = await stored();
        expect(saved.isTrashed, isTrue);
        expect(saved.path, oldPath);
      });

      test('keeps them when clearing a legacy video cover', () async {
        final target = (await stored())
          ..coverImagePath = 'library/icon_move.mp4';
        await isar.writeTxn(() => isar.mediaCollections.put(target));

        final entered = Completer<void>();
        final release = Completer<void>();
        final blocker = isar.writeTxn(() async {
          entered.complete();
          await release.future;
          final current = (await stored())..notes = 'edited meanwhile';
          await isar.mediaCollections.put(current);
        });
        await entered.future;
        final repair = templates.repairLegacyCovers();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        release.complete();
        await blocker;

        expect(await repair, isTrue);
        final saved = await stored();
        expect(saved.coverImagePath, isNull);
        expect(saved.notes, 'edited meanwhile');
      });
    });

    group('paths below the welcome catalog', () {
      MediaCollection catalog(String uid, String path, {String? cover}) =>
          MediaCollection()
            ..uid = uid
            ..path = path
            ..title = uid
            ..isCatalog = true
            ..coverImagePath = cover;

      StorageRef storageRef(
        String ownerUid,
        StorageOwnerType type,
        String locator,
      ) => StorageRef()
        ..uid = 'ref-$ownerUid'
        ..ownerUid = ownerUid
        ..ownerType = type
        ..sourceType = StorageSourceType.local
        ..locator = locator
        ..normalizedLocator = locator
        ..createdAt = DateTime(2024)
        ..updatedAt = DateTime(2024);

      Future<MediaCollection?> catalogOf(String uid) =>
          isar.mediaCollections.getByUid(uid);

      Future<Map<String, String>> locators() async => {
        for (final ref in await isar.storageRefs.where().findAll())
          ref.ownerUid: ref.locator,
      };

      setUp(() async {
        await fileAt('$oldPath/sub/deep/page.png').create(recursive: true);
        await isar.writeTxn(() async {
          await isar.mediaCollections.putAll([
            catalog('child', '$oldPath/sub', cover: '$oldPath/icon.png'),
            catalog(
              'grandchild',
              '$oldPath/sub/deep',
              cover: '$oldPath/sub/deep/page.png',
            ),
          ]);
          await isar.mediaItems.put(
            MediaItem()
              ..uid = 'deep-item'
              ..path = '$oldPath/sub/deep/page.png'
              ..parentPath = '$oldPath/sub/deep'
              ..sourceType = MediaSourceType.localCopy,
          );
        });
      });

      test('repoints child collections', () async {
        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        expect((await catalogOf('child'))?.path, '$newPath/sub');
        expect((await catalogOf('grandchild'))?.path, '$newPath/sub/deep');
        final item = await isar.mediaItems.getByUid('deep-item');
        expect(item?.path, '$newPath/sub/deep/page.png');
        expect(item?.parentPath, '$newPath/sub/deep');
      });

      test('repoints covers of child and unrelated catalogs', () async {
        await isar.writeTxn(
          () => isar.mediaCollections.putAll([
            catalog('outside', 'library/Mine', cover: '$oldPath/icon.png'),
            catalog('missing', 'library/Gone', cover: '$oldPath/none.png'),
            catalog(
              'sibling',
              'library/Sibling',
              cover: '${oldPath}2/icon.png',
            ),
          ]),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        expect((await catalogOf('child'))?.coverImagePath, '$newPath/icon.png');
        expect(
          (await catalogOf('grandchild'))?.coverImagePath,
          '$newPath/sub/deep/page.png',
        );
        final outside = await catalogOf('outside');
        expect(outside?.path, 'library/Mine');
        expect(outside?.coverImagePath, '$newPath/icon.png');
        expect((await catalogOf('missing'))?.coverImagePath, isNull);
        expect(
          (await catalogOf('sibling'))?.coverImagePath,
          '${oldPath}2/icon.png',
        );
      });

      test('repoints storage refs of the moved records only', () async {
        await isar.writeTxn(
          () => isar.storageRefs.putAll([
            storageRef('welcome-catalog', StorageOwnerType.collection, oldPath),
            storageRef('child', StorageOwnerType.collection, '$oldPath/sub'),
            storageRef(
              'grandchild',
              StorageOwnerType.collection,
              '$oldPath/sub/deep',
            ),
            storageRef(
              'welcome-item',
              StorageOwnerType.item,
              '$oldPath/icon.png',
            ),
            storageRef(
              'deep-item',
              StorageOwnerType.item,
              '$oldPath/sub/deep/page.png',
            ),
            storageRef('unrelated', StorageOwnerType.item, '$oldPath/other'),
          ]),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        expect(await locators(), {
          'welcome-catalog': newPath,
          'child': '$newPath/sub',
          'grandchild': '$newPath/sub/deep',
          'welcome-item': '$newPath/icon.png',
          'deep-item': '$newPath/sub/deep/page.png',
          'unrelated': '$oldPath/other',
        });
        final refs = await isar.storageRefs.where().findAll();
        expect(
          refs
              .where((r) => r.ownerUid != 'unrelated')
              .every((r) => r.normalizedLocator == r.locator),
          isTrue,
        );
      });

      test('removes a duplicate child together with its storage ref', () async {
        await isar.writeTxn(() async {
          await isar.mediaCollections.put(
            catalog('existing-child', '$newPath/sub'),
          );
          await isar.storageRefs.put(
            storageRef('child', StorageOwnerType.collection, '$oldPath/sub'),
          );
        });

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        expect(await catalogOf('child'), isNull);
        expect((await catalogOf('existing-child'))?.path, '$newPath/sub');
        expect(await locators(), isEmpty);
      });

      test('moves a trashed child with its trash root', () async {
        await isar.writeTxn(
          () => isar.mediaCollections.put(
            catalog(
                'trashed-child',
                '$oldPath/removed',
                cover: '$oldPath/removed/cover.png',
              )
              ..isTrashed = true
              ..trashRootPath = '$oldPath/removed',
          ),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        final child = await catalogOf('trashed-child');
        expect(child?.path, '$newPath/removed');
        expect(child?.trashRootPath, '$newPath/removed');
        expect(child?.coverImagePath, '$newPath/removed/cover.png');
      });

      test('leaves a child trashed with the whole folder untouched', () async {
        await isar.writeTxn(
          () => isar.mediaCollections.put(
            catalog(
                'trashed-child',
                '$oldPath/removed',
                cover: '$oldPath/removed/cover.png',
              )
              ..isTrashed = true
              ..trashRootPath = oldPath,
          ),
        );

        expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

        final child = await catalogOf('trashed-child');
        expect(child?.path, '$oldPath/removed');
        expect(child?.trashRootPath, oldPath);
        expect(child?.coverImagePath, '$oldPath/removed/cover.png');
      });

      test('waits while a trashed catalog holds a child destination', () async {
        final trashed = catalog('trashed-new-child', '$newPath/sub')
          ..isTrashed = true
          ..trashRootPath = '$newPath/sub';
        await isar.writeTxn(() => isar.mediaCollections.put(trashed));

        expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

        expect((await catalogOf('child'))?.path, '$oldPath/sub');
        expect((await catalogOf('trashed-new-child'))?.isTrashed, isTrue);
        expect(fileAt('$oldPath/icon.png').existsSync(), isTrue);
        expect(Directory(fileAt(newPath).path).existsSync(), isFalse);
      });

      for (final withParentCatalog in [true, false]) {
        test('retries after the records could not be updated '
            '(parent catalog: $withParentCatalog)', () async {
          await isar.writeTxn(() async {
            if (!withParentCatalog) {
              await isar.mediaCollections.deleteByUid('welcome-catalog');
            }
            await isar.storageRefs.put(
              storageRef('child', StorageOwnerType.collection, '$oldPath/sub'),
            );
          });
          // The files move, then a conflicting catalog makes the update fail.
          templates = TemplateCollectionService(
            isar,
            _MoveThenFileService(
              () => isar.writeTxn(
                () => isar.mediaCollections.put(
                  catalog('blocker', '$newPath/sub')
                    ..isTrashed = true
                    ..trashRootPath = '$newPath/sub',
                ),
              ),
            ),
          );

          expect(await templates.repairLegacyWelcomeDirectory(), isFalse);

          expect(Directory(fileAt(oldPath).path).existsSync(), isFalse);
          expect((await catalogOf('child'))?.path, '$oldPath/sub');
          expect(
            (await catalogOf('child'))?.coverImagePath,
            '$oldPath/icon.png',
          );
          expect(await locators(), {'child': '$oldPath/sub'});

          await isar.writeTxn(
            () => isar.mediaCollections.deleteByUid('blocker'),
          );
          templates = TemplateCollectionService(isar, FileService());
          expect(await templates.repairLegacyWelcomeDirectory(), isTrue);

          expect((await catalogOf('child'))?.path, '$newPath/sub');
          expect(
            (await catalogOf('child'))?.coverImagePath,
            '$newPath/icon.png',
          );
          expect(await locators(), {'child': '$newPath/sub'});
        });
      }
    });

    // 子コレクション・表紙・storage ref を付け替える前の版で修復を終えた端末。
    group('paths left by an earlier repair', () {
      const enPath = 'library/Getting Started with CharmShelf';

      MediaCollection catalog(String uid, String path, {String? cover}) =>
          MediaCollection()
            ..uid = uid
            ..path = path
            ..title = uid
            ..isCatalog = true
            ..coverImagePath = cover;

      MediaCollection synced(String uid, String path) => MediaCollection()
        ..uid = uid
        ..path = path
        ..title = uid;

      StorageRef storageRef(
        String ownerUid,
        StorageOwnerType type,
        String locator, {
        bool isPrimary = true,
      }) => StorageRef()
        ..uid = 'ref-$ownerUid-$isPrimary'
        ..ownerUid = ownerUid
        ..ownerType = type
        ..sourceType = StorageSourceType.local
        ..locator = locator
        ..normalizedLocator = locator
        ..isPrimary = isPrimary
        ..createdAt = DateTime(2024)
        ..updatedAt = DateTime(2024);

      Future<MediaCollection?> catalogOf(String uid) =>
          isar.mediaCollections.getByUid(uid);

      Future<void> putCatalog(MediaCollection collection) =>
          isar.writeTxn(() => isar.mediaCollections.put(collection));

      Future<Map<String, String>> locators() async => {
        for (final ref in await isar.storageRefs.where().findAll())
          ref.ownerUid: ref.locator,
      };

      Future<Object> snapshot() async => [
        await isar.mediaCollections.where().exportJson(),
        await isar.mediaItems.where().exportJson(),
        await isar.storageRefs.where().exportJson(),
      ];

      Set<String> filesOnDisk() => {
        for (final entity in Directory(
          fileAt('library').path,
        ).listSync(recursive: true))
          p.relative(entity.path, from: directory.path),
      };

      setUp(() async {
        await Directory(fileAt(oldPath).path).rename(fileAt(newPath).path);
        await fileAt('$newPath/sub/deep/page.png').create(recursive: true);
        await isar.writeTxn(() async {
          final parent = (await isar.mediaCollections.getByUid(
            'welcome-catalog',
          ))!;
          parent
            ..path = newPath
            ..coverImagePath = '$newPath/icon.png';
          await isar.mediaCollections.put(parent);
          final icon = (await isar.mediaItems.getByUid('welcome-item'))!;
          icon
            ..path = '$newPath/icon.png'
            ..parentPath = newPath;
          await isar.mediaItems.put(icon);
          await isar.mediaItems.put(
            MediaItem()
              ..uid = 'deep-item'
              ..path = '$newPath/sub/deep/page.png'
              ..parentPath = '$oldPath/sub/deep'
              ..sourceType = MediaSourceType.localCopy,
          );
          await isar.mediaCollections.putAll([
            catalog('child', '$oldPath/sub', cover: '$oldPath/icon.png'),
            catalog(
              'grandchild',
              '$oldPath/sub/deep',
              cover: '$oldPath/sub/deep/page.png',
            ),
            catalog('outside', 'library/Mine', cover: '$oldPath/icon.png'),
          ]);
          await isar.storageRefs.putAll([
            storageRef('welcome-catalog', StorageOwnerType.collection, oldPath),
            storageRef('child', StorageOwnerType.collection, '$oldPath/sub'),
            storageRef(
              'grandchild',
              StorageOwnerType.collection,
              '$oldPath/sub/deep',
            ),
            storageRef(
              'welcome-item',
              StorageOwnerType.item,
              '$oldPath/icon.png',
            ),
            storageRef(
              'deep-item',
              StorageOwnerType.item,
              '$oldPath/sub/deep/page.png',
            ),
          ]);
        });
      });

      Future<void> expectRepaired() async {
        expect((await catalogOf('child'))?.path, '$newPath/sub');
        expect((await catalogOf('grandchild'))?.path, '$newPath/sub/deep');
        expect((await catalogOf('child'))?.coverImagePath, '$newPath/icon.png');
        expect(
          (await catalogOf('grandchild'))?.coverImagePath,
          '$newPath/sub/deep/page.png',
        );
        final outside = await catalogOf('outside');
        expect(outside?.path, 'library/Mine');
        expect(outside?.coverImagePath, '$newPath/icon.png');
        expect(
          (await isar.mediaItems.getByUid('deep-item'))?.parentPath,
          '$newPath/sub/deep',
        );
        expect(await locators(), {
          'welcome-catalog': newPath,
          'child': '$newPath/sub',
          'grandchild': '$newPath/sub/deep',
          'welcome-item': '$newPath/icon.png',
          'deep-item': '$newPath/sub/deep/page.png',
        });
        final refs = await isar.storageRefs.where().findAll();
        expect(refs.every((r) => r.normalizedLocator == r.locator), isTrue);
      }

      test('repoints child collections, covers and storage refs '
          'without touching files', () async {
        final files = filesOnDisk();

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        await expectRepaired();
        expect(filesOnDisk(), files);
      });

      test('changes nothing on the second run', () async {
        expect(await templates.repairStaleWelcomePaths(), isTrue);
        final before = await snapshot();

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect(await snapshot(), before);
      });

      test('rolls back a failed update and retries it later', () async {
        final before = await snapshot();

        expect(
          await templates.repairStaleWelcomePaths(
            beforeCommit: () async => throw StateError('disk full'),
          ),
          isFalse,
        );
        expect(await snapshot(), before);

        expect(await templates.repairStaleWelcomePaths(), isTrue);
        await expectRepaired();
      });

      test('waits while a trashed catalog holds a child destination', () async {
        await putCatalog(
          catalog('blocker', '$newPath/sub')
            ..isTrashed = true
            ..trashRootPath = '$newPath/sub',
        );

        expect(await templates.repairStaleWelcomePaths(), isFalse);

        expect((await catalogOf('child'))?.path, '$oldPath/sub');
        expect((await catalogOf('blocker'))?.path, '$newPath/sub');
        expect((await catalogOf('grandchild'))?.path, '$newPath/sub/deep');

        await isar.writeTxn(() => isar.mediaCollections.deleteByUid('blocker'));
        expect(await templates.repairStaleWelcomePaths(), isTrue);
        await expectRepaired();
      });

      test('uses the English folder when that is the one on disk', () async {
        await Directory(fileAt(newPath).path).rename(fileAt(enPath).path);

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect((await catalogOf('child'))?.path, '$enPath/sub');
        expect((await catalogOf('child'))?.coverImagePath, '$enPath/icon.png');
      });

      test('leaves records whose destination is ambiguous', () async {
        await fileAt('$enPath/sub/deep').create(recursive: true);
        await Directory(fileAt('$enPath/sub').path).create(recursive: true);

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect((await catalogOf('child'))?.path, '$oldPath/sub');
        expect((await locators())['child'], '$oldPath/sub');
      });

      test('leaves records whose files are gone', () async {
        await Directory(fileAt('$newPath/sub').path).delete(recursive: true);

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect((await catalogOf('child'))?.path, '$oldPath/sub');
        final grandchild = await catalogOf('grandchild');
        expect(grandchild?.path, '$oldPath/sub/deep');
        expect(grandchild?.coverImagePath, '$oldPath/sub/deep/page.png');
      });

      test('does nothing while a folder with the old name exists', () async {
        await Directory(fileAt(oldPath).path).create(recursive: true);
        final before = await snapshot();

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect(await snapshot(), before);
      });

      test('replaces a catalog that sync created at the destination', () async {
        final item = (await isar.mediaItems.getByUid('deep-item'))!;
        await isar.writeTxn(() async {
          final found = synced('found-by-sync', '$newPath/sub/deep')
            ..isHidden = true;
          await isar.mediaCollections.put(found);
          await found.items.update(link: [item]);
          await isar.storageRefs.put(
            storageRef(
              'found-by-sync',
              StorageOwnerType.collection,
              '$newPath/sub/deep',
            ),
          );
        });

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect(await catalogOf('found-by-sync'), isNull);
        final grandchild = (await catalogOf('grandchild'))!;
        expect(grandchild.path, '$newPath/sub/deep');
        expect(grandchild.isCatalog, isTrue);
        expect(grandchild.isHidden, isTrue);
        await grandchild.items.load();
        expect(grandchild.items.map((i) => i.uid), ['deep-item']);
        expect((await locators()).containsKey('found-by-sync'), isFalse);
      });

      test('keeps an edited destination over a bare old record', () async {
        final tag = Tag()
          ..key = 'mine'
          ..name = 'mine';
        await isar.writeTxn(() async {
          final bare = (await isar.mediaCollections.getByUid('grandchild'))!
            ..isCatalog = false
            ..coverImagePath = null;
          await isar.mediaCollections.put(bare);
          await isar.tags.put(tag);
          final edited = synced('edited', '$newPath/sub/deep');
          await isar.mediaCollections.put(edited);
          await edited.tags.update(link: [tag]);
        });

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect(await catalogOf('grandchild'), isNull);
        final edited = (await catalogOf('edited'))!;
        expect(edited.path, '$newPath/sub/deep');
        await edited.tags.load();
        expect(edited.tags.map((t) => t.key), ['mine']);
        expect((await locators()).containsKey('grandchild'), isFalse);
      });

      test('keeps both records when both were edited', () async {
        await putCatalog(catalog('other', '$newPath/sub/deep'));

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        expect((await catalogOf('grandchild'))?.path, '$oldPath/sub/deep');
        expect((await catalogOf('other'))?.path, '$newPath/sub/deep');
        expect((await locators())['grandchild'], '$oldPath/sub/deep');
      });

      test('moves a trashed child with its trash root', () async {
        await isar.writeTxn(() async {
          await isar.mediaCollections.put(
            catalog(
                'trashed-child',
                '$oldPath/removed',
                cover: '$oldPath/removed/cover.png',
              )
              ..isTrashed = true
              ..trashRootPath = '$oldPath/removed',
          );
          // 項目のほうは、以前の版の修復で付け替わっている。
          await isar.mediaItems.put(
            trashedItem('trashed-folder', '$newPath/removed'),
          );
        });

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        final child = await catalogOf('trashed-child');
        expect(child?.path, '$newPath/removed');
        expect(child?.trashRootPath, '$newPath/removed');
        expect(child?.coverImagePath, '$newPath/removed/cover.png');
      });

      test('leaves a child trashed with the whole folder untouched', () async {
        await putCatalog(
          catalog(
              'trashed-child',
              '$oldPath/removed',
              cover: '$oldPath/removed/cover.png',
            )
            ..isTrashed = true
            ..trashRootPath = oldPath,
        );

        expect(await templates.repairStaleWelcomePaths(), isTrue);

        final child = await catalogOf('trashed-child');
        expect(child?.path, '$oldPath/removed');
        expect(child?.trashRootPath, oldPath);
        expect(child?.coverImagePath, '$oldPath/removed/cover.png');
      });

      test(
        'repoints a secondary storage ref only when its file exists',
        () async {
          await isar.writeTxn(
            () => isar.storageRefs.putAll([
              storageRef(
                'outside',
                StorageOwnerType.collection,
                '$oldPath/none.png',
                isPrimary: false,
              ),
            ]),
          );

          expect(await templates.repairStaleWelcomePaths(), isTrue);

          expect((await locators())['outside'], '$oldPath/none.png');
          await fileAt('$newPath/none.png').create();
          expect(await templates.repairStaleWelcomePaths(), isTrue);
          expect((await locators())['outside'], '$newPath/none.png');
        },
      );
    });
  });
}

/// Runs [afterMove] once the real move has finished.
class _MoveThenFileService extends FileService {
  _MoveThenFileService(this.afterMove);

  final Future<void> Function() afterMove;

  @override
  Future<Result<void, AppError>> moveEntity(
    String oldRelativePath,
    String newRelativePath,
  ) async {
    final result = await super.moveEntity(oldRelativePath, newRelativePath);
    await afterMove();
    return result;
  }
}

/// The copy at the destination is complete, but the source was not removed.
class _PartialMoveFileService extends FileService {
  _PartialMoveFileService(this.root);

  final String root;

  @override
  Future<Result<void, AppError>> moveEntity(
    String oldRelativePath,
    String newRelativePath,
  ) async {
    await Directory('$root/$newRelativePath').create(recursive: true);
    await for (final file in Directory('$root/$oldRelativePath').list()) {
      final name = file.uri.pathSegments.last;
      await (file as File).copy('$root/$newRelativePath/$name');
    }
    return Result.failure(
      AppError.file('Source could not be removed')
          .withAdditionalData({'moveStarted': true}),
    );
  }
}
