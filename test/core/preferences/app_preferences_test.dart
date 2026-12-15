import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/preferences/app_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Preferences extends Mock implements SharedPreferences {}

/// 保存が `false`（保存できなかった）のとき、setter は `false` を返す。
void main() {
  late _Preferences preferences;
  late AppPreferences appPreferences;

  setUp(() {
    preferences = _Preferences();
    appPreferences = AppPreferences(preferences);
  });

  void stubWrites({required bool result}) {
    when(() => preferences.setBool(any(), any()))
        .thenAnswer((_) async => result);
    when(() => preferences.setInt(any(), any()))
        .thenAnswer((_) async => result);
    when(() => preferences.setString(any(), any()))
        .thenAnswer((_) async => result);
  }

  test('保存が false なら、すべての setter が false を返す', () async {
    stubWrites(result: false);

    expect(await appPreferences.setImportPickerGuideDismissed(true), isFalse);
    expect(await appPreferences.setOnboardingCompleted(true), isFalse);
    expect(await appPreferences.setLocale('en'), isFalse);
    expect(await appPreferences.setLocalAuthEnabled(true), isFalse);
    expect(await appPreferences.setHapticsEnabled(false), isFalse);
    expect(await appPreferences.setSoundEnabled(false), isFalse);
    expect(await appPreferences.setLastSelectedTab(1), isFalse);
  });

  test('保存できたときは true を返し、値を正規化して保存する', () async {
    stubWrites(result: true);

    expect(await appPreferences.setLastSelectedTab(7), isTrue);
    expect(await appPreferences.setLocale('en'), isTrue);

    verify(
      () => preferences.setInt(
        AppPreferences.lastSelectedTabKey,
        AppPreferences.libraryTabIndex,
      ),
    ).called(1);
    verify(() => preferences.setString(AppPreferences.localeKey, 'en'))
        .called(1);
  });
}
