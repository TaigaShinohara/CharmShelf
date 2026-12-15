import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/features/security/presentation/providers/lock_credential_provider.dart';
import 'package:private_shelf/features/security/presentation/providers/passcode_provider.dart';
import 'package:private_shelf/features/security/presentation/screens/app_lock_recovery_screen.dart';
import 'package:private_shelf/features/security/presentation/screens/passcode_screen.dart';

/// アプリロックの解除画面。
///
/// 通常はパスコード入力画面を出す。復元や端末の移行でパスコードだけが無くなって
/// いるときは、入力しても通らないため、パスコードの設定し直し（[AppLockRecoveryScreen]）
/// に切り替える。どちらも成功したら [onSuccess] を呼び、呼び出し元の解除処理に渡す。
class AppUnlockScreen extends ConsumerWidget {
  const AppUnlockScreen({
    super.key,
    this.title,
    this.onSuccess,
    this.allowBiometrics = true,
  });

  final String? title;
  final VoidCallback? onSuccess;
  final bool allowBiometrics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lost = ref.watch(appLockCredentialLostProvider);
    if (lost.isLoading) {
      // 入力画面が一瞬出てから切り替わらないよう、判定が済むまで何も出さない。
      return const Scaffold(body: SizedBox.shrink());
    }
    if (lost.value == true) {
      return AppLockRecoveryScreen(onRecovered: onSuccess);
    }
    return PasscodeScreen(
      mode: PasscodeMode.unlock,
      title: title,
      onSuccess: onSuccess,
      allowBiometrics: allowBiometrics,
    );
  }
}
