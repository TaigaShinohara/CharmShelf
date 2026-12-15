import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Paths extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _Paths({required this.documents, required this.temporary});
  final String documents;
  final String temporary;
  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
  @override
  Future<String?> getTemporaryPath() async => temporary;
}

class _Storage extends Mock implements ExternalStorageService {}

/// 読み込みがすぐ終わる動画プレイヤーの土台。読み込みの失敗も再現できる。
class _VideoPlatform extends VideoPlayerPlatform {
  bool failLoading = false;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    // ignore: close_sinks
    final controller = StreamController<VideoEvent>();
    if (failLoading) {
      controller.addError(
        PlatformException(code: 'decode_failed', message: 'decode failed'),
      );
      return controller.stream;
    }
    controller.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 120),
        size: const Size(16, 9),
      ),
    );
    return controller.stream;
  }

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool preventsDisplaySleepDuringVideoPlayback,
  ) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late PlayerNotifier player;
  late Directory root;
  late Directory documents;
  late Directory temporary;
  late Directory viewDir;
  late _Storage storage;
  late _VideoPlatform platform;
  late PathProviderPlatform originalPaths;
  late VideoPlayerPlatform originalVideo;

  setUpAll(() => registerFallbackValue(Uri()));

  setUp(() async {
    root = await Directory.systemTemp.createTemp('player_external_temp_');
    documents = await Directory(p.join(root.path, 'documents')).create();
    temporary = await Directory(p.join(root.path, 'tmp')).create();
    viewDir = await Directory(p.join(temporary.path, 'external_view')).create();
    originalPaths = PathProviderPlatform.instance;
    originalVideo = VideoPlayerPlatform.instance;
    PathProviderPlatform.instance = _Paths(
      documents: documents.path,
      temporary: temporary.path,
    );
    platform = _VideoPlatform();
    VideoPlayerPlatform.instance = platform;
    storage = _Storage();
    container = ProviderContainer(
      overrides: [
        externalStorageServiceProvider.overrideWith((ref) async => storage),
      ],
    );
    container.listen(playerNotifierProvider, (_, _) {});
    player = container.read(playerNotifierProvider.notifier);
  });

  tearDown(() async {
    await player.stop();
    container.dispose();
    PathProviderPlatform.instance = originalPaths;
    VideoPlayerPlatform.instance = originalVideo;
    await root.delete(recursive: true);
  });

  MediaItem preview(int id, Uri source) => MediaItem()
    ..id = id
    ..path = source.toString()
    ..originalPath = 'clip$id.mp4'
    ..mimeType = 'video/mp4'
    ..isImportPreview = true;

  /// SAF のコピーに見立てて、`external_view` に実体を作る。
  File makeCopy(String name) =>
      File(p.join(viewDir.path, name))..writeAsBytesSync([0]);

  PlayerState state() => container.read(playerNotifierProvider);

  test('停止すると、再生のために作った一時コピーを消す', () async {
    final copy = makeCopy('copy1.mp4');
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => copy.path);

    await player.play(preview(1, Uri.parse('content://doc/1')));
    expect(state().error, isNull);
    expect(copy.existsSync(), isTrue);

    await player.stop();

    expect(copy.existsSync(), isFalse);
  });

  test('別の項目へ切り替えると、前の項目の一時コピーを消す', () async {
    final first = makeCopy('copy1.mp4');
    final second = makeCopy('copy2.mp4');
    final copies = [first, second];
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => copies.removeAt(0).path);

    await player.play(preview(1, Uri.parse('content://doc/1')));
    expect(first.existsSync(), isTrue);

    await player.play(preview(2, Uri.parse('content://doc/2')));

    expect(first.existsSync(), isFalse);
    expect(second.existsSync(), isTrue);
  });

  test('初期化に失敗したときも、一時コピーを消す', () async {
    final copy = makeCopy('copy1.mp4');
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => copy.path);
    platform.failLoading = true;

    await player.play(preview(1, Uri.parse('content://doc/1')));

    expect(state().error, isNotNull);
    expect(copy.existsSync(), isFalse);
  });

  test('コピーを待つあいだに別の項目へ移ったら、遅れて届いたコピーを消す', () async {
    final late = makeCopy('late.mp4');
    final next = makeCopy('next.mp4');
    final lateCopy = Completer<String?>();
    var calls = 0;
    when(() => storage.copyToTemp(any(), any())).thenAnswer((_) {
      calls++;
      return calls == 1 ? lateCopy.future : Future.value(next.path);
    });

    final first = player.play(preview(1, Uri.parse('content://doc/1')));
    await pumpEventQueue();
    await player.play(preview(2, Uri.parse('content://doc/2')));
    lateCopy.complete(late.path);
    await first;
    await pumpEventQueue();

    expect(late.existsSync(), isFalse);
    expect(next.existsSync(), isTrue);
  });

  test('元のファイルをそのまま貸す場合は、停止しても消さない', () async {
    // iOS などでは copyToTemp が元のファイルの場所を返す。
    final original = File(p.join(root.path, 'original.mp4'))
      ..writeAsBytesSync([0]);
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => original.path);

    await player.play(preview(1, Uri.file(original.path)));
    await player.stop();

    expect(original.existsSync(), isTrue);
  });

  test('一時フォルダの外のファイルは、貸し出された場合でも消さない', () async {
    final outside = File(p.join(documents.path, 'user.mp4'))
      ..writeAsBytesSync([0]);
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => outside.path);

    await player.play(preview(1, Uri.parse('content://doc/1')));
    await player.stop();

    expect(outside.existsSync(), isTrue);
  });

  test('一時フォルダ内でも external_view の外は消さない', () async {
    final other = File(p.join(temporary.path, 'other_cache.mp4'))
      ..writeAsBytesSync([0]);
    when(() => storage.copyToTemp(any(), any()))
        .thenAnswer((_) async => other.path);

    await player.play(preview(1, Uri.parse('content://doc/1')));
    await player.stop();

    expect(other.existsSync(), isTrue);
  });
}
