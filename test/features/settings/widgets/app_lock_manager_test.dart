import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/app/app.dart';
import 'package:private_shelf/features/library/presentation/providers/secret_mode_provider.dart';
import 'package:private_shelf/features/settings/data/repositories/privacy_repository.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/features/settings/presentation/widgets/app_lock_manager.dart';
import 'package:secure_application/secure_application.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secureChannel = MethodChannel('secure_application');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (_) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, null);
  });

  testWidgets('画面保護OFFでもタイムアウト超過時はアプリロックする', (tester) async {
    const settings = PrivacySettings(
      isAppLockEnabled: true,
      hideContentInMultitasking: false,
      autoLockTimeout: AutoLockTimeout.immediately,
    );
    SharedPreferences.setMockInitialValues({
      'privacy_settings': jsonEncode(settings.toJson()),
    });
    final preferences = await SharedPreferences.getInstance();
    SecureApplicationController? controller;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyRepositoryProvider.overrideWithValue(
            PrivacyRepository(preferences),
          ),
        ],
        child: MaterialApp(
          home: SecureApplication(
            autoUnlockNative: false,
            child: PrivacySecurityWrapper(
              child: AppLockManager(
                child: Builder(
                  builder: (context) {
                    controller = SecureApplicationProvider.of(context);
                    return const SizedBox();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller?.value.secured, isFalse);
    expect(controller?.value.locked, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(controller?.value.locked, isTrue);
  });

  Future<SecureApplicationController> mountLock(
    WidgetTester tester, {
    required bool protected,
    AutoLockTimeout timeout = AutoLockTimeout.oneMinute,
    DateTime Function()? now,
    bool lockEnabled = true,
  }) async {
    final settings = PrivacySettings(
      isAppLockEnabled: lockEnabled,
      hideContentInMultitasking: protected,
      autoLockTimeout: timeout,
    );
    SharedPreferences.setMockInitialValues({
      'privacy_settings': jsonEncode(settings.toJson()),
    });
    final preferences = await SharedPreferences.getInstance();
    late SecureApplicationController controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyRepositoryProvider.overrideWithValue(
            PrivacyRepository(preferences),
          ),
        ],
        child: MaterialApp(
          home: SecureApplication(
            autoUnlockNative: false,
            child: PrivacySecurityWrapper(
              child: AppLockManager(
                now: now,
                child: Builder(
                  builder: (context) {
                    controller = SecureApplicationProvider.of(context)!;
                    return const SizedBox();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> roundTrip(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  }

  for (final protected in [false, true]) {
    for (final timeout in [AutoLockTimeout.oneMinute, AutoLockTimeout.never]) {
      testWidgets('既存ロックを短時間復帰で解除しない 保護=$protected 設定=$timeout', (
        tester,
      ) async {
        final controller = await mountLock(
          tester,
          protected: protected,
          timeout: timeout,
        );
        controller.lock();
        await roundTrip(tester);
        expect(controller.value.locked, isTrue);
      });
    }
    testWidgets('解除済みの短時間離席は復帰後も解除済み 保護=$protected', (tester) async {
      final controller = await mountLock(tester, protected: protected);
      controller.unlock();
      await roundTrip(tester);
      expect(controller.value.locked, isFalse);
      // 前の周期の解除状態を使い回さない。
      controller.lock();
      await roundTrip(tester);
      expect(controller.value.locked, isTrue);
    });
    testWidgets('解除済みでも即時設定なら復帰でロック 保護=$protected', (tester) async {
      final controller = await mountLock(
        tester,
        protected: protected,
        timeout: AutoLockTimeout.immediately,
      );
      controller.unlock();
      await roundTrip(tester);
      expect(controller.value.locked, isTrue);
    });
  }
  testWidgets('生体認証などinactiveだけの往復では認証結果を上書きしない', (tester) async {
    final controller = await mountLock(tester, protected: true);
    controller.lock();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    controller.authSuccess(unlock: true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.value.locked, isFalse);
    controller.lock();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(controller.value.locked, isTrue);
  });

  group('端末のスリープ中も、裏にいた時間を数える', () {
    // 単調時計（Stopwatch）は端末のスリープ中に進まないことがある。
    // テストでは単調時計はほぼ進めず、壁時計だけを動かして確かめる。
    late DateTime now;

    setUp(() => now = DateTime(2026, 12, 14, 9));

    Future<void> awayFor(WidgetTester tester, Duration wall) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(wall);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    testWidgets('壁時計で設定の時間を超えていたら、解除済みでもロックする', (tester) async {
      final controller = await mountLock(
        tester,
        protected: false,
        now: () => now,
      );
      controller.unlock();

      await awayFor(tester, const Duration(hours: 2));

      expect(controller.value.locked, isTrue);
    });

    testWidgets('壁時計でも設定の時間以内なら、解除済みのまま', (tester) async {
      final controller = await mountLock(
        tester,
        protected: false,
        now: () => now,
      );
      controller.unlock();

      await awayFor(tester, const Duration(seconds: 30));

      expect(controller.value.locked, isFalse);
    });

    testWidgets('壁時計を戻されても、それだけでロックしたり解除したりしない', (tester) async {
      final controller = await mountLock(
        tester,
        protected: false,
        now: () => now,
      );
      controller.unlock();

      await awayFor(tester, const Duration(hours: -2));

      // 単調時計ではほとんど経っていないので、設定の時間以内として扱う。
      expect(controller.value.locked, isFalse);
    });
  });

  testWidgets('ロックが無効のあいだに裏へ回った記録で、有効にした直後にロックしない', (tester) async {
    final controller = await mountLock(
      tester,
      protected: false,
      timeout: AutoLockTimeout.immediately,
      lockEnabled: false,
    );
    await roundTrip(tester);
    expect(controller.value.locked, isFalse);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppLockManager)),
    );
    final notifier = container.read(privacySettingsNotifierProvider.notifier);
    await notifier.updateSettings(
      container
          .read(privacySettingsNotifierProvider)
          .requireValue
          .copyWith(isAppLockEnabled: true),
    );
    await tester.pump();
    expect(controller.value.locked, isFalse);

    // 有効にした後の離席は、設定どおりにロックする。
    await roundTrip(tester);
    expect(controller.value.locked, isTrue);
  });

  group('ロックしたら、シークレットモードをオフに戻す', () {
    Future<ProviderContainer> turnOnSecretMode(WidgetTester tester) async {
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AppLockManager)),
      );
      await container.read(secretModeProvider.future);
      await container.read(secretModeProvider.notifier).toggle();
      expect(container.read(secretModeProvider).value, isTrue);
      return container;
    }

    testWidgets('設定の時間を超えてロックしたら、オフに戻る', (tester) async {
      final controller = await mountLock(
        tester,
        protected: false,
        timeout: AutoLockTimeout.immediately,
      );
      final container = await turnOnSecretMode(tester);
      controller.unlock();

      await roundTrip(tester);

      expect(controller.value.locked, isTrue);
      expect(container.read(secretModeProvider).value, isFalse);
    });

    testWidgets('設定の時間以内に戻ったら、ロックせずオンのまま', (tester) async {
      final controller = await mountLock(tester, protected: true);
      final container = await turnOnSecretMode(tester);
      controller.unlock();

      await roundTrip(tester);

      expect(controller.value.locked, isFalse);
      expect(container.read(secretModeProvider).value, isTrue);
    });

    testWidgets('アプリロックが無効なら、裏に回ってもオンのまま', (tester) async {
      final controller = await mountLock(
        tester,
        protected: true,
        timeout: AutoLockTimeout.immediately,
        lockEnabled: false,
      );
      final container = await turnOnSecretMode(tester);

      await roundTrip(tester);

      expect(controller.value.locked, isFalse);
      expect(container.read(secretModeProvider).value, isTrue);
    });
  });
}
