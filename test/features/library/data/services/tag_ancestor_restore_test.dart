import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/services/local_storage_manager.dart';
import 'package:private_shelf/features/library/data/services/library_backup_database.dart';
import 'package:private_shelf/features/library/data/services/sidecar_metadata_service.dart';
import 'package:private_shelf/features/library/data/services/tag_preset_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Isar isar;
  late Directory tempDir;
  late LocalStorageManager storageManager;
  late SidecarMetadataService service;
  late int facetId;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('tag_ancestor_restore_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => call.method == 'getApplicationDocumentsDirectory'
              ? tempDir.path
              : null,
        );
    isar = await Isar.open(
      [
        MediaItemSchema,
        MediaCollectionSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
        ViewingHistorySchema,
      ],
      directory: tempDir.path,
      name: 'tag_ancestor_${DateTime.now().microsecondsSinceEpoch}',
    );
    storageManager = LocalStorageManager();
    service = SidecarMetadataService(isar, storageManager);
    final facet = TagFacet()
      ..name = 'Place'
      ..sortOrder = 0
      ..createdAt = DateTime.utc(2026);
    facetId = await isar.writeTxn(() => isar.tagFacets.put(facet));
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await isar.close(deleteFromDisk: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  const names = ['root', 'child', 'grandchild', 'leaf'];

  Map<String, dynamic> record(String name) {
    final depth = names.indexOf(name);
    return {
      'key': Tag.buildKey(facetId, name),
      'name': name,
      'facetId': facetId,
      'parentKey': depth == 0 ? null : Tag.buildKey(facetId, names[depth - 1]),
      'level': 100 + depth,
    };
  }

  Future<void> writeSidecar(
    List<Map<String, dynamic>> tags, {
    int version = 2,
    List<Map<String, dynamic>> collections = const [],
  }) async {
    final file = await storageManager.getMetadataFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({
        'version': version,
        'tags': tags,
        'collections': collections,
        'mediaItems': <Object>[],
      }),
    );
  }

  Future<Tag> tagNamed(String name) async =>
      (await isar.tags.filter().nameEqualTo(name).findFirst())!;

  /// 親が先頭、ルートが末尾であることを、全ての段で確かめる。
  Future<void> expectParentFirst() async {
    final ids = [for (final name in names) (await tagNamed(name)).id];
    for (var depth = 0; depth < names.length; depth++) {
      final tag = await tagNamed(names[depth]);
      expect(tag.parentId, depth == 0 ? null : ids[depth - 1]);
      expect(
        tag.ancestorIds,
        ids.take(depth).toList().reversed.toList(),
        reason: names[depth],
      );
    }
  }

  group('サイドカーの復元', () {
    test('親から順に並ぶ階層の祖先は、親が先頭でルートが末尾になる', () async {
      await writeSidecar([for (final name in names) record(name)]);

      expect((await service.importMetadata()).isSuccess, isTrue);

      await expectParentFirst();
    });

    test('子が親より先に並んでいても、祖先はルートまで揃う', () async {
      await writeSidecar([for (final name in names.reversed) record(name)]);

      expect((await service.importMetadata()).isSuccess, isTrue);

      await expectParentFirst();
    });

    test('復元した階層のチャームを書き出せる', () async {
      await writeSidecar([for (final name in names) record(name)]);
      expect((await service.importMetadata()).isSuccess, isTrue);

      final export = await TagPresetService(isar).exportPresetsAsJsonString();

      expect(export.jsonString, contains('leaf'));
    });

    test('既存の親の祖先が逆向きでも、子の祖先は親子関係から決まる', () async {
      final tags = <Tag>[];
      await isar.writeTxn(() async {
        for (final name in names.take(3)) {
          final tag = Tag()
            ..key = Tag.buildKey(facetId, name)
            ..name = name
            ..facetId = facetId
            ..parentId = tags.isEmpty ? null : tags.last.id
            ..ancestorIds = [for (final ancestor in tags) ancestor.id];
          await isar.tags.put(tag);
          tags.add(tag);
        }
      });
      await writeSidecar([for (final name in names) record(name)]);

      expect(
        (await service.importMetadata(preserveExistingTags: true)).isSuccess,
        isTrue,
      );

      final ids = [for (final tag in tags) tag.id];
      expect((await tagNamed('leaf')).ancestorIds, ids.reversed.toList());
    });

    test('v1 の数値 parentId でも、子が先に並ぶ階層を復元できる', () async {
      // 空の DB では並び順に 1 から採番される。
      await writeSidecar([
        for (final (index, name) in names.reversed.indexed)
          {
            'key': Tag.buildKey(facetId, name),
            'name': name,
            'facetId': facetId,
            if (name != names.first) 'parentId': index + 2,
          },
      ], version: 1);

      expect((await service.importMetadata()).isSuccess, isTrue);

      await expectParentFirst();
    });

    test('通常の同期で棚のために作り直す階層も、親が先頭になる', () async {
      final root = await storageManager.getRootDirectory();
      await Directory(p.join(root.path, 'folders/trip'))
          .create(recursive: true);
      await writeSidecar(
        [for (final name in names.reversed) record(name)],
        collections: [
          {
            'uid': 'trip',
            'relativePath': 'folders/trip',
            'tagKeys': [Tag.buildKey(facetId, 'leaf')],
          },
        ],
      );

      expect(
        (await service.importMetadata(keepExistingRecords: true)).isSuccess,
        isTrue,
      );

      await expectParentFirst();
    });
  });

  group('バックアップの復元', () {
    Future<void> mergeHierarchy(Iterable<String> order) async {
      final document = await LibraryBackupDatabase(isar).snapshot();
      document['files'] = <Map<String, dynamic>>[];
      document['tags'] = [
        for (final name in order)
          {
            ...record(name)..remove('facetId'),
            'facetName': 'Place',
            'colorValue': null,
            'usageCount': 0,
            'isHidden': false,
            'createdAt': DateTime.utc(2026).toIso8601String(),
          },
      ];
      await LibraryBackupDatabase(isar).merge(document, (path) => path);
    }

    test('復元した階層の祖先は、親が先頭でルートが末尾になる', () async {
      await mergeHierarchy(names);

      await expectParentFirst();
    });

    test('子が親より先に並んでいても同じになる', () async {
      await mergeHierarchy(names.reversed);

      await expectParentFirst();
    });

    test('復元した階層のチャームを書き出せる', () async {
      await mergeHierarchy(names);

      final export = await TagPresetService(isar).exportPresetsAsJsonString();

      expect(export.jsonString, contains('leaf'));
    });
  });
}
