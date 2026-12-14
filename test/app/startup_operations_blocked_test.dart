import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/app/initialization_flow_screen.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/data/services/operation_recovery_service.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

void main() {
  const operations = [
    BlockedOperation(id: 'delete-1', kind: OperationKind.delete),
    BlockedOperation(id: 'delete-2', kind: OperationKind.delete),
    BlockedOperation(id: 'corrupt-1'),
  ];

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onRetry,
    required Future<void> Function() onSetAside,
  }) => tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ja'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: StartupOperationsBlocked(
        operations: operations,
        onRetry: onRetry ?? () {},
        onSetAside: onSetAside,
      ),
    ),
  );

  testWidgets('止まった操作を種類ごとに数えて示す', (tester) async {
    await pump(tester, onSetAside: () async {});

    expect(find.textContaining('3件'), findsOneWidget);
    expect(find.text('削除（2件）'), findsOneWidget);
    expect(find.text('読めない記録（1件）'), findsOneWidget);
  });

  testWidgets('再試行と、脇に置いて続ける操作を呼ぶ', (tester) async {
    var retried = 0;
    var setAside = 0;
    await pump(
      tester,
      onRetry: () => retried++,
      onSetAside: () async => setAside++,
    );

    await tester.tap(find.text('再試行'));
    await tester.tap(find.text('脇に置いて続ける'));
    await tester.pump();

    expect(retried, 1);
    expect(setAside, 1);
  });

  testWidgets('脇に置けなかったら知らせて、もう一度選べるようにする', (tester) async {
    var attempts = 0;
    await pump(
      tester,
      onSetAside: () async {
        attempts++;
        throw StateError('rename failed');
      },
    );

    await tester.tap(find.text('脇に置いて続ける'));
    await tester.pump();

    expect(find.text('脇に置けませんでした。もう一度お試しください。'), findsOneWidget);
    await tester.tap(find.text('脇に置いて続ける'));
    await tester.pump();
    expect(attempts, 2);
  });
}
