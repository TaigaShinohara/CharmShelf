import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/error_handler.dart';

/// [body] の間に debugPrint へ出たメッセージを集める
List<String> _capturePrints(void Function() body) {
  final messages = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    messages.add(message ?? '');
  };
  try {
    body();
  } finally {
    debugPrint = original;
  }
  return messages;
}

void main() {
  late FlutterExceptionHandler? originalFlutterOnError;
  late ErrorCallback? originalPlatformOnError;
  late void Function(FlutterErrorDetails) originalPresentError;

  setUp(() {
    originalFlutterOnError = FlutterError.onError;
    originalPlatformOnError = PlatformDispatcher.instance.onError;
    originalPresentError = FlutterError.presentError;
    // テスト出力を汚さないよう、フレームワークの赤画面出力は抑止する
    FlutterError.presentError = (_) {};
    GlobalErrorHandler.setCrashReportEnabled(false);
  });

  tearDown(() {
    FlutterError.onError = originalFlutterOnError;
    PlatformDispatcher.instance.onError = originalPlatformOnError;
    FlutterError.presentError = originalPresentError;
    GlobalErrorHandler.setCrashReportEnabled(true);
  });

  group('GlobalErrorHandler.install', () {
    test('Flutter のエラーをログへ流す', () {
      GlobalErrorHandler.install();

      final messages = _capturePrints(() {
        FlutterError.onError!(
          FlutterErrorDetails(
            exception: StateError('synthetic flutter error'),
            stack: StackTrace.current,
          ),
        );
      });

      expect(
        messages.any((m) => m.contains('FlutterError.onError')),
        isTrue,
        reason: messages.join('\n'),
      );
    });

    test('プラットフォームのエラーを処理済みとして扱う', () {
      GlobalErrorHandler.install();

      late bool handled;
      final messages = _capturePrints(() {
        handled = PlatformDispatcher.instance.onError!(
          StateError('synthetic platform error'),
          StackTrace.current,
        );
      });

      expect(handled, isTrue);
      expect(
        messages.any((m) => m.contains('PlatformDispatcher.onError')),
        isTrue,
      );
    });

    test('破棄済みウィジェットの祖先参照の既知警告は開発時に無視する', () {
      GlobalErrorHandler.install();

      final messages = _capturePrints(() {
        FlutterError.onError!(
          FlutterErrorDetails(
            exception: FlutterError(
              "Looking up a deactivated widget's ancestor is unsafe.",
            ),
          ),
        );
      });

      expect(
        messages.where((m) => m.contains('FlutterError.onError')),
        isEmpty,
      );
    });
  });

  group('GlobalErrorHandler の個別入口', () {
    test('Zone・非同期・ウィジェット・手動の各入口がそれぞれの文脈で記録される', () {
      final messages = _capturePrints(() {
        GlobalErrorHandler.handleZoneError(StateError('z'), StackTrace.current);
        GlobalErrorHandler.reportAsyncError(
          StateError('a'),
          StackTrace.current,
        );
        GlobalErrorHandler.reportWidgetError(
          StateError('w'),
          null,
          widgetName: 'SampleWidget',
        );
        GlobalErrorHandler.reportWidgetError(StateError('w2'), null);
        GlobalErrorHandler.log(StateError('m'), null, context: 'Manual.ctx');
      });
      final joined = messages.join('\n');

      expect(joined, contains('runZonedGuarded'));
      expect(joined, contains('Async Error'));
      expect(joined, contains('Widget Error: SampleWidget'));
      expect(joined, contains('Widget Error'));
      expect(joined, contains('Manual.ctx'));
    });

    test('一度の失敗の後も、次のエラーを記録できる（再入フラグが戻る）', () {
      final first = _capturePrints(
        () => GlobalErrorHandler.log(StateError('first'), null),
      );
      final second = _capturePrints(
        () => GlobalErrorHandler.log(StateError('second'), null),
      );

      expect(first, isNotEmpty);
      expect(second, isNotEmpty);
      expect(second, isNot(contains('Error in error handler.')));
    });
  });
}
