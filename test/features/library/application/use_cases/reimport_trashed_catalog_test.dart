import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/local_notification_service.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/core/services/private_storage_service.dart';
import 'package:private_shelf/features/library/application/services/internal_import_service.dart';
import 'package:private_shelf/features/library/application/use_cases/create_folder_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/delete_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/import_media_use_case.dart';
import 'package:private_shelf/features/library/application/use_cases/restore_trashed_media_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/isar_media_repository.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/import_execution_report.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

class _Paths extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Storage extends Fake implements ExternalStorageService {
  @override
  bool isSupportedExtension(String extension) => true;

  /// 取り込み元が端末内のファイルなら、写さずにそのまま使う。
  @override
  Future<String?> copyToTemp(
    Uri fileUri,
    String fileName, {
    int? expectedBytes,
    int? maxBytes,
    Duration? stallTimeout,
  }) async => fileUri.toFilePath();
}

/// 進み具合の通知は、この試験では見ない。
class _Notifications extends Fake implements LocalNotificationService {
  @override
  Future<Result<void, AppError>> noSuchMethod(Invocation invocation) async =>
      Result.success(null);
}

class _Files extends FileService {
  /// 名前を選んだ直後に、同じ場所のカタログがごみ箱へ入った状態を再現する。
  bool ignoreReservations = false;

  @override
  Future<Result<String, AppError>> importFile(
    File file, {
    String? targetParentPath,
    String? sourceFileName,
    Future<bool> Function(String)? isPathReserved,
    Future<void> Function(String)? onDestinationPrepared,
    Future<void> Function(String)? onDestinationPublished,
    int maxBytes = 1 << 30,
    int? expectedBytes,
    String? importOperationId,
  }) => super.importFile(
    file,
    targetParentPath: targetParentPath,
    sourceFileName: sourceFileName,
    isPathReserved: ignoreReservations ? null : isPathReserved,
    onDestinationPrepared: onDestinationPrepared,
    onDestinationPublished: onDestinationPublished,
    maxBytes: maxBytes,
    expectedBytes: expectedBytes,
    importOperationId: importOperationId,
  );
}

