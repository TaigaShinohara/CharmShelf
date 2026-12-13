import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/application/use_cases/restore_trashed_media_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

class _Files extends Mock implements FileService {}

class _Journal extends Mock implements OperationJournalService {}

class _Entry extends Fake implements OperationJournalEntry {}

MediaItem _item(
  String uid,
  String path, {
  MediaType type = MediaType.file,
  String? trashRootPath,
  bool trashRoot = false,
  String? trashPath,
}) => MediaItem()
  ..uid = uid
  ..path = path
  ..parentPath = path.split('/').length > 2
      ? path.substring(0, path.lastIndexOf('/'))
      : null
  ..type = type
  ..isTrashed = trashRootPath != null
  ..isTrashRoot = trashRoot
  ..trashRootPath = trashRootPath
  ..trashPath = trashPath;

void main() {
  setUpAll(() => registerFallbackValue(_Entry()));
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;
  late RestoreTrashedMediaUseCase restore;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('folder_move_trash_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'move_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    final journal = _Journal();
    when(() => journal.readAll()).thenAnswer((_) async => []);
    when(() => journal.write(any())).thenAnswer((_) async {});
    when(() => journal.remove(any())).thenAnswer((_) async {});
    when(() => files.restoreStagedDeletion(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.managedEntityExists(any()))
        .thenAnswer((_) async => Result.success(true));
    restore = RestoreTrashedMediaUseCase(
      files,
      Future.value(repository),
      journal,
    );
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  Future<MediaItem> reload(MediaItem item) async =>
      (await isar.mediaItems.get(item.id))!;

  group('フォルダを移動・改名しても、中のごみ箱項目を復元・完全削除できる', () {
    late MediaItem folder;
    late MediaItem active;
    late MediaItem trashedRoot;
    late MediaItem trashedChild;
    late MediaCollection trashedCatalog;

    setUp(() async {
      folder = _item('folder', 'library/A', type: MediaType.folder);
      active = _item('active', 'library/A/keep.jpg');
      trashedRoot = _item(
        'trashed-root',
        'library/A/B',
        type: MediaType.folder,
        trashRootPath: 'library/A/B',
        trashRoot: true,
        trashPath: '.trash/op/B',
      );
      trashedChild = _item(
        'trashed-child',
        'library/A/B/x.jpg',
        trashRootPath: 'library/A/B',
      );
      trashedCatalog = MediaCollection()
        ..uid = 'trashed-catalog'
        ..path = 'library/A/B'
        ..title = 'B'
        ..type = CollectionType.folder
        ..coverImagePath = 'library/A/B/x.jpg'
        ..isTrashed = true
        ..trashRootPath = 'library/A/B';
      await isar.writeTxn(() async {
        await isar.mediaItems.putAll([
          folder,
          active,
          trashedRoot,
          trashedChild,
        ]);
        await isar.mediaCollections.put(trashedCatalog);
      });
    });

    test('削除の範囲を示すルートも、項目と一緒に書き換える', () async {
      final moved = await repository.updatePathsForMovedDirectory(
        'library/A',
        'library/C',
      );
      expect(moved.isSuccess, isTrue, reason: '${moved.errorOrNull}');

      final root = await reload(trashedRoot);
      final child = await reload(trashedChild);
      final catalog = (await isar.mediaCollections.get(trashedCatalog.id))!;
      expect(root.path, 'library/C/B');
      expect(root.parentPath, 'library/C');
      expect(root.trashRootPath, 'library/C/B');
      expect(child.path, 'library/C/B/x.jpg');
      expect(child.parentPath, 'library/C/B');
      expect(child.trashRootPath, 'library/C/B');
      expect(catalog.path, 'library/C/B');
      expect(catalog.coverImagePath, 'library/C/B/x.jpg');
      expect(catalog.trashRootPath, 'library/C/B');
      expect((await reload(active)).path, 'library/C/keep.jpg');

      // 完全削除は、ルートのパスで同じ削除操作の項目を集める。
      final graph = await repository.getTrashedItems(root.path);
      expect(graph.dataOrNull?.map((item) => item.uid).toSet(), {
        'trashed-root',
        'trashed-child',
      });
      final catalogs = await repository.getTrashedCollections(root.path);
      expect(catalogs.dataOrNull?.single.uid, 'trashed-catalog');
    });

    test('移動先のフォルダの中へ復元できる', () async {
      await repository.updatePathsForMovedDirectory('library/A', 'library/C');

      final result = await restore.invoke(await reload(trashedRoot));

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      final root = await reload(trashedRoot);
      final child = await reload(trashedChild);
      expect(root.isTrashed, isFalse);
      expect(root.path, 'library/C/B');
      expect(child.isTrashed, isFalse);
      expect(child.path, 'library/C/B/x.jpg');
      expect(
        (await isar.mediaCollections.get(trashedCatalog.id))!.isTrashed,
        isFalse,
      );
      verify(() => files.restoreStagedDeletion('.trash/op/B', 'library/C/B'))
          .called(1);
    });
  });

  test('同じパスにあった別の削除済みフォルダは、移動に巻き込まない', () async {
    // 以前に削除した library/A と、その後に作った同じ名前の library/A。
    final oldRoot = _item(
      'old-root',
      'library/A',
      type: MediaType.folder,
      trashRootPath: 'library/A',
      trashRoot: true,
      trashPath: '.trash/old/A',
    );
    final oldChild = _item(
      'old-child',
      'library/A/x.jpg',
      trashRootPath: 'library/A',
    );
    final oldCatalog = MediaCollection()
      ..uid = 'old-catalog'
      ..path = 'library/A/Sub'
      ..title = 'Sub'
      ..type = CollectionType.folder
      ..coverImagePath = 'library/A/x.jpg'
      ..isTrashed = true
      ..trashRootPath = 'library/A';
    final newFolder = _item('new-folder', 'library/A', type: MediaType.folder);
    final newChild = _item('new-child', 'library/A/y.jpg');
    await isar.writeTxn(() async {
      await isar.mediaItems.putAll([oldRoot, oldChild, newFolder, newChild]);
      await isar.mediaCollections.put(oldCatalog);
    });

    final moved = await repository.updatePathsForMovedDirectory(
      'library/A',
      'library/C',
    );
    expect(moved.isSuccess, isTrue, reason: '${moved.errorOrNull}');
    // フォルダ自体の記録は、移動のユースケースが別に書き換える。
    await isar.writeTxn(() async {
      await isar.mediaItems.put(newFolder..path = 'library/C');
    });

    final child = await reload(oldChild);
    final catalog = (await isar.mediaCollections.get(oldCatalog.id))!;
    expect(child.path, 'library/A/x.jpg');
    expect(child.parentPath, 'library/A');
    expect(child.trashRootPath, 'library/A');
    expect(catalog.path, 'library/A/Sub');
    expect(catalog.coverImagePath, 'library/A/x.jpg');
    expect((await reload(newChild)).path, 'library/C/y.jpg');

    final result = await restore.invoke(await reload(oldRoot));
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    expect((await reload(oldChild)).isTrashed, isFalse);
    expect((await reload(oldChild)).path, 'library/A/x.jpg');
  });
}
