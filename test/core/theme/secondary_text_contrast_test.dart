import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/theme/app_theme.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05;
  final y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  // 日付やサイズなどの補足文字は onSurfaceVariant で描く。小さい文字でも
  // 読めるよう、どの背景の上でもWCAG AAの4.5:1を下回らないようにする。
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    test('補足文字の色が背景に対して4.5:1以上ある (${theme.brightness.name})', () {
      final scheme = theme.colorScheme;
      for (final background in [
        scheme.surface,
        theme.scaffoldBackgroundColor,
        scheme.surfaceContainerLow,
        scheme.surfaceContainerHighest,
      ]) {
        expect(
          _contrast(scheme.onSurfaceVariant, background),
          greaterThanOrEqualTo(4.5),
        );
      }
    });
  }
}
