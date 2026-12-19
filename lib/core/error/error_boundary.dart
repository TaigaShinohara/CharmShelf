import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../gen_l10n/app_localizations.dart';
import 'app_error.dart';
import 'app_error_extension.dart';
import 'error_handler.dart';

/// エラー境界ウィジェット
///
/// 子孫から [ErrorBoundary.report] で報告されたエラーを受け取り、
/// フォールバックUIを表示します。報告されたエラーは常に
/// [GlobalErrorHandler] へ記録されます。
///
/// Flutter はサブツリー単位で build 中の例外を横取りする仕組みを持たないため、
/// build 中に同期的に投げられた例外はフレームワーク標準の [ErrorWidget] と
/// [FlutterError.onError]（= [GlobalErrorHandler]）が扱います。
/// 非同期処理やイベントハンドラで捕捉したエラーを画面単位のフォールバックへ
/// 切り替えたいときに [ErrorBoundary.report] を使います。
///
/// 使用例:
/// ```dart
/// ErrorBoundary(
///   child: MyWidget(),
///   onError: (error) => AppLogger.w(LogTag.app, 'Boundary', error),
/// )
///
/// // 子孫の中で
/// try {
///   await load();
/// } catch (e, st) {
///   if (context.mounted) ErrorBoundary.report(context, e, st);
/// }
/// ```
class ErrorBoundary extends StatefulWidget {
  /// 保護する子ウィジェット
  final Widget child;

  /// カスタムエラーUIビルダー
  final Widget Function(
    BuildContext context,
    AppError error,
    VoidCallback retry,
  )?
  errorBuilder;

  /// エラー発生時のコールバック
  final void Function(AppError error)? onError;

  /// デフォルトエラーUIを表示するか
  final bool showDefaultErrorUI;

  const ErrorBoundary({
    super.key,
    required this.child,
    this.errorBuilder,
    this.onError,
    this.showDefaultErrorUI = true,
  });

  /// [context] から最も近い [ErrorBoundary] へエラーを報告する。
  ///
  /// 境界が見つかれば `true` を返し、境界がフォールバックUIへ切り替える。
  /// 境界が見つからない場合や、非同期処理の後で [context] が既に破棄されて
  /// いる場合も [GlobalErrorHandler] には記録し、`false` を返す。
  static bool report(
    BuildContext context,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    final scope = context.mounted
        ? context.getInheritedWidgetOfExactType<_ErrorBoundaryScope>()
        : null;
    if (scope == null) {
      GlobalErrorHandler.reportWidgetError(error, stackTrace);
      return false;
    }
    scope.onError(error, stackTrace);
    return true;
  }

  @override
  State<ErrorBoundary> createState() => _ErrorBoundaryState();
}

class _ErrorBoundaryState extends State<ErrorBoundary> {
  AppError? _error;

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      final errorBuilder = widget.errorBuilder;
      if (errorBuilder != null) {
        return errorBuilder(context, error, _retry);
      }

      if (widget.showDefaultErrorUI) {
        return _DefaultErrorWidget(error: error, onRetry: _retry);
      }
    }

    return _ErrorBoundaryScope(onError: _handleError, child: widget.child);
  }

  void _handleError(Object error, StackTrace? stackTrace) {
    // AppErrorに変換（画面にはカテゴリ別の文言だけを表示し、詳細はログへ）
    final appError = error is AppError
        ? error
        : AppError.ui(
            error.toString(),
            severity: ErrorSeverity.warning,
            original: error,
            stackTrace: stackTrace,
            context: 'ErrorBoundary',
          );

    // 破棄後の報告でも記録だけは残す
    GlobalErrorHandler.reportWidgetError(
      error,
      stackTrace,
      widgetName: widget.child.runtimeType.toString(),
    );
    widget.onError?.call(appError);

    if (!mounted) return;
    // build 中に報告された場合は setState できないため、次フレームへ回す
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _error = appError);
      });
      return;
    }
    setState(() => _error = appError);
  }

  void _retry() {
    if (!mounted) return;
    setState(() {
      _error = null;
    });
  }
}

/// 子孫から境界へエラーを届けるためのスコープ
class _ErrorBoundaryScope extends InheritedWidget {
  final void Function(Object error, StackTrace? stackTrace) onError;

  const _ErrorBoundaryScope({required this.onError, required super.child});

  @override
  bool updateShouldNotify(_ErrorBoundaryScope oldWidget) => false;
}

/// デフォルトエラー表示ウィジェット
class _DefaultErrorWidget extends StatelessWidget {
  final AppError error;
  final VoidCallback onRetry;

  const _DefaultErrorWidget({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 64, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(
              l10n.commonErrorOccurred,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              error.localizedMessage(l10n),
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_outlined),
              label: Text(l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
  }
}
