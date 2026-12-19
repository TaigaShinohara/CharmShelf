import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/features/security/presentation/providers/passcode_provider.dart';
import 'package:private_shelf/features/security/presentation/screens/passcode_screen.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/widgets.dart';

/// アプリロックの設定は残っているのに、パスコードが端末に無いときの回復画面。
///
/// ロックは外さない。新しいパスコードを設定（入力と確認）できたときだけ
/// [onRecovered] を呼び、そのパスコードでロックを保ったまま解除する。
/// 設定が済むまで、アプリ本体は [securityGuardProvider] のロックで隠れたまま。
class AppLockRecoveryScreen extends StatefulWidget {
  const AppLockRecoveryScreen({super.key, this.onRecovered});

  final VoidCallback? onRecovered;

  @override
  State<AppLockRecoveryScreen> createState() => _AppLockRecoveryScreenState();
}

class _AppLockRecoveryScreenState extends State<AppLockRecoveryScreen> {
  bool _isSettingUp = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (_isSettingUp) {
      // 設定画面は閉じる操作を持たない。設定を終えるまでロックは解けない。
      return PasscodeScreen(
        mode: PasscodeMode.setup,
        title: l10n.privacyLockRecoveryTitle,
        allowBiometrics: false,
        onSuccess: () {
          final onRecovered = widget.onRecovered;
          if (onRecovered != null) {
            onRecovered();
          } else if (Navigator.canPop(context)) {
            Navigator.pop(context, true);
          }
        },
      );
    }

    final theme = Theme.of(context);
    return BlockSemantics(
      child: Scaffold(
        appBar: PremiumAppBar(titleText: l10n.privacyLockedTitle),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_reset_outlined,
                      size: AppIconSize.emptyState,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      l10n.privacyLockRecoveryTitle,
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.privacyLockRecoveryMessage,
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () => setState(() => _isSettingUp = true),
                      child: Text(l10n.privacyLockRecoveryAction),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
