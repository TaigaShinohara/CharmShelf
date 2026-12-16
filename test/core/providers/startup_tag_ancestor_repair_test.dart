import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:private_shelf/app/initialization_flow.dart';
import 'package:private_shelf/core/preferences/app_preferences.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';
import 'package:private_shelf/features/library/data/services/library_database_integrity_service.dart';
import 'package:private_shelf/features/library/data/services/tag_preset_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/reference_migration.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late int facetId;
  late int otherFacetId;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('tag_ancestor_repair_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
        ReferenceMigrationSchema,
      ],
      directory: directory.path,
      name: 'ancestors_${DateTime.now().microsecondsSinceEpoch}',
    );
    await isar.writeTxn(() async {
      facetId = await isar.tagFacets.put(
        TagFacet()
          ..name = '場所'
          ..createdAt = DateTime(2024),
      );
      otherFacetId = await isar.tagFacets.put(
        TagFacet()
          ..name = '人'
          ..createdAt = DateTime(2024),
      );
    });
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<void> putTag(
    int id,
    int? parentId,
    List<int> ancestorIds, {
    int? facet,
    int level = 100,
  }) => isar.writeTxn(
    () => isar.tags.put(
      Tag()
        ..id = id
        ..key = 'tag-$id'
        ..name = 'tag-$id'
        ..facetId = facet ?? facetId
        ..parentId = parentId
        ..level = level
        ..ancestorIds = ancestorIds,
    ),
  );

  Future<Map<int, List<int>>> storedAncestors() async => {
    for (final tag in await isar.tags.where().findAll())
      tag.id: tag.ancestorIds,
  };

  /// 1 > 2 > 3 > 4 の階層を、指定した祖先の値で保存する。
  Future<void> putChain(
    List<int> second,
    List<int> third,
    List<int> fourth,
  ) async {
    await putTag(1, null, [], level: 100);
    await putTag(2, 1, second, level: 101);
    await putTag(3, 2, third, level: 102);
    await putTag(4, 3, fourth, level: 103);
  }

  const correct = {
    1: <int>[],
    2: [1],
    3: [2, 1],
    4: [3, 2, 1],
  };

  Future<int?> launch(int storedVersion) async {
    SharedPreferences.setMockInitialValues({
      AppPreferences.startupMaintenanceVersionKey: storedVersion,
      AppPreferences.restorePromptHandledKey: true,
      AppPreferences.onboardingCompletedKey: true,
    });
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        freshStartRecoveryRunnerProvider.overrideWithValue(() async => false),
        sharedPreferencesProvider.overrideWith(
          (ref) async => SharedPreferences.getInstance(),
        ),
        storageClearRecoveryEnabledProvider.overrideWithValue(false),
        operationRecoveryEnabledProvider.overrideWithValue(false),
        isarProvider.overrideWith((ref) async => isar),
      ],
    );
    addTearDown(container.dispose);
    await container.read(initializationFlowAsyncProvider.future);
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(AppPreferences.startupMaintenanceVersionKey);
  }

  group('起動時の保守', () {
    for (final (name, third, fourth) in [
      ('ルートが先頭の逆向き', [1, 2], [1, 2, 3]),
      ('ルートが欠けた途中まで', [2], [3, 2]),
    ]) {
      test('$name の祖先を直し、書き出せるようにする', () async {
        await putChain([1], third, fourth);
        await expectLater(
          TagPresetService(isar).exportPresetsAsJsonString(),
          throwsA(
            predicate<Object>((e) => '$e'.contains('inconsistent ancestor')),
          ),
        );

        expect(await launch(2), 3);

        expect(await storedAncestors(), correct);
        await TagPresetService(isar).exportPresetsAsJsonString();
        // 祖先での絞り込みに使う索引なしの検索でも、ルートから全員が見つかる。
        final underRoot = await isar.tags
            .filter()
            .ancestorIdsElementEqualTo(1)
            .idProperty()
            .findAll();
        expect(underRoot, unorderedEquals([2, 3, 4]));
      });
    }

    test('保守済みの端末では再実行しない', () async {
      await putChain([1], [1, 2], [1, 2, 3]);
      final before = await storedAncestors();

      expect(await launch(3), 3);

      expect(await storedAncestors(), before);
    });

    test('途中の参照移行が持つタグは残し、移行が終わった後の起動で直す', () async {
      await putChain([1], [1, 2], [1, 2, 3]);
      final record = ReferenceMigration()
        ..key = 'pending'
        ..snapshot = jsonEncode({
          'before': {
            'tags': [
              {'id': 3},
            ],
          },
        });
      await isar.writeTxn(() => isar.referenceMigrations.put(record));

      expect(await launch(2), 2);
      expect((await storedAncestors())[3], [1, 2]);
      expect((await storedAncestors())[4], [3, 2, 1]);

      record.committed = true;
      await isar.writeTxn(() => isar.referenceMigrations.put(record));

      expect(await launch(2), 3);
      expect(await storedAncestors(), correct);
    });
  });

  group('LibraryDatabaseIntegrityService.repairTagAncestors', () {
    Future<bool> repair() =>
        LibraryDatabaseIntegrityService(isar).repairTagAncestors();

    test('循環と、循環へ続くタグは書き換えない', () async {
      await putTag(1, 2, [7]);
      await putTag(2, 1, [8]);
      await putTag(3, 2, [9]);
      final before = await storedAncestors();

      expect(await repair(), isTrue);

      expect(await storedAncestors(), before);
    });

    test('親が欠けたタグと、その子孫は書き換えない', () async {
      await putTag(2, 999, [999, 5]);
      await putTag(3, 2, [999]);
      final before = await storedAncestors();

      expect(await repair(), isTrue);

      expect(await storedAncestors(), before);
    });

    test('親と種類が違うタグは書き換えない', () async {
      await putTag(1, null, []);
      await putTag(2, 1, [42], facet: otherFacetId);
      final before = await storedAncestors();

      expect(await repair(), isTrue);

      expect(await storedAncestors(), before);
    });

    test('祖先以外の項目は変えない', () async {
      await putTag(1, null, [], level: 100);
      await putTag(2, 1, [], level: 7);
      final before = await isar.tags.where().exportJson();

      expect(await repair(), isTrue);

      before.firstWhere((tag) => tag['id'] == 2)['ancestorIds'] = [1];
      expect(await isar.tags.where().exportJson(), before);
    });

    test('先に始まっていた別の更新を、古い値で上書きしない', () async {
      await putChain([1], [1, 2], [1, 2, 3]);
      final edit = isar.writeTxn(() async {
        final tag = (await isar.tags.get(3))!
          ..name = '変更後'
          ..parentId = 1;
        await isar.tags.put(tag);
      });
      final repaired = repair();

      await edit;
      expect(await repaired, isTrue);

      final tag = (await isar.tags.get(3))!;
      expect(tag.name, '変更後');
      expect(tag.parentId, 1);
      expect(tag.ancestorIds, [1]);
      expect((await isar.tags.get(4))!.ancestorIds, [3, 1]);
    });

    test('読み書きに失敗したら false を返す', () async {
      final service = LibraryDatabaseIntegrityService(isar);
      await isar.close();

      expect(await service.repairTagAncestors(), isFalse);
    });
  });
}
