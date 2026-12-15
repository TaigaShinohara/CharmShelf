import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:private_shelf/core/config/feature_flags.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/feedback/feedback_service.dart';
import 'package:private_shelf/core/feedback/sound_service.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';

class _MockSoundService extends Mock implements SoundService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HapticsEnabledAsync', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      container.dispose();
    });

    test('デフォルト値はtrue', () async {
      SharedPreferences.setMockInitialValues({});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(hapticsEnabledAsyncProvider.future);
      final enabled = container.read(hapticsEnabledProvider);

      expect(enabled, true);
    });

    test('保存された値を読み込める', () async {
      SharedPreferences.setMockInitialValues({'haptics_enabled': false});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(hapticsEnabledAsyncProvider.future);
      final enabled = container.read(hapticsEnabledProvider);

      expect(enabled, false);
    });

    test('setValueで値を保存できる', () async {
      SharedPreferences.setMockInitialValues({});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(hapticsEnabledAsyncProvider.future);
      await container
          .read(hapticsEnabledAsyncProvider.notifier)
          .setValue(false);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('haptics_enabled'), false);
    });
  });

  group('SoundEnabledAsync', () {
    late ProviderContainer container;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      container.dispose();
    });

    test('デフォルト値はテンプレートの指定に従う', () async {
      SharedPreferences.setMockInitialValues({});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(soundEnabledAsyncProvider.future);
      final enabled = container.read(soundEnabledProvider);

      expect(enabled, FeatureFlags.enableSound);
    });

    test('保存された値を読み込める', () async {
      SharedPreferences.setMockInitialValues({'sound_enabled': false});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(soundEnabledAsyncProvider.future);
      final enabled = container.read(soundEnabledProvider);

      expect(enabled, false);
    });

    test('setValueで値を保存できる', () async {
      SharedPreferences.setMockInitialValues({});
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWith(
            (ref) async => SharedPreferences.getInstance(),
          ),
        ],
      );

      await container.read(soundEnabledAsyncProvider.future);
      await container.read(soundEnabledAsyncProvider.notifier).setValue(false);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('sound_enabled'), false);
    });
  });

  group('FeedbackService の効果音', () {
    late _MockSoundService soundService;

    setUpAll(() => registerFallbackValue(SoundType.tap));

    setUp(() {
      soundService = _MockSoundService();
      when(() => soundService.play(any())).thenAnswer((_) async {});
    });

    // 画面がどの設定も監視していない状態（PIN解除など）を起動直後から再現する。
    FeedbackService start(Map<String, Object> saved) {
      SharedPreferences.setMockInitialValues(saved);
      final container = ProviderContainer(
        overrides: [soundServiceProvider.overrideWithValue(soundService)],
      );
      addTearDown(container.dispose);
      return container.read(feedbackServiceProvider);
    }

    Future<void> playAll(FeedbackService service) async {
      await service.tap();
      await service.success();
      await service.error();
    }

    test('利用者が変えていなければテンプレートの指定どおりに鳴らす', () async {
      await playAll(start({}));

      if (FeatureFlags.enableSound) {
        verify(() => soundService.play(any())).called(3);
      } else {
        verifyNever(() => soundService.play(any()));
      }
    });

    test('保存したOFFは起動直後から効く', () async {
      await playAll(start({'sound_enabled': false}));

      verifyNever(() => soundService.play(any()));
    });

    test('保存したONは起動直後から効く', () async {
      await playAll(start({'sound_enabled': true}));

      verifyInOrder([
        () => soundService.play(SoundType.tap),
        () => soundService.play(SoundType.success),
        () => soundService.play(SoundType.error),
      ]);
    });

    test('切り替えた設定は次の再生と再起動後に反映される', () async {
      SharedPreferences.setMockInitialValues({'sound_enabled': true});
      final container = ProviderContainer(
        overrides: [soundServiceProvider.overrideWithValue(soundService)],
      );
      addTearDown(container.dispose);
      final service = container.read(feedbackServiceProvider);
      await service.success();

      await container.read(soundEnabledAsyncProvider.notifier).setValue(false);
      await service.success();
      verify(() => soundService.play(SoundType.success)).called(1);

      final restarted = ProviderContainer(
        overrides: [soundServiceProvider.overrideWithValue(soundService)],
      );
      addTearDown(restarted.dispose);
      await restarted.read(feedbackServiceProvider).success();
      verifyNever(() => soundService.play(any()));
    });
  });

  group('FeedbackService', () {
    test('hapticsEnabledがfalseの場合でもエラーなく完了する', () async {
      final container = ProviderContainer(
        overrides: [
          hapticsEnabledProvider.overrideWith((ref) => false),
          soundEnabledProvider.overrideWith((ref) => false),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(feedbackServiceProvider);

      await expectLater(service.lightImpact(), completes);
      await expectLater(service.lightTap(), completes);
      await expectLater(service.mediumImpact(), completes);
      await expectLater(service.mediumTap(), completes);
      await expectLater(service.heavyImpact(), completes);
      await expectLater(service.heavyTap(), completes);
      await expectLater(service.selection(), completes);
      await expectLater(service.tap(), completes);
      await expectLater(service.success(), completes);
      await expectLater(service.error(), completes);
    });

    test('hapticsEnabledがtrueの場合でもエラーなく完了する', () async {
      final container = ProviderContainer(
        overrides: [
          hapticsEnabledProvider.overrideWith((ref) => true),
          soundEnabledProvider.overrideWith((ref) => false),
        ],
      );
      addTearDown(container.dispose);

      final service = container.read(feedbackServiceProvider);

      await expectLater(service.lightImpact(), completes);
      await expectLater(service.selection(), completes);
      await expectLater(service.tap(), completes);
    });
  });
}
