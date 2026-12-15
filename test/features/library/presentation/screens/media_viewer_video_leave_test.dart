import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/viewer_source_context.dart';
import 'package:private_shelf/features/library/presentation/providers/media_item_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
import 'package:private_shelf/features/library/presentation/screens/media_viewer_screen.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

class _Video extends Mock implements VideoPlayerController {}

class _Audio extends Mock implements ja.AudioPlayer {}

/// 再生を始めた体裁だけを作り、一時停止は本物の処理を通す。
class _Player extends PlayerNotifier {
  _Player(this.video, this.audio);

  final _Video video;
  final _Audio audio;
  final playedItemIds = <int>[];

  @override
  PlayerState build() => PlayerState();

  @override
  Future<void> play(
    MediaItem item, {
    File? file,
    bool isExpanded = true,
    bool showMiniPlayer = true,
    List<MediaItem>? playlist,
    Object? owner,
  }) async {
    playedItemIds.add(item.id);
    state = PlayerState(
      currentItem: item,
      videoPlayerController: item.isVideo ? video : null,
      audioPlayer: item.isAudio ? audio : null,
      isPlaying: true,
      isExpanded: isExpanded,
      showMiniPlayer: showMiniPlayer,
    );
  }

  @override
  Future<void> stop({Object? owner}) async {}
}

void main() {
  MediaItem item(int id, String name, String mimeType) => MediaItem()
    ..id = id
    ..path = name
    ..type = MediaType.file
    ..mimeType = mimeType
    ..sourceType = MediaSourceType.localCopy;

  final video = item(701, 'video.mp4', 'video/mp4');
  final audio = item(702, 'audio.mp3', 'audio/mpeg');
  final image = item(703, 'image.png', 'image/png');

  late _Video videoController;
  late _Audio audioPlayer;
  late _Player player;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    videoController = _Video();
    audioPlayer = _Audio();
    var value = const VideoPlayerValue(
      duration: Duration(seconds: 120),
      position: Duration(seconds: 35),
      isInitialized: true,
      isPlaying: true,
    );
    when(() => videoController.value).thenAnswer((_) => value);
    when(() => videoController.pause()).thenAnswer((_) async {
      value = value.copyWith(isPlaying: false);
    });
    when(() => audioPlayer.pause()).thenAnswer((_) async {});
    // 音声の画面と操作部品が参照する値。
    when(() => audioPlayer.processingState)
        .thenReturn(ja.ProcessingState.loading);
    when(() => audioPlayer.positionStream)
        .thenAnswer((_) => Stream.value(const Duration(seconds: 35)));
    when(() => audioPlayer.duration).thenReturn(const Duration(seconds: 120));
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(
    WidgetTester tester,
    List<MediaItem> items, {
    bool embeddedInOverlay = false,
  }) async {
    player = _Player(videoController, audioPlayer);
    container = ProviderContainer(
      overrides: [
        appDocumentsPathSyncProvider.overrideWithValue('/tmp'),
        for (final entry in items)
          mediaItemProvider(entry.id).overrideWith((ref) => entry),
        playerNotifierProvider.overrideWith(() => player),
      ],
    );
    addTearDown(container.dispose);
    if (embeddedInOverlay) {
      // オーバーレイのビューアは、展開して再生中の項目から開く。
      container.listen(playerNotifierProvider, (_, _) {});
      await container.read(playerNotifierProvider.notifier).play(items.first);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaViewerScreen(
            initialItem: items.first,
            embeddedInOverlay: embeddedInOverlay,
            sourceContext: ViewerSourceContext.customList(items),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> goToPage(WidgetTester tester, int page) async {
    tester
        .widget<PageView>(find.byKey(const Key('media_viewer_page_view')))
        .controller!
        .animateToPage(
          page,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
    await settle(tester);
  }

  for (final embedded in [false, true]) {
    final viewer = embedded ? 'オーバーレイ' : '単独';

    testWidgets('$viewerビューアで動画から画像へ移ると一時停止する', (tester) async {
      await open(tester, [video, image], embeddedInOverlay: embedded);
      expect(container.read(playerNotifierProvider).isPlaying, isTrue);

      await goToPage(tester, 1);

      verify(() => videoController.pause()).called(1);
      final state = container.read(playerNotifierProvider);
      expect(state.isPlaying, isFalse);
      // 位置を残すため、停止（解放）はしない。
      expect(state.currentItem?.id, video.id);
    });
  }

  testWidgets('ページを移りきらないスワイプでは、動画を止めない', (tester) async {
    await open(tester, [video, image]);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('media_viewer_page_view'))),
    );
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await settle(tester);

    verifyNever(() => videoController.pause());
    expect(container.read(playerNotifierProvider).isPlaying, isTrue);
  });

  testWidgets('音声は画像のページへ移っても再生を続ける', (tester) async {
    await open(tester, [audio, image]);

    await goToPage(tester, 1);

    verifyNever(() => audioPlayer.pause());
    expect(container.read(playerNotifierProvider).isPlaying, isTrue);
  });
}
