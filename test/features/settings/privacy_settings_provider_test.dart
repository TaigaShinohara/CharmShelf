import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/settings/data/repositories/privacy_repository.dart';
import 'package:private_shelf/features/settings/data/services/privacy_native_service.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/features/security/domain/repositories/security_repository.dart';
import 'package:private_shelf/features/security/presentation/providers/security_repository_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePrivacyRepository extends PrivacyRepository {
  _FakePrivacyRepository(
    super.preferences, {
    required this.initial,
    this.failSave = false,
  });

  final PrivacySettings initial;
  bool failSave;
  PrivacySettings? lastSaved;

  @override
  Future<Result<PrivacySettings, AppError>> loadSettings() async =>
      Result.success(initial);

  @override
  Future<Result<void, AppError>> saveSettings(PrivacySettings settings) async {
    if (failSave) {
      return Result.failure(AppError.unknown('simulated save failure'));
    }
    lastSaved = settings;
    return Result.success(null);
  }
}

class _FakeNativeService extends PrivacyNativeService {
  _FakeNativeService({this.succeeds = true});

  bool succeeds;
  final calls = <bool>[];

  @override
  Future<bool> applyMultitaskSecure(bool enabled) async {
    calls.add(enabled);
    return succeeds;
  }
}

class _FakeSecurityRepository implements SecurityRepository {
  _FakeSecurityRepository({this.failDelete = false});

  bool passcodeExists = true;
  int deleteCalls = 0;
  bool failDelete;

  @override
  Future<Result<bool, AppError>> hasPasscode() async =>
      Result.success(passcodeExists);

  @override
  Future<Result<void, AppError>> deletePasscode() async {
    deleteCalls++;
    if (failDelete) {
      return Result.failure(AppError.unknown('simulated delete failure'));
    }
    passcodeExists = false;
    return Result.success(null);
  }

  @override
  Future<Result<void, AppError>> setPasscode(String passcode) async {
    passcodeExists = true;
    return Result.success(null);
  }

  @override
  Future<Result<bool, AppError>> verifyPasscode(String passcode) async =>
      Result.success(true);

  @override
  Future<Result<bool, AppError>> canCheckBiometrics() async =>
      Result.success(false);

