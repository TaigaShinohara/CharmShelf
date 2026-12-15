import 'dart:convert';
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

    File fileAt(String relativePath) =>
        File('${directory.path}/$relativePath');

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
        [MediaCollectionSchema, MediaItemSchema, TagSchema, TagFacetSchema],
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
      final collection = (await isar.mediaCollections.where().findAll())
          .single;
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
      expect(items.map((i) => i.path).toSet(), {
        oldPath,
        '$oldPath/icon.png',
      });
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
  });

  for (final locale in [
    (
      code: 'ja',
      facet: 'コンテンツタイプ',
      otherFacet: 'ジャンル',
      current: '音声カタログ',
      legacy: '音声チェイン',
    ),
    (
      code: 'en',
      facet: 'Content type',
      otherFacet: 'Genre',
      current: 'Audio catalog',
      legacy: 'Audio chain',
    ),
  ]) {
    group('Welcome catalog charms (${locale.code})', () {
      late Directory directory;
      late Isar isar;
      late TemplateCollectionService templates;

      setUp(() async {
        directory = await Directory.systemTemp.createTemp('chain_templates_');
        PrivateStorageService.resetForTesting();
        SharedPreferences.setMockInitialValues({'app_locale': locale.code});
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => directory.path,
            );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(
              'flutter/assets',
              (_) async => ByteData.sublistView(
                Uint8List.fromList(utf8.encode('sample asset')),
              ),
            );
        isar = await Isar.open(
          [MediaCollectionSchema, MediaItemSchema, TagSchema, TagFacetSchema],
          directory: directory.path,
          name: 'chain_templates_${DateTime.now().microsecondsSinceEpoch}',
        );
        templates = TemplateCollectionService(isar, FileService());
      });

      tearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler('flutter/assets', null);
        PrivateStorageService.resetForTesting();
        await isar.close(deleteFromDisk: true);
        if (directory.existsSync()) await directory.delete(recursive: true);
      });

      Future<Tag> createCharm(String name, {String? facetName}) async {
        final category = facetName ?? locale.facet;
        var facet = await isar.tagFacets
            .filter()
            .nameEqualTo(category)
            .findFirst();
        return isar.writeTxn(() async {
          if (facet == null) {
            facet = TagFacet()
              ..name = category
              ..createdAt = DateTime.utc(2024, 1, 1);
            await isar.tagFacets.put(facet!);
          }
          final tag = Tag()
            ..name = name
            ..facetId = facet!.id
            ..key = Tag.buildKey(facet!.id, name)
            ..colorValue = 0xFF123456
            ..isHidden = true
            ..usageCount = 5
            ..createdAt = DateTime.utc(2024, 2, 3);
          await isar.tags.put(tag);
          return tag;
        });
      }

      Future<List<int>> audioCharmIds() async {
        final audio = await isar.mediaCollections
            .filter()
            .pathEqualTo('library/digital_shelf_life.mp3')
            .findFirst();
        expect(audio, isNotNull);
        await audio!.tags.load();
        return audio.tags.map((tag) => tag.id).toList();
      }

      test(
        'new charm is attached once and repeated creation keeps one assignment',
        () async {
          final current = await createCharm(locale.current);
          final before = _tagSnapshot((await isar.tags.get(current.id))!);

          expect((await templates.createWelcomeCollection()).isSuccess, isTrue);
          expect(await audioCharmIds(), [current.id]);
          expect((await templates.createWelcomeCollection()).isSuccess, isTrue);
          expect(await audioCharmIds(), [current.id]);
          expect(await isar.tags.count(), 1);
          expect(_tagSnapshot((await isar.tags.get(current.id))!), before);
        },
      );

      test(
        'legacy charm remains unchanged and is used without creating a new charm',
        () async {
          final legacy = await createCharm(locale.legacy);
          final before = _tagSnapshot((await isar.tags.get(legacy.id))!);
          final saved = MediaCollection()
            ..path = 'library/my-records'
            ..title = 'My saved records'
            ..notes = 'Keep my own names and content'
            ..isCatalog = true;
          await isar.writeTxn(() async {
            await isar.mediaCollections.put(saved);
            saved.tags.add(legacy);
            await saved.tags.save();
          });

          expect((await templates.createWelcomeCollection()).isSuccess, isTrue);
          expect(await audioCharmIds(), [legacy.id]);
          expect(await isar.tags.count(), 1);
          expect(_tagSnapshot((await isar.tags.get(legacy.id))!), before);
          final preserved = (await isar.mediaCollections.get(saved.id))!;
          expect(preserved.title, 'My saved records');
          expect(preserved.notes, 'Keep my own names and content');
          await preserved.tags.load();
          expect(preserved.tags.map((tag) => tag.id), [legacy.id]);
        },
      );

      test(
        'when both names exist the current name wins with one assignment',
        () async {
          final legacy = await createCharm(locale.legacy);
          final current = await createCharm(locale.current);
          final before = [
            _tagSnapshot((await isar.tags.get(legacy.id))!),
            _tagSnapshot((await isar.tags.get(current.id))!),
          ];

          expect((await templates.createWelcomeCollection()).isSuccess, isTrue);
          expect(await audioCharmIds(), [current.id]);
          expect(await isar.tags.count(), 2);
          expect([
            _tagSnapshot((await isar.tags.get(legacy.id))!),
            _tagSnapshot((await isar.tags.get(current.id))!),
          ], before);
        },
      );

      test('same legacy name in another category is not assigned', () async {
        final unrelated = await createCharm(
          locale.legacy,
          facetName: locale.otherFacet,
        );
        final current = await createCharm(locale.current);
        final before = _tagSnapshot((await isar.tags.get(unrelated.id))!);

        expect((await templates.createWelcomeCollection()).isSuccess, isTrue);
        expect(await audioCharmIds(), [current.id]);
        expect(_tagSnapshot((await isar.tags.get(unrelated.id))!), before);
      });
    });
  }
}

List<Object?> _tagSnapshot(Tag tag) => [
  tag.id,
  tag.key,
  tag.name,
  tag.facetId,
  tag.parentId,
  tag.level,
  [...tag.ancestorIds],
  tag.colorValue,
  tag.usageCount,
  tag.isHidden,
  tag.createdAt.microsecondsSinceEpoch,
];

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
      AppError.file(
        'Source could not be removed',
      ).withAdditionalData({'moveStarted': true}),
    );
  }
}
