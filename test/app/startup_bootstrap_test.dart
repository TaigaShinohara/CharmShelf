import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/app/startup_bootstrap.dart';
import 'package:private_shelf/app/startup_failure_app.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const mainAppKey = Key('main-app');

  Future<StartupDependencies> dependencies() async {
    SharedPreferences.setMockInitialValues({});
    return (
      prefs: await SharedPreferences.getInstance(),
      privateStorageDir: Directory.systemTemp,
    );
  }

  Widget bootstrap(Future<StartupDependencies> Function() load) {
    return StartupBootstrap(
      loadDependencies: load,
      buildMainApp: (_, _) =>
          const SizedBox(key: mainAppKey, width: 1, height: 1),
    );
  }

  bool hasFailedMessage() =>
      find.textContaining('サポートに連絡').evaluate().isNotEmpty ||
      find.textContaining('contact support').evaluate().isNotEmpty;

  testWidgets('再試行が失敗しても失敗画面を作り直さず、失敗の表示を出す', (tester) async {
    var calls = 0;
    final retry = Completer<StartupDependencies>();
    await tester.pumpWidget(
      bootstrap(() {
        calls++;
        if (calls == 1) return Future.error(StateError('first failure'));
        return retry.future;
      }),
    );
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(hasFailedMessage(), isFalse);

    await tester.tap(find.byType(FilledButton));
    await tester.pump();

    // 再試行中も失敗画面のままで、ボタンは進行表示になる。
    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    retry.completeError(StateError('second failure'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsOneWidget);
    expect(hasFailedMessage(), isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(calls, 2);

    // GlobalErrorHandler のクラッシュ記録が張るタイマーを消化する。
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('再試行が成功したら失敗画面を閉じてアプリ本体へ進む', (tester) async {
    var calls = 0;
    final ready = <StartupDependencies>[];
    await tester.pumpWidget(
      StartupBootstrap(
        loadDependencies: () {
          calls++;
          if (calls == 1) return Future.error(StateError('first failure'));
          return dependencies();
        },
        buildMainApp: (_, _) =>
            const SizedBox(key: mainAppKey, width: 1, height: 1),
        onDependenciesReady: ready.add,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(StartupFailureApp), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    await tester.pump();

    expect(find.byType(StartupFailureApp), findsNothing);
    expect(find.byKey(mainAppKey), findsOneWidget);
    expect(ready, hasLength(1));
  });
}
