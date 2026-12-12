import 'dart:math';

import 'app_error.dart';

/// リトライポリシー
///
/// エラー発生時の再試行戦略を定義します。
class RetryPolicy {
  /// 最大試行回数（1未満を指定しても、操作は必ず1回実行される）
  final int maxAttempts;

  /// 初回の遅延時間
  final Duration initialDelay;

  /// 最大遅延時間
  final Duration maxDelay;

  /// バックオフ倍率（指数バックオフ用）
  final double backoffMultiplier;

  /// リトライ可否を判定するカスタムロジック
  final bool Function(AppError error)? shouldRetry;

  const RetryPolicy({
    this.maxAttempts = 3,
    this.initialDelay = const Duration(milliseconds: 500),
    this.maxDelay = const Duration(seconds: 10),
    this.backoffMultiplier = 2.0,
    this.shouldRetry,
  });

  /// ネットワークエラー用のプリセット
  static const RetryPolicy network = RetryPolicy(
    maxAttempts: 3,
    initialDelay: Duration(seconds: 1),
    maxDelay: Duration(seconds: 10),
    backoffMultiplier: 2.0,
  );

  /// データベースエラー用のプリセット
  static const RetryPolicy database = RetryPolicy(
    maxAttempts: 2,
    initialDelay: Duration(milliseconds: 100),
    maxDelay: Duration(seconds: 1),
    backoffMultiplier: 2.0,
  );

  /// リトライなし
  static const RetryPolicy none = RetryPolicy(maxAttempts: 1);

  /// 実際に実行する試行回数（最低1回）
  int get effectiveMaxAttempts => max(1, maxAttempts);

  /// 指定された試行回数に対する遅延時間を計算（指数バックオフ）
  ///
  /// [attemptNumber] 試行回数（1から開始。1未満は1として扱う）
  ///
  /// 試行回数や倍率が大きく、計算値が [maxDelay] を超える場合や
  /// 有限値で表せない場合でも、例外を投げずに [maxDelay] を返す。
  Duration getDelay(int attemptNumber) {
    final upperBound = maxDelay.isNegative ? Duration.zero : maxDelay;
    final base = initialDelay.isNegative ? Duration.zero : initialDelay;
    if (base == Duration.zero) return Duration.zero;

    final exponent = max(0, attemptNumber - 1);
    final factor = pow(backoffMultiplier, exponent).toDouble();
    final micros = base.inMicroseconds * factor;
    if (micros.isNaN || micros < 0) {
      return base > upperBound ? upperBound : base;
    }
    if (micros.isInfinite || micros >= upperBound.inMicroseconds) {
      return upperBound;
    }
    return Duration(microseconds: micros.round());
  }

  /// エラーがリトライ可能かどうかを判定
  ///
  /// [error] 判定対象のエラー
  bool canRetry(AppError error) {
    final custom = shouldRetry;
    if (custom != null) {
      return custom(error);
    }

    // デフォルト: ネットワークエラーとデータベースエラーはリトライ可能
    return error.category == ErrorCategory.network ||
        error.category == ErrorCategory.database;
  }
}
