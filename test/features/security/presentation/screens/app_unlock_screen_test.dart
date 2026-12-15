import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/secure_storage_service.dart';
import 'package:private_shelf/features/security/domain/repositories/security_repository.dart';
import 'package:private_shelf/features/security/presentation/providers/lock_credential_provider.dart';
import 'package:private_shelf/features/security/presentation/providers/security_guard_provider.dart';
import 'package:private_shelf/features/security/presentation/providers/security_repository_provider.dart';
import 'package:private_shelf/features/security/presentation/screens/app_unlock_screen.dart';
import 'package:private_shelf/features/settings/data/repositories/privacy_repository.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockSecureStorage extends Mock implements SecureStorageService {}

/// 端末にパスコードがあるかどうかを持つ、メモリ上のリポジトリ。
class _FakeSecurityRepository implements SecurityRepository {
  _FakeSecurityRepository({
    required this.stored,
    this.hasPasscodeFails = false,
  });

  /// 保存済みのパスコード。`null` は端末に無い状態。
  String? stored;
  final bool hasPasscodeFails;
  final savedPasscodes = <String>[];

  @override
  Future<Result<bool, AppError>> hasPasscode() async => hasPasscodeFails
      ? Result.failure(AppError.unknown('secure storage unavailable'))
      : Result.success(stored != null);

  @override
  Future<Result<void, AppError>> setPasscode(String passcode) async {
    savedPasscodes.add(passcode);
    stored = passcode;
    return Result.success(null);
  }

  @override
  Future<Result<bool, AppError>> verifyPasscode(String passcode) async =>
      Result.success(stored != null && stored == passcode);

  @override
  Future<Result<void, AppError>> deletePasscode() async {
    stored = null;
    return Result.success(null);
  }

  @override
  Future<Result<bool, AppError>> canCheckBiometrics() async =>
      Result.success(false);

  @override
  Future<Result<bool, AppError>> authenticateWithBiometrics({
    required String localizedReason,
  }) async => Result.success(false);
}

Future<SharedPreferences> _prefs(PrivacySettings settings) async {
  SharedPreferences.setMockInitialValues({
    'privacy_settings': jsonEncode(settings.toJson()),
  });
  return SharedPreferences.getInstance();
}

_MockSecureStorage _storage() {
  final storage = _MockSecureStorage();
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
  return storage;
}

List<Override> _overrides({
  required SharedPreferences prefs,
  required SecurityRepository repository,
}) => [
  secureStorageServiceProvider.overrideWithValue(_storage()),
  securityRepositoryProvider.overrideWithValue(repository),
  privacyRepositoryProvider.overrideWithValue(PrivacyRepository(prefs)),
];

Widget _app(List<Override> overrides, {required VoidCallback onSuccess}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      locale: const Locale('ja'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppUnlockScreen(onSuccess: onSuccess),
    ),
  );
}

Future<void> _enter(WidgetTester tester, String digits) async {
  for (final digit in digits.split('')) {
    await tester.tap(find.text(digit));
    await tester.pump();
  }
}

const _lockOn = PrivacySettings(isAppLockEnabled: true);
const _recoveryTitle = 'パスコードを設定し直してください';

