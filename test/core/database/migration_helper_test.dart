import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:private_shelf/core/database/migration_helper.dart';

/// 書き込みを記録し、指定したときは保存を失敗させる。
class _RecordingStore extends InMemorySharedPreferencesStore {
  _RecordingStore(super.data) : super.withData();

  final writes = <Object>[];
  bool failWrites = false;

  /// `true` のときは例外ではなく `false`（保存できなかった）を返す。
  bool rejectWrites = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (failWrites) throw StateError('cannot write');
    if (rejectWrites) return Future.value(false);
    writes.add(value);
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const key = 'isar_schema_version';
  const current = IsarMigrationHelper.currentSchemaVersion;
  late SharedPreferencesStorePlatform originalStore;

  setUp(() => originalStore = SharedPreferencesStorePlatform.instance);
  tearDown(() {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = originalStore;
  });

  _RecordingStore store([int? version]) {
    SharedPreferences.resetStatic();
    final store = _RecordingStore({'flutter.$key': ?version});
    SharedPreferencesStorePlatform.instance = store;
    return store;
  }

  test('版の記録が無ければ、今の版まで移行して記録する', () async {
    final recorded = store();
    final helper = IsarMigrationHelper();
    expect(await helper.getStoredSchemaVersion(), 0);

    await helper.runMigrations();

    expect(await helper.getStoredSchemaVersion(), current);
    expect(recorded.writes, [current]);
  });

  test('古い版の記録は、今の版に更新する', () async {
    final recorded = store(current - 1);

    await IsarMigrationHelper().runMigrations();

    expect(recorded.writes, [current]);
  });

  test('今の版が記録されていれば、何も書き換えない', () async {
    final recorded = store(current);

    await IsarMigrationHelper().runMigrations();

    expect(recorded.writes, isEmpty);
  });

  test('記録に失敗したら例外を返し、次の起動でやり直す', () async {
    final recorded = store()..failWrites = true;
    final helper = IsarMigrationHelper();

    await expectLater(helper.runMigrations(), throwsStateError);
    expect(recorded.writes, isEmpty);

    recorded.failWrites = false;
    SharedPreferences.resetStatic();
    await helper.runMigrations();
    expect(recorded.writes, [current]);
  });

  test('記録が false で返っても起動は止めず、次の起動で同じ移行をやり直す', () async {
    final recorded = store()..rejectWrites = true;
    final helper = IsarMigrationHelper();

    await helper.runMigrations();
    expect(recorded.writes, isEmpty);

    recorded.rejectWrites = false;
    SharedPreferences.resetStatic();
    expect(await helper.getStoredSchemaVersion(), 0);
    await helper.runMigrations();
    expect(recorded.writes, [current]);
    expect(await helper.getStoredSchemaVersion(), current);
  });

  test('版の記録を消すと、未移行の状態に戻る', () async {
    store(current);
    final helper = IsarMigrationHelper();

    await helper.resetSchemaVersion();

    expect(await helper.getStoredSchemaVersion(), 0);
  });
}
