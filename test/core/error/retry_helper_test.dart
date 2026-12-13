import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/error/retry_helper.dart';
import 'package:private_shelf/core/error/retry_policy.dart';

/// テストを待たせないよう遅延0のポリシーを使う
RetryPolicy _policy({int maxAttempts = 3, bool Function(AppError)? retry}) =>
    RetryPolicy(
      maxAttempts: maxAttempts,
      initialDelay: Duration.zero,
      maxDelay: Duration.zero,
      shouldRetry: retry,
    );

void main() {
  group('withRetry', () {
    test('初回成功なら1回だけ実行して結果を返す', () async {
      var calls = 0;
      final result = await withRetry<int>(() async {
        calls++;
        return Result.success(7);
      }, policy: _policy());

      expect(calls, 1);
      expect(result.dataOrNull, 7);
    });

    test('再試行可能な失敗の後に成功すればその結果を返す', () async {
      var calls = 0;
      final result = await withRetry<int>(() async {
        calls++;
        if (calls < 3) return Result.failure(AppError.database('busy'));
        return Result.success(42);
      }, policy: _policy());

      expect(calls, 3);
      expect(result.dataOrNull, 42);
    });

    test('最大試行回数で打ち切り、最後の失敗にコンテキストを付けて返す', () async {
      var calls = 0;
      final result = await withRetry<int>(
        () async {
          calls++;
          return Result.failure(AppError.network('offline'));
        },
        policy: _policy(maxAttempts: 2),
        context: 'Test.op',
      );

      expect(calls, 2);
      final error = result.errorOrNull!;
      expect(error.category, ErrorCategory.network);
      expect(error.message, 'offline');
      expect(error.context, 'Test.op');
    });

    test('再試行不可の失敗は即座に返す', () async {
      var calls = 0;
      final failure = AppError.validation('bad input');
      final result = await withRetry<int>(() async {
        calls++;
        return Result.failure(failure);
      }, policy: _policy(maxAttempts: 5));

      expect(calls, 1);
      expect(identical(result.errorOrNull, failure), isTrue);
    });

    test('カスタム shouldRetry に従う', () async {
      var calls = 0;
      final result = await withRetry<int>(
        () async {
          calls++;
          return Result.failure(AppError.file('locked'));
        },
        policy: _policy(
          maxAttempts: 3,
          retry: (e) => e.category == ErrorCategory.file,
        ),
      );

      expect(calls, 3);
      expect(result.errorOrNull?.category, ErrorCategory.file);
    });

    test('操作が例外を投げても漏らさず、再試行せずに unknown の失敗へ変換する', () async {
      var calls = 0;
      final boom = StateError('boom');
      final result = await withRetry<int>(
        () async {
          calls++;
          throw boom;
        },
        policy: _policy(maxAttempts: 3),
        context: 'Test.throwing',
      );

      expect(calls, 1);
      final error = result.errorOrNull!;
      expect(error.category, ErrorCategory.unknown);
      expect(error.originalError, same(boom));
      expect(error.stackTrace, isNotNull);
      expect(error.context, 'Test.throwing');
    });

    test('同期的に例外を投げる操作も失敗へ変換する', () async {
      final result = await withRetry<int>(
        () => throw const FormatException('sync'),
        policy: _policy(),
      );

      expect(result.isFailure, isTrue);
      expect(result.errorOrNull?.originalError, isA<FormatException>());
    });

    test('maxAttempts が0以下でも操作を必ず1回実行する', () async {
      var calls = 0;
      final result = await withRetry<int>(() async {
        calls++;
        return Result.success(1);
      }, policy: _policy(maxAttempts: 0));

      expect(calls, 1);
      expect(result.dataOrNull, 1);
    });

    test('再試行の間にポリシーの遅延を挟む', () async {
      final stopwatch = Stopwatch()..start();
      var calls = 0;
      await withRetry<int>(
        () async {
          calls++;
          return Result.failure(AppError.database('busy'));
        },
        policy: const RetryPolicy(
          maxAttempts: 2,
          initialDelay: Duration(milliseconds: 30),
          maxDelay: Duration(milliseconds: 30),
        ),
      );
      stopwatch.stop();

      expect(calls, 2);
      expect(
        stopwatch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 25)),
      );
    });
  });
}
