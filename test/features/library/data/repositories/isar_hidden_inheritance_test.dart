import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/features/library/application/use_cases/archive_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/create_folder_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/duplicate_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/move_media_item_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/toggle_hidden_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/inherited_visibility.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/repositories/media_repository.dart';

class _Files extends Mock implements FileService {}

MediaItem _item(
  String uid,
  String path, {
  MediaType type = MediaType.file,
  bool hidden = false,
  bool archived = false,
}) => MediaItem()
  ..uid = uid
  ..path = path
  ..parentPath = p.dirname(path) == 'library' ? null : p.dirname(path)
  ..sourceType = MediaSourceType.localCopy
  ..type = type
  ..isHidden = hidden
  ..isArchived = archived;

MediaCollection _collection(
  String uid,
  String path, {
  bool hidden = false,
  bool archived = false,
}) => MediaCollection()
  ..uid = uid
  ..path = path
  ..title = p.basename(path)
  ..type = CollectionType.folder
  ..isHidden = hidden
  ..isArchived = archived;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;

  Future<void> put(
    List<MediaItem> items, [
    List<MediaCollection> collections = const [],
  ]) => isar.writeTxn(() async {
    await isar.mediaItems.putAll(items);
    await isar.mediaCollections.putAll(collections);
  });

  Future<MediaItem> byPath(String path) async =>
      (await isar.mediaItems.where().pathEqualTo(path).findFirst())!;

  Future<MediaCollection> collectionAt(String path) async =>
      (await isar.mediaCollections.where().pathEqualTo(path).findFirst())!;

  /// 通常モード（非表示・アーカイブを除く）の一覧に出るパス。
  Future<Set<String>> normalPaths() async => {
    for (final item in (await repository.getAll(
      filter: const MediaFilter(isHidden: false, isArchived: false),
    )).dataOrNull!)
      item.path,
  };

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('hidden_inherit_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'hidden_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    when(() => files.moveEntity(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.copyEntity(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(
      () => files.createUniqueDirectory(
        parentRelativePath: any(named: 'parentRelativePath'),
        name: any(named: 'name'),
        onDestinationPrepared: any(named: 'onDestinationPrepared'),
      ),
    ).thenAnswer(
      (invocation) async => Result.success(
        p.join(
          invocation.namedArguments[#parentRelativePath] as String,
          invocation.namedArguments[#name] as String,
        ),
      ),
    );

    // 非表示・アーカイブを切り替えた時と同じく、フォルダ項目とカタログの両方に付ける。
    await put(
      [
        _item('hidden', 'library/H', type: MediaType.folder, hidden: true),
        _item('archived', 'library/R', type: MediaType.folder, archived: true),
        _item('visible', 'library/V', type: MediaType.folder),
      ],
      [
        _collection('hidden-col', 'library/H', hidden: true),
        _collection('archived-col', 'library/R', archived: true),
        _collection('visible-col', 'library/V'),
      ],
    );
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  test('親フォルダとその上のフォルダの非表示・アーカイブを読む', () async {
    await put([], [_collection('trashed', 'library/T', hidden: true)]);
    await isar.writeTxn(() async {
      final trashed = await collectionAt('library/T');
      await isar.mediaCollections.put(trashed..isTrashed = true);
    });

    Future<(bool, String?, bool, String?)> read(String? path) async {
      final read = (await repository.getInheritedVisibility(path)).dataOrNull!;
      return (read.hidden, read.hiddenBy, read.archived, read.archivedBy);
    }

    const none = (false, null, false, null);
    const hidden = (true, 'hidden-col', false, null);
    expect(await read('library/H'), hidden);
    expect(await read('library/H/Sub/Deep'), hidden);
    expect(await read('library/R/Sub'), (false, null, true, 'archived-col'));
    expect(await read('library/V'), none);
    expect(await read('library/T'), none);
    expect(await read(null), none);
  });

  group('移動', () {
    late MoveMediaItemUseCase move;
    setUp(() => move = MoveMediaItemUseCase(Future.value(repository), files));

    test('見える写真を非表示のフォルダへ移すと、通常の一覧に出ない', () async {
      await put([_item('photo', 'library/V/p.jpg')]);

      final result = await move.invoke(
        await byPath('library/V/p.jpg'),
        'library/H',
      );

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await byPath('library/H/p.jpg')).isHidden, isTrue);
      expect(await normalPaths(), isNot(contains('library/H/p.jpg')));
    });

    test('フォルダごと移すと、中の項目とカタログも引き継ぐ', () async {
      await put(
        [
          _item('folder', 'library/V/F', type: MediaType.folder),
          _item('child', 'library/V/F/c.jpg'),
          _item('sub', 'library/V/F/Sub', type: MediaType.folder),
        ],
        [
          _collection('folder-col', 'library/V/F'),
          _collection('sub-col', 'library/V/F/Sub'),
          // 表紙だけが移すフォルダの中を指す、外のカタログ。
          _collection('outside-col', 'library/V/Other')
            ..coverImagePath = 'library/V/F/c.jpg',
        ],
      );

      final result = await move.invoke(
        await byPath('library/V/F'),
        'library/R',
      );

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await byPath('library/R/F')).isArchived, isTrue);
      expect((await byPath('library/R/F/c.jpg')).isArchived, isTrue);
      expect((await collectionAt('library/R/F')).isArchived, isTrue);
      expect((await collectionAt('library/R/F/Sub')).isArchived, isTrue);
      final outside = await collectionAt('library/V/Other');
      expect(outside.coverImagePath, 'library/R/F/c.jpg');
      expect(outside.isArchived, isFalse);
      final normal = await normalPaths();
      expect(normal, isNot(contains('library/R/F/c.jpg')));
      expect(normal, contains('library/V'));
    });

    test('同じフォルダの中での改名では、個別に表示へ戻した項目を隠し直さない', () async {
      await put([_item('shown', 'library/H/shown.jpg')]);

      final result = await move.invoke(
        await byPath('library/H/shown.jpg'),
        'library/H',
        newName: 'renamed.jpg',
      );

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await byPath('library/H/renamed.jpg')).isHidden, isFalse);
    });

    test('非表示のフォルダから出しても、自動では表示に戻さない', () async {
      await put([_item('secret', 'library/H/s.jpg', hidden: true)]);

      final result = await move.invoke(
        await byPath('library/H/s.jpg'),
        'library/V',
      );

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await byPath('library/V/s.jpg')).isHidden, isTrue);
    });

    test('移動に失敗して戻すときは、元の状態に戻す', () async {
      await put(
        [_item('photo', 'library/V/p.jpg')],
        [_collection('photo-col', 'library/V/p.jpg')],
      );
      // 表紙の更新で失敗させ、項目とカタログを巻き戻させる。
      final failing = _FailingCoverRepository(repository);
      final result = await MoveMediaItemUseCase(
        Future.value(failing),
        files,
      ).invoke(await byPath('library/V/p.jpg'), 'library/H');

      expect(result.isFailure, isTrue);
      final photo = await byPath('library/V/p.jpg');
      expect(photo.isHidden, isFalse);
      expect(photo.hiddenByCatalog, isNull);
      expect((await collectionAt('library/V/p.jpg')).isHidden, isFalse);
    });
  });

  test('ごみ箱から非表示のフォルダへ戻した項目は、非表示になる', () async {
    // ごみ箱へ入れた後で、元のフォルダが非表示にされた場合。
    await put([
      _item('trashed', 'library/H/t.jpg')
        ..isTrashed = true
        ..isTrashRoot = true
        ..trashRootPath = 'library/H/t.jpg'
        ..trashPath = '.trash/op/t.jpg',
    ]);

    final result = await repository.restoreGraphFromTrash('library/H/t.jpg');

    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    final restored = await byPath('library/H/t.jpg');
    expect(restored.isTrashed, isFalse);
    expect(restored.isHidden, isTrue);
  });

  group('複製', () {
    late DuplicateMediaUseCase duplicate;
    setUp(
      () => duplicate = DuplicateMediaUseCase(Future.value(repository), files),
    );

    test('非表示の写真を同じフォルダに複製しても、複製は非表示のまま', () async {
      await put([_item('secret', 'library/V/s.jpg', hidden: true)]);

      final result = await duplicate.invoke(await byPath('library/V/s.jpg'));

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect(result.dataOrNull!.isHidden, isTrue);
      expect((await byPath(result.dataOrNull!.path)).isHidden, isTrue);
    });

    test('非表示のフォルダへ複製すると、複製は非表示になる', () async {
      await put([_item('photo', 'library/V/p.jpg')]);

      final result = await duplicate.invoke(
        await byPath('library/V/p.jpg'),
        targetParentPath: 'library/H',
      );

      expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
      expect((await byPath(result.dataOrNull!.path)).isHidden, isTrue);
      expect((await byPath('library/V/p.jpg')).isHidden, isFalse);
    });
  });

  test('非表示のフォルダの中に作ったフォルダは、非表示になる', () async {
    final result = await CreateFolderUseCase(
      Future.value(repository),
      files,
    ).invoke('New', parentPath: 'library/H');

    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    expect((await byPath('library/H/New')).isHidden, isTrue);
  });

  group('棚を解除すると、後から入った項目も一緒に戻る', () {
    Future<void> release(String path) async {
      final hidden = await ToggleHiddenUseCase(repository)(
        collection: await collectionAt(path),
        isHidden: false,
      );
      expect(hidden.isSuccess, isTrue, reason: '${hidden.errorOrNull}');
      final archived = await ArchiveMediaItemUseCase(repository)(
        collection: await collectionAt(path),
        isArchived: false,
      );
      expect(archived.isSuccess, isTrue, reason: '${archived.errorOrNull}');
    }

    test('移した項目・フォルダ・中の棚', () async {
      await put(
        [
          _item('photo', 'library/V/p.jpg'),
          _item('folder', 'library/V/F', type: MediaType.folder),
          _item('child', 'library/V/F/c.jpg'),
          _item('own', 'library/V/F/own.jpg', hidden: true, archived: true),
        ],
        [_collection('folder-col', 'library/V/F')],
      );
      final move = MoveMediaItemUseCase(Future.value(repository), files);
      for (final target in ['library/H', 'library/R']) {
        for (final name in ['p.jpg', 'F']) {
          final from = target == 'library/H' ? 'library/V' : 'library/H';
          final moved = await move.invoke(await byPath('$from/$name'), target);
          expect(moved.isSuccess, isTrue, reason: '${moved.errorOrNull}');
        }
        await release(target);
        for (final path in ['p.jpg', 'F', 'F/c.jpg']) {
          final item = await byPath('$target/$path');
          expect(item.isHidden, isFalse, reason: path);
          expect(item.isArchived, isFalse, reason: path);
        }
        final shelf = await collectionAt('$target/F');
        expect(shelf.isHidden, isFalse);
        expect(shelf.isArchived, isFalse);
      }
      // 個別に隠した項目は、棚の解除では戻さない。
      final own = await byPath('library/R/F/own.jpg');
      expect(own.isHidden, isTrue);
      expect(own.isArchived, isTrue);
    });

    test('ごみ箱から戻した項目と、中に作ったフォルダ', () async {
      await put([
        _item('trashed', 'library/H/t.jpg')
          ..isTrashed = true
          ..isTrashRoot = true
          ..trashRootPath = 'library/H/t.jpg'
          ..trashPath = '.trash/op/t.jpg',
      ]);
      await repository.restoreGraphFromTrash('library/H/t.jpg');
      await CreateFolderUseCase(
        Future.value(repository),
        files,
      ).invoke('New', parentPath: 'library/H');
      expect((await byPath('library/H/t.jpg')).isHidden, isTrue);
      expect((await byPath('library/H/New')).isHidden, isTrue);

      await release('library/H');

      expect((await byPath('library/H/t.jpg')).isHidden, isFalse);
      expect((await byPath('library/H/New')).isHidden, isFalse);
    });

    test('中の棚が個別に非表示なら、外の棚の解除では戻さない', () async {
      await put(
        [
          _item('inner', 'library/H/I', type: MediaType.folder, hidden: true),
          _item('photo', 'library/V/p.jpg'),
        ],
        [_collection('inner-col', 'library/H/I', hidden: true)],
      );
      await MoveMediaItemUseCase(
        Future.value(repository),
        files,
      ).invoke(await byPath('library/V/p.jpg'), 'library/H/I');

      await release('library/H');
      expect((await byPath('library/H/I/p.jpg')).isHidden, isTrue);
      await release('library/H/I');
      expect((await byPath('library/H/I/p.jpg')).isHidden, isFalse);
    });

    test('複製した棚を解除すると、その中だけが戻る', () async {
      await put(
        [
          _item('child', 'library/H/c.jpg', hidden: true)
            ..hiddenByCatalog = 'hidden-col',
          _item('sub', 'library/H/S', type: MediaType.folder, hidden: true)
            ..hiddenByCatalog = 'hidden-col',
          _item('own', 'library/H/own.jpg', hidden: true),
        ],
        [
          _collection('sub-col', 'library/H/S', hidden: true)
            ..hiddenByCatalog = 'hidden-col',
        ],
      );
      final copied = await DuplicateMediaUseCase(
        Future.value(repository),
        files,
      ).invoke(await byPath('library/H'));
      expect(copied.isSuccess, isTrue, reason: '${copied.errorOrNull}');
      final root = copied.dataOrNull!.path;
      expect((await byPath('$root/c.jpg')).isHidden, isTrue);

      await release(root);

      expect((await byPath('$root/c.jpg')).isHidden, isFalse);
      expect((await byPath('$root/S')).isHidden, isFalse);
      expect((await collectionAt('$root/S')).isHidden, isFalse);
      expect((await byPath('$root/own.jpg')).isHidden, isTrue);
      expect((await byPath('library/H/c.jpg')).isHidden, isTrue);
    });
  });
}

