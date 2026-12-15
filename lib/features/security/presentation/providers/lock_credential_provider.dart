import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../settings/presentation/providers/privacy_settings_provider.dart';
import 'security_repository_provider.dart';

/// アプリロックの設定は有効なのに、パスコードが端末に無いか。
///
/// iOS では、設定（SharedPreferences）はバックアップから復元されるが、Keychain の
/// パスコードは別の端末へ移らない。この状態では、解除用の入力画面でどんな数字を
/// 入れても通らず、利用者が締め出される。`true` のときは入力画面ではなく、
/// パスコードを設定し直す画面を出す。
///
/// パスコードの有無を確認できなかったときは `false`（通常の解除画面）にする。
/// Keychain の一時障害で、既存のパスコードを設定し直させてはいけないため。
/// ロック自体は [securityGuardProvider] が保ったままで、この値は画面の選択にだけ使う。
final appLockCredentialLostProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final settings = await ref.watch(privacySettingsNotifierProvider.future);
  if (!settings.isAppLockEnabled) return false;
  final result = await ref.read(securityRepositoryProvider).hasPasscode();
  return result.isSuccess && result.dataOrNull == false;
}, retry: (_, _) => null);
