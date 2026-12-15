import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/config/feature_flags.dart';
import '../core/error/error_handler.dart';
import '../core/theme/app_theme.dart';
import '../features/splash/presentation/screens/app_splash_screen.dart';
import '../gen_l10n/app_localizations.dart';
import 'startup_failure_app.dart';

/// 起動時に必須の依存（設定と私有ストレージ）。
typedef StartupDependencies = ({
  SharedPreferences prefs,
  Directory privateStorageDir,
});

/// 必須依存の準備を裏で進め、完了するまでスプラッシュを、失敗したら
/// [StartupFailureApp] を表示する起動ルート。
class StartupBootstrap extends StatefulWidget {
  const StartupBootstrap({
    required this.loadDependencies,
    required this.buildMainApp,
    this.onDependenciesReady,
    super.key,
  });

  /// 必須依存を読み込む。失敗時は例外を投げる。
  final Future<StartupDependencies> Function() loadDependencies;

  /// 準備完了後に表示するアプリ本体を作る。
  final Widget Function(
    StartupDependencies dependencies,
    VoidCallback onStartupReady,
  )
  buildMainApp;

  /// 依存の準備が済み、最初のフレームを描いた後に呼ぶ。
  final void Function(StartupDependencies dependencies)? onDependenciesReady;

  @override
  State<StartupBootstrap> createState() => _StartupBootstrapState();
}

class _StartupBootstrapState extends State<StartupBootstrap> {
  StartupDependencies? _dependencies;
  Future<StartupDependencies>? _criticalLoad;
  Object? _error;
  int _attempt = 0;
  bool _showSplash = true;

  void _finishSplash() {
    if (mounted && _showSplash) setState(() => _showSplash = false);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<bool> _load() async {
    final attempt = ++_attempt;
    // 再試行中も _error を残す。ここで消すと失敗画面が作り直され、
    // 「再試行に失敗しました」の表示状態と再試行中の表示が失われる。
    if (mounted) setState(() => _showSplash = true);
    final load = _criticalLoad ??= widget.loadDependencies();
    try {
      final dependencies = await load.timeout(const Duration(seconds: 12));
      if (!mounted || attempt != _attempt) return false;
      setState(() {
        _dependencies = dependencies;
        _error = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onDependenciesReady?.call(dependencies);
      });
      return true;
    } catch (error, stackTrace) {
      // タイムアウトは処理自体を中断しない。同じFutureを再利用し、
      // 私有領域の準備を重複実行しない。明示的な失敗時だけ再試行を許可する。
      if (error is! TimeoutException && identical(_criticalLoad, load)) {
        _criticalLoad = null;
      }
      GlobalErrorHandler.log(
        error,
        stackTrace,
        context: 'Critical startup initialization failed',
      );
      if (mounted && attempt == _attempt) setState(() => _error = error);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dependencies = _dependencies;
    if (_error != null) {
      return StartupFailureApp(onRetry: _load);
    }
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.expand,
      children: [
        if (dependencies != null)
          ExcludeSemantics(
            excluding: _showSplash,
            child: IgnorePointer(
              ignoring: _showSplash,
              child: widget.buildMainApp(dependencies, _finishSplash),
            ),
          )
        else
          const SizedBox.expand(),
        if (_showSplash) _buildSplashApp(preparingData: dependencies != null),
      ],
    );
  }

  Widget _buildSplashApp({required bool preparingData}) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: FeatureFlags.enableDarkMode ? ThemeMode.system : ThemeMode.light,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppConfig.supportedLocales,
    home: Builder(
      builder: (context) => AppSplashScreen(
        statusText: preparingData
            ? AppLocalizations.of(context)?.startupPreparingData
            : AppLocalizations.of(context)?.startupPreparingStorage,
      ),
    ),
  );
}
