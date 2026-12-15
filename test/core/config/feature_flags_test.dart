import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/config/feature_flags.dart';

void main() {
  group('FeatureFlags.resolveDefaultThemeMode', () {
    test('dark_mode.default の値をそのままテーマに対応させる', () {
      const expected = {
        'system': ThemeMode.system,
        'light': ThemeMode.light,
        'dark': ThemeMode.dark,
      };
      for (final entry in expected.entries) {
        expect(
          FeatureFlags.resolveDefaultThemeMode(
            enabled: true,
            configured: entry.key,
          ),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('未知の値は system として扱う', () {
      expect(
        FeatureFlags.resolveDefaultThemeMode(enabled: true, configured: 'x'),
        ThemeMode.system,
      );
    });

    test('dark_mode.enabled が false なら default に関わらずライト', () {
      for (final configured in ['system', 'light', 'dark']) {
        expect(
          FeatureFlags.resolveDefaultThemeMode(
            enabled: false,
            configured: configured,
          ),
          ThemeMode.light,
          reason: configured,
        );
      }
    });
  });

  test('同梱のテンプレート設定では、ダークモードが有効で端末設定に従う', () {
    expect(FeatureFlags.enableDarkMode, isTrue);
    expect(FeatureFlags.defaultThemeMode, ThemeMode.system);
  });

  test('効果音の音量は 0.0〜1.0 の範囲に収まる', () {
    expect(FeatureFlags.soundVolume, inInclusiveRange(0.0, 1.0));
  });
}