void main() {
  group('appLockCredentialLostProvider', () {
    Future<bool> read({
      required PrivacySettings settings,
      required _FakeSecurityRepository repository,
    }) async {
      final container = ProviderContainer(
        overrides: _overrides(
          prefs: await _prefs(settings),
          repository: repository,
        ),
      );
      addTearDown(container.dispose);
      return container.read(appLockCredentialLostProvider.future);
    }

    test('ロックが有効でパスコードが無いときだけ true', () async {
      expect(
        await read(
          settings: _lockOn,
          repository: _FakeSecurityRepository(stored: null),
        ),
        isTrue,
      );
    });

    test('パスコードがあれば false', () async {
      expect(
        await read(
          settings: _lockOn,
          repository: _FakeSecurityRepository(stored: 'hash'),
        ),
        isFalse,
      );
    });

    test('ロックが無効なら、パスコードが無くても false', () async {
      expect(
        await read(
          settings: const PrivacySettings(),
          repository: _FakeSecurityRepository(stored: null),
        ),
        isFalse,
      );
    });

    test('パスコードの有無を確認できないときは false（既存のパスコードを設定し直させない）', () async {
      expect(
        await read(
          settings: _lockOn,
          repository: _FakeSecurityRepository(
            stored: 'hash',
            hasPasscodeFails: true,
          ),
        ),
        isFalse,
      );
    });
  });

  testWidgets('復元でパスコードだけが無いときは、入力画面ではなく設定し直しを出す', (tester) async {
    final repository = _FakeSecurityRepository(stored: null);
    var unlocked = 0;
    await tester.pumpWidget(
      _app(
        _overrides(prefs: await _prefs(_lockOn), repository: repository),
        onSuccess: () => unlocked++,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(_recoveryTitle), findsOneWidget);
    expect(find.text('新しいパスコードを設定'), findsOneWidget);
    // 入力しても通らないキーパッドは出さない。
    expect(find.text('1'), findsNothing);
    expect(unlocked, 0);
    expect(repository.savedPasscodes, isEmpty);
  });

  testWidgets('新しいパスコードを入力と確認で設定できたときだけ解除する', (tester) async {
    final repository = _FakeSecurityRepository(stored: null);
    var unlocked = 0;
    await tester.pumpWidget(
      _app(
        _overrides(prefs: await _prefs(_lockOn), repository: repository),
        onSuccess: () => unlocked++,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新しいパスコードを設定'));
    await tester.pumpAndSettle();

    // 設定の入力中は、まだ解除しない。
    await _enter(tester, '1234');
    await tester.pump(const Duration(seconds: 1));
    expect(unlocked, 0);
    expect(repository.savedPasscodes, isEmpty);

    await _enter(tester, '1234');
    await tester.pumpAndSettle();
    expect(repository.savedPasscodes, ['1234']);
    expect(unlocked, 1);
  });

  testWidgets('確認入力が一致しなければ、保存も解除もしない', (tester) async {
    final repository = _FakeSecurityRepository(stored: null);
    var unlocked = 0;
    await tester.pumpWidget(
      _app(
        _overrides(prefs: await _prefs(_lockOn), repository: repository),
        onSuccess: () => unlocked++,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新しいパスコードを設定'));
    await tester.pumpAndSettle();

    await _enter(tester, '1234');
    await tester.pump(const Duration(seconds: 1));
    await _enter(tester, '4321');
    await tester.pumpAndSettle();

    expect(repository.savedPasscodes, isEmpty);
    expect(unlocked, 0);
    expect(repository.stored, isNull);
  });

  testWidgets('パスコードがあるときは、通常の入力画面を出す', (tester) async {
    final repository = _FakeSecurityRepository(stored: 'hash');
    await tester.pumpWidget(
      _app(
        _overrides(prefs: await _prefs(_lockOn), repository: repository),
        onSuccess: () {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1'), findsOneWidget);
    expect(find.text(_recoveryTitle), findsNothing);
  });

  testWidgets('パスコードの有無を確認できないときも、通常の入力画面を出す', (tester) async {
    final repository = _FakeSecurityRepository(
      stored: 'hash',
      hasPasscodeFails: true,
    );
    await tester.pumpWidget(
      _app(
        _overrides(prefs: await _prefs(_lockOn), repository: repository),
        onSuccess: () {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(_recoveryTitle), findsNothing);
    expect(find.text('新しいパスコードを設定'), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });

  test('設定し直しの前は、起動時のロックは解除されない', () async {
    // 回復画面は画面の差し替えだけで、ロックの判定は変えない。
    final container = ProviderContainer(
      overrides: _overrides(
        prefs: await _prefs(_lockOn),
        repository: _FakeSecurityRepository(stored: null),
      ),
    );
    addTearDown(container.dispose);

    expect(await container.read(securityGuardProvider.future), isFalse);
  });
}
