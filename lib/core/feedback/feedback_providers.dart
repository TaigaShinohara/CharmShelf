import 'package:shared_preferences/shared_preferences.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../config/feature_flags.dart';
import '../providers/setting_notifier.dart';
import 'feedback_service.dart';
import 'haptics_service.dart';
import 'sound_service.dart';

part 'feedback_providers.g.dart';

@Riverpod(keepAlive: true)
class HapticsEnabledAsync extends _$HapticsEnabledAsync
    with SettingNotifierMixin<bool> {
  @override
  Future<bool> build() async {
    final value = await buildSetting();
    HapticsService.updateUserEnabled(value);
    return value;
  }

  @override
  String get key => 'haptics_enabled';

  @override
  bool get defaultValue => FeatureFlags.enableHaptics ? true : false;

  @override
  bool readFromPrefs(SharedPreferences prefs) {
    // Webなどで触覚が無効な場合は常にfalse
    if (!FeatureFlags.enableHaptics) {
      HapticsService.updateUserEnabled(false);
      return false;
    }
    final value = prefs.getBool(key) ?? defaultValue;
    HapticsService.updateUserEnabled(value);
    return value;
  }

  @override
  Future<bool> writeToPrefs(SharedPreferences prefs, bool value) async {
    final effectiveValue = FeatureFlags.enableHaptics ? value : false;
    // 保存に失敗した値は触覚サービスへ反映しない（画面の設定と食い違わせない）。
    final saved = await prefs.setBool(key, effectiveValue);
    if (saved) HapticsService.updateUserEnabled(effectiveValue);
    return saved;
  }
}

@Riverpod(keepAlive: true)
bool hapticsEnabled(Ref ref) {
  // 保存した値を読み終えるまでは振動させない。OFF の利用者を守る。
  return ref.watch(hapticsEnabledAsyncProvider).value ?? false;
}

/// 効果音の設定。利用者が変えるまではテンプレートの `sound.enabled` に従う。
///
/// 画面を開いていない場面（PIN解除など）の再生でも読むため保持する。
@Riverpod(keepAlive: true)
class SoundEnabledAsync extends _$SoundEnabledAsync
    with SettingNotifierMixin<bool> {
  @override
  Future<bool> build() => buildSetting();

  @override
  String get key => 'sound_enabled';

  @override
  bool get defaultValue => FeatureFlags.enableSound;

  @override
  bool readFromPrefs(SharedPreferences prefs) =>
      prefs.getBool(key) ?? defaultValue;

  @override
  Future<bool> writeToPrefs(SharedPreferences prefs, bool value) async {
    return prefs.setBool(key, value);
  }
}

@riverpod
bool soundEnabled(Ref ref) {
  return ref.watch(soundEnabledAsyncProvider).value ?? FeatureFlags.enableSound;
}

@Riverpod(keepAlive: true)
SoundService soundService(Ref ref) {
  final service = SoundService();
  ref.onDispose(service.dispose);
  return service;
}

@Riverpod(keepAlive: true)
FeedbackService feedbackService(Ref ref) {
  return FeedbackService(ref);
}
