import 'package:flutter/widgets.dart';

/// アプリ設定（GENERATED）
///
/// このファイルは `scripts/update_config.dart` または `scripts/create_app.dart` が
/// `template_config.yaml` から生成します。
///
/// 量産時の「切り替えスイッチ」は template_config.yaml です。
class AppConfig {
  static const String appName = 'CharmShelf';
  static const String packageName = 'org.charmshelf.opensource';
  static const int minAge = 0;
  static const String externalLegalUrl = 'https://github.com/TaigaShinohara/CharmShelf/blob/main/docs/PRIVACY_POLICY.md';

  static const Features features = Features(
    webEnabled: false,
    watchOsEnabled: false,
    tabBarEnabled: true,
    localAuthEnabled: true,
    onboardingEnabled: true,
    appReviewEnabled: false,
    tutorialEnabled: true,
    forceUpdateEnabled: false,
    deepLinkEnabled: false,
    deepLinkScheme: 'charmshelf',
    darkModeEnabled: true,
    darkModeDefault: 'system',
    hapticsEnabled: true,
    soundEnabled: false,
    soundVolume: 0.5,
    dipEnabled: true,
    libraryFabAutoHide: true,
  );

  static const ThemeConfig theme = ThemeConfig(
    primaryColor: 0xFF5578A8,
    secondaryColor: 0xFF55749F,
    successColor: 0xFF059669,
    warningColor: 0xFFD97706,
    errorColor: 0xFFDC2626,
    infoColor: 0xFF4F719D,
    backgroundColor: 0xFFFFFFFF,
    surfaceColor: 0xFFF8FAFF,
    scaffoldColor: 0xFFF1F5FB,
    shadowColor: 0xFF1E3A5F,
    overlayColor: 0xFF0F172A,
    borderColor: 0xFFCBD5E8,
    textPrimaryColor: 0xFF0F172A,
    textSecondaryColor: 0xFF475569,
    textDisabledColor: 0xFF94A3B8,
    useMaterial3: true,
  );

  static const AnimationConfig animation = AnimationConfig(
    enabled: true,
    preset: 'standard',
    instant: Duration(milliseconds: 100),
    fast: Duration(milliseconds: 200),
    normal: Duration(milliseconds: 300),
    slow: Duration(milliseconds: 500),
    staggerDelay: Duration(milliseconds: 50),
  );

  static const List<Locale> supportedLocales = <Locale>[
    Locale('ja'),
    Locale('en'),
  ];
}

class Features {
  const Features({
    required this.webEnabled,
    required this.watchOsEnabled,
    required this.tabBarEnabled,
    required this.localAuthEnabled,
    required this.onboardingEnabled,
    required this.appReviewEnabled,
    required this.tutorialEnabled,
    required this.forceUpdateEnabled,
    required this.deepLinkEnabled,
    required this.deepLinkScheme,
    required this.darkModeEnabled,
    required this.darkModeDefault,
    required this.hapticsEnabled,
    required this.soundEnabled,
    required this.soundVolume,
    required this.dipEnabled,
    required this.libraryFabAutoHide,
  });

  final bool webEnabled;
  final bool watchOsEnabled;
  final bool tabBarEnabled;
  final bool localAuthEnabled;
  final bool onboardingEnabled;
  final bool appReviewEnabled;
  final bool tutorialEnabled;
  final bool forceUpdateEnabled;
  final bool deepLinkEnabled;
  final String deepLinkScheme;
  final bool darkModeEnabled;

  /// 利用者が未選択のときのテーマ。`system` / `light` / `dark`
  final String darkModeDefault;
  final bool hapticsEnabled;
  final bool soundEnabled;

  /// 効果音の音量（0.0〜1.0）
  final double soundVolume;
  final bool dipEnabled;
  final bool libraryFabAutoHide;
}

class ThemeConfig {
  const ThemeConfig({
    required this.primaryColor,
    required this.secondaryColor,
    required this.successColor,
    required this.warningColor,
    required this.errorColor,
    required this.infoColor,
    required this.backgroundColor,
    required this.surfaceColor,
    required this.scaffoldColor,
    required this.shadowColor,
    required this.overlayColor,
    required this.borderColor,
    required this.textPrimaryColor,
    required this.textSecondaryColor,
    required this.textDisabledColor,
    required this.useMaterial3,
  });

  final int primaryColor;
  final int secondaryColor;
  final int successColor;
  final int warningColor;
  final int errorColor;
  final int infoColor;
  final int backgroundColor;
  final int surfaceColor;
  final int scaffoldColor;
  final int shadowColor;
  final int overlayColor;
  final int borderColor;
  final int textPrimaryColor;
  final int textSecondaryColor;
  final int textDisabledColor;
  final bool useMaterial3;
}

class AnimationConfig {
  const AnimationConfig({
    required this.enabled,
    required this.preset,
    required this.instant,
    required this.fast,
    required this.normal,
    required this.slow,
    required this.staggerDelay,
  });

  final bool enabled;
  final String preset;
  final Duration instant;
  final Duration fast;
  final Duration normal;
  final Duration slow;
  final Duration staggerDelay;

  /// プリセットに基づく標準カーブ
  Curve get defaultCurve => switch (preset) {
        'subtle' => Curves.easeOut,
        'dynamic' => Curves.easeOutBack,
        _ => Curves.easeOutCubic,
      };

  /// 少し強調したい場面向け（バウンス寄り）
  Curve get emphasizedCurve => switch (preset) {
        'subtle' => Curves.easeOutCubic,
        _ => Curves.easeOutBack,
      };
}
