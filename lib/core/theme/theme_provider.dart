import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/feature_flags.dart';
import '../providers/setting_notifier.dart';

part 'theme_provider.g.dart';

@riverpod
class ThemeModeAsync extends _$ThemeModeAsync
    with SettingNotifierMixin<ThemeMode> {
  static const _key = 'theme_mode';

  @override
  Future<ThemeMode> build() => buildSetting();

  Future<void> setThemeMode(ThemeMode mode) => setValue(mode);

  @override
  String get key => _key;

  @override
  ThemeMode get defaultValue => FeatureFlags.defaultThemeMode;

  @override
  ThemeMode readFromPrefs(SharedPreferences prefs) {
    final index = prefs.getInt(key) ?? defaultValue.index;
    return ThemeMode.values[index.clamp(0, ThemeMode.values.length - 1)];
  }

  @override
  Future<bool> writeToPrefs(SharedPreferences prefs, ThemeMode value) async {
    return prefs.setInt(key, value.index);
  }
}

@riverpod
ThemeMode themeMode(Ref ref) {
  // ダークモードを無効にしたビルドでは、保存済みの選択に関わらずライトにする。
  if (!FeatureFlags.enableDarkMode) return ThemeMode.light;
  return ref.watch(themeModeAsyncProvider).value ??
      FeatureFlags.defaultThemeMode;
}
