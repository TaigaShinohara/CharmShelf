import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:private_shelf/features/library/application/use_cases/scan_directory_use_case.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../helpers/test_helpers.dart';

class FakePathProviderPlatform extends PathProviderPlatform {
  final String tempPath;
  FakePathProviderPlatform(this.tempPath);

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

/// ホストのテストでも Android の列挙経路を通す。
class _SafStorageService extends ExternalStorageService {
  _SafStorageService(super.prefs);

  @override
  Stream<ExternalFileInfo> listFiles(
    Uri folderUri, {
    bool Function()? isCancelled,
  }) => listSafFiles(folderUri, isCancelled: isCancelled);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('selectUniqueDestinationPath keeps an unused requested name', () async {
    final result = await selectUniqueDestinationPath(
      '/downloads/report.pdf',
      (_) async => false,
    );

    expect(result, '/downloads/report.pdf');
  });

  test(
    'selectUniqueDestinationPath appends a suffix without losing extension',
    () async {
      final existing = {'/downloads/report.pdf', '/downloads/report (1).pdf'};

      final result = await selectUniqueDestinationPath(
        '/downloads/report.pdf',
        (path) async => existing.contains(path),
      );

      expect(result, '/downloads/report (2).pdf');
    },
  );

  test(
    'selectUniqueDestinationPath supports files without an extension',
    () async {
      final result = await selectUniqueDestinationPath(
        '/downloads/README',
        (path) async => path == '/downloads/README',
      );

      expect(result, '/downloads/README (1)');
    },
  );

