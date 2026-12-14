import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/app/app.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/feedback/haptics_service.dart';
import 'package:private_shelf/core/router/app_router.dart';
import 'package:private_shelf/features/settings/data/repositories/privacy_repository.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 起動し直した直後（設定画面をまだ開いていない）の触覚フィードバック。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final vibrations = <Object?>[];

  setUp(() {
    vibrations.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        vibrations.add(call.arguments);
      }
      return null;
    });
    // プロセスを起動した直後の状態にする。
    HapticsService.updateUserEnabled(true);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    HapticsService.updateUserEnabled(true);
  });

  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    required bool hapticsEnabled,
  }) async {
    SharedPreferences.setMockInitialValues({
      'haptics_enabled': hapticsEnabled,
    });
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          routerProvider.overrideWithValue(router),
          privacyRepositoryProvider.overrideWith(
            (ref) => PrivacyRepository(prefs),
          ),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MyApp)));
  }

  testWidgets('OFFで保存していれば、起動後の操作で振動しない', (tester) async {
    final container = await pumpApp(tester, hapticsEnabled: false);

    // 設定を読まずに直接呼ぶ部品もある。
    await HapticsService.lightTap();
    final feedback = container.read(feedbackServiceProvider);
    await feedback.lightImpact();
    await feedback.selection();

    expect(vibrations, isEmpty);
  });

  testWidgets('ONで保存していれば、起動後の操作で振動する', (tester) async {
    final container = await pumpApp(tester, hapticsEnabled: true);

    await HapticsService.lightTap();
    await container.read(feedbackServiceProvider).selection();

    expect(vibrations, [
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.selectionClick',
    ]);
  });

  test('保存した値を読み終える前の操作でも、OFFなら振動しない', () async {
    SharedPreferences.setMockInitialValues({'haptics_enabled': false});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final feedback = container.read(feedbackServiceProvider);

    await feedback.lightImpact();
    await container.pump();
    await feedback.lightImpact();

    expect(vibrations, isEmpty);
  });
}
