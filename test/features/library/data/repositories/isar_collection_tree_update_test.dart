import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/application/use_cases/archive_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/repositories/isar_tag_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

MediaItem _item(
  String uid,
  String path, {
  MediaType type = MediaType.file,
  bool trashed = false,
}) => MediaItem()
  ..uid = uid
  ..path = path
  ..parentPath = p.dirname(path) == 'library' ? null : p.dirname(path)
  ..sourceType = MediaSourceType.localCopy
  ..type = type
  ..isTrashed = trashed;

MediaCollection _collection(String uid, String path) => MediaCollection()
  ..uid = uid
  ..path = path
  ..title = p.basename(path)
  ..type = CollectionType.folder;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late int rootId;

  Future<MediaItem> item(String path, {bool trashed = false}) async =>
      (await isar.mediaItems
          .where()
          .pathEqualTo(path)
          .filter()
          .isTrashedEqualTo(trashed)
          .findFirst())!;

  Future<MediaCollection> collection(String path) async =>
      (await isar.mediaCollections.where().pathEqualTo(path).findFirst())!;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('collection_tree_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'tree_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    await isar.writeTxn(() async {
      await isar.mediaItems.putAll([
        _item('own', 'library/A', type: MediaType.folder),
        _item('child', 'library/A/1.jpg'),
        _item('nested-folder', 'library/A/B', type: MediaType.folder),
        _item('nested', 'library/A/B/2.jpg'),
        _item('trashed', 'library/A/3.jpg', trashed: true),
        _item('sibling', 'library/AB/4.jpg'),
      ]);
      await isar.mediaCollections.putAll([
        _collection('root', 'library/A'),
        _collection('nested-col', 'library/A/B'),
        _collection('sibling-col', 'library/AB'),
      ]);
    });
    rootId = (await collection('library/A')).id;
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  test(
    'parent changes preserve individually hidden descendants and their covers',
    () async {
      final useCase = ToggleHiddenUseCase(repository);
      final child = await item('library/A/1.jpg');
      await useCase.call(item: child, isHidden: true);
      for (final hidden in [true, false]) {
        final result = await useCase.call(
          collection: await collection('library/A'),
          isHidden: hidden,
        );
        expect(result.isSuccess, isTrue);
      }
      expect((await item('library/A/1.jpg')).isHidden, isTrue);
      expect((await item('library/A/B/2.jpg')).isHidden, isFalse);
    },
  );

  test('棚を非表示にすると、中の棚・項目・ごみ箱の子孫・フォルダ項目がそろって変わる', () async {
    final result = await ToggleHiddenUseCase(repository)
        .call(collection: await collection('library/A'), isHidden: true);

    expect(result.isSuccess, isTrue);
    expect((await collection('library/A')).isHidden, isTrue);
    expect((await collection('library/A/B')).isHidden, isTrue);
    expect((await item('library/A')).isHidden, isTrue);
    expect((await item('library/A/1.jpg')).isHidden, isTrue);
    expect((await item('library/A/B/2.jpg')).isHidden, isTrue);
    expect((await item('library/A/3.jpg', trashed: true)).isHidden, isTrue);
    // 名前が前方一致するだけの隣のフォルダは変えない。
    expect((await collection('library/AB')).isHidden, isFalse);
    expect((await item('library/AB/4.jpg')).isHidden, isFalse);
  });

  test('棚をアーカイブすると、中身もそろってアーカイブされる', () async {
    final result = await ArchiveMediaItemUseCase(repository)
        .call(collection: await collection('library/A'), isArchived: true);

    expect(result.isSuccess, isTrue);
    expect((await collection('library/A/B')).isArchived, isTrue);
    expect((await item('library/A/B/2.jpg')).isArchived, isTrue);
    expect((await item('library/AB/4.jpg')).isArchived, isFalse);
  });

  test('途中で一件でも書けなければ、棚も中身も何も変えずに失敗を返す', () async {
    final result = await repository.updateCollectionTree(
      rootId,
      changeCollection: (current) => current.isHidden = true,
      changeItem: (current) {
        if (current.path == 'library/A/B/2.jpg') {
          throw StateError('write failed');
        }
        current.isHidden = true;
      },
    );

    expect(result.isFailure, isTrue);
    expect((await collection('library/A')).isHidden, isFalse);
    expect((await collection('library/A/B')).isHidden, isFalse);
    expect((await item('library/A/1.jpg')).isHidden, isFalse);
  });

  test('パスを変える変更は受け付けない', () async {
    final result = await repository.updateCollectionTree(
      rootId,
      changeCollection: (current) => current.path = '${current.path}-x',
      changeItem: (current) {},
    );

    expect(result.isFailure, isTrue);
    expect(
      await isar.mediaCollections.where().pathEqualTo('library/A').count(),
      1,
    );
  });

  test('棚が削除済みなら、中身を変えずに失敗を返す', () async {
    await isar.writeTxn(() => isar.mediaCollections.delete(rootId));

    final result = await repository.updateCollectionTree(
      rootId,
      changeCollection: (current) => current.isHidden = true,
      changeItem: (current) => current.isHidden = true,
    );

    expect(result.isFailure, isTrue);
    expect((await item('library/A/1.jpg')).isHidden, isFalse);
  });

  group('チャームの削除', () {
    test('子のあるチャームは、リポジトリから直接消そうとしても消さない', () async {
      final tags = IsarTagRepository(isar);
      late Tag parent;
      await isar.writeTxn(() async {
        parent = Tag()
          ..key = '1:parent'
          ..name = 'parent'
          ..facetId = 1;
        await isar.tags.put(parent);
        await isar.tags.put(
          Tag()
            ..key = '1:child'
            ..name = 'child'
            ..facetId = 1
            ..parentId = parent.id
            ..ancestorIds = [parent.id],
        );
      });

      final result = await tags.delete(parent.id);

      expect(result.isFailure, isTrue);
      expect(await isar.tags.get(parent.id), isNotNull);
    });

    test('子の有無を確かめられないときは消さない', () async {
      final tags = _UnreadableChildrenTagRepository(isar);
      final parent = Tag()
        ..key = '1:lonely'
        ..name = 'lonely'
        ..facetId = 1;
      await isar.writeTxn(() => isar.tags.put(parent));

      final result = await DeleteTagUseCase(Future.value(tags))
          .invoke(parent.id);

      expect(result.isFailure, isTrue);
      expect(await isar.tags.get(parent.id), isNotNull);
    });
  });
}

class _UnreadableChildrenTagRepository extends IsarTagRepository {
  _UnreadableChildrenTagRepository(super.isar);

  @override
  Future<Result<List<Tag>, AppError>> getChildren(int parentId) async =>
      Result.failure(AppError.database('read failed'));
}
