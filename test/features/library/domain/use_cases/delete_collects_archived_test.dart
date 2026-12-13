import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/application/use_cases/delete_media_use_case.dart';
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

/// 削除はフォルダの中身をまとめてごみ箱へ移す。表示では隠れる項目
/// （アーカイブ・非表示）も、実体と一緒に記録をごみ箱へ移すことを確かめる。
void main() {
  setUpAll(() => registerFallbackValue(_Entry()));
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;
  late _Journal journal;
  var serial = 0;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('delete_archived_');
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: directory.path,
      name: 'delete_archived_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    journal = _Journal();
    when(() => journal.write(any())).thenAnswer((_) async {});
    when(() => journal.remove(any())).thenAnswer((_) async {});
    when(() => journal.readAll()).thenAnswer((_) async => []);
    when(() => files.stageDeletion(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.restoreStagedDeletion(any(), any()))
        .thenAnswer((_) async => Result.success(null));
    when(() => files.managedEntityExists(any()))
        .thenAnswer((_) async => Result.success(true));
  });

  tearDown(() async {
    await isar.close();
    await directory.delete(recursive: true);
  });

  DeleteMediaUseCase deleteUseCase() =>
      DeleteMediaUseCase(files, Future.value(repository), journal);

  MediaItem item(
    String path, {
    MediaType type = MediaType.file,
    String? parentPath,
    bool useDirname = true,
    bool archived = false,
    bool hidden = false,
    MediaSourceType sourceType = MediaSourceType.localCopy,
  }) {
    final parent = parentPath ?? (useDirname ? p.dirname(path) : null);
    return MediaItem()
      ..uid = 'item-${serial++}'
      ..path = path
      ..parentPath = parent == 'library' ? null : parent
      ..type = type
      ..sourceType = sourceType
      ..isArchived = archived
      ..isHidden = hidden;
  }

  MediaCollection catalog(String path, {bool archived = false}) =>
      MediaCollection()
        ..uid = 'catalog-${serial++}'
        ..path = path
        ..title = p.basename(path)
        ..type = CollectionType.folder
        ..isCatalog = true
        ..isArchived = archived;

  Future<void> putAll(
    List<MediaItem> items, [
    List<MediaCollection> catalogs = const [],
  ]) => isar.writeTxn(() async {
    await isar.mediaItems.putAll(items);
    await isar.mediaCollections.putAll(catalogs);
  });

  Future<MediaItem> reload(MediaItem original) async =>
      (await isar.mediaItems.get(original.id))!;

  test('ローカルのフォルダを削除すると、アーカイブ・非表示の子とカタログもごみ箱へ移し、復元で戻す', () async {
    final folder = item('library/A', type: MediaType.folder);
    final normal = item('library/A/normal.jpg');
    final archived = item('library/A/archived.jpg', archived: true);
    final hidden = item('library/A/hidden.jpg', hidden: true);
    final archivedFolder = item(
      'library/A/Arc',
      type: MediaType.folder,
      archived: true,
    );
    final inner = item('library/A/Arc/inner.jpg', archived: true);
    final archivedCatalog = catalog('library/A/Arc', archived: true);
    final all = [folder, normal, archived, hidden, archivedFolder, inner];
    await putAll(all, [archivedCatalog]);

    final deleted = await deleteUseCase().invoke(folder);

    expect(deleted.isSuccess, isTrue, reason: '${deleted.errorOrNull}');
    for (final original in all) {
      final current = await reload(original);
      expect(current.isTrashed, isTrue, reason: '${current.path} が残った');
      expect(current.trashRootPath, 'library/A');
    }
    final trashedCatalog = await isar.mediaCollections.get(archivedCatalog.id);
    expect(trashedCatalog!.isTrashed, isTrue);
    expect(trashedCatalog.trashRootPath, 'library/A');
    expect(
      (await repository.getDescendants('library/A')).dataOrNull,
      isEmpty,
      reason: '元のパスを指したままの使用中の記録が残った',
    );

    final root = await reload(folder);
    final restored = await RestoreTrashedMediaUseCase(
      files,
      Future.value(repository),
      journal,
    ).invoke(root);

    expect(restored.isSuccess, isTrue, reason: '${restored.errorOrNull}');
    for (final original in all) {
      final current = await reload(original);
      expect(current.isTrashed, isFalse, reason: '${current.path} が戻らない');
      expect(current.isArchived, original.isArchived);
      expect(current.isHidden, original.isHidden);
    }
    final restoredCatalog = await isar.mediaCollections.get(archivedCatalog.id);
    expect(restoredCatalog!.isTrashed, isFalse);
    expect(restoredCatalog.isArchived, isTrue);
  });

  test('親の記録が食い違う項目も、ローカルのフォルダと一緒にごみ箱へ移す', () async {
    final folder = item('library/A', type: MediaType.folder);
    // パスはフォルダの中だが、親の記録が欠けている。
    final stray = item('library/A/stray.jpg', useDirname: false);
    final outside = item('library/AB/other.jpg');
    await putAll([folder, stray, outside]);

    final deleted = await deleteUseCase().invoke(folder);

    expect(deleted.isSuccess, isTrue, reason: '${deleted.errorOrNull}');
    expect((await reload(stray)).isTrashed, isTrue);
    expect((await reload(stray)).trashRootPath, 'library/A');
    // 名前が前方一致するだけの別フォルダは巻き込まない。
    expect((await reload(outside)).isTrashed, isFalse);
  });

  test('外部フォルダの参照を削除すると、アーカイブ済みの子も記録をごみ箱へ移す', () async {
    const root = 'content://provider/tree/root/document/A';
    final folder = item(
      root,
      type: MediaType.folder,
      parentPath: 'content://provider/tree/root',
      sourceType: MediaSourceType.externalReference,
    );
    final archived = item(
      'content://provider/tree/root/document/A%2Fold.jpg',
      parentPath: root,
      archived: true,
      sourceType: MediaSourceType.externalReference,
    );
    await putAll([folder, archived]);

    final deleted = await deleteUseCase().invoke(folder);

    expect(deleted.isSuccess, isTrue, reason: '${deleted.errorOrNull}');
    expect((await reload(archived)).isTrashed, isTrue);
    expect((await reload(archived)).trashRootPath, root);
    verifyNever(() => files.stageDeletion(any(), any()));
  });
}