  group('SAF復元元の読み取り', () {
    const events = EventChannel(
      'io.alexrintt.plugins/sharedstorage/event/documentfile',
    );
    const native = MethodChannel('com.tsmusic.privateshelf/saf');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory temporary;
    late PathProviderPlatform originalPathProvider;
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('saf_snapshot_test_');
      originalPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProviderPlatform(temporary.path);
      setupMockSharedPreferences();
    });
    tearDown(() async {
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(native, null);
      PathProviderPlatform.instance = originalPathProvider;
      await temporary.delete(recursive: true);
    });
    for (final scenario in [
      'success',
      'short-copy',
      'scan-error',
      'unsafe-name',
      'over-count',
      'empty',
    ]) {
      test('復元スナップショット: $scenario', () async {
        final copiedUris = <String>[];
        // 各SAFフォルダ走査で新しいEventChannelの購読を再現する。
        void installStreamHandler() {
          messenger.setMockStreamHandler(
            events,
            MockStreamHandler.inline(
              onListen: (arguments, sink) {
                final uri = (arguments as Map)['uri'] as String;
                if (scenario == 'scan-error') {
                  sink.error(code: 'denied', message: 'permission lost');
                } else if (scenario != 'empty') {
                  if (uri.endsWith('/metadata')) {
                    sink.success({
                      'uri': 'content://test/backup',
                      'name': 'metadata.json.bak',
                      'type': 'application/json',
                      'size': 3,
                    });
                    if (scenario == 'over-count') {
                      sink.success({
                        'uri': 'content://test/photo-2',
                        'name': 'photo-2.jpg',
                        'type': 'image/jpeg',
                        'size': 3,
                      });
                    }
                  } else {
                    sink.success({
                      'uri': 'content://test/photo',
                      'name': scenario == 'unsafe-name'
                          ? '../photo.jpg'
                          : 'photo.jpg',
                      'type': 'image/jpeg',
                      'size': 3,
                    });
                    sink.success({
                      'uri': 'content://test/metadata',
                      'name': '.tagshelf',
                      'type': 'vnd.android.document/directory',
                    });
                  }
                }
                sink.endOfStream();
                installStreamHandler();
              },
            ),
          );
        }

        installStreamHandler();
        messenger.setMockMethodCallHandler(native, (call) async {
          expect(call.method, 'copyUriToFile');
          final arguments = call.arguments as Map;
          copiedUris.add(arguments['uri'] as String);
          await File(
            arguments['destPath'] as String,
          ).writeAsBytes(scenario == 'short-copy' ? [1] : [1, 2, 3]);
          return true;
        });
        final service = ExternalStorageService(
          await SharedPreferences.getInstance(),
          maxImportFileCount: scenario == 'over-count' ? 1 : 100000,
        );
        final result = service.stageRecoveryFolder(
          Uri.parse('content://test/root'),
        );
        if (scenario == 'success') {
          final staged = await result;
          expect(
            await File(
              p.join(staged.path, '.tagshelf/metadata.json.bak'),
            ).readAsBytes(),
            [1, 2, 3],
          );
          expect(copiedUris, ['content://test/photo', 'content://test/backup']);
        } else {
          await expectLater(
            result,
            scenario == 'scan-error'
                ? throwsA(isA<PlatformException>())
                : throwsA(isA<FileSystemException>()),
          );
          expect(await temporary.list().toList(), isEmpty);
        }
      });
    }
  });

  group('SAFの再帰列挙', () {
    const events = EventChannel(
      'io.alexrintt.plugins/sharedstorage/event/documentfile',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = Uri.parse('content://test/root');

    Map<String, Object> file(String name) => {
      'uri': 'content://test/$name',
      'name': name,
      'type': 'image/jpeg',
      'size': 3,
    };
    Map<String, Object> directory(String name) => {
      'uri': 'content://test/$name',
      'name': name,
      'type': 'vnd.android.document/directory',
    };

    /// [failing] のフォルダだけ、一覧の取得を失敗させる。
    Future<ExternalStorageService> serviceFailingAt(String? failing) async {
      // 各SAFフォルダ走査で新しいEventChannelの購読を再現する。
      void installStreamHandler() {
        messenger.setMockStreamHandler(
          events,
          MockStreamHandler.inline(
            onListen: (arguments, sink) {
              final uri = (arguments as Map)['uri'] as String;
              final name = Uri.parse(uri).pathSegments.last;
              if (name == failing) {
                sink.error(code: 'denied', message: 'permission lost');
              } else if (name == 'root') {
                sink.success(directory('broken'));
                sink.success(directory('healthy'));
                sink.success(file('top.jpg'));
              } else if (name == 'healthy') {
                sink.success(file('nested.jpg'));
              }
              sink.endOfStream();
              installStreamHandler();
            },
          ),
        );
      }

      installStreamHandler();
      setupMockSharedPreferences();
      return _SafStorageService(await SharedPreferences.getInstance());
    }

    tearDown(() => messenger.setMockStreamHandler(events, null));

    test('全フォルダを読めれば、下の階層まで列挙する', () async {
      final service = await serviceFailingAt(null);

      final entries = await service.listFiles(root).toList();

      expect(entries.map((entry) => entry.relativePath), [
        'broken',
        'healthy',
        'top.jpg',
        p.join('healthy', 'nested.jpg'),
      ]);
    });

    for (final failing in ['root', 'broken']) {
      test('一覧を取得できないフォルダ($failing)があれば失敗する', () async {
        final service = await serviceFailingAt(failing);

        await expectLater(
          service.listFiles(root).toList(),
          throwsA(isA<PlatformException>()),
        );
      });
    }

    test('欠けたフォルダがあるスキャン結果を、完全な一覧として返さない', () async {
      final service = await serviceFailingAt('broken');

      final result = await ScanDirectoryUseCase(service).invoke(root);

      expect(result.isFailure, isTrue);
    });
  });

  group('ExternalStorageService 一時ファイルクリーンアップテスト', () {
    late Directory fakeTempDir;
    late Directory viewDir;

    setUp(() async {
      fakeTempDir = await Directory.systemTemp.createTemp('ext_storage_test');
      viewDir = Directory(p.join(fakeTempDir.path, 'external_view'));
      await viewDir.create(recursive: true);
      PathProviderPlatform.instance = FakePathProviderPlatform(
        fakeTempDir.path,
      );
    });

    tearDown(() async {
      if (await fakeTempDir.exists()) {
        await fakeTempDir.delete(recursive: true);
      }
    });

    test('cleanupTemp は external_view 内の全ファイルを削除する', () async {
      setupMockSharedPreferences();
      final prefs = await SharedPreferences.getInstance();
      final file1 = File(p.join(viewDir.path, 'file1.tmp'));
      await file1.writeAsString('test');
      final service = ExternalStorageService(prefs);

      expect(await file1.exists(), isTrue);
      await service.cleanupTemp();
      expect(await viewDir.exists(), isFalse);
    });

    test('cleanupOldTempFiles は期限切れファイルのみを削除する', () async {
      setupMockSharedPreferences();
      final prefs = await SharedPreferences.getInstance();
      final oldFile = File(p.join(viewDir.path, 'old.tmp'));
      await oldFile.writeAsString('old');
      // 最終更新日を2日前に設定
      await oldFile.setLastModified(
        DateTime.now().subtract(const Duration(days: 2)),
      );

      final newFile = File(p.join(viewDir.path, 'new.tmp'));
      await newFile.writeAsString('new');

      final service = ExternalStorageService(prefs);
      await service.cleanupOldTempFiles(maxAge: const Duration(hours: 24));

      expect(await oldFile.exists(), isFalse);
      expect(await newFile.exists(), isTrue);
    });

    test('cleanupOldTempFiles は削除対象ファイルが既に存在しない場合でも安全に処理を完了する', () async {
      setupMockSharedPreferences();
      final prefs = await SharedPreferences.getInstance();
      final oldFile = File(p.join(viewDir.path, 'old2.tmp'));
      await oldFile.writeAsString('old2');
      await oldFile.setLastModified(
        DateTime.now().subtract(const Duration(days: 2)),
      );

      final service = ExternalStorageService(prefs);
      // 例外がスローされずに正常完了することを確認
      await expectLater(
        service.cleanupOldTempFiles(maxAge: const Duration(hours: 24)),
        completes,
      );
      expect(await oldFile.exists(), isFalse);
    });
  });

  group('原子的な外部ファイルコピー', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('atomic_external_copy_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('途中コピーが失敗した場合は完成ファイルもpartファイルも残さない', () async {
      final destination = File(p.join(tempDir.path, 'snapshot.bin'));

      final copied = await writeAtomicExternalSnapshot(
        destination: destination,
        writePartial: (partialFile) async {
          await partialFile.writeAsBytes([1, 2, 3], flush: true);
          return false;
        },
      );

      expect(copied, isFalse);
      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.part').exists(), isFalse);
    });

    test('コピー完了時だけpartファイルを完成名へ確定する', () async {
      final destination = File(p.join(tempDir.path, 'snapshot.bin'));

      final copied = await writeAtomicExternalSnapshot(
        destination: destination,
        writePartial: (partialFile) async {
          await partialFile.writeAsBytes([4, 5, 6], flush: true);
          return true;
        },
      );

      expect(copied, isTrue);
      expect(await destination.readAsBytes(), [4, 5, 6]);
      expect(await File('${destination.path}.part').exists(), isFalse);
    });

    test('空ファイルも正しい完成コピーとして扱う', () async {
      final destination = File(p.join(tempDir.path, 'empty.bin'));

      final copied = await writeAtomicExternalSnapshot(
        destination: destination,
        writePartial: (partialFile) async {
          await partialFile.writeAsBytes(const [], flush: true);
          return true;
        },
      );

      expect(copied, isTrue);
      expect(await destination.length(), 0);
    });

    test('コピー処理が例外終了してもpartファイルを残さない', () async {
      final destination = File(p.join(tempDir.path, 'exception.bin'));

      await expectLater(
        writeAtomicExternalSnapshot(
          destination: destination,
          writePartial: (partialFile) async {
            await partialFile.writeAsBytes([7, 8, 9], flush: true);
            throw StateError('simulated copy failure');
          },
        ),
        throwsStateError,
      );

      expect(await destination.exists(), isFalse);
      expect(await File('${destination.path}.part').exists(), isFalse);
    });

    test('大きなファイルを外部file URIへストリームコピーできる', () async {
      setupMockSharedPreferences();
      final prefs = await SharedPreferences.getInstance();
      final service = ExternalStorageService(prefs);
      final source = File(p.join(tempDir.path, 'source.bin'));
      final target = File(p.join(tempDir.path, 'export', 'target.bin'));
      final payload = List<int>.generate(
        8 * 1024 * 1024,
        (index) => index % 251,
        growable: false,
      );
      await source.writeAsBytes(payload, flush: true);

      final copied = await service.copyFileToUri(source, target.uri);

      expect(copied, isTrue);
      expect(await target.length(), await source.length());
      expect(await target.openRead(0, 4096).first, payload.sublist(0, 4096));
    });
  });

  group('取り込みのコピーは、進んでいるあいだは打ち切らない', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('watched_copy_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> waitUntil(Future<bool> Function() condition) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!await condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('The condition did not become true in time');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('見張りの時間より長くかかっても、書き込みが進んでいれば最後まで待つ', () async {
      final destination = File(p.join(tempDir.path, 'large.mp4'));
      const stallTimeout = Duration(milliseconds: 800);
      final started = DateTime.now();

      final copied = await writeAtomicExternalSnapshot(
        destination: destination,
        writePartial: (partialFile) => copyPartialWhileProgressing(
          partialFile: partialFile,
          stallTimeout: stallTimeout,
          pollInterval: const Duration(milliseconds: 20),
          startCopy: () async {
            final sink = partialFile.openWrite();
            for (var i = 0; i < 40; i++) {
              sink.add([i]);
              await sink.flush();
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            await sink.close();
            return true;
          },
        ),
      );

      expect(copied, isTrue);
      expect(DateTime.now().difference(started), greaterThan(stallTimeout));
      expect(await destination.length(), 40);
    });

    test('書き込みが止まったら打ち切り、後から書かれたファイルも残さない', () async {
      final destination = File(p.join(tempDir.path, 'stalled.mp4'));
      final partial = File('${destination.path}.part');
      final nativeCopy = Completer<bool?>();

      await expectLater(
        writeAtomicExternalSnapshot(
          destination: destination,
          writePartial: (partialFile) => copyPartialWhileProgressing(
            partialFile: partialFile,
            stallTimeout: const Duration(milliseconds: 200),
            pollInterval: const Duration(milliseconds: 20),
            startCopy: () => nativeCopy.future,
          ),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(await destination.exists(), isFalse);

      // ネイティブのコピーは止められず、待つのをやめた後に書き終わる。
      await partial.writeAsBytes([1, 2, 3], flush: true);
      nativeCopy.complete(true);

      await waitUntil(() async => !await partial.exists());
      expect(await destination.exists(), isFalse);
    });

    test('打ち切った後にコピーが失敗しても、未処理のエラーにしない', () async {
      final partial = File(p.join(tempDir.path, 'failed.mp4.part'));
      final nativeCopy = Completer<bool?>();

      await expectLater(
        copyPartialWhileProgressing(
          partialFile: partial,
          stallTimeout: const Duration(milliseconds: 200),
          pollInterval: const Duration(milliseconds: 20),
          startCopy: () => nativeCopy.future,
        ),
        throwsA(isA<TimeoutException>()),
      );

      nativeCopy.completeError(PlatformException(code: 'COPY_FAILED'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    test('見張りを指定しなければ、書き込みがなくてもコピーの結果を待つ', () async {
      final partial = File(p.join(tempDir.path, 'unwatched.part'));

      final copied = await copyPartialWhileProgressing(
        partialFile: partial,
        startCopy: () => Future<bool?>.delayed(
          const Duration(milliseconds: 300),
          () => true,
        ),
      );

      expect(copied, isTrue);
    });
  });

  group('iOSの書き出し先は、選んだフォルダにある既存のものを上書きしない', () {
    late Directory folder;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('export_no_overwrite_');
    });

    tearDown(() async {
      if (await folder.exists()) await folder.delete(recursive: true);
    });

    test('空いていれば、指定した名前でファイルを作る', () async {
      final created = await createUniqueExternalFile(folder.path, 'photo.jpg');

      expect(created.path, p.join(folder.path, 'photo.jpg'));
      expect(await created.length(), 0);
    });

    test('同じ名前のファイルがあれば、番号を付けた名前で新しく作る', () async {
      final existing = File(p.join(folder.path, 'photo.jpg'));
      await existing.writeAsBytes([1, 2, 3], flush: true);

      final created = await createUniqueExternalFile(folder.path, 'photo.jpg');

      expect(p.basename(created.path), 'photo (1).jpg');
      expect(await created.length(), 0);
      expect(await existing.readAsBytes(), [1, 2, 3]);
    });

    test('同じ名前のフォルダがあれば、ファイルはその名前を使わない', () async {
      await Directory(p.join(folder.path, 'photo.jpg')).create();

      final created = await createUniqueExternalFile(folder.path, 'photo.jpg');

      expect(p.basename(created.path), 'photo (1).jpg');
    });

    test('同じ名前のフォルダやファイルがあれば、番号を付けたフォルダを作る', () async {
      final existing = Directory(p.join(folder.path, 'Album'));
      await File(p.join(existing.path, 'photo.jpg')).create(recursive: true);
      final note = File(p.join(folder.path, 'Album (1)'));
      await note.writeAsString('note', flush: true);

      final created = await createUniqueExternalDirectory(
        folder.path,
        'Album',
      );

      expect(p.basename(created.path), 'Album (2)');
      expect(await created.list().isEmpty, isTrue);
      expect(await existing.list().length, 1);
      expect(await note.readAsString(), 'note');
    });

    test('中身のある既存ファイルへはコピーせず、失敗としても消さない', () async {
      setupMockSharedPreferences();
      final prefs = await SharedPreferences.getInstance();
      final service = ExternalStorageService(prefs);
      final source = File(p.join(folder.path, 'source.bin'));
      await source.writeAsBytes([9, 9, 9, 9], flush: true);
      final existing = File(p.join(folder.path, 'photo.jpg'));
      await existing.writeAsBytes([1, 2, 3], flush: true);

      final copied = await service.copyFileToUri(source, existing.uri);

      expect(copied, isFalse);
      expect(await existing.readAsBytes(), [1, 2, 3]);
    });
  });

  group('Androidのフォルダ選択で要求する権限', () {
    const channel = MethodChannel(
      'io.alexrintt.plugins/sharedstorage/documentfile',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return 'content://test/tree/primary%3AMovies';
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<ExternalStorageService> service() async {
      setupMockSharedPreferences();
      return ExternalStorageService(await SharedPreferences.getInstance());
    }

    test('取り込み元は書き込み権限を要求せず、永続権限は読み取りで残す', () async {
      final uri = await (await service()).pickFolderAndroid(readOnly: true);

      expect(uri, Uri.parse('content://test/tree/primary%3AMovies'));
      expect(calls.single.method, 'openDocumentTree');
      final arguments = calls.single.arguments as Map;
      expect(arguments['grantWritePermission'], isFalse);
      expect(arguments['persistablePermission'], isTrue);
    });

    test('書き出し先など、書き込みが要る用途は従来どおり書き込み権限を要求する', () async {
      await (await service()).pickFolderAndroid();

      final arguments = calls.single.arguments as Map;
      expect(arguments['grantWritePermission'], isTrue);
      expect(arguments['persistablePermission'], isTrue);
    });
  });
}