  @override
  Future<Result<bool, AppError>> authenticateWithBiometrics({
    required String localizedReason,
  }) async => Result.success(false);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('設定保存失敗時は以前の状態へ戻してfalseを返す', () async {
    final preferences = await SharedPreferences.getInstance();
    final repository = _FakePrivacyRepository(
      preferences,
      initial: const PrivacySettings(isAppLockEnabled: true),
      failSave: true,
    );
    final container = ProviderContainer(
      overrides: [privacyRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(privacySettingsNotifierProvider.future);

    final saved = await container
        .read(privacySettingsNotifierProvider.notifier)
        .updateSettings(const PrivacySettings(isAppLockEnabled: false));

    expect(saved, isFalse);
    expect(
      container.read(privacySettingsNotifierProvider).value,
      const PrivacySettings(isAppLockEnabled: true),
    );
  });

  test('設定保存成功時だけ新しい状態を確定してtrueを返す', () async {
    final preferences = await SharedPreferences.getInstance();
    final repository = _FakePrivacyRepository(
      preferences,
      initial: const PrivacySettings(isAppLockEnabled: true),
    );
    final container = ProviderContainer(
      overrides: [privacyRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(privacySettingsNotifierProvider.future);

    final saved = await container
        .read(privacySettingsNotifierProvider.notifier)
        .updateSettings(const PrivacySettings(isAppLockEnabled: false));

    expect(saved, isTrue);
    expect(
      container.read(privacySettingsNotifierProvider).value,
      const PrivacySettings(isAppLockEnabled: false),
    );
  });

  test('破損した設定JSONをロックOFFの成功値として扱わない', () async {
    SharedPreferences.setMockInitialValues({'privacy_settings': '{broken'});
    final preferences = await SharedPreferences.getInstance();

    final result = await PrivacyRepository(preferences).loadSettings();

    expect(result.isFailure, isTrue);
  });

  test('ロックOFF設定の保存失敗時はパスコードを削除しない', () async {
    final preferences = await SharedPreferences.getInstance();
    final repository = _FakePrivacyRepository(
      preferences,
      initial: const PrivacySettings(isAppLockEnabled: true),
      failSave: true,
    );
    final securityRepository = _FakeSecurityRepository();
    final container = ProviderContainer(
      overrides: [
        privacyRepositoryProvider.overrideWithValue(repository),
        securityRepositoryProvider.overrideWithValue(securityRepository),
      ],
    );
    addTearDown(container.dispose);
    await container.read(privacySettingsNotifierProvider.future);

    final disabled = await container
        .read(privacySettingsNotifierProvider.notifier)
        .disableAppLock();

    expect(disabled, isFalse);
    expect(securityRepository.deleteCalls, 0);
    expect(securityRepository.passcodeExists, isTrue);
  });

  test('パスコード削除失敗時はロックON設定へロールバックする', () async {
    final preferences = await SharedPreferences.getInstance();
    final repository = _FakePrivacyRepository(
      preferences,
      initial: const PrivacySettings(
        isAppLockEnabled: true,
        isBiometricEnabled: true,
      ),
    );
    final securityRepository = _FakeSecurityRepository(failDelete: true);
    final container = ProviderContainer(
      overrides: [
        privacyRepositoryProvider.overrideWithValue(repository),
        securityRepositoryProvider.overrideWithValue(securityRepository),
      ],
    );
    addTearDown(container.dispose);
    await container.read(privacySettingsNotifierProvider.future);

    final disabled = await container
        .read(privacySettingsNotifierProvider.notifier)
        .disableAppLock();

    expect(disabled, isFalse);
    expect(securityRepository.deleteCalls, 1);
    expect(securityRepository.passcodeExists, isTrue);
    expect(
      container.read(privacySettingsNotifierProvider).value,
      const PrivacySettings(isAppLockEnabled: true, isBiometricEnabled: true),
    );
  });

  group('アプリロックを有効にすると、画面プレビューの保護も連動する', () {
    late _FakePrivacyRepository repository;
    late _FakeNativeService native;
    late ProviderContainer container;

    Future<void> mount(
      PrivacySettings initial, {
      bool failSave = false,
      bool nativeSucceeds = true,
    }) async {
      final preferences = await SharedPreferences.getInstance();
      repository = _FakePrivacyRepository(
        preferences,
        initial: initial,
        failSave: failSave,
      );
      native = _FakeNativeService(succeeds: nativeSucceeds);
      container = ProviderContainer(
        overrides: [
          privacyRepositoryProvider.overrideWithValue(repository),
          securityRepositoryProvider.overrideWithValue(
            _FakeSecurityRepository(),
          ),
          privacyNativeServiceProvider.overrideWithValue(native),
        ],
      );
      addTearDown(container.dispose);
      await container.read(privacySettingsNotifierProvider.future);
      // 起動時に保存済みの値を当てた分は数えない。
      native.calls.clear();
    }

    Future<bool> enable() => container
        .read(privacySettingsNotifierProvider.notifier)
        .enableAppLock();

    PrivacySettings? current() =>
        container.read(privacySettingsNotifierProvider).value;

    test('ロックと一緒に、画面プレビューの保護を掛けて保存する', () async {
      await mount(const PrivacySettings());

      expect(await enable(), isTrue);

      expect(native.calls, [true]);
      expect(current()?.isAppLockEnabled, isTrue);
      expect(current()?.hideContentInMultitasking, isTrue);
      expect(repository.lastSaved?.hideContentInMultitasking, isTrue);
    });

    test('保護を掛けられないときは、ロックだけを有効にしてスイッチはオフのまま', () async {
      await mount(const PrivacySettings(), nativeSucceeds: false);

      expect(await enable(), isTrue);

      expect(current()?.isAppLockEnabled, isTrue);
      expect(current()?.hideContentInMultitasking, isFalse);
      expect(repository.lastSaved?.hideContentInMultitasking, isFalse);
    });

    test('保存に失敗したら、掛けた保護を外して設定と画面をそろえる', () async {
      await mount(const PrivacySettings(), failSave: true);

      expect(await enable(), isFalse);

      expect(native.calls, [true, false]);
      expect(current(), const PrivacySettings());
    });

    test('保護がすでにオンなら、掛け直さずにそのまま保つ', () async {
      await mount(const PrivacySettings(hideContentInMultitasking: true));

      expect(await enable(), isTrue);

      expect(native.calls, isEmpty);
      expect(current()?.hideContentInMultitasking, isTrue);
    });
  });
}
