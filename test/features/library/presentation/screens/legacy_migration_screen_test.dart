import 'package:private_shelf/features/device_files/data/device_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/features/library/data/services/legacy_migration_service.dart';
import 'package:private_shelf/features/library/presentation/providers/legacy_migration_provider.dart';
import 'package:private_shelf/features/library/presentation/screens/legacy_migration_screen.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

class _Migration extends Mock implements LegacyMigrationService {}

void main() {
  late _Migration service;
  late LegacyMigrationRecord record;
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          DeviceStorage.channel,
          (call) async => {'allowed': false, 'sdk': 35},
        );
    service = _Migration();
    when(() => service.finishCleanup()).thenAnswer((_) async {});
    record = LegacyMigrationRecord(
      id: '1',
      tree: Uri.parse(
        'content://com.android.externalstorage.documents/tree/primary%3ADocuments',
      ),
      entries: [
        LegacyEntry(
          path: 'library/photo.jpg',
          directory: false,
          size: 3,
          hash: 'a' * 64,
        ),
      ],
    );
    when(() => service.load()).thenAnswer((_) async => record);
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DeviceStorage.channel, null),
  );
  Future<void> show(
    WidgetTester tester, {
    double scale = 1,
    Locale locale = const Locale('ja'),
    Brightness brightness = Brightness.light,
    VoidCallback? onCompleted,
    VoidCallback? onDeferred,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          legacyMigrationServiceProvider.overrideWith((ref) async => service),
        ],
        child: MaterialApp(
          locale: locale,
          theme: ThemeData(brightness: brightness),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: LegacyMigrationScreen(
            onCompleted: onCompleted ?? () {},
            onDeferred: onDeferred,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final locale in [const Locale('ja'), const Locale('en')]) {
    for (final brightness in Brightness.values) {
      for (final initial in [true, false]) {
        testWidgets('narrow large text $locale $brightness initial=$initial', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(360, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          if (initial) when(() => service.load()).thenAnswer((_) async => null);
          await show(tester, scale: 2, locale: locale, brightness: brightness);
          expect(
            find.text(locale.languageCode == 'ja' ? 'おすすめ' : 'Recommended'),
            initial ? findsNothing : findsOneWidget,
          );
          await tester.ensureVisible(find.byType(FilledButton).last);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('defer leaves the confirmed inventory untouched', (tester) async {
    var deferred = 0;
    await show(tester, onDeferred: () => deferred++);
    await tester.ensureVisible(find.text('あとで決める'));
    await tester.tap(find.text('あとで決める'));
    await tester.pumpAndSettle();
    expect(deferred, 1);
    verifyNever(() => service.execute(restore: false));
    verifyNever(() => service.execute(restore: true));
    expect(record.phase, LegacyPhase.choice);
  });

  testWidgets('unfinished writes cannot be deferred or replaced', (
    tester,
  ) async {
    record.phase = LegacyPhase.restoring;
    await show(tester, onDeferred: () {});
    expect(find.text('あとで決める'), findsNothing);
    expect(find.text('引き継がずに削除する'), findsNothing);
    expect(find.text('確認し直す'), findsNothing);
    expect(find.text('再試行'), findsOneWidget);
  });

  testWidgets('a restore before import can be stopped, keeping originals', (
    tester,
  ) async {
    record.phase = LegacyPhase.restoring;
    when(() => service.abandonRestore()).thenAnswer((_) async {
      record.phase = LegacyPhase.choice;
      return record;
    });
    await show(tester, onDeferred: () {});
    expect(find.text('あとで決める'), findsNothing);
    await tester.ensureVisible(find.text('元を残して中止'));
    await tester.tap(find.text('元を残して中止'));
    await tester.pumpAndSettle();
    verify(() => service.abandonRestore()).called(1);
    verifyNever(() => service.execute(restore: false));
    expect(find.text('元を残して中止'), findsNothing);
    expect(find.text('あとで決める'), findsOneWidget);
    expect(find.text('引き継がずに削除する'), findsOneWidget);
  });

  for (final locale in [const Locale('ja'), const Locale('en')]) {
    testWidgets('narrow large text stop option $locale', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      record.phase = LegacyPhase.restoring;
      await show(tester, scale: 2, locale: locale, onDeferred: () {});
      await tester.ensureVisible(find.byType(OutlinedButton).last);
      expect(tester.takeException(), isNull);
    });
  }

  for (final phase in [LegacyPhase.importing, LegacyPhase.deleting]) {
    testWidgets('$phase cannot be stopped from the screen', (tester) async {
      record.phase = phase;
      await show(tester, onDeferred: () {});
      expect(find.text('元を残して中止'), findsNothing);
      expect(find.text('再試行'), findsOneWidget);
    });
  }

  testWidgets('a finished restore asks before touching the originals', (
    tester,
  ) async {
    record.phase = LegacyPhase.confirmDeletion;
    var continued = 0;
    when(() => service.deleteRestoredOriginals()).thenAnswer((_) async {
      record.phase = LegacyPhase.complete;
      return record;
    });
    await show(tester, onDeferred: () {}, onCompleted: () => continued++);
    expect(find.text('データを引き継ぎました'), findsOneWidget);
    expect(find.text('再試行'), findsNothing);
    expect(find.text('CharmShelfを始める'), findsNothing);
    expect(find.text('あとで決める'), findsNothing);
    await tester.ensureVisible(find.text('元のデータを削除する'));
    await tester.tap(find.text('元のデータを削除する'));
    await tester.pumpAndSettle();
    expect(find.text('以前のデータを削除しますか？'), findsOneWidget);
    await tester.tap(find.byTooltip('キャンセル').last);
    await tester.pumpAndSettle();
    verifyNever(() => service.deleteRestoredOriginals());
    await tester.tap(find.text('元のデータを削除する'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('削除する'));
    await tester.pumpAndSettle();
    verify(() => service.deleteRestoredOriginals()).called(1);
    verifyNever(() => service.keepOriginals());
    await tester.ensureVisible(find.text('CharmShelfを始める'));
    await tester.tap(find.text('CharmShelfを始める'));
    await tester.pumpAndSettle();
    expect(continued, 1);
  });

  testWidgets('the originals can be kept without any deletion', (tester) async {
    record.phase = LegacyPhase.confirmDeletion;
    when(() => service.keepOriginals()).thenAnswer((_) async {
      record.phase = LegacyPhase.complete;
      return record;
    });
    await show(tester);
    await tester.ensureVisible(find.text('元のデータを残す'));
    await tester.tap(find.text('元のデータを残す'));
    await tester.pumpAndSettle();
    verify(() => service.keepOriginals()).called(1);
    verifyNever(() => service.deleteRestoredOriginals());
    expect(find.text('CharmShelfを始める'), findsOneWidget);
  });

  for (final locale in [const Locale('ja'), const Locale('en')]) {
    testWidgets('narrow large text originals choice $locale', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      record.phase = LegacyPhase.confirmDeletion;
      await show(tester, scale: 2, locale: locale);
      await tester.ensureVisible(find.byType(OutlinedButton).last);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('unreadable record exposes retry without folder or skip', (
    tester,
  ) async {
    when(() => service.load()).thenThrow(const FormatException('broken'));
    await show(tester, onDeferred: () {});
    expect(find.text('あとで'), findsNothing);
    expect(find.text('フォルダを選ぶ'), findsNothing);
    expect(find.text('再試行'), findsOneWidget);
  });

  testWidgets('declining requires a warning; cancel does not delete', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('引き継がずに削除する'));
    await tester.pumpAndSettle();
    expect(find.text('以前のデータを削除しますか？'), findsOneWidget);
    expect(find.textContaining('元に戻せません'), findsOneWidget);
    await tester.tap(find.byTooltip('キャンセル').last);
    await tester.pumpAndSettle();
    verifyNever(() => service.execute(restore: false));
    expect(find.widgetWithText(FilledButton, '引き継ぐ'), findsOneWidget);
  });
  testWidgets(
    'only the final confirmation starts discard; completion permits continuation',
    (tester) async {
      var continued = 0;
      when(() => service.execute(restore: false)).thenAnswer((_) async {
        record.phase = LegacyPhase.complete;
        return record;
      });
      await show(tester, onCompleted: () => continued++);
      await tester.tap(find.text('引き継がずに削除する'));
      await tester.pumpAndSettle();
      expect(continued, 0);
      await tester.tap(find.text('削除する'));
      await tester.pumpAndSettle();
      verify(() => service.execute(restore: false)).called(1);
      await tester.tap(find.text('CharmShelfを始める'));
      await tester.pumpAndSettle();
      expect(continued, 1);
    },
  );
  testWidgets(
    'deletion failure exposes resume, never skip or a second restore',
    (tester) async {
      record.phase = LegacyPhase.deleting;
      when(
        () => service.execute(restore: false),
      ).thenThrow(StateError('failed'));
      await show(tester);
      expect(find.text('引き継ぐ'), findsNothing);
      expect(find.text('CharmShelfを始める'), findsNothing);
      await tester.tap(find.text('再試行'));
      await tester.pumpAndSettle();
      expect(find.textContaining('処理を完了できませんでした'), findsOneWidget);
      expect(find.text('CharmShelfを始める'), findsNothing);
    },
  );
  testWidgets('large text on a narrow screen remains scrollable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, scale: 2);
    await tester.ensureVisible(find.text('引き継がずに削除する'));
    await tester.tap(find.text('引き継がずに削除する'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('削除する'), findsOneWidget);
  });
  testWidgets(
    'folder picker receives a tree URI and cancellation makes no decision',
    (tester) async {
      when(() => service.load()).thenAnswer((_) async => null);
      const channel = MethodChannel(
        'io.alexrintt.plugins/sharedstorage/documentfile',
      );
      MethodCall? captured;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            captured = call;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await show(tester);
      await tester.tap(find.text('フォルダを選ぶ'));
      await tester.pumpAndSettle();
      expect(captured!.method, 'openDocumentTree');
      // 復元後に元ファイルを削除するため、書き込み権限が要る。
      expect((captured!.arguments as Map)['grantWritePermission'], isTrue);
      expect(
        (captured!.arguments as Map)['initialUri'],
        'content://com.android.externalstorage.documents/tree/primary%3ADocuments',
      );
      verifyNever(() => service.execute(restore: false));
      expect(find.text('CharmShelfを始める'), findsNothing);
    },
  );
}
