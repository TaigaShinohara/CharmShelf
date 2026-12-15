import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/app/app.dart';
import 'package:private_shelf/core/config/feature_flags.dart';
import 'package:private_shelf/core/debug/dip.dart';
import 'package:private_shelf/features/security/presentation/providers/passcode_provider.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:secure_application/secure_application.dart';

class _Privacy extends PrivacySettingsNotifier {
  @override
  Future<PrivacySettings> build() async =>
      const PrivacySettings(isAppLockEnabled: true);
}

class _Passcode extends PasscodeNotifier {
  @override
  PasscodeState build(PasscodeMode mode, {Object? screen}) =>
      PasscodeState(mode: mode, isSecurityStateReady: true);
}

void main() {
  const channel = MethodChannel('secure_application');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
  });

  tearDown(() {
    DipController.hide();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  var buttonTaps = 0;

  Future<SecureApplicationController> mount(WidgetTester tester) async {
    buttonTaps = 0;
    late SecureApplicationController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacySettingsNotifierProvider.overrideWith(_Privacy.new),
          passcodeNotifierProvider.overrideWith2((_) => _Passcode()),
        ],
        child: MaterialApp(
          locale: const Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // app.dart の builder と同じく、アプリ全体をAppLockShellで包む。
          // DIPのジェスチャー検出は、このAppLockShellの中に入っている。
          builder: (context, child) =>
              AppLockShell(child: child ?? const SizedBox.shrink()),
          home: Builder(
            builder: (context) {
              controller = SecureApplicationProvider.of(context)!;
              return Scaffold(
                body: ListView(
                  children: [
                    TextButton(
                      onPressed: () => buttonTaps++,
                      child: const Text('QA button'),
                    ),
                    for (var i = 0; i < 40; i++) ListTile(title: Text('行 $i')),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  /// [fingers]本の指で同時に画面をタップする。
  Future<void> multiTap(
    WidgetTester tester,
    int fingers, {
    double y = 400,
  }) async {
    final gestures = <TestGesture>[];
    for (var i = 0; i < fingers; i++) {
      gestures.add(await tester.startGesture(Offset(100.0 + i * 80, y)));
    }
    await tester.pump(const Duration(milliseconds: 50));
    for (final gesture in gestures) {
      await gesture.up();
    }
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> doubleMultiTap(
    WidgetTester tester,
    int fingers, {
    double y = 400,
  }) async {
    await multiTap(tester, fingers, y: y);
    await multiTap(tester, fingers, y: y);
    await tester.pumpAndSettle();
  }

  testWidgets('Debugビルドでは、DIPが有効になっている', (tester) async {
    expect(FeatureFlags.enableDip, isTrue);
  });

  testWidgets('3本指ダブルタップで、開発者パネルが開き、もう一度で閉じる', (tester) async {
    await mount(tester);
    expect(find.byType(DipOverlay), findsNothing);

    await doubleMultiTap(tester, 3);
    expect(find.byType(DipOverlay), findsOneWidget);
    expect(DipController.isVisible, isTrue);

    DipController.hide();
    await tester.pumpAndSettle();
    expect(find.byType(DipOverlay), findsNothing);
  });

  testWidgets('3本指のシングルタップや、2本指のダブルタップでは開かない', (tester) async {
    await mount(tester);

    await multiTap(tester, 3);
    await tester.pumpAndSettle();
    expect(find.byType(DipOverlay), findsNothing);

    // 前のタップの影響が残らないよう、時間を空けてから2本指で試す。
    await tester.pump(const Duration(seconds: 1));
    await doubleMultiTap(tester, 2);
    expect(find.byType(DipOverlay), findsNothing);
  });

  testWidgets('通常のタップとスクロールは、DIPのジェスチャー検出に邪魔されない', (tester) async {
    await mount(tester);

    await tester.tap(find.text('QA button'));
    await tester.pumpAndSettle();
    expect(buttonTaps, 1);

    expect(find.text('行 30'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.text('行 30'), findsOneWidget);
    expect(find.byType(DipOverlay), findsNothing);
  });

  testWidgets('ロック中は、3本指ダブルタップをしてもパネルが出ない', (tester) async {
    final controller = await mount(tester);

    controller.lock();
    await tester.pumpAndSettle();

    // ロック画面のキーパッドを押してしまわないよう、画面の上端で行う。
    await doubleMultiTap(tester, 3, y: 20);
    expect(find.byType(DipOverlay), findsNothing);
    expect(DipController.isVisible, isFalse);
  });
}
