import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/secure_storage_service.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/test_helpers.dart';

const _storeKey = 'ios_security_scoped_bookmarks_v1';

/// メモリ上だけに保存する。書き込みの失敗も再現できる。
class _MemorySecureStorage extends SecureStorageService {
  _MemorySecureStorage([Map<String, String>? bookmarks])
    : values = {if (bookmarks != null) _storeKey: jsonEncode(bookmarks)};

  final Map<String, String> values;
  bool failWrites = false;
  bool failReads = false;

  Map<String, dynamic> get bookmarks =>
      jsonDecode(values[_storeKey] ?? '{}') as Map<String, dynamic>;

  @override
  Future<Result<String?, AppError>> read({required String key}) async {
    if (failReads) return Result.failure(AppError.database('read failed'));
    return Result.success(values[key]);
  }

  @override
  Future<Result<void, AppError>> write({
    required String key,
    required String value,
  }) async {
    if (failWrites) return Result.failure(AppError.database('write failed'));
    values[key] = value;
    return Result.success(null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    'com.example.private_shelf/security_scoped_resource',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Object? Function(MethodCall call) onCall;
  late SharedPreferences prefs;

  setUp(() async {
    calls = [];
    onCall = (_) => true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final response = onCall(call);
      if (response is Exception) throw response;
      return response;
    });
    setupMockSharedPreferences();
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  ExternalStorageService build(SecureStorageService storage) =>
      ExternalStorageService(prefs, secureStorage: storage, isIOS: true);

  group('一時的に選んだフォルダのSecurity-Scope解放', () {
    test('永続Bookmarkにないフォルダは、nativeのstopAccessingを呼んで解放する', () async {
      final service = build(_MemorySecureStorage());

      await service.releaseTemporaryFolder(Uri.file('/export/dest'));

      final stops = calls.where((c) => c.method == 'stopAccessing').toList();
      expect(stops, hasLength(1));
      expect((stops.single.arguments as Map)['path'], '/export/dest');
    });

    test('ほかの機能が永続Bookmarkとして持つフォルダは、アクセスを奪わない', () async {
      final service = build(_MemorySecureStorage({'/export/dest': 'b'}));

      await service.releaseTemporaryFolder(Uri.file('/export/dest'));

      expect(calls.where((c) => c.method == 'stopAccessing'), isEmpty);
    });

    test('永続Bookmarkを読めなくても、解放は行う', () async {
      final storage = _MemorySecureStorage()..failReads = true;
      final service = build(storage);

      await service.releaseTemporaryFolder(Uri.file('/export/dest'));

      expect(calls.where((c) => c.method == 'stopAccessing'), hasLength(1));
    });

    test('解放できなかったときは例外で呼び出し側へ伝える', () async {
      onCall = (_) => false;
      final service = build(_MemorySecureStorage());

      await expectLater(
        service.releaseTemporaryFolder(Uri.file('/export/dest')),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'STOP_ACCESS_FAILED',
          ),
        ),
      );
    });
  });

  group('期限切れBookmarkの作り直し', () {
    test('起動時に期限切れを作り直し、保存済みのBookmarkを置き換える', () async {
      onCall = (call) {
        if (call.method != 'resolveBookmarkDetailed') return true;
        return switch ((call.arguments as Map)['bookmark']) {
          'old-stale' => {
            'path': '/a',
            'stale': true,
            'refreshedBookmark': 'new-a',
          },
          _ => {'path': '/b', 'stale': false},
        };
      };
      final storage = _MemorySecureStorage({
        '/a': 'old-stale',
        '/b': 'still-good',
      });
      final service = build(storage);

      await service.initialize();

      expect(storage.bookmarks, {'/a': 'new-a', '/b': 'still-good'});
      expect(service.staleBookmarkFailureCount, 0);
    });

    test('作り直せない期限切れは、保存済みを壊さず失敗として数える', () async {
      onCall = (call) => call.method == 'resolveBookmarkDetailed'
          ? {'path': '/a', 'stale': true}
          : true;
      final storage = _MemorySecureStorage({'/a': 'old-stale'});
      final service = build(storage);

      await service.initialize();

      expect(storage.bookmarks, {'/a': 'old-stale'});
      expect(service.staleBookmarkFailureCount, 1);
    });

    test('作り直したBookmarkを保存できなかったときも失敗として数える', () async {
      onCall = (call) => call.method == 'resolveBookmarkDetailed'
          ? {'path': '/a', 'stale': true, 'refreshedBookmark': 'new-a'}
          : true;
      final storage = _MemorySecureStorage({'/a': 'old-stale'});
      // 1回目（移行の書き込み）は通し、2回目（作り直しの保存）だけ失敗させる。
      final service = build(_FailingSecondWriteStorage(storage));

      await service.initialize();

      expect(service.staleBookmarkFailureCount, 1);
      expect(storage.bookmarks, {'/a': 'old-stale'});
    });
  });
}

/// 2回目の書き込みを失敗させる。
class _FailingSecondWriteStorage extends _MemorySecureStorage {
  _FailingSecondWriteStorage(this._inner);

  final _MemorySecureStorage _inner;
  var _writes = 0;

  @override
  Future<Result<String?, AppError>> read({required String key}) =>
      _inner.read(key: key);

  @override
  Future<Result<void, AppError>> write({
    required String key,
    required String value,
  }) {
    _writes++;
    if (_writes >= 2) {
      return Future.value(Result.failure(AppError.database('write failed')));
    }
    return _inner.write(key: key, value: value);
  }
}
