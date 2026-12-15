import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/router/app_router.dart';
import 'package:private_shelf/core/services/secure_storage_service.dart';
import 'package:private_shelf/features/security/domain/repositories/security_repository.dart';
import 'package:private_shelf/features/security/presentation/providers/security_repository_provider.dart';
import 'package:private_shelf/features/security/presentation/screens/passcode_screen.dart';
import 'package:private_shelf/features/settings/data/repositories/privacy_repository.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/privacy_settings_page.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/features/settings/presentation/screens/lock_screen.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:secure_application/secure_application.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../shared/finders.dart' as shared_find;

class _MockSecureStorage extends Mock implements SecureStorageService {}

class _MockSecurityRepository extends Mock implements SecurityRepository {}

void main() {
  late SharedPreferences preferences;
  late _MockSecureStorage storage;
  late _MockSecurityRepository repository;
  late SecureApplicationController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'privacy_settings': jsonEncode(
        const PrivacySettings(
          isAppLockEnabled: true,
          isBiometricEnabled: true,
        ).toJson(),
      ),
    });
    preferences = await SharedPreferences.getInstance();
    storage = _MockSecureStorage();
    repository = _MockSecurityRepository();
    when(() => storage.read(key: any(named: 'key')))
        .thenAnswer((_) async => Result.success(null));
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async => Result.success(null));
    when(() => storage.delete(key: any(named: 'key')))
        .thenAnswer((_) async => Result.success(null));
    when(() => repository.hasPasscode())
        .thenAnswer((_) async => Result.success(true));
    when(() => repository.deletePasscode())
        .thenAnswer((_) async => Result.success(null));
    when(() => repository.verifyPasscode(any())).thenAnswer(
      (invocation) async =>
          Result.success(invocation.positionalArguments.single == '1234'),
    );
    when(
      () => repository.authenticateWithBiometrics(
        localizedReason: any(named: 'localizedReason'),
      ),
    ).thenAnswer((_) async => Result.success(true));
  });

  PrivacySettings savedSettings() => PrivacySettings.fromJson(
    jsonDecode(preferences.getString('privacy_settings')!)
        as Map<String, dynamic>,
  );

  /// 設定画面の上に、復帰時のロック画面を重ねられる状態で起動する。
  Future<void> pumpSettings(WidgetTester tester) async {
    const channel = MethodChannel('secure_application');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const PrivacySettingsPage()),
        $passcodeRoute,
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyRepositoryProvider.overrideWithValue(
            PrivacyRepository(preferences),
          ),
          secureStorageServiceProvider.overrideWithValue(storage),
          securityRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => SecureApplication(
            child: Builder(
              builder: (context) {
                controller = SecureApplicationProvider.of(context)!;
                return SecureGate(
                  lockedBuilder: (_, _) => const LockScreen(),
                  child: child!,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inLockScreen(Finder finder) =>
      find.descendant(of: find.byType(LockScreen), matching: finder);

  Future<void> enterPin(WidgetTester tester, Finder Function(Finder) on) async {
    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(on(shared_find.findAppText(digit)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  for (final (label, isStillEnabled) in [
    ('アプリロック', (PrivacySettings s) => s.isAppLockEnabled),
    ('生体認証', (PrivacySettings s) => s.isBiometricEnabled),
  ]) {
    testWidgets('$labelをオフにするPIN確認は、ロック画面の生体認証では通らない', (tester) async {
      await pumpSettings(tester);
      await tester.tap(shared_find.findAppText(label));
      await tester.pumpAndSettle();
      expect(find.byType(PasscodeScreen), findsOneWidget);

      // 裏から戻ったときと同じように、確認画面の上へロック画面を出す。
      controller.lock();
      await tester.pumpAndSettle();

      expect(find.byType(LockScreen), findsNothing);
      expect(find.byType(PasscodeScreen), findsOneWidget);
      expect(isStillEnabled(savedSettings()), isTrue);
      verifyNever(() => repository.deletePasscode());

      // 残った確認画面は、PINを入れればこれまでどおり通る。
      await enterPin(tester, (finder) => finder);

      expect(find.byType(PasscodeScreen), findsNothing);
      expect(isStillEnabled(savedSettings()), isFalse);
    });
  }

  testWidgets('ロック画面で入れたPINは、下の確認画面の入力にならない', (tester) async {
    when(
      () => repository.authenticateWithBiometrics(
        localizedReason: any(named: 'localizedReason'),
      ),
    ).thenAnswer((_) async => Result.success(false));
    await pumpSettings(tester);
    await tester.tap(shared_find.findAppText('アプリロック'));
    await tester.pumpAndSettle();
    controller.lock();
    await tester.pumpAndSettle();

    await enterPin(tester, inLockScreen);

    expect(find.byType(LockScreen), findsNothing);
    expect(find.byType(PasscodeScreen), findsOneWidget);
    expect(savedSettings().isAppLockEnabled, isTrue);
    verify(() => repository.verifyPasscode('1234')).called(1);
  });
}
