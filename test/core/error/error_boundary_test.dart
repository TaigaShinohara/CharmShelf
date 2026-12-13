import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/error_boundary.dart';
import 'package:private_shelf/core/error/error_handler.dart';
import 'package:private_shelf/gen_l10n/app_localizations_ja.dart';

import '../../helpers/test_helpers.dart';

void main() {
  final l10n = AppLocalizationsJa();

  setUp(() => GlobalErrorHandler.setCrashReportEnabled(false));
  tearDown(() => GlobalErrorHandler.setCrashReportEnabled(true));

  /// 子孫の BuildContext を取り出すための目印
  const childKey = Key('boundary-child');

  Widget boundary({
    void Function(AppError error)? onError,
    Widget Function(BuildContext, AppError, VoidCallback)? errorBuilder,
    bool showDefaultErrorUI = true,
  }) {
    return createLocalizedApp(
      ErrorBoundary(
        onError: onError,
        errorBuilder: errorBuilder,
        showDefaultErrorUI: showDefaultErrorUI,
        child: const Text('child content', key: childKey),
      ),
    );
  }

  testWidgets('エラーがなければ子をそのまま表示する', (tester) async {
    await tester.pumpWidget(boundary());

    expect(find.text('child content'), findsOneWidget);
    expect(find.text(l10n.commonErrorOccurred), findsNothing);
  });

  testWidgets('子孫から報告されたエラーで既定のフォールバックUIへ切り替わる', (tester) async {
    final received = <AppError>[];
    await tester.pumpWidget(boundary(onError: received.add));

    final handled = ErrorBoundary.report(
      tester.element(find.byKey(childKey)),
      StateError('/private/secret/path failed'),
      StackTrace.current,
    );
    await tester.pump();

    expect(handled, isTrue);
    expect(find.text('child content'), findsNothing);
    expect(find.text(l10n.commonErrorOccurred), findsOneWidget);
    // 技術的な詳細やパスは画面に出さず、カテゴリ別の文言だけを出す
    expect(find.text(l10n.errorUi), findsOneWidget);
    expect(find.textContaining('/private/secret'), findsNothing);

    expect(received, hasLength(1));
    expect(received.single.category, ErrorCategory.ui);
    expect(received.single.originalError, isA<StateError>());
  });

  testWidgets('AppError はそのまま渡され、カテゴリの文言が表示される', (tester) async {
    final received = <AppError>[];
    await tester.pumpWidget(boundary(onError: received.add));

    final error = AppError.file('missing file');
    ErrorBoundary.report(tester.element(find.byKey(childKey)), error);
    await tester.pump();

    expect(identical(received.single, error), isTrue);
    expect(find.text(l10n.errorFile), findsOneWidget);
  });

  testWidgets('再試行で子の表示へ戻る', (tester) async {
    await tester.pumpWidget(boundary());

    ErrorBoundary.report(
      tester.element(find.byKey(childKey)),
      Exception('temporary'),
    );
    await tester.pump();
    expect(find.text('child content'), findsNothing);

    await tester.tap(find.text(l10n.commonRetry));
    await tester.pump();

    expect(find.text('child content'), findsOneWidget);
    expect(find.text(l10n.commonErrorOccurred), findsNothing);
  });

  testWidgets('errorBuilder があればそれでフォールバックを描く', (tester) async {
    await tester.pumpWidget(
      boundary(
        errorBuilder: (context, error, retry) => TextButton(
          onPressed: retry,
          child: Text('custom ${error.category.name}'),
        ),
      ),
    );

    ErrorBoundary.report(
      tester.element(find.byKey(childKey)),
      AppError.database('db'),
    );
    await tester.pump();

    expect(find.text('custom database'), findsOneWidget);
    await tester.tap(find.text('custom database'));
    await tester.pump();
    expect(find.text('child content'), findsOneWidget);
  });

  testWidgets('showDefaultErrorUI が false なら子を表示したまま通知だけ行う', (tester) async {
    final received = <AppError>[];
    await tester.pumpWidget(
      boundary(onError: received.add, showDefaultErrorUI: false),
    );

    ErrorBoundary.report(
      tester.element(find.byKey(childKey)),
      Exception('quiet'),
    );
    await tester.pump();

    expect(received, hasLength(1));
    expect(find.text('child content'), findsOneWidget);
    expect(find.text(l10n.commonErrorOccurred), findsNothing);
  });

  testWidgets('境界の外から報告すると false を返し、例外にならない', (tester) async {
    await tester.pumpWidget(
      createLocalizedApp(const Text('alone', key: childKey)),
    );

    final handled = ErrorBoundary.report(
      tester.element(find.byKey(childKey)),
      Exception('no boundary'),
    );

    expect(handled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('build 中に報告されても setState 例外を起こさず次フレームで切り替わる', (tester) async {
    var reported = false;
    await tester.pumpWidget(
      createLocalizedApp(
        ErrorBoundary(
          child: Builder(
            builder: (context) {
              if (!reported) {
                reported = true;
                ErrorBoundary.report(context, Exception('during build'));
              }
              return const Text('child content');
            },
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text(l10n.commonErrorOccurred), findsOneWidget);
  });

  testWidgets('非同期処理の後で破棄済みの context から報告しても例外にならない', (tester) async {
    final received = <AppError>[];
    await tester.pumpWidget(boundary(onError: received.add));
    final childContext = tester.element(find.byKey(childKey));

    await tester.pumpWidget(createLocalizedApp(const SizedBox()));
    expect(childContext.mounted, isFalse);

    final handled = ErrorBoundary.report(childContext, Exception('late'));

    expect(handled, isFalse);
    expect(received, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
