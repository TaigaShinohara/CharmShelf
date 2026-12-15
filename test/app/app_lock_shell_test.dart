import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/app/app.dart';
import 'package:private_shelf/features/security/presentation/providers/passcode_provider.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/feedback/app_snackbar.dart';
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<SecureApplicationController> mount(WidgetTester tester) async {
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
          builder: (context, child) =>
              AppLockShell(child: child ?? const SizedBox.shrink()),
          home: Builder(
            builder: (context) {
              controller = SecureApplicationProvider.of(context)!;
              return const Scaffold(body: Text('QA library'));
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  void showToast(WidgetTester tester, VoidCallback onAction) {
    AppSnackBarMessenger.showGlobal(
      SnackBar(
        content: const Text('QA toast'),
        persist: true,
        action: SnackBarAction(label: 'QA undo', onPressed: onAction),
      ),
    );
  }

  testWidgets('ロックしていないあいだは、SnackBarが画面の上に出て操作できる', (tester) async {
    await mount(tester);
    var pressed = 0;

    showToast(tester, () => pressed++);
    await tester.pumpAndSettle();

    expect(find.text('QA toast'), findsOneWidget);
    await tester.tap(find.text('QA undo'));
    expect(pressed, 1);
  });

  testWidgets('ロック中は、SnackBarがロック画面の上に出ず、操作もできない', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final controller = await mount(tester);
      var pressed = 0;
      showToast(tester, () => pressed++);
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('QA toast'), findsOneWidget);

      controller.lock();
      await tester.pumpAndSettle();

      // 画面の見た目と読み上げの両方で、ロック画面の下に隠れている。
      expect(find.semantics.byLabel('QA toast'), findsNothing);
      await tester.tap(find.text('QA undo'), warnIfMissed: false);
      expect(pressed, 0);

      // 新しく出したSnackBarも、ロック画面の上には出ない。
      showToast(tester, () => pressed++);
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('QA toast'), findsNothing);
      await tester.tap(find.text('QA undo'), warnIfMissed: false);
      expect(pressed, 0);

      controller.unlock();
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('QA toast'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });
}
