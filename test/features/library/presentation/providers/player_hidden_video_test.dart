import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Paths extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// 読み込みの完了をテストから知らせられる、動画プレイヤーの土台。
class _VideoPlatform extends VideoPlayerPlatform {
  final events = StreamController<VideoEvent>();
  final created = Completer<void>();
  var playCount = 0;

  void finishLoading() => events.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(seconds: 120),
      size: const Size(16, 9),
    ),
  );

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    created.complete();
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events.stream;

  @override
  Future<void> play(int playerId) async => playCount++;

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
  late Directory directory;
  late File source;
  late _VideoPlatform platform;
  late PathProviderPlatform originalPaths;
  late VideoPlayerPlatform originalVideo;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('player_hidden_');
    source = File('${directory.path}/video.mp4')..writeAsBytesSync([0]);
    originalPaths = PathProviderPlatform.instance;
    originalVideo = VideoPlayerPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    platform = _VideoPlatform();
    VideoPlayerPlatform.instance = platform;
    container = ProviderContainer();
    container.listen(playerNotifierProvider, (_, _) {});
    player = container.read(playerNotifierProvider.notifier);
  });

  tearDown(() async {
    await player.stop();
    container.dispose();
    PathProviderPlatform.instance = originalPaths;
    VideoPlayerPlatform.instance = originalVideo;
    await directory.delete(recursive: true);
  });

  final video = MediaItem()
    ..id = 1
    ..path = 'video.mp4'
    ..mimeType = 'video/mp4';

  PlayerState state() => container.read(playerNotifierProvider);

  Future<void> finishLoading(Future<void> pending) async {
    await platform.created.future;
    platform.finishLoading();
    await pending;
    await pumpEventQueue();
  }

  test('ページに留まれば、読み込み終えた動画を自動再生する', () async {
    final pending = player.play(video, file: source, owner: Object());

    await finishLoading(pending);

    expect(platform.playCount, 1);
    expect(state().isPlaying, isTrue);
  });

  for (final afterCreation in [false, true]) {
    final timing = afterCreation ? '読み込みの途中' : '再生を頼んだ直後';

    test('$timingに動画のページを離れたら、自動再生しない', () async {
      final owner = Object();
      final pending = player.play(video, file: source, owner: owner);
      if (afterCreation) await platform.created.future;

      await player.pauseHiddenVideo(owner: owner, leftItemId: video.id);
      await finishLoading(pending);

      expect(platform.playCount, 0);
      expect(state().isPlaying, isFalse);
      // 戻って再生できるように、読み込んだ状態は残す。
      expect(state().currentItem?.id, video.id);
      expect(state().chewieController, isNotNull);
    });
  }

  test('離れた後、読み込み中に再生を指示したら再生する', () async {
    final owner = Object();
    final pending = player.play(video, file: source, owner: owner);
    await platform.created.future;
    await player.pauseHiddenVideo(owner: owner, leftItemId: video.id);

    await player.resume();
    await finishLoading(pending);

    expect(platform.playCount, 1);
    expect(state().isPlaying, isTrue);
  });

  test('別の画面が始めた、離れたページではない動画は止めない', () async {
    await finishLoading(player.play(video, file: source, owner: Object()));

    await player.pauseHiddenVideo(owner: Object(), leftItemId: 999);

    expect(state().isPlaying, isTrue);
  });
}
