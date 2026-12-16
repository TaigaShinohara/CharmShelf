import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_facet_repository.dart';
import 'package:private_shelf/features/library/data/repositories/tag_facet_repository_provider.dart';
import 'package:private_shelf/features/library/data/services/tag_preset_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/presentation/providers/tag_facet_view_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late Isar isar;
  late IsarTagFacetRepository repository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('stale_facet_');
    isar = await Isar.open(
      [MediaCollectionSchema, MediaItemSchema, TagSchema, TagFacetSchema],
      directory: tempDirectory.path,
      name: 'stale_facet_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarTagFacetRepository(isar);
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  Future<TagFacet> createFacet(String name, {int sortOrder = 0}) async {
    final facet = TagFacet()
      ..name = name
      ..colorValue = 1
      ..sortOrder = sortOrder
      ..createdAt = DateTime(2026);
    expect((await repository.save(facet)).isSuccess, isTrue);
    return (await isar.tagFacets.get(facet.id))!;
  }

  // 画面が Facet を読んだ後の、別の処理の更新。
  Future<void> change(int id, void Function(TagFacet current) apply) =>
      isar.writeTxn(() async {
        final current = (await isar.tagFacets.get(id))!;
        apply(current);
        await isar.tagFacets.put(current);
      });

  group('Facet の編集', () {
    UpdateTagFacetUseCase useCase() =>
        UpdateTagFacetUseCase(Future.value(repository));

    test('改名は、画面を開いた後に変わった色と並び順を消さない', () async {
      final shown = await createFacet('Genre');
      await change(
        shown.id,
        (current) => current
          ..colorValue = 2
          ..sortOrder = 5,
      );

      final result = await useCase().invoke(
        shown,
        name: 'Style',
        colorValue: shown.colorValue,
      );

      expect(result.isSuccess, isTrue);
      final saved = (await isar.tagFacets.get(shown.id))!;
      expect(saved.name, 'Style');
      expect(saved.colorValue, 2);
      expect(saved.sortOrder, 5);
    });

    test('色の変更は、画面を開いた後の改名を消さない', () async {
      final shown = await createFacet('Genre');
      await change(shown.id, (current) => current.name = 'Style');

      final result = await useCase().invoke(
        shown,
        name: shown.name,
        colorValue: 3,
      );

      expect(result.isSuccess, isTrue);
      final saved = (await isar.tagFacets.get(shown.id))!;
      expect(saved.name, 'Style');
      expect(saved.colorValue, 3);
    });

    test('画面を開いた後に削除された Facet は復活させず、失敗を返す', () async {
      final shown = await createFacet('Genre');
      await isar.writeTxn(() => isar.tagFacets.delete(shown.id));

      final result = await useCase().invoke(
        shown,
        name: 'Style',
        colorValue: shown.colorValue,
      );

      expect(result.isFailure, isTrue);
      expect(await isar.tagFacets.count(), 0);
      expect(shown.name, 'Genre');
    });
  });

  group('Facet の並べ替え', () {
    Future<void> reorder(List<TagFacet> ordered) async {
      final container = ProviderContainer(
        overrides: [
          tagFacetRepositoryProvider.overrideWith((ref) async => repository),
        ],
      );
      final subscription = container.listen(
        tagFacetListViewModelProvider,
        (_, _) {},
      );
      try {
        await container
            .read(tagFacetListViewModelProvider.notifier)
            .reorderFacets(ordered);
      } finally {
        subscription.close();
        container.dispose();
      }
    }

    test('一覧を読んだ後の改名と色の変更を消さない', () async {
      final first = await createFacet('Genre');
      final second = await createFacet('Author', sortOrder: 1);
      await change(
        first.id,
        (current) => current
          ..name = 'Style'
          ..colorValue = 2,
      );

      await reorder([second, first]);

      final savedFirst = (await isar.tagFacets.get(first.id))!;
      expect(savedFirst.name, 'Style');
      expect(savedFirst.colorValue, 2);
      expect(savedFirst.sortOrder, 1);
      expect((await isar.tagFacets.get(second.id))!.sortOrder, 0);
    });

    test('一覧を読んだ後に削除された Facet は復活させず、残りを並べ替える', () async {
      final first = await createFacet('Genre');
      final deleted = await createFacet('Status', sortOrder: 1);
      final last = await createFacet('Author', sortOrder: 2);
      await isar.writeTxn(() => isar.tagFacets.delete(deleted.id));

      await reorder([last, deleted, first]);

      expect(await isar.tagFacets.get(deleted.id), isNull);
      expect((await isar.tagFacets.get(last.id))!.sortOrder, 0);
      expect((await isar.tagFacets.get(first.id))!.sortOrder, 2);
    });
  });

  group('チャームのプリセット', () {
    /// 書き込みトランザクションを握ったまま [action] を始め、[concurrent] を書いてから
    /// 手放す。トランザクションの外で読んでから書く実装では、[action] は
    /// [concurrent] より前の内容を読む。
    Future<T> race<T>(
      Future<T> Function() action,
      Future<void> Function() concurrent,
    ) async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final blocker = isar.writeTxn(() async {
        entered.complete();
        await release.future;
        await concurrent();
      });
      await entered.future;
      final running = action();
      // 解放を待つ間に失敗しても、下で受け取る。
      running.ignore();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      release.complete();
      await blocker;
      return running;
    }

    test('取り込みの間に作られた同名の Facet を置き換えない', () async {
      late int facetId;

      final result = await race(
        () =>
            TagPresetService(isar)
                .importPresetsFromSimplifiedText('[Genre]\nFantasy'),
        () async {
          facetId = await isar.tagFacets.put(
            TagFacet()
              ..name = 'Genre'
              ..colorValue = 7
              ..createdAt = DateTime(2026),
          );
        },
      );

      final facets = await isar.tagFacets.where().findAll();
      expect(facets.map((facet) => facet.id), [facetId]);
      expect(facets.single.colorValue, 7);
      final tag = (await isar.tags.where().findAll()).single;
      expect(tag.facetId, facetId);
      expect(result.createdFacetCount, 0);
      expect(result.skippedFacetCount, 1);
      expect(result.createdTagCount, 1);
    });

    test('取り込みの間に作られた同じチャームは残し、残りを取り込む', () async {
      final facet = await createFacet('Genre');
      late int tagId;

      final result = await race(
        () =>
            TagPresetService(isar)
                .importPresetsFromSimplifiedText('[Genre]\nFantasy\nMystery'),
        () async {
          tagId = await isar.tags.put(
            Tag()
              ..key = Tag.buildKey(facet.id, 'Fantasy')
              ..name = 'Fantasy'
              ..facetId = facet.id
              ..colorValue = 7,
          );
        },
      );

      final tags = {
        for (final tag in await isar.tags.where().findAll()) tag.name: tag,
      };
      expect(tags.keys, unorderedEquals(['Fantasy', 'Mystery']));
      expect(tags['Fantasy']!.id, tagId);
      expect(tags['Fantasy']!.colorValue, 7);
      expect(result.createdTagCount, 1);
      expect(result.skippedTagCount, 1);
    });

    test('標準セットの作成中に削除された Facet を指すチャームを作らない', () async {
      var done = false;
      final running = TagPresetService(isar)
          .createStandardPresets()
          .whenComplete(() => done = true);
      running.ignore();

      // 書き込みの合間があるかぎり、チャームができる前の Facet を削除する。
      var deleted = 0;
      while (!done) {
        await isar.writeTxn(() async {
          if (await isar.tags.count() == 0 &&
              await isar.tagFacets.deleteByName('ジャンル')) {
            deleted++;
          }
        });
      }
      expect(await running, greaterThan(0));

      final facetIds = {
        for (final facet in await isar.tagFacets.where().findAll()) facet.id,
      };
      final orphans = [
        for (final tag in await isar.tags.where().findAll())
          if (!facetIds.contains(tag.facetId)) tag.name,
      ];
      expect(orphans, isEmpty, reason: '途中で削除した回数: $deleted');
    });
  });
}
