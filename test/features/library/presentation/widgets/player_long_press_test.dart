import 'package:chewie/chewie.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/feedback/feedback_service.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';
import 'package:private_shelf/features/library/presentation/widgets/audio_player_view.dart';
import 'package:private_shelf/features/library/presentation/widgets/video_player_view.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:video_player/video_player.dart';

class _Video extends Mock implements VideoPlayerController {}

class _Audio extends Mock implements ja.AudioPlayer {}

class _Feedback extends Mock implements FeedbackService {}

class _Player extends PlayerNotifier {
  _Player(this._initial);

  final PlayerState _initial;
  final speeds = <double>[];
  int skips = 0;

  @override
  PlayerState build() => _initial;

  @override
  Future<void> setPlaybackSpeed(double speed) async => speeds.add(speed);

  @override
  Future<void> skip(Duration duration) async => skips++;

  void replace(PlayerState next) => state = next;
}

MediaItem _item(int id) => MediaItem()
  ..id = id
  ..path = 'media/$id.mp4'
  ..type = MediaType.file;

PlayerState _videoState(MediaItem item) {
  final video = _Video();
  when(() => video.value).thenReturn(
    const VideoPlayerValue(
      duration: Duration(minutes: 2),
      size: Size(16, 9),
      isInitialized: true,
    ),
  );
  when(() => video.playerId)
      .thenReturn(VideoPlayerController.kUninitializedPlayerId);
  when(() => video.setLooping(any())).thenAnswer((_) async {});
  final chewie = ChewieController(
    videoPlayerController: video,
    showControls: false,
    aspectRatio: 16 / 9,
  );
  addTearDown(chewie.dispose);
  return PlayerState(
    currentItem: item,
    videoPlayerController: video,
    chewieController: chewie,
  );
}

PlayerState _audioState(MediaItem item) {
  final audio = _Audio();
  when(() => audio.processingState).thenReturn(ja.ProcessingState.ready);
  return PlayerState(currentItem: item, audioPlayer: audio);
}

void main() {
  final views = <String, (Widget Function(MediaItem), PlayerState Function())>{
    '動画': ((item) => VideoPlayerView(item: item), () => _videoState(_item(1))),
    '音声': ((item) => AudioPlayerView(item: item), () => _audioState(_item(1))),
  };

  for (final entry in views.entries) {
    final (buildView, buildState) = entry.value;

    group('${entry.key}の長押し', () {
      late _Player player;
      late _Feedback feedback;

      setUp(() {
        player = _Player(buildState());
        feedback = _Feedback();
        when(() => feedback.lightImpact()).thenAnswer((_) async {});
        when(() => feedback.mediumImpact()).thenAnswer((_) async {});
      });

      Future<void> pump(WidgetTester tester, {bool showView = true}) =>
          tester.pumpWidget(
            ProviderScope(
              overrides: [
                playerNotifierProvider.overrideWith(() => player),
                feedbackServiceProvider.overrideWith((ref) => feedback),
              ],
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: showView ? buildView(_item(1)) : const SizedBox(),
                ),
              ),
            ),
          );

      Future<TestGesture> hold(
        WidgetTester tester, {
        required bool right,
      }) async {
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;
        final gesture = await tester.startGesture(
          Offset(size.width * (right ? 0.75 : 0.25), size.height / 2),
        );
        await tester.pump(kLongPressTimeout + const Duration(seconds: 1));
        return gesture;
      }

      testWidgets('指を離すと元の速さに戻る', (tester) async {
        await pump(tester);
        final gesture = await hold(tester, right: true);
        expect(find.text('2.0x'), findsOneWidget);

        await gesture.up();
        await tester.pump();

        expect(player.speeds, [2.0, 1.0]);
        expect(find.text('2.0x'), findsNothing);
      });

      testWidgets('タッチが中断されても元の速さに戻る', (tester) async {
        await pump(tester);
        final gesture = await hold(tester, right: true);

        await gesture.cancel();
        await tester.pump();

        expect(player.speeds, [2.0, 1.0]);
        expect(find.text('2.0x'), findsNothing);
      });

      testWidgets('タッチが中断されたら巻き戻しを止める', (tester) async {
        await pump(tester);
        final gesture = await hold(tester, right: false);
        expect(player.skips, greaterThan(0));

        await gesture.cancel();
        await tester.pump();
        final skips = player.skips;
        await tester.pump(const Duration(seconds: 1));

        expect(player.skips, skips);
        expect(find.text('<<'), findsNothing);
      });

      testWidgets('長押し中に画面が閉じられても元の速さに戻る', (tester) async {
        await pump(tester);
        final gesture = await hold(tester, right: true);

        await pump(tester, showView: false);
        await tester.pump();
        await gesture.up();

        expect(player.speeds, [2.0, 1.0]);
      });

      testWidgets('長押し中に別の項目へ切り替わったら表示を残さない', (tester) async {
        await pump(tester);
        final original = player.state;
        final gesture = await hold(tester, right: true);

        player.replace(original.copyWith(currentItem: _item(2)));
        await tester.pump();
        await gesture.up();
        player.replace(original);
        await tester.pump();

        expect(find.text('2.0x'), findsNothing);
      });

      testWidgets('長押し中に別の項目へ切り替わったら巻き戻しを止める', (tester) async {
        await pump(tester);
        final original = player.state;
        final gesture = await hold(tester, right: false);

        player.replace(original.copyWith(currentItem: _item(2)));
        await tester.pump();
        final skips = player.skips;
        await tester.pump(const Duration(seconds: 1));
        await gesture.up();

        expect(player.skips, skips);
      });

      testWidgets('短いタップでは速さを変えない', (tester) async {
        await pump(tester);
        final size = tester.view.physicalSize / tester.view.devicePixelRatio;

        await tester.tapAt(Offset(size.width * 0.75, size.height / 2));
        await tester.pump(const Duration(seconds: 1));

        expect(player.speeds, isEmpty);
      });
    });
  }
}