/// 最初の表紙の更新だけを失敗させ、移動の巻き戻しを起こす。
class _FailingCoverRepository extends Fake implements MediaRepository {
  _FailingCoverRepository(this._inner);
  final IsarMediaRepository _inner;
  var _coverCalls = 0;

  @override
  Future<Result<InheritedVisibility, AppError>> getInheritedVisibility(
    String? parentPath,
  ) => _inner.getInheritedVisibility(parentPath);

  @override
  Future<Result<List<String>, AppError>> getTrashedCatalogMoveConflicts(
    String oldPath,
    String newPath,
  ) => _inner.getTrashedCatalogMoveConflicts(oldPath, newPath);

  @override
  Future<Result<void, AppError>> save(MediaItem item) => _inner.save(item);

  @override
  Future<Result<MediaCollection?, AppError>> getCollectionByPath(
    String path, {
    bool includeTrashed = false,
  }) => _inner.getCollectionByPath(path, includeTrashed: includeTrashed);

  @override
  Future<Result<void, AppError>> saveCollection(MediaCollection collection) =>
      _inner.saveCollection(collection);

  @override
  Future<Result<MediaCollection, AppError>> updateCollection(
    int id,
    void Function(MediaCollection current) change,
  ) => _inner.updateCollection(id, change);

  @override
  Future<Result<void, AppError>> updateCoverImagePath(
    String oldPath,
    String newPath,
  ) async {
    if (_coverCalls++ == 0) {
      return Result.failure(AppError.database('cover failed'));
    }
    return _inner.updateCoverImagePath(oldPath, newPath);
  }
}
