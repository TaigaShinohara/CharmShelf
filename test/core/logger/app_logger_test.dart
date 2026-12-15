import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_level.dart';
import 'package:private_shelf/core/logger/log_tag.dart';

/// 経過時間を指定できる計測器。
class _ElapsedStopwatch extends Fake implements Stopwatch {
  _ElapsedStopwatch(this.elapsedMilliseconds);

  @override
  final int elapsedMilliseconds;

  @override
  void stop() {}
}

void main() {
  // どのテストも変える前の、起動時点の値。
  final initialLevel = AppLogger.minLevel;

  group('AppLogger', () {
    late DebugPrintCallback originalDebugPrint;
    late List<String> lines;

    setUp(() {
      lines = [];
      originalDebugPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
      AppLogger.setMinLevel(LogLevel.verbose);
    });

    tearDown(() {
      debugPrint = originalDebugPrint;
      AppLogger.setMinLevel(initialLevel);
    });

    const methods = {
      LogLevel.verbose: AppLogger.v,
      LogLevel.debug: AppLogger.d,
      LogLevel.info: AppLogger.i,
      LogLevel.warning: AppLogger.w,
      LogLevel.error: AppLogger.e,
    };

    test('デバッグ実行の最小レベルは、初めは info', () {
      expect(initialLevel, LogLevel.info);
    });

    test('各メソッドは、レベル・タグ・本文を1行で出力する', () {
      for (final MapEntry(key: level, value: log) in methods.entries) {
        lines.clear();

        log(LogTag.db, '${level.name} message');

        expect(lines, hasLength(1), reason: level.name);
        expect(
          lines.single,
          allOf(
            contains(level.icon),
            contains(level.name.toUpperCase()),
            contains('[DB'),
            endsWith('${level.name} message'),
          ),
        );
      }
    });

    test('最小レベル未満のログは出力しない', () {
      for (final minLevel in LogLevel.values) {
        AppLogger.setMinLevel(minLevel);
        lines.clear();

        for (final MapEntry(key: level, value: log) in methods.entries) {
          log(LogTag.app, level.name);
        }

        expect(AppLogger.minLevel, minLevel);
        expect(
          [for (final line in lines) line.split(' ').last],
          [
            for (final level in LogLevel.values)
              if (level.priority >= minLevel.priority) level.name,
          ],
          reason: minLevel.name,
        );
      }
    });

    test('エラーとスタックトレースを、本文に続けて出力する', () {
      AppLogger.e(
        LogTag.db,
        'Database error',
        Exception('Test exception'),
        StackTrace.fromString('#0 open (db.dart:1)\n#1 main (main.dart:2)'),
      );

      expect(lines.first, endsWith('Database error'));
      expect(lines.sublist(1), [
        '    └─ Error: Exception: Test exception',
        '    ┌─ StackTrace:',
        '    │ #0 open (db.dart:1)',
        '    │ #1 main (main.dart:2)',
        '    └─',
      ]);
    });

    test('長いスタックトレースは、先頭の10行と残りの行数を出力する', () {
      final stack = StackTrace.fromString(
        List.generate(13, (i) => '#$i frame').join('\n'),
      );

      AppLogger.e(LogTag.app, 'Error', null, stack);

      expect(lines, contains('    │ #9 frame'));
      expect(lines, isNot(contains('    │ #10 frame')));
      expect(lines, contains('    │ ... and 3 more lines'));
    });

    test('separatorは、60文字の区切り線を出力する', () {
      AppLogger.separator();
      AppLogger.separator('Label');

      expect(lines, hasLength(2));
      expect(lines.first, '─' * 60);
      expect(lines.last, hasLength(60));
      expect(lines.last, contains(' Label '));
    });

    test('jsonは、ラベルと各項目を出力する', () {
      AppLogger.json(LogTag.app, 'Test data', {'key': 'value', 'count': 2});

      expect(lines.first, endsWith('Test data:'));
      expect(lines.sublist(1), ['    key: value', '    count: 2']);
    });

    test('separatorとjsonは、debugより上の設定では出力しない', () {
      AppLogger.setMinLevel(LogLevel.info);

      AppLogger.separator('Label');
      AppLogger.json(LogTag.app, 'Test data', {'key': 'value'});

      expect(lines, isEmpty);
    });

    test('startTimerは計測を始め、endTimerは止めて結果を出力する', () {
      final stopwatch = AppLogger.startTimer(LogTag.lifecycle, 'operation');
      expect(stopwatch.isRunning, isTrue);
      expect(lines.single, endsWith('Started: operation'));
      lines.clear();

      AppLogger.endTimer(LogTag.lifecycle, 'operation', stopwatch);

      expect(stopwatch.isRunning, isFalse);
      expect(lines.single, contains('Completed: operation ('));
    });

    test('endTimerは、かかった時間に応じてレベルを変える', () {
      const expected = {
        100: LogLevel.verbose,
        101: LogLevel.info,
        1000: LogLevel.info,
        1001: LogLevel.warning,
      };
      for (final MapEntry(key: elapsed, value: level) in expected.entries) {
        lines.clear();

        AppLogger.endTimer(
          LogTag.lifecycle,
          'operation',
          _ElapsedStopwatch(elapsed),
        );

        expect(lines.single, contains(level.icon), reason: '${elapsed}ms');
        expect(lines.single, endsWith('(${elapsed}ms)'));
      }
    });
  });

  group('LogLevel', () {
    test('優先度は verbose から error の順に高い', () {
      final priorities = [for (final level in LogLevel.values) level.priority];

      expect(LogLevel.values.map((level) => level.name), [
        'verbose',
        'debug',
        'info',
        'warning',
        'error',
      ]);
      for (var i = 1; i < priorities.length; i++) {
        expect(priorities[i - 1], lessThan(priorities[i]));
      }
    });

    test('各レベルのアイコンは、空でなく互いに違う', () {
      final icons = [for (final level in LogLevel.values) level.icon];

      expect(icons, everyElement(isNotEmpty));
      expect(icons.toSet(), hasLength(icons.length));
    });
  });
}
