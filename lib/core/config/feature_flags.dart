import 'package:private_shelf/core/config/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// 機能ON/OFFのためのフラグ
///
/// 量産時は `template_config.yaml` → `AppConfig`(自動生成) を経由して切り替えます。
class FeatureFlags {
  /// Enable only after configuring products for your own store application.
  static const bool enableSupportPurchases = bool.fromEnvironment(
    'CHARMSHELF_STORE_PURCHASES',
    defaultValue: false,
  );

  /// Webビルドを許可するフラグ（kIsWebの時に参照）
  static bool get enableWeb => AppConfig.features.webEnabled;

  /// WatchOS連携フラグ
  static bool get enableWatchOs => AppConfig.features.watchOsEnabled && !kIsWeb;

  static bool get enableTabBar => AppConfig.features.tabBarEnabled;
  static bool get enableLocalAuth =>
      AppConfig.features.localAuthEnabled && !kIsWeb;
  static bool get enableOnboarding => AppConfig.features.onboardingEnabled;
  static bool get enableAppReview =>
      AppConfig.features.appReviewEnabled && !kIsWeb;
  static bool get enableTutorial => AppConfig.features.tutorialEnabled;
  static bool get enableForceUpdate => AppConfig.features.forceUpdateEnabled;
  static bool get enableDeepLink =>
      AppConfig.features.deepLinkEnabled && !kIsWeb;
  static String get deepLinkScheme => AppConfig.features.deepLinkScheme;

  /// false のときは常にライトテーマで表示し、設定画面のテーマ選択も隠す。
  static bool get enableDarkMode => AppConfig.features.darkModeEnabled;

  /// 利用者がテーマを選ぶ前の既定値。`dark_mode.enabled` が false なら常にライト。
  static ThemeMode get defaultThemeMode => resolveDefaultThemeMode(
    enabled: enableDarkMode,
    configured: AppConfig.features.darkModeDefault,
  );

  /// `dark_mode` の設定値から既定のテーマを決める。
  @visibleForTesting
  static ThemeMode resolveDefaultThemeMode({
    required bool enabled,
    required String configured,
  }) {
    if (!enabled) return ThemeMode.light;
    return switch (configured) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  static bool get enableHaptics => AppConfig.features.hapticsEnabled && !kIsWeb;

  /// 効果音の既定値。利用者は設定画面でいつでも切り替えられる。
  static bool get enableSound => AppConfig.features.soundEnabled;

  /// 効果音の音量（0.0〜1.0）
  static double get soundVolume => AppConfig.features.soundVolume;

  /// UIアニメーション（テンプレートYAMLでの大枠ON/OFF）
  static bool get enableAnimation => AppConfig.animation.enabled;

  /// 開発者向けDIP（Developer In-App Panel）
  static bool get enableDip => AppConfig.features.dipEnabled && !kReleaseMode;

  /// ライブラリのFAB（追加ボタン）をスクロールで自動非表示にするか
  static bool get enableLibraryFabAutoHide =>
      AppConfig.features.libraryFabAutoHide;
}
