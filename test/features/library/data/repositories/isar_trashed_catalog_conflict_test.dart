import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/application/use_cases/duplicate_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/import_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/move_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/restore_trashed_media_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/services/operation_recovery_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

class _Files extends Mock implements FileService {}

class _Journal extends Mock implements OperationJournalService {}

class _Entry extends Fake implements OperationJournalEntry {}

class _SourceFile extends Mock implements File {}

/// ごみ箱のカタログは元のパスのまま残る。カタログの path は一意索引（replace）
/// なので、使用中のカタログを同じパスへ書き込むと、ごみ箱の記録が黙って消え、
/// 復元してもタイトル・表紙・メモなどが戻らない。書き込みごとに、データを変える前に
/// 止まり、ごみ箱の記録が残ることを確かめる。
void main() {
  setUpAll(() {
    registerFallbackValue(_Entry());
    registerFallbackValue(File(''));
  });
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;
  late _Journal journal;
  late RestoreTrashedMediaUseCase restore;
  var serial = 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('trashed_catalog_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'trashed_catalog_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    journal = _Journal();
    when(() => journal.readAll()).thenAnswer((_) async => []);
    when(() => journal.write(any())).thenAnswer((_) async {});
    when(() => journal.remove(any())).thenAnswer((_) async {});
    when(() => files.moveEntity(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.copyEntity(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.restoreStagedDeletion(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.stageDeletion(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.deleteFile(any()))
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

  MediaItem item(
    String path, {
    MediaType type = MediaType.folder,
    String? trashRootPath,
  }) {
    final parent = p.dirname(path);
    final isRoot = trashRootPath == path;
    return MediaItem()
      ..uid = 'item-${serial++}'
      ..path = path
      ..parentPath = parent == 'library' ? null : parent
      ..type = type
      ..isTrashed = trashRootPath != null
      ..isTrashRoot = isRoot
      ..trashRootPath = trashRootPath
      ..trashPath = isRoot ? '.trash/op-$serial/${p.basename(path)}' : null;
  }

  MediaCollection catalog(
    String path, {
    String? trashRootPath,
    CollectionType type = CollectionType.folder,
    String? title,
  }) => MediaCollection()
    ..uid = 'catalog-${serial++}'
    ..path = path
    ..title = title ?? p.basename(path)
    ..type = type
    ..isCatalog = true
    ..isTrashed = trashRootPath != null
    ..trashRootPath = trashRootPath;

  Future<void> putAll(
    List<MediaItem> items, [
    List<MediaCollection> catalogs = const [],
  ]) => isar.writeTxn(() async {
    await isar.mediaItems.putAll(items);
    await isar.mediaCollections.putAll(catalogs);
  });

  /// 削除したフォルダ（またはファイル）と、そのカタログをごみ箱に置く。
  Future<({MediaItem root, MediaCollection catalog})> trashed(
    String path, {
    MediaType type = MediaType.folder,
  }) async {
    final root = item(path, type: type, trashRootPath: path);
    final trashedCatalog =
        catalog(
            path,
            trashRootPath: path,
            type: type == MediaType.folder
                ? CollectionType.folder
                : CollectionType.file,
            title: 'ごみ箱のカタログ',
          )
          ..notes = '復元したいメモ'
          ..tier = 4;
    await putAll([root], [trashedCatalog]);
    return (root: root, catalog: trashedCatalog);
  }

  Future<void> expectKept(MediaCollection original) async {
    final current = await isar.mediaCollections.get(original.id);
    expect(current, isNotNull, reason: 'ごみ箱のカタログの記録が消えた');
    expect(current!.uid, original.uid);
    expect(current.path, original.path);
    expect(current.isTrashed, isTrue);
    expect(current.trashRootPath, original.trashRootPath);
    expect(current.title, 'ごみ箱のカタログ');
    expect(current.notes, '復元したいメモ');
    expect(current.tier, 4);
  }

  void expectConflict(Result<Object?, AppError> result, List<String> paths) {
    expect(result.isFailure, isTrue, reason: '競合を止めずに書き込んだ');
    final error = result.errorOrNull!;
    expect(error.isTrashedCatalogConflict, isTrue, reason: '$error');
    expect(error.additionalData?['conflictingPaths'], paths);
  }

  group('リポジトリ', () {
    test('使用中のカタログを、ごみ箱のカタログと同じパスに保存しない', () async {
      final bin = await trashed('library/A/B');

      final result = await repository.saveCollection(
        catalog('library/A/B', title: '新しいカタログ'),
      );

      expectConflict(result, ['library/A/B']);
      await expectKept(bin.catalog);
      expect(await isar.mediaCollections.count(), 1);
    });

    test('フォルダを移しても、中のカタログでごみ箱のカタログを置き換えない', () async {
      final bin = await trashed('library/A/B');
      final child = item('library/C/B');
      final childCatalog = catalog('library/C/B');
      await putAll([item('library/C'), child], [childCatalog]);

      final result = await repository.updatePathsForMovedDirectory(
        'library/C',
        'library/A',
      );

      expectConflict(result, ['library/A/B']);
      await expectKept(bin.catalog);
      expect(
        (await isar.mediaCollections.get(childCatalog.id))!.path,
        'library/C/B',
      );
      expect((await isar.mediaItems.get(child.id))!.path, 'library/C/B');
    });
  });

  group('移動・改名', () {
    late MoveMediaItemUseCase move;

    setUp(() {
      move = MoveMediaItemUseCase(Future.value(repository), files);
    });

    test('改名先にごみ箱のカタログがあれば、ファイルを動かす前に止める', () async {
      final bin = await trashed('library/A/B');
      final folder = item('library/A/C');
      final folderCatalog = catalog('library/A/C');
      await putAll([item('library/A'), folder], [folderCatalog]);

      final result = await move.invoke(folder, 'library/A', newName: 'B');

      expectConflict(result, ['library/A/B']);
      verifyNever(() => files.moveEntity(any(), any()));
      await expectKept(bin.catalog);
      expect((await isar.mediaItems.get(folder.id))!.path, 'library/A/C');
      expect(
        (await isar.mediaCollections.get(folderCatalog.id))!.path,
        'library/A/C',
      );
    });

    test('移すフォルダの中のカタログが、ごみ箱のカタログと重なるときも止める', () async {
      // library/A（中にカタログ B）を削除した後、別のフォルダ Y を A に改名する。
      final root = item('library/A', trashRootPath: 'library/A');
      final trashedChild =
          catalog('library/A/B', trashRootPath: 'library/A', title: 'ごみ箱のカタログ')
            ..notes = '復元したいメモ'
            ..tier = 4;
      final folder = item('library/Y');
      final child = item('library/Y/B');
      final childCatalog = catalog('library/Y/B');
      await putAll([root, folder, child], [trashedChild, childCatalog]);

      final result = await move.invoke(folder, null, newName: 'A');

      expectConflict(result, ['library/A/B']);
      verifyNever(() => files.moveEntity(any(), any()));
      await expectKept(trashedChild);
      expect((await isar.mediaItems.get(child.id))!.path, 'library/Y/B');
      expect(
        (await isar.mediaCollections.get(childCatalog.id))!.path,
        'library/Y/B',
      );
    });

    test('削除後に同じ名前で作り直したフォルダを改名しても、ごみ箱のカタログは残り、復元できる', () async {
      final bin = await trashed('library/A/B');
      final recreated = item('library/A/B');
      await putAll([item('library/A'), recreated]);

      final result = await move.invoke(recreated, 'library/A', newName: 'E');

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      await expectKept(bin.catalog);

      final restored = await restore.invoke(
        (await isar.mediaItems.get(bin.root.id))!,
      );
      expect(restored.isSuccess, isTrue, reason: '${restored.errorOrNull}');
      final back = (await isar.mediaCollections.get(bin.catalog.id))!;
      expect(back.isTrashed, isFalse);
      expect(back.path, 'library/A/B');
      expect(back.title, 'ごみ箱のカタログ');
      expect(back.notes, '復元したいメモ');
    });
  });

  test('複製先にごみ箱のカタログがあれば、コピーする前に止める', () async {
    final bin = await trashed(
      'library/A/photo_copy_abcd.jpg',
      type: MediaType.file,
    );
    final source = item('library/A/photo.jpg', type: MediaType.file);
    await putAll(
      [item('library/A'), source],
      [catalog('library/A/photo.jpg', type: CollectionType.file)],
    );
    final duplicate = DuplicateMediaUseCase(
      Future.value(repository),
      files,
      null,
      () => 'abcd',
    );

    final result = await duplicate.invoke(source);

    expectConflict(result, ['library/A/photo_copy_abcd.jpg']);
    verifyNever(() => files.copyEntity(any(), any()));
    await expectKept(bin.catalog);
    expect(await isar.mediaItems.count(), 3);
  });

  test('カタログとして取り込む先にごみ箱のカタログがあれば、取り込みを戻す', () async {
    final bin = await trashed('library/photo.jpg', type: MediaType.file);
    final source = _SourceFile();
    when(() => source.absolute).thenReturn(source);
    when(() => source.path).thenReturn('/outside/photo.jpg');
    when(() => source.length()).thenAnswer((_) async => 3);
    when(
      () => files.importFile(
        any(),
        targetParentPath: any(named: 'targetParentPath'),
        onDestinationPrepared: any(named: 'onDestinationPrepared'),
        onDestinationPublished: any(named: 'onDestinationPublished'),
        importOperationId: any(named: 'importOperationId'),
        isPathReserved: any(named: 'isPathReserved'),
      ),
    ).thenAnswer((_) async => Result.success('library/photo.jpg'));
    when(() => files.generateThumbnail(any(), timeMs: any(named: 'timeMs')))
        .thenAnswer((_) async => Result.failure(AppError.file('no thumbnail')));
    final import = ImportMediaUseCase(files, Future.value(repository));

    final result = await import.invoke(source, isCatalog: true);

    expectConflict(result, ['library/photo.jpg']);
    await expectKept(bin.catalog);
    final samePath = await isar.mediaItems
        .filter()
        .pathEqualTo('library/photo.jpg')
        .findAll();
    expect(samePath.map((found) => found.id), [bin.root.id]);
    verify(() => files.deleteFile('library/photo.jpg')).called(1);
  });

  test('復元先にほかの削除操作のカタログがあれば、ファイルを戻す前に止める', () async {
    final first = await trashed('library/A/B');
    final second = item('library/C/B', trashRootPath: 'library/C/B');
    final secondCatalog = catalog('library/C/B', trashRootPath: 'library/C/B');
    await putAll(
      [item('library/A'), item('library/C'), second],
      [secondCatalog],
    );

    final result = await restore.invoke(second, newParentPath: 'library/A');

    expect(result.isFailure, isTrue);
    expect(result.errorOrNull!.additionalData?['conflictingPaths'], [
      'library/A/B',
    ]);
    verifyNever(() => files.restoreStagedDeletion(any(), any()));
    await expectKept(first.catalog);
    final kept = (await isar.mediaCollections.get(secondCatalog.id))!;
    expect(kept.isTrashed, isTrue);
    expect(kept.path, 'library/C/B');
  });

  test('中断した移動を前進復旧するときも、ごみ箱のカタログを置き換えない', () async {
    final bin = await trashed('library/A/B');
    // 項目の保存後、カタログを移す前に止まった移動（library/A/C → library/A/B）。
    final moved = item('library/A/B');
    final movedCatalog = catalog('library/A/C');
    await putAll([item('library/A'), moved], [movedCatalog]);
    final entry = OperationJournalEntry(
      id: 'move-1',
      kind: OperationKind.move,
      stage: OperationStage.staged,
      payload: {
        'rootItemId': moved.id,
        'oldPath': 'library/A/C',
        'newPath': 'library/A/B',
        'newParentPath': 'library/A',
        'newTitle': 'B',
        'isLocal': false,
      },
    );
    when(() => journal.readReport()).thenAnswer(
      (_) async => OperationJournalReadReport(
        entries: [entry],
        quarantinedOperationIds: const {},
      ),
    );

    final result = await OperationRecoveryService(
      journal,
      files,
      repository,
    ).recover();

    expect(result.isFailure, isTrue);
    await expectKept(bin.catalog);
    expect(
      (await isar.mediaCollections.get(movedCatalog.id))!.path,
      'library/A/C',
    );
    verifyNever(() => journal.remove('move-1'));
  });
}
