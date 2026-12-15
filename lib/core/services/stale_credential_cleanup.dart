import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../error/app_error.dart';
import '../error/result.dart';
import '../logger/app_logger.dart';
import '../logger/log_tag.dart';

/// 実行結果。起動処理では結果を使わず、ログとテストの確認に使う。
enum StaleCredentialCleanupOutcome {
  /// iOS 以外。何もしない。
  notApplicable,

  /// 確認済みの印があった。何もしない。
  alreadyChecked,

  /// 以前から使っている端末と判断した。資格情報には触れず、印だけ保存した。
  keptExistingInstall,

  /// 再インストール直後と判断し、Keychain に残っていた資格情報を削除した。
  clearedFreshInstall,

  /// 判断または削除に失敗した。資格情報は削除しない（または削除を確認できない）。
  failed,
}

/// iOS で再インストール後に残る古い Keychain 項目を、初回起動で片付ける。
///
/// iOS の Keychain はアプリを削除しても残るため、前の PIN のハッシュと
/// ロックアウト状態が再インストール後も効いてしまう。一方、SharedPreferences
/// （NSUserDefaults）とアプリのファイルは削除と一緒に消える。
///
/// 「印がない」だけでは、この修正より前から使っている利用者と区別できない。
/// そのため、削除するのは次をすべて満たすときだけにする。
///
/// - 確認済みの印がない
/// - SharedPreferences にキーが一つもない
/// - 私有領域に Isar のデータベースファイルがない
///
/// どれか一つでも当てはまらなければ以前から使っている端末とみなし、Keychain には
/// 触れずに印だけ保存する。判断に失敗したときも削除しない（判断を誤って利用者の
/// ロックを失わせるより、古い項目が残るほうを選ぶ）。
///
/// iCloud バックアップからの復元では、印を含む SharedPreferences が復元されるため
/// 削除しない。Keychain 項目は `first_unlock_this_device` で保存しており、別の端末へは
/// 移らない。そのためロックの設定だけが戻り、PIN が無い状態になりうる。この状態は
/// ここでは扱わず、解除画面が PIN の設定し直しに切り替えて回復する
/// （`AppUnlockScreen`、`AppLockRecoveryScreen`）。
class StaleCredentialCleanup {
  StaleCredentialCleanup._();

  /// 確認済みの印。SharedPreferences に保存する。
  static const markerKey = 'install_credential_check_v1';

  /// 起動時に一度だけ呼ぶ。例外は投げない。
  static Future<StaleCredentialCleanupOutcome> run({
    required SharedPreferences prefs,
    required Future<bool> Function() hasAppData,
    required Future<Result<void, AppError>> Function() deleteCredentials,
    bool? isIOS,
  }) async {
    if (!(isIOS ?? Platform.isIOS)) {
      return StaleCredentialCleanupOutcome.notApplicable;
    }
    try {
      if (prefs.getBool(markerKey) == true) {
        return StaleCredentialCleanupOutcome.alreadyChecked;
      }

      final existingInstall = prefs.getKeys().isNotEmpty || await hasAppData();
      if (existingInstall) {
        // 印の保存に失敗しても、次回起動で同じ判断に戻るだけで害はない。
        await prefs.setBool(markerKey, true);
        AppLogger.i(LogTag.auth, '既存の利用データがあるため、資格情報は削除しません');
        return StaleCredentialCleanupOutcome.keptExistingInstall;
      }

      final deleted = await deleteCredentials();
      if (deleted.isFailure) {
        // 印は保存しない。次回起動でも利用データが無ければ、削除を再試行する。
        AppLogger.w(
          LogTag.auth,
          '再インストール前の資格情報を削除できませんでした',
          deleted.errorOrNull,
        );
        return StaleCredentialCleanupOutcome.failed;
      }
      await prefs.setBool(markerKey, true);
      AppLogger.i(LogTag.auth, '再インストール前の資格情報を削除しました');
      return StaleCredentialCleanupOutcome.clearedFreshInstall;
    } catch (error, stackTrace) {
      AppLogger.w(LogTag.auth, '再インストール前の資格情報の確認に失敗しました', error, stackTrace);
      return StaleCredentialCleanupOutcome.failed;
    }
  }

  /// 私有領域に Isar のデータベースファイルがあるか。
  ///
  /// 再インストール直後は、Isar を開く前なので存在しない。
  static Future<bool> hasIsarDatabase(Directory privateStorageDir) async {
    if (!await privateStorageDir.exists()) return false;
    await for (final entity in privateStorageDir.list(followLinks: false)) {
      if (entity is File && p.extension(entity.path) == '.isar') return true;
    }
    return false;
  }
}
