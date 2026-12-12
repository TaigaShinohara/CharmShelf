import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/error_display_service.dart';
import 'package:private_shelf/gen_l10n/app_localizations_ja.dart';
import 'package:private_shelf/shared/widgets/feedback/app_snackbar.dart';

import '../../helpers/test_helpers.dart';
import '../../shared/finders.dart' as shared_find;

void main() {
  final l10n = AppLocalizationsJa();

  tearDown(AppSnackBarMessenger.clearGlobal);

  /// 標準 SnackBar は Text、SnackBarService 経由は AppText で描かれる
  Finder findMessage(String text) => find.byWidgetPredicate(
    (widget) =>
        (widget is Text && widget.data == text) ||
        shared_find.findAppText(text).evaluate().any((e) => e.widget == widget),
  );

  /// [useRef] が true なら SnackBarService 経由、false なら標準経路で表示する
  Future<void> showError(
    WidgetTester tester,
    AppError error, {
    bool useRef = false,
    VoidCallback? onRetry,
  }) async {
    await tester.pumpWidget(
      createProviderApp(
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => ErrorDisplayService.show(
              context,
              error,
              ref: useRef ? ref : null,
              onRetry: onRetry,
            ),
            child: const Text('trigger'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('trigger'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('ErrorDisplayService.show', () {
    testWidgets('critical はダイアログで表示し、技術的な詳細を出さない', (tester) async {
      await showError(
        tester,
        AppError.system('/data/user/0/secret.db is locked'),
      );

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(l10n.commonErrorOccurred), findsOneWidget);
      expect(find.text(l10n.errorSystem), findsOneWidget);
      expect(find.textContaining('secret.db'), findsNothing);
      // 再試行コールバックが無ければ再試行ボタンも出さない
      expect(find.text(l10n.commonRetry), findsNothing);
    });

    testWidgets('critical の再試行ボタンはダイアログを閉じてから再試行する', (tester) async {
      var retried = 0;
      await showError(
        tester,
        AppError.unknown('boom'),
        onRetry: () => retried++,
      );

      await tester.tap(find.text(l10n.commonRetry));
      await tester.pumpAndSettle();

      expect(retried, 1);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('warning はダイアログではなく SnackBar で表示する', (tester) async {
      await showError(tester, AppError.file('/tmp/a.jpg missing'));

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(l10n.errorFile), findsOneWidget);
      expect(find.textContaining('/tmp/a.jpg'), findsNothing);
    });

    testWidgets('warning は ref があれば SnackBarService 経由でも表示できる', (tester) async {
      await showError(tester, AppError.database('db'), useRef: true);

      expect(find.byType(AlertDialog), findsNothing);
      expect(findMessage(l10n.errorDatabase), findsOneWidget);
    });

    testWidgets('warning に再試行があれば SnackBar に再試行操作を付ける', (tester) async {
      var retried = 0;
      await showError(
        tester,
        AppError.network('offline'),
        onRetry: () => retried++,
      );

      expect(find.text(l10n.errorNetwork), findsOneWidget);
      await tester.tap(find.text(l10n.commonRetry));
      await tester.pump();
      expect(retried, 1);
    });

    testWidgets('info は短い通知で表示する', (tester) async {
      for (final useRef in [false, true]) {
        await showError(
          tester,
          AppError.validation('name empty'),
          useRef: useRef,
        );

        expect(find.byType(AlertDialog), findsNothing);
        expect(findMessage(l10n.errorValidation), findsOneWidget);
        AppSnackBarMessenger.clearGlobal();
        await tester.pump();
      }
    });
  });
}
