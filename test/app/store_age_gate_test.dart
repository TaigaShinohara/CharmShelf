import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/app/store_age_gate.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

void main() {
  Future<void> showGate(
    WidgetTester tester,
    Future<StoreAgeStatus> Function() check,
  ) {
    return tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: StoreAgeGate(
          check: check,
          child: const Center(child: Text('Private library')),
        ),
      ),
    );
  }

  testWidgets('keeps library hidden until the check finishes', (tester) async {
    final check = Completer<StoreAgeStatus>();
    await showGate(tester, () => check.future);
    expect(find.text('Private library'), findsNothing);
    expect(find.text('Checking your store account…'), findsOneWidget);

    check.complete(StoreAgeStatus.allowed);
    await tester.pumpAndSettle();
    expect(find.text('Private library'), findsOneWidget);
  });

  for (final status in [
    StoreAgeStatus.verificationRequired,
    StoreAgeStatus.approvalRequired,
    StoreAgeStatus.approvalDenied,
    StoreAgeStatus.checkFailed,
  ]) {
    testWidgets('$status blocks the library and can be retried', (
      tester,
    ) async {
      var result = status;
      await showGate(tester, () async => result);
      await tester.pumpAndSettle();
      expect(find.text('Private library'), findsNothing);

      result = StoreAgeStatus.allowed;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Private library'), findsOneWidget);
    });
  }

  testWidgets('an approved session rechecks after backgrounding', (
    tester,
  ) async {
    var status = StoreAgeStatus.allowed;
    await showGate(tester, () async => status);
    await tester.pumpAndSettle();

    status = StoreAgeStatus.approvalDenied;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Private library'), findsNothing);
    expect(find.textContaining('did not approve'), findsOneWidget);
  });

  testWidgets('an inapplicable session stays usable on a transient error', (
    tester,
  ) async {
    var status = StoreAgeStatus.notApplicable;
    await showGate(tester, () async => status);
    await tester.pumpAndSettle();
    expect(find.text('Private library'), findsOneWidget);

    status = StoreAgeStatus.checkFailed;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Private library'), findsOneWidget);
  });
}
