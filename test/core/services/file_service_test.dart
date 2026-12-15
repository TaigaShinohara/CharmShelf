import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:private_shelf/core/services/file_service.dart';
import 'package:private_shelf/core/services/import_copy_artifacts.dart';

class MockPathProviderPlatform extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  MockPathProviderPlatform(this.documentsPath);

  final String documentsPath;

  @override
  Future<String?> getApplicationDocumentsPath() async => documentsPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory documents;
  late FileService service;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('file_service_test_');
    PathProviderPlatform.instance = MockPathProviderPlatform(documents.path);
    service = FileService();
    await Directory(p.join(documents.path, 'library')).create();
  });

  tearDown(() async {
    if (await documents.exists()) {
      await documents.delete(recursive: true);
    }
  });

  test(
    'copyEntity rejects an existing file without changing its content',
    () async {
      final source = File(p.join(documents.path, 'library', 'source.txt'));
      final destination = File(
        p.join(documents.path, 'library', 'destination.txt'),
      );
      await source.writeAsString('source');
      await destination.writeAsString('keep');

      final result = await service.copyEntity(
        'library/source.txt',
        'library/destination.txt',
      );

      expect(result.isFailure, isTrue);
      expect(await source.readAsString(), 'source');
      expect(await destination.readAsString(), 'keep');
    },
  );

  test(
    'copyEntity rejects an existing directory instead of merging into it',
    () async {
      final source = Directory(p.join(documents.path, 'library', 'source'));
      final destination = Directory(
        p.join(documents.path, 'library', 'destination'),
      );
      await source.create();
      await destination.create();
      await File(p.join(source.path, 'source.txt')).writeAsString('source');
      await File(p.join(destination.path, 'keep.txt')).writeAsString('keep');

      final result = await service.copyEntity(
        'library/source',
        'library/destination',
      );

      expect(result.isFailure, isTrue);
      expect(
        await File(p.join(destination.path, 'keep.txt')).readAsString(),
        'keep',
      );
      expect(
        File(p.join(destination.path, 'source.txt')).existsSync(),
        isFalse,
      );
    },
  );

  test(
    'copyEntity removes its own partial copy when a nested file cannot be read',
    () async {
      final source = Directory(p.join(documents.path, 'library', 'source'));
      await Directory(p.join(source.path, 'a')).create(recursive: true);
      await File(p.join(source.path, 'a', 'ok.txt')).writeAsString('ok');
      final unreadable = File(p.join(source.path, 'z_locked.txt'));
      await unreadable.writeAsString('secret');
      await Process.run('chmod', ['000', unreadable.path]);
      addTearDown(() => Process.run('chmod', ['644', unreadable.path]));

      final result = await service.copyEntity(
        'library/source',
        'library/source_copy',
      );

      expect(result.isFailure, isTrue);
      // 失敗したコピーは跡形もなく消え、再試行を "already exists" で塞がない
      expect(
        Directory(p.join(documents.path, 'library', 'source_copy'))
            .existsSync(),
        isFalse,
      );
      // 元は一切変更しない
      expect(
        await File(p.join(source.path, 'a', 'ok.txt')).readAsString(),
        'ok',
      );
    },
    skip: Platform.isWindows ? 'POSIX permissions are required' : false,
  );

  test('moveEntity does not duplicate a folder when rename fails for a same-volume reason', () async {
    // 親が書き込み不可だと rename で取り出せない（EACCES）。以前はここで
    // コピー＋削除へ切り替わり、移動先に複製を作ったまま失敗していた。
    final parent = Directory(p.join(documents.path, 'library', 'locked'));
    final source = Directory(p.join(parent.path, 'src'));
    await source.create(recursive: true);
    await File(p.join(source.path, 'a.txt')).writeAsString('a');
    await Process.run('chmod', ['555', parent.path]);
    addTearDown(() => Process.run('chmod', ['755', parent.path]));

    final result = await service.moveEntity(
      'library/locked/src',
      'library/moved',
    );

    expect(result.isFailure, isTrue);
    expect(result.errorOrNull?.additionalData?['moveStarted'], isFalse);
    expect(
      Directory(p.join(documents.path, 'library', 'moved')).existsSync(),
      isFalse,
    );
    expect(await File(p.join(source.path, 'a.txt')).readAsString(), 'a');
  }, skip: Platform.isWindows ? 'POSIX permissions are required' : false);

  test(
    'stageDeletion reports moveStarted false when nothing was moved',
    () async {
      final parent = Directory(p.join(documents.path, 'library', 'locked'));
      final source = File(p.join(parent.path, 'a.txt'));
      await parent.create(recursive: true);
      await source.writeAsString('a');
      await Process.run('chmod', ['555', parent.path]);
      addTearDown(() => Process.run('chmod', ['755', parent.path]));

      final result = await service.stageDeletion(
        'library/locked/a.txt',
        '.trash/op-1/a.txt',
      );

      expect(result.isFailure, isTrue);
      expect(result.errorOrNull?.additionalData?['moveStarted'], isFalse);
      expect(
        File(p.join(documents.path, '.trash', 'op-1', 'a.txt')).existsSync(),
        isFalse,
      );
      expect(await source.readAsString(), 'a');
    },
    skip: Platform.isWindows ? 'POSIX permissions are required' : false,
  );

  test(
    'moveEntity reports moveStarted false when the destination exists',
    () async {
      await File(p.join(documents.path, 'library', 'a.txt')).writeAsString('a');
      await File(p.join(documents.path, 'library', 'b.txt')).writeAsString('b');

      final result = await service.moveEntity('library/a.txt', 'library/b.txt');

      expect(result.isFailure, isTrue);
      expect(result.errorOrNull?.additionalData?['moveStarted'], isFalse);
    },
  );

  test('importFileは選択後に容量が変わったファイルをコピーしない', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsBytes([1, 2, 3, 4]);

    final result = await service.importFile(source, expectedBytes: 3);

    expect(result.isFailure, isTrue);
    expect(
      await Directory(p.join(documents.path, 'library')).list().toList(),
      isEmpty,
    );
  });

  test('importFileは上限内かつ容量一致の通常ファイルをコピーする', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsBytes([1, 2, 3]);

    final result = await service.importFile(
      source,
      maxBytes: 3,
      expectedBytes: 3,
    );

    expect(result.isSuccess, isTrue);
    expect(
      await File(p.join(documents.path, result.dataOrNull!)).readAsBytes(),
      [1, 2, 3],
    );
  });

  test('同名ファイルの並行インポートは排他的に別名へ確定する', () async {
    final source = File(p.join(documents.path, 'same.jpg'));
    await source.writeAsBytes([1, 2, 3]);

    final results = await Future.wait([
      service.importFile(source, sourceFileName: 'same.jpg'),
      service.importFile(source, sourceFileName: 'same.jpg'),
    ]);

    expect(results.every((result) => result.isSuccess), isTrue);
    expect(results.map((result) => result.dataOrNull).toSet(), hasLength(2));
    final names = await Directory(p.join(documents.path, 'library'))
        .list()
        .map((entity) => p.basename(entity.path))
        .toList();
    expect(
      names.where((name) => name.endsWith('.tagshelf-reservation')),
      isEmpty,
    );
  });

  test('コピーの正確な所有パスを作成前に記録し元ファイルと他者の予約を保護する', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsBytes([1, 2, 3]);
    final otherReservation = File(
      p.join(documents.path, 'library', 'same.jpg.tagshelf-reservation'),
    );
    await otherReservation.writeAsString('another operation');
    final planned = <ImportCopyArtifacts>[];
    final result = await service.importFile(
      source,
      sourceFileName: 'same.jpg',
      importOperationId: 'exact-operation',
      onDestinationPrepared: (path) async {
        final artifacts = ImportCopyArtifacts(
          operationId: 'exact-operation',
          destinationPath: path,
        );
        planned.add(artifacts);
        expect(FileService.isImportActive('exact-operation'), isTrue);
        expect(
          await File(p.join(documents.path, artifacts.partialPath)).exists(),
          isFalse,
        );
      },
    );
    expect(result.dataOrNull, 'library/same_2.jpg');
    expect(planned.map((entry) => entry.destinationPath), [
      'library/same.jpg',
      'library/same_2.jpg',
    ]);
    expect(await otherReservation.readAsString(), 'another operation');
    expect(await source.readAsBytes(), [1, 2, 3]);
    expect(
      await File(p.join(documents.path, result.dataOrNull!)).readAsBytes(),
      [1, 2, 3],
    );
    expect(
      await File(p.join(documents.path, planned.last.partialPath)).exists(),
      isFalse,
    );
    expect(
      await File(p.join(documents.path, planned.last.reservationPath)).exists(),
      isFalse,
    );
    expect(FileService.isImportActive('exact-operation'), isFalse);
  });

  test('journal記録失敗は一時物作成より先に止まり元ファイルを保つ', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsString('original');
    final result = await service.importFile(
      source,
      importOperationId: 'journal-failure',
      onDestinationPrepared: (_) async =>
          throw StateError('journal unavailable'),
    );
    expect(result.isFailure, isTrue);
    expect(
      await Directory(p.join(documents.path, 'library')).list().toList(),
      isEmpty,
    );
    expect(await source.readAsString(), 'original');
    expect(FileService.isImportActive('journal-failure'), isFalse);
  });

  test('importFileは同じ名前のフォルダを使わず、中身を残して別名へコピーする', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsBytes([1, 2, 3]);
    final existing = Directory(p.join(documents.path, 'library', 'photo.jpg'));
    await existing.create();
    await File(p.join(existing.path, 'keep.txt')).writeAsString('keep');

    final result = await service.importFile(
      source,
      sourceFileName: 'photo.jpg',
    );

    expect(result.dataOrNull, 'library/photo_2.jpg');
    expect(
      await File(p.join(documents.path, 'library', 'photo_2.jpg'))
          .readAsBytes(),
      [1, 2, 3],
    );
    expect(
      await File(p.join(existing.path, 'keep.txt')).readAsString(),
      'keep',
    );
    final names = await Directory(p.join(documents.path, 'library'))
        .list()
        .map((entity) => p.basename(entity.path))
        .toList();
    expect(names, unorderedEquals(['photo.jpg', 'photo_2.jpg']));
  });

  test('importFileは壊れたリンクの名前も使わない', () async {
    final source = File(p.join(documents.path, 'source.jpg'));
    await source.writeAsBytes([1, 2, 3]);
    final link = Link(p.join(documents.path, 'library', 'photo.jpg'));
    await link.create(p.join(documents.path, 'missing-target'));

    final result = await service.importFile(
      source,
      sourceFileName: 'photo.jpg',
    );

    expect(result.dataOrNull, 'library/photo_2.jpg');
    expect(await link.exists(), isTrue);
    expect(await File(link.path).exists(), isFalse);
  }, skip: Platform.isWindows);

  test('createUniqueDirectoryは既存のフォルダやファイルと重ならない名前で作る', () async {
    final folder = Directory(p.join(documents.path, 'library', 'Name'));
    await folder.create();
    await File(p.join(folder.path, 'keep.txt')).writeAsString('keep');
    await File(p.join(documents.path, 'library', 'Name (1)'))
        .writeAsString('f');

    final result = await service.createUniqueDirectory(
      parentRelativePath: 'library',
      name: 'Name',
    );

    expect(result.dataOrNull, 'library/Name (2)');
    expect(
      await Directory(p.join(documents.path, 'library', 'Name (2)')).exists(),
      isTrue,
    );
    expect(await File(p.join(folder.path, 'keep.txt')).readAsString(), 'keep');
    expect(
      await File(p.join(documents.path, 'library', 'Name (1)')).readAsString(),
      'f',
    );
  });

  test('createUniqueDirectoryの同時呼び出しは、それぞれ別のフォルダを作る', () async {
    final prepared = <String>[];
    Future<void> slowPrepare(String path) async {
      prepared.add(path);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    final results = await Future.wait([
      for (var i = 0; i < 4; i++)
        service.createUniqueDirectory(
          parentRelativePath: 'library',
          name: 'Same',
          onDestinationPrepared: slowPrepare,
        ),
    ]);

    expect(results.every((result) => result.isSuccess), isTrue);
    final paths = results.map((result) => result.dataOrNull!).toList();
    expect(paths.toSet(), hasLength(4));
    expect(
      paths,
      unorderedEquals([
        'library/Same',
        'library/Same (1)',
        'library/Same (2)',
        'library/Same (3)',
      ]),
    );
    // 記録した名前は、最終的に作ったフォルダと一致する。
    expect(prepared.toSet(), containsAll(paths));
    for (final path in paths) {
      expect(await Directory(p.join(documents.path, path)).exists(), isTrue);
    }
  });

  test('createUniqueDirectoryは記録中に同じ名前が作られたら次の名前を使う', () async {
    final taken = Directory(p.join(documents.path, 'library', 'Race'));
    final prepared = <String>[];

    final result = await service.createUniqueDirectory(
      parentRelativePath: 'library',
      name: 'Race',
      onDestinationPrepared: (path) async {
        prepared.add(path);
        if (prepared.length == 1) {
          // 別の処理が、名前を選んだ後で同じ名前を作った。
          await taken.create();
          await File(p.join(taken.path, 'keep.txt')).writeAsString('keep');
        }
      },
    );

    expect(prepared, ['library/Race', 'library/Race (1)']);
    expect(result.dataOrNull, 'library/Race (1)');
    expect(await File(p.join(taken.path, 'keep.txt')).readAsString(), 'keep');
    expect(
      await Directory(p.join(documents.path, 'library', 'Race (1)')).exists(),
      isTrue,
    );
  });
}
