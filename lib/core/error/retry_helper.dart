import '../logger/app_logger.dart';
import '../logger/log_tag.dart';
import 'app_error.dart';
import 'result.dart';
import 'retry_policy.dart';

/// Result型を返す操作をリトライポリシーに従って実行する
///
/// [operation] 実行する操作
/// [policy] リトライポリシー（デフォルトは3回まで）
/// [context] エラー発生時に追加するコンテキスト情報
///
/// [operation] は `Result` で失敗を返す約束だが、約束を破って例外を投げた場合も
/// 呼び出し側へ例外を漏らさず、リトライ不可の [ErrorCategory.unknown] の失敗に
/// 変換して返す（[Error] 系のプログラミングエラーも同様に記録して返す）。
/// [RetryPolicy.maxAttempts] が1未満でも、操作は必ず1回実行される。
///
/// 使用例:
/// ```dart
/// final result = await withRetry(
///   () => repository.getData(),
///   policy: RetryPolicy.network,
///   context: 'GetDataUseCase.execute',
/// );
/// ```
Future<Result<T, AppError>> withRetry<T>(
  Future<Result<T, AppError>> Function() operation, {
  RetryPolicy policy = const RetryPolicy(),
  String? context,
}) async {
  final maxAttempts = policy.effectiveMaxAttempts;
  var attempt = 0;

  while (true) {
    attempt++;

    // 2回目以降は遅延を入れる
    if (attempt > 1) {
      final delay = policy.getDelay(attempt - 1);
      AppLogger.d(
        LogTag.app,
        'Retry attempt $attempt/$maxAttempts after ${delay.inMilliseconds}ms',
      );
      await Future<void>.delayed(delay);
    }

    final Result<T, AppError> result;
    try {
      result = await operation();
    } catch (e, st) {
      AppLogger.e(
        LogTag.app,
        'Retry operation threw instead of returning a failure',
        e,
        st,
      );
      return Result.failure(
        AppError.unknown(
          'Operation threw an exception',
          original: e,
          stackTrace: st,
          context: context,
        ),
      );
    }

    final AppError error;
    switch (result) {
      case Success<T, AppError>():
        if (attempt > 1) {
          AppLogger.i(
            LogTag.app,
            'Operation succeeded after $attempt attempts',
          );
        }
        return result;
      case Failure<T, AppError>(error: final failure):
        error = failure;
    }

    final retryable = policy.canRetry(error);
    if (!retryable || attempt >= maxAttempts) {
      if (!retryable) {
        AppLogger.d(
          LogTag.app,
          'Error is not retryable: ${error.category.name}',
        );
      } else {
        AppLogger.w(
          LogTag.app,
          'Operation failed after $attempt attempts',
          error,
        );
      }

      // コンテキストを追加して返す
      if (context != null) {
        return Result.failure(error.withContext(context));
      }
      return result;
    }

    // リトライ可能なエラーの場合はログを出力して次の試行へ
    AppLogger.d(
      LogTag.app,
      'Retryable error occurred (attempt $attempt/$maxAttempts): '
      '${error.category.name}',
    );
  }
}