/// ごみ箱に入れたカタログと同じファイル・フォルダを、もう一度取り込めること。
/// 取り込んでも、ごみ箱の記録は残り、元の場所へ戻せること。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform oldPaths;
  late Isar isar;
  late IsarMediaRepository repository;
  late _Files files;
  late OperationJournalService journal;
  late InternalImportService service;
  late File source;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('reimport_trashed_');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    PrivateStorageService.resetForTesting();
    isar = await Isar.open(
      [
        MediaCollectionSchema,
        MediaItemSchema,
        TagSchema,
        TagFacetSchema,
        StorageRefSchema,
      ],
      directory: root.path,
      name: 'reimport_${DateTime.now().microsecondsSinceEpoch}',
    );
    repository = IsarMediaRepository(isar);
    files = _Files();
    journal = OperationJournalService();
    service = InternalImportService(
      ImportMediaUseCase(files, Future.value(repository), journal),
      CreateFolderUseCase(Future.value(repository), files, journal),
      _Storage(),
      files,
      journal,
      repository,
      _Notifications(),
      isCancelled: () => false,
      invalidateCollection: (_) {},
      invalidateLibrary: () {},
    );
    source = await (await File(
      p.join(root.path, 'source', 'sample.txt'),
    ).create(recursive: true)).writeAsString('見本');
  });

  tearDown(() async {
    await isar.close();
    PathProviderPlatform.instance = oldPaths;
    PrivateStorageService.resetForTesting();
    await root.delete(recursive: true);
  });

  Future<ImportExecutionReport> importFile() async {
    final result = await service.importDeviceFile(
      source.uri,
      'sample.txt',
      source.path,
      isCatalog: true,
    );
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    return result.dataOrNull!;
  }

  /// 端末内のファイルをまとめて選んだときの経路。
  Future<ImportExecutionReport> importSelection() async {
    final result = await service.importFiles([source], isCatalog: true);
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    return result.dataOrNull!;
  }

  Future<ImportExecutionReport> importFolder({
    bool isCatalog = true,
    bool registerChildFolders = false,
  }) async {
    final result = await service.importFolder(
      source.parent.uri,
      sourceName: 'Album',
      isCatalog: isCatalog,
      registerChildFolders: registerChildFolders,
      sourceEntries: [
        ExternalFileInfo(
          uri: source.uri.toString(),
          name: 'sample.txt',
          relativePath: 'inner/sample.txt',
          size: await source.length(),
          isMedia: true,
        ),
      ],
    );
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
    return result.dataOrNull!;
  }

  Future<MediaCollection> catalogAt(String path) async =>
      (await repository.getCollectionByPath(path)).dataOrNull!;

  Future<void> trash(String path) async {
    final item = (await repository.getByPath(path)).dataOrNull!;
    final result = await DeleteMediaUseCase(
      files,
      Future.value(repository),
      journal,
    ).invoke(item);
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
  }

  Future<void> restoreOnlyRoot() async {
    final roots = (await repository.getTrashedRoots()).dataOrNull!;
    final result = await RestoreTrashedMediaUseCase(
      files,
      Future.value(repository),
      journal,
    ).invoke(roots.single);
    expect(result.isSuccess, isTrue, reason: '${result.errorOrNull}');
  }

  test('ごみ箱のカタログと同じファイルを取り込み、元のカタログも戻せる', () async {
    await importFile();
    final original = await catalogAt('library/sample.txt');
    await repository.updateCollection(original.id, (c) => c.notes = '残すメモ');
    await trash('library/sample.txt');

    final again = await importFile();

    expect(again.failedItems, 0, reason: '${again.failedEntries}');
    expect(again.committedFiles.single.path, 'library/sample_2.txt');
    final added = await catalogAt('library/sample_2.txt');
    expect(added.title, 'sample');
    expect(added.notes, isNot('残すメモ'));
    expect(
      await File(p.join(root.path, 'library/sample_2.txt')).readAsString(),
      '見本',
    );

    await restoreOnlyRoot();
    final restored = await catalogAt('library/sample.txt');
    expect(restored.uid, original.uid);
    expect(restored.notes, '残すメモ');
    expect(await isar.mediaCollections.count(), 2);
    expect(await journal.readAll(), isEmpty);
  });

  test('ごみ箱に同じ名前のカタログがいくつあっても、空いている名前で取り込む', () async {
    await importFile();
    await trash('library/sample.txt');
    await importFile();
    await trash('library/sample_2.txt');

    final third = await importFile();

    expect(third.committedFiles.single.path, 'library/sample_3.txt');
    expect((await repository.getTrashedRoots()).dataOrNull, hasLength(2));
  });

  test('ごみ箱のカタログと同じフォルダを取り込み、元のフォルダも戻せる', () async {
    await importFolder();
    final original = await catalogAt('library/Album');
    await trash('library/Album');

    final again = await importFolder();

    expect(again.failedItems, 0, reason: '${again.failedEntries}');
    await catalogAt('library/Album (1)');
    await restoreOnlyRoot();
    expect((await catalogAt('library/Album')).uid, original.uid);
  });

  test('中のフォルダだけがカタログだったときも、同じフォルダを取り込める', () async {
    await importFolder(isCatalog: false, registerChildFolders: true);
    final original = await catalogAt('library/Album/inner');
    await trash('library/Album');

    await importFolder(isCatalog: false, registerChildFolders: true);

    await catalogAt('library/Album (1)/inner');
    await restoreOnlyRoot();
    expect((await catalogAt('library/Album/inner')).uid, original.uid);
  });

  test('まとめて選んだ取り込みでも、ごみ箱のカタログと同じファイルを取り込める', () async {
    await importSelection();
    await trash('library/sample.txt');

    final again = await importSelection();

    expect(again.failedItems, 0, reason: '${again.failedEntries}');
    expect(again.committedFiles.single.path, 'library/sample_2.txt');
    expect((await catalogAt('library/sample_2.txt')).title, 'sample');
  });

  test('名前を避けられずに止まったときは、ごみ箱が理由だと伝える', () async {
    await importFile();
    await trash('library/sample.txt');
    files.ignoreReservations = true;

    for (final import in [importFile, importSelection]) {
      final again = await import();
      expect(
        again.failedEntries.single.reason,
        ImportFailureReasonCode.trashedCatalog,
      );
      expect(again.pendingSourcePaths, [source.path]);
      expect(
        File(p.join(root.path, 'library/sample.txt')).existsSync(),
        isFalse,
      );
    }
  });
}
