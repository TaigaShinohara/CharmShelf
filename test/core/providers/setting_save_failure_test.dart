import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/config/app_config.dart';
import 'package:private_shelf/core/config/feature_flags.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/feedback/haptics_service.dart';
import 'package:private_shelf/core/providers/animation_provider.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';
import 'package:private_shelf/core/theme/theme_provider.dart';
import 'package:private_shelf/features/settings/presentation/providers/locale_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Preferences extends Mock implements SharedPreferences {}

/// `SharedPreferences.setX` が例外ではなく `false` を返したときの設定の扱い。
///
/// 保存できていないのに画面だけ新しい値に見えると、再起動で元に戻る。
void main() {
  late _Preferences preferences;

  setUp(() {
    preferences = _Preferences();
    // 書き込みはすべて失敗（false）を返す。
    when(() => preferences.setBool(any(), any()))
        .thenAnswer((_) async => false);
    when(() => preferences.setInt(any(), any())).thenAnswer((_) async => false);
    when(() => preferences.setString(any(), any()))
        .thenAnswer((_) async => false);
    when(() => preferences.remove(any())).thenAnswer((_) async => false);
    HapticsService.updateUserEnabled(true);
  });

  tearDown(() => HapticsService.updateUserEnabled(true));

  ProviderContainer createContainer() {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWith((ref) async => preferences),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('テーマの保存が false なら、画面の値を変えず false を返す', () async {
    when(() => preferences.getInt('theme_mode')).thenReturn(null);
    final container = createContainer();
    container.listen(themeModeAsyncProvider, (_, _) {});
    expect(
      await container.read(themeModeAsyncProvider.future),
      ThemeMode.system,
    );

    final saved = await container
        .read(themeModeAsyncProvider.notifier)
        .setValue(ThemeMode.dark);

    expect(saved, isFalse);
    expect(container.read(themeModeAsyncProvider).value, ThemeMode.system);
    verify(() => preferences.setInt('theme_mode', ThemeMode.dark.index))
        .called(1);
  });

  test('効果音の保存が false なら、画面の値を変えず false を返す', () async {
    when(() => preferences.getBool('sound_enabled')).thenReturn(true);
    final container = createContainer();
    container.listen(soundEnabledAsyncProvider, (_, _) {});
    expect(await container.read(soundEnabledAsyncProvider.future), isTrue);

    final saved = await container
        .read(soundEnabledAsyncProvider.notifier)
        .setValue(false);

    expect(saved, isFalse);
    expect(container.read(soundEnabledAsyncProvider).value, isTrue);
  });

  test('言語（システム設定へ戻す）の保存が false でも、画面の値を変えない', () async {
    when(() => preferences.getString('app_locale')).thenReturn('en');
    final container = createContainer();
    container.listen(appLocaleAsyncProvider, (_, _) {});
    expect(
      await container.read(appLocaleAsyncProvider.future),
      const Locale('en'),
    );

    final saved = await container
        .read(appLocaleAsyncProvider.notifier)
        .setLocale(null);

    expect(saved, isFalse);
    expect(container.read(appLocaleAsyncProvider).value, const Locale('en'));
    verify(() => preferences.remove('app_locale')).called(1);
  });

  test('触覚の保存が false なら、画面の値も触覚サービスも変えない', () async {
    when(() => preferences.getBool('haptics_enabled')).thenReturn(true);
    final container = createContainer();
    container.listen(hapticsEnabledAsyncProvider, (_, _) {});
    // 触覚が有効な端末だけの確認（無効な端末では常に false 扱い）。
    expect(FeatureFlags.enableHaptics, isTrue);
    expect(await container.read(hapticsEnabledAsyncProvider.future), isTrue);
    expect(HapticsService.isEnabled, isTrue);

    final saved = await container
        .read(hapticsEnabledAsyncProvider.notifier)
        .setValue(false);

    expect(saved, isFalse);
    expect(container.read(hapticsEnabledAsyncProvider).value, isTrue);
    expect(HapticsService.isEnabled, isTrue);
  });

  test('アニメーションの保存が false なら、画面の値を変えず false を返す', () async {
    // アプリ設定でアニメーションが無効なら、この経路には入らない。
    expect(AppConfig.animation.enabled, isTrue);
    when(() => preferences.getBool('animation_enabled')).thenReturn(true);
    final container = createContainer();
    container.listen(animationEnabledAsyncProvider, (_, _) {});
    expect(await container.read(animationEnabledAsyncProvider.future), isTrue);

    final saved = await container
        .read(animationEnabledAsyncProvider.notifier)
        .setValue(false);

    expect(saved, isFalse);
    expect(container.read(animationEnabledAsyncProvider).value, isTrue);
  });
}
