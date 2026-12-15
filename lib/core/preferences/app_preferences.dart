import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/feature_flags.dart';
import '../providers/shared_preferences_provider.dart';

final appPreferencesProvider = FutureProvider<AppPreferences>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  return AppPreferences(prefs);
});

/// アプリ共通の設定値への型付きアクセス。
///
/// setter は保存できたときだけ `true` を返す。保存に失敗（`false`）したときは
/// 呼び出し側が状態を変えず、再起動で元に戻る値を画面に見せないようにする。
class AppPreferences {
  AppPreferences(this._prefs);

  final SharedPreferences _prefs;

  static const onboardingCompletedKey = 'onboarding_completed';
  static const legacyWelcomeHandledKey = 'legacy_welcome_handled_v1';
  static const legacyEntryChoiceKey = 'legacy_entry_choice_v1';
  static const restorePromptHandledKey = 'restore_prompt_handled';
  static const localeKey = 'locale';
  static const localAuthEnabledKey = 'local_auth_enabled';
  static const hapticsEnabledKey = 'haptics_enabled';
  static const soundEnabledKey = 'sound_enabled';
  static const lastSelectedTabKey = 'last_selected_tab';
  static const startupMaintenanceVersionKey = 'startup_maintenance_version';
  static const importPickerGuideDismissedKey = 'import_picker_guide_dismissed';
  static const importFlowDraftSessionKey = 'import_flow_draft_session_v1';
  static const importPickerGrantReleasesKey = 'import_picker_grant_releases_v1';

  static const libraryTabIndex = 0;
  static const homeTabIndex = 1;

  bool get importPickerGuideDismissed =>
      _prefs.getBool(importPickerGuideDismissedKey) ?? false;
  Future<bool> setImportPickerGuideDismissed(bool value) =>
      _prefs.setBool(importPickerGuideDismissedKey, value);

  bool get onboardingCompleted =>
      _prefs.getBool(onboardingCompletedKey) ?? false;
  Future<bool> setOnboardingCompleted(bool value) =>
      _prefs.setBool(onboardingCompletedKey, value);

  String get locale => _prefs.getString(localeKey) ?? 'ja';
  Future<bool> setLocale(String value) => _prefs.setString(localeKey, value);

  bool get localAuthEnabled => _prefs.getBool(localAuthEnabledKey) ?? false;
  Future<bool> setLocalAuthEnabled(bool value) =>
      _prefs.setBool(localAuthEnabledKey, value);

  bool get hapticsEnabled => _prefs.getBool(hapticsEnabledKey) ?? true;
  Future<bool> setHapticsEnabled(bool value) =>
      _prefs.setBool(hapticsEnabledKey, value);

  bool get soundEnabled =>
      _prefs.getBool(soundEnabledKey) ?? FeatureFlags.enableSound;
  Future<bool> setSoundEnabled(bool value) =>
      _prefs.setBool(soundEnabledKey, value);

  int get lastSelectedTab {
    final value = _prefs.getInt(lastSelectedTabKey) ?? libraryTabIndex;
    return value == homeTabIndex ? homeTabIndex : libraryTabIndex;
  }

  Future<bool> setLastSelectedTab(int value) => _prefs.setInt(
    lastSelectedTabKey,
    value == homeTabIndex ? homeTabIndex : libraryTabIndex,
  );
}
