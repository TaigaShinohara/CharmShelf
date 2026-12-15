import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' as ja;
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/player_notifier.dart';

class _Audio extends Mock implements ja.AudioPlayer {}

class _Player extends PlayerNotifier {
  @override
  PlayerState build() => PlayerState();
  void seed(PlayerState value) => state = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _Player player;
  late _Audio audio;
  late List<double> volumes;

  setUp(() {
    player = _Player();
    container = ProviderContainer(
      overrides: [playerNotifierProvider.overrideWith(() => player)],
    );
    container.listen(playerNotifierProvider, (_, _) {});
    audio = _Audio();
    volumes = [];
    when(() => audio.setVolume(any())).thenAnswer((invocation) async {
      volumes.add(invocation.positionalArguments.single as double);
    });
    when(() => audio.stop()).thenAnswer((_) async {});
    when(() => audio.dispose()).thenAnswer((_) async {});
  });

  tearDown(() async {
    await player.stop();
    container.dispose();
  });

  void duck({required bool isMuted}) {
    player.seed(
      PlayerState(
        currentItem: MediaItem()
          ..id = 1
          ..path = 'sound.mp3'
          ..mimeType = 'audio/mpeg',
        audioPlayer: audio,
        isPlaying: true,
        volume: 0.8,
        isMuted: isMuted,
      ),
    );
    for (final begin in [true, false]) {
      player.handleInterruption(
        AudioInterruptionEvent(begin, AudioInterruptionType.duck),
      );
    }
  }

  test('ミュート中は、duckの開始でも終了でも音を出さない', () {
    duck(isMuted: true);

    expect(volumes, [0, 0]);
  });

  test('ミュートしていなければ、duckの間だけ音量を半分にする', () {
    duck(isMuted: false);

    expect(volumes, [0.4, 0.8]);
  });
}
