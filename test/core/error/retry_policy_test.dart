import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/retry_policy.dart';

void main() {
  group('RetryPolicy.getDelay', () {
    const policy = RetryPolicy(
      initialDelay: Duration(milliseconds: 100),
      maxDelay: Duration(seconds: 1),
      backoffMultiplier: 2,
    );

    test('指数バックオフで遅延が伸びる', () {
      expect(policy.getDelay(1), const Duration(milliseconds: 100));
      expect(policy.getDelay(2), const Duration(milliseconds: 200));
      expect(policy.getDelay(3), const Duration(milliseconds: 400));
      expect(policy.getDelay(4), const Duration(milliseconds: 800));
    });

    test('maxDelay で頭打ちになる', () {
      expect(policy.getDelay(5), const Duration(seconds: 1));
      expect(policy.getDelay(50), const Duration(seconds: 1));
    });

    test('有限値で表せない巨大な試行回数でも例外にならず maxDelay を返す', () {
      expect(() => policy.getDelay(100000), returnsNormally);
      expect(policy.getDelay(100000), const Duration(seconds: 1));
    });

    test('1未満の試行回数は初回扱いになる', () {
      expect(policy.getDelay(0), const Duration(milliseconds: 100));
      expect(policy.getDelay(-3), const Duration(milliseconds: 100));
    });

    test('初回遅延が0なら常に0', () {
      const zero = RetryPolicy(initialDelay: Duration.zero);
      expect(zero.getDelay(1), Duration.zero);
      expect(zero.getDelay(10), Duration.zero);
    });

    test('NaN や負の倍率でも負の遅延を返さない', () {
      const nan = RetryPolicy(
        initialDelay: Duration(milliseconds: 100),
        backoffMultiplier: double.nan,
      );
      const negative = RetryPolicy(
        initialDelay: Duration(milliseconds: 100),
        backoffMultiplier: -2,
      );
      expect(nan.getDelay(3), const Duration(milliseconds: 100));
      expect(negative.getDelay(2).isNegative, isFalse);
    });

    test('初回遅延が maxDelay を超えていても maxDelay に収める', () {
      const capped = RetryPolicy(
        initialDelay: Duration(seconds: 5),
        maxDelay: Duration(seconds: 2),
      );
      expect(capped.getDelay(1), const Duration(seconds: 2));
    });
  });

  group('RetryPolicy.effectiveMaxAttempts', () {
    test('1未満は1回に補正する', () {
      expect(const RetryPolicy(maxAttempts: 0).effectiveMaxAttempts, 1);
      expect(const RetryPolicy(maxAttempts: -5).effectiveMaxAttempts, 1);
      expect(const RetryPolicy(maxAttempts: 4).effectiveMaxAttempts, 4);
    });
  });

  group('RetryPolicy.canRetry', () {
    const policy = RetryPolicy();

    test('既定ではネットワークとDBのエラーだけを再試行する', () {
      expect(policy.canRetry(AppError.network('n')), isTrue);
      expect(policy.canRetry(AppError.database('d')), isTrue);
      expect(policy.canRetry(AppError.file('f')), isFalse);
      expect(policy.canRetry(AppError.permission('p')), isFalse);
      expect(policy.canRetry(AppError.validation('v')), isFalse);
      expect(policy.canRetry(AppError.unknown('u')), isFalse);
    });

    test('shouldRetry が指定されていればそれを優先する', () {
      final custom = RetryPolicy(
        shouldRetry: (error) => error.category == ErrorCategory.file,
      );
      expect(custom.canRetry(AppError.file('f')), isTrue);
      expect(custom.canRetry(AppError.network('n')), isFalse);
    });

    test('プリセットの試行回数', () {
      expect(RetryPolicy.network.maxAttempts, 3);
      expect(RetryPolicy.database.maxAttempts, 2);
      expect(RetryPolicy.none.maxAttempts, 1);
    });
  });
}
