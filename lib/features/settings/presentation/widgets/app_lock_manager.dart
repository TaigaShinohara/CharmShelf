import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:secure_application/secure_application.dart';

import '../../../../core/logger/app_logger.dart';
import '../../../../core/logger/log_tag.dart';
import '../../../library/presentation/providers/secret_mode_provider.dart';
import '../../domain/models/privacy_settings.dart';
import '../providers/privacy_settings_provider.dart';

class AppLockManager extends ConsumerStatefulWidget {
  const AppLockManager({super.key, required this.child, this.now});

  final Widget child;

  /// 壁時計。テストで差し替える。省略すると [DateTime.now] を使う。
  final DateTime Function()? now;

  @override
  ConsumerState<AppLockManager> createState() => _AppLockManagerState();
}

class _AppLockManagerState extends ConsumerState<AppLockManager>
    with WidgetsBindingObserver {
  Stopwatch? _backgroundStopwatch;
  DateTime? _backgroundStartedAt;
  bool? _wasLockedBeforeBackground;
  bool _isResumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isResumed = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.inactive) {
      // 親プラグインはpausedで自動ロックするため、その前に認証状態を記録する。
      _wasLockedBeforeBackground ??=
          SecureApplicationProvider.of(context)?.value.locked ?? true;
    } else if (state == AppLifecycleState.paused) {
      _backgroundStopwatch = Stopwatch()..start();
      _backgroundStartedAt = _now();
    } else if (state == AppLifecycleState.resumed) {
      if (_backgroundStopwatch == null) {
        // 生体認証・システムダイアログだけのinactive往復はロックを変更しない。
        _wasLockedBeforeBackground = null;
      }
      // 即時チェックを行ってロック無効時等の1フレーム遅延を防ぐ
      if (mounted) _checkLock();

      // SecureApplicationの状態更新完了に合わせたバックアップチェック
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkLock();
      });
    }
  }

  void _checkLock() {
    if (!_isResumed) return;
    final secureController = SecureApplicationProvider.of(context);
    if (secureController == null) return;

    final settingsState = ref.read(privacySettingsNotifierProvider);
    final settings = settingsState.value;
    if (settings == null) {
      // 設定の読み込みに失敗した状態で保護済み画面を表示し続けない。
      if (settingsState.hasError) {
        secureController.lock();
        _resetSecretMode();
        AppLogger.w(LogTag.auth, 'プライバシー設定を読み込めないため安全側でロック');
      }
      return;
    }

    if (!settings.isAppLockEnabled) {
      // アプリロックが無効ならば常にアンロック（ファイルピッカー等からの復帰含む）
      // unlock()でlocked状態を解除（open()はsecured状態の解除なので不適切）
      secureController.unlock();
      AppLogger.d(LogTag.ui, 'アプリロック無効: SecureApplicationを解除');
      // ロックが無効のあいだに裏へ回った記録は、あとでロックを有効にしたときに
      // 使わない。残すと、有効にした直後にロック画面が出てしまう。
      _clearBackgroundRecord();
      return;
    }

    if (_backgroundStopwatch == null) {
      // 起動時またはバックグラウンド移動が記録されていない場合
      return;
    }

    _backgroundStopwatch!.stop();
    final elapsed = _elapsedInBackground();
    final timeoutDuration = _getTimeoutDuration(settings.autoLockTimeout);

    if (_wasLockedBeforeBackground == false &&
        (settings.autoLockTimeout == AutoLockTimeout.never ||
            elapsed <= timeoutDuration)) {
      // タイムアウト以内ならアンロック
      // unlock()でlocked状態を解除（open()はsecured状態の解除なので不適切）
      secureController.unlock();
      AppLogger.d(LogTag.ui, 'タイムアウト以内: SecureApplicationを解除');
    } else {
      // SecureApplication の secured は画面保護設定であり、アプリロックとは
      // 独立している。画面保護が OFF でも明示的にロックする。
      secureController.lock();
      _resetSecretMode();
      AppLogger.d(LogTag.ui, 'タイムアウト超過: SecureApplicationをロック');
    }

    _clearBackgroundRecord();
  }

  /// ロックしたら、非表示項目を見せるシークレットモードもオフに戻す。
  /// 解除後に、認証なしで非表示項目が見えたままにならないようにする。
  void _resetSecretMode() {
    ref.read(secretModeProvider.notifier).reset();
  }

  void _clearBackgroundRecord() {
    _backgroundStopwatch = null;
    _backgroundStartedAt = null;
    _wasLockedBeforeBackground = null;
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  /// 裏に回っていた時間。単調時計は端末のスリープ中に進まないことがあるので、
  /// 壁時計の差も見て長い方を使う。壁時計を戻されても、単調時計の分は数える。
  Duration _elapsedInBackground() {
    final monotonic = _backgroundStopwatch!.elapsed;
    final startedAt = _backgroundStartedAt;
    if (startedAt == null) return monotonic;
    final wall = _now().difference(startedAt);
    return wall > monotonic ? wall : monotonic;
  }

  Duration _getTimeoutDuration(AutoLockTimeout timeout) {
    switch (timeout) {
      case AutoLockTimeout.immediately:
        return Duration.zero;
      case AutoLockTimeout.oneMinute:
        return const Duration(minutes: 1);
      case AutoLockTimeout.fiveMinutes:
        return const Duration(minutes: 5);
      case AutoLockTimeout.tenMinutes:
        return const Duration(minutes: 10);
      case AutoLockTimeout.thirtyMinutes:
        return const Duration(minutes: 30);
      case AutoLockTimeout.never:
        return Duration.zero;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 設定の変更を監視して、ロード完了時や設定変更時にチェックを実行
    ref.listen(privacySettingsNotifierProvider, (previous, next) {
      if (next is AsyncData) {
        _checkLock();
      }
    });

    return widget.child;
  }
}
