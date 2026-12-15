import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/services/stale_credential_cleanup.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory privateDir;
  var deleteCalls = 0;
  Result<void, AppError> deleteResult = Result.success(null);

  Future<Result<void, AppError>> fakeDelete() async {
    deleteCalls++;
    return deleteResult;
  }

  Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  Future<StaleCredentialCleanupOutcome> run(
    SharedPreferences prefs, {
    bool isIOS = true,
    Future<bool> Function()? hasAppData,
  }) {
    return StaleCredentialCleanup.run(
      prefs: prefs,
      hasAppData:
          hasAppData ??
          () => StaleCredentialCleanup.hasIsarDatabase(privateDir),
      deleteCredentials: fakeDelete,
      isIOS: isIOS,
    );
  }

  setUp(() async {
    deleteCalls = 0;
    deleteResult = Result.success(null);
    privateDir = await Directory.systemTemp.createTemp('stale_credential_');
  });

  tearDown(() async {
    if (await privateDir.exists()) await privateDir.delete(recursive: true);
  });

  test('再インストール直後（設定もデータも空）は資格情報を削除し、印を保存する', () async {
    final prefs = await prefsWith({});

    final outcome = await run(prefs);

    expect(outcome, StaleCredentialCleanupOutcome.clearedFreshInstall);
    expect(deleteCalls, 1);
    expect(prefs.getBool(StaleCredentialCleanup.markerKey), isTrue);
  });

  test('削除後に PIN を設定し直しても、次の起動では削除しない', () async {
    final prefs = await prefsWith({});
    await run(prefs);
    expect(deleteCalls, 1);

    final second = await run(prefs);

    expect(second, StaleCredentialCleanupOutcome.alreadyChecked);
    expect(deleteCalls, 1);
  });

  test('印がなくても、設定キーがある既存の利用者の資格情報は削除しない', () async {
    // この修正より前から使っている利用者は、印を持たない。
    final prefs = await prefsWith({
      'onboarding_completed': true,
      'privacy_settings': '{}',
    });

    final outcome = await run(prefs);

    expect(outcome, StaleCredentialCleanupOutcome.keptExistingInstall);
    expect(deleteCalls, 0);
    expect(prefs.getBool(StaleCredentialCleanup.markerKey), isTrue);
  });

  test('印も設定キーもなくても、Isar のデータベースがあれば削除しない', () async {
    await File('${privateDir.path}/default.isar').writeAsBytes([0]);
    final prefs = await prefsWith({});

    final outcome = await run(prefs);

    expect(outcome, StaleCredentialCleanupOutcome.keptExistingInstall);
    expect(deleteCalls, 0);
    expect(prefs.getBool(StaleCredentialCleanup.markerKey), isTrue);
  });

  test('既存の利用者として印を保存した後は、設定が空になっても削除しない', () async {
    final prefs = await prefsWith({'onboarding_completed': true});
    await run(prefs);
    // 印だけが残る状態（他のキーが消えた場合）でも、印があれば何もしない。
    await prefs.remove('onboarding_completed');

    final outcome = await run(prefs);

    expect(outcome, StaleCredentialCleanupOutcome.alreadyChecked);
    expect(deleteCalls, 0);
  });

  test('iCloud 復元のように印が復元された場合は削除しない', () async {
    final prefs = await prefsWith({StaleCredentialCleanup.markerKey: true});

    final outcome = await run(prefs);

    expect(outcome, StaleCredentialCleanupOutcome.alreadyChecked);
    expect(deleteCalls, 0);
  });

  test('iOS 以外では何もしない', () async {
    final prefs = await prefsWith({});

    final outcome = await run(prefs, isIOS: false);

    expect(outcome, StaleCredentialCleanupOutcome.notApplicable);
    expect(deleteCalls, 0);
    expect(prefs.containsKey(StaleCredentialCleanup.markerKey), isFalse);
  });

  test('削除に失敗したときは印を保存せず、次の起動で再試行できる', () async {
    deleteResult = Result.failure(AppError.database('failed'));
    final prefs = await prefsWith({});

    final first = await run(prefs);

    expect(first, StaleCredentialCleanupOutcome.failed);
    expect(prefs.containsKey(StaleCredentialCleanup.markerKey), isFalse);

    deleteResult = Result.success(null);
    final retry = await run(prefs);

    expect(retry, StaleCredentialCleanupOutcome.clearedFreshInstall);
    expect(deleteCalls, 2);
  });

  test('既存データの確認に失敗したときは、削除せず例外も投げない', () async {
    final prefs = await prefsWith({});

    final outcome = await run(
      prefs,
      hasAppData: () async => throw const FileSystemException('unreadable'),
    );

    expect(outcome, StaleCredentialCleanupOutcome.failed);
    expect(deleteCalls, 0);
    expect(prefs.containsKey(StaleCredentialCleanup.markerKey), isFalse);
  });

  test('私有領域が存在しない場合は Isar なしとして扱う', () async {
    final missing = Directory('${privateDir.path}/missing');

    expect(await StaleCredentialCleanup.hasIsarDatabase(missing), isFalse);
  });

  test('Isar 以外のファイルだけでは Isar ありとして扱わない', () async {
    await File('${privateDir.path}/note.txt').writeAsString('x');

    expect(await StaleCredentialCleanup.hasIsarDatabase(privateDir), isFalse);
  });
}
