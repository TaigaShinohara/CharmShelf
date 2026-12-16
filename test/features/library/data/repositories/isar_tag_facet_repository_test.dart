import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_facet_repository.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

void main() {
  late Isar isar;
  late Directory tempDir;
  late IsarTagFacetRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('facet_repo_test_');
    isar = await Isar.open(
      [TagFacetSchema, TagSchema],
      directory: tempDir.path,
      name: 'facet_repo_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarTagFacetRepository(isar);
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  TagFacet facet(String name, {int? colorValue}) => TagFacet()
    ..name = name
    ..colorValue = colorValue
    ..createdAt = DateTime(2026);

  Future<Map<int, String>> names() async => {
    for (final value in await isar.tagFacets.where().findAll())
      value.id: value.name,
  };

  test('同名の新しい Facet は保存せず、既存の Facet を残す', () async {
    final original = facet('Genre', colorValue: 1);
    expect((await repository.save(original)).isSuccess, isTrue);

    final result = await repository.save(facet('Genre', colorValue: 2));

    expect(result.errorOrNull?.category, ErrorCategory.validation);
    expect(await names(), {original.id: 'Genre'});
    expect((await isar.tagFacets.get(original.id))?.colorValue, 1);
  });

  test('別の Facet の名前への改名は失敗し、両方を残す', () async {
    final first = facet('Genre');
    final second = facet('Author');
    await repository.save(first);
    await repository.save(second);

    final result = await repository.save(second..name = 'Genre');

    expect(result.errorOrNull?.category, ErrorCategory.validation);
    expect(await names(), {first.id: 'Genre', second.id: 'Author'});
  });

  test('updateAll は衝突があれば、1件も書き換えない', () async {
    final first = facet('Genre');
    final second = facet('Author');
    final third = facet('Status');
    await repository.save(first);
    await repository.save(second);
    await repository.save(third);

    final result = await repository.updateAll({
      second.id: (current) => current.name = 'Creator',
      third.id: (current) => current.name = 'Genre',
    });

    expect(result.errorOrNull?.category, ErrorCategory.validation);
    expect(await names(), {
      first.id: 'Genre',
      second.id: 'Author',
      third.id: 'Status',
    });
  });

  test('同じ Facet の上書き保存はできる', () async {
    final original = facet('Genre');
    await repository.save(original);

    final result = await repository.save(original..colorValue = 3);

    expect(result.isSuccess, isTrue);
    expect((await isar.tagFacets.get(original.id))?.colorValue, 3);
  });

  test('同時に作成しても、片方だけが成功して記録は消えない', () async {
    final useCase = CreateTagFacetUseCase(Future.value(repository));

    final results = await Future.wait([
      useCase.invoke('Genre', sortOrder: 0),
      useCase.invoke('Genre', sortOrder: 0),
    ]);

    final created = results.where((result) => result.isSuccess).toList();
    expect(created, hasLength(1));
    expect((await names()).keys, [created.single.dataOrNull!.id]);
  });
}
