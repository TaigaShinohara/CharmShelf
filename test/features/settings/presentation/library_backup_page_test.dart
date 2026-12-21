import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../../../helpers/picker_test_file.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/router/app_router.dart';
import 'package:private_shelf/features/library/data/services/library_backup_picker_copies.dart';
import 'package:private_shelf/features/library/data/services/library_backup_service.dart';
import 'package:private_shelf/features/library/domain/models/library_backup.dart';
import 'package:private_shelf/features/library/presentation/providers/secret_mode_provider.dart';
import 'package:private_shelf/features/security/domain/repositories/security_repository.dart';
import 'package:private_shelf/features/security/presentation/providers/security_repository_provider.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/library_backup_page.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

class _Service extends Mock implements LibraryBackupService {}

class _Picker extends Mock
    with MockPlatformInterfaceMixin
    implements FilePickerPlatform {}

class _Security extends Mock implements SecurityRepository {}

class _SecretModeOn extends SecretMode {
  @override
  bool build() => true;
}

class _Settings extends PrivacySettingsNotifier {
  _Settings(this._load);
  final Future<PrivacySettings> Function() _load;

  @override
  Future<PrivacySettings> build() => _load();
}

class _Copies implements LibraryBackupPickerCopies {
  final removed = <String>[];
  Object? failure;

  @override
  Future<void> remove(File file) async {
    if (failure case final error?) throw error;
    removed.add(file.path);
  }

  @override
  Future<void> removeAll() async {}
}

void main() {
  late _Service service;
  late _Picker picker;
  late _Security security;
  late PreparedLibraryBackup prepared;
  late _Copies copies;
  final chosen = File('/tmp/chosen.tagshelf');

  PreparedLibraryBackup preview({Future<void> Function()? dispose}) =>
      PreparedLibraryBackup(
        directory: Directory('/tmp/private-preview'),
        document: {
          'items': [],
          'collections': [],
          'tags': [
            {'name': 'Travel'},
          ],
        },
        createdAt: DateTime(2026, 10, 2),
        fileCount: 2,
        totalBytes: 2048,
        disposeStaging: dispose ?? () async {},
      );

  setUpAll(() {
    registerFallbackValue(File('/tmp/fallback.tagshelf'));
    registerFallbackValue(preview());
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _Service();
    picker = _Picker();
    security = _Security();
    prepared = preview();
    copies = _Copies();
    FilePickerPlatform.instance = picker;
    when(
      () => picker.pickFile(
        type: FileType.custom,
        allowedExtensions: any(named: 'allowedExtensions'),
      ),
    ).thenAnswer(
      (_) async => PickerTestFile(
        name: 'chosen.tagshelf',
        uri: Uri.file(chosen.path),
        knownLength: 2048,
      ),
    );
    when(() => picker.getDirectoryPath(dialogTitle: any(named: 'dialogTitle')))
        .thenAnswer((_) async => null);
    when(
      () => service.prepareRestore(
        any(),
        cancellation: any(named: 'cancellation'),
        onProgress: any(named: 'onProgress'),
      ),
    ).thenAnswer((_) async => prepared);
    when(() => service.disposeExport(any())).thenAnswer((_) async {});
    when(
      () => service.restore(
        any(),
        cancellation: any(named: 'cancellation'),
        folderName: any(named: 'folderName'),
      ),
    ).thenAnswer(
      (_) async => const LibraryRestoreResult(addedItems: 2, skippedItems: 1),
    );
  });

  // 認証画面は、成功と取り消しだけを選べる代役に差し替える。
  GoRouter router() => GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const LibraryBackupPage()),
      GoRoute(
        path: '/passcode',
        builder: (context, state) {
          final args = state.extra! as PasscodeRouteArgs;
          return Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: args.onSuccess,
                  child: const Text('Unlock'),
                ),
                TextButton(
                  onPressed: () => context.pop(),
                  child: const Text('Give up'),
                ),
              ],
            ),
          );
        },
      ),
    ],
  );

  Future<void> pump(
    WidgetTester tester, {
    Future<PrivacySettings> Function()? settings,
    bool secretMode = false,
    Locale locale = const Locale('en'),
  }) async {
    final goRouter = router();
    addTearDown(goRouter.dispose);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          libraryBackupServiceProvider.overrideWith((ref) async => service),
          securityRepositoryProvider.overrideWithValue(security),
          privacySettingsNotifierProvider.overrideWith(
            () => _Settings(settings ?? () async => const PrivacySettings()),
          ),
          libraryBackupPickerCopiesProvider.overrideWith((ref) async => copies),
          if (secretMode) secretModeProvider.overrideWith(_SecretModeOn.new),
        ],
        child: MaterialApp.router(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: goRouter,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  /// 平文で書き出すことを承諾する。処理中の表示は止まらないので、
  /// ここでは画面の落ち着きを待たない。
  Future<void> acceptPlaintext(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save without encryption'));
    await tester.pump();
  }

  for (final unsupportedUri in [false, true]) {
    testWidgets(
      'single backup picker safely handles ${unsupportedUri ? 'non-local URI' : 'cancellation'}',
      (tester) async {
        when(
          () => picker.pickFile(
            type: FileType.custom,
            allowedExtensions: any(named: 'allowedExtensions'),
          ),
        ).thenAnswer(
          (_) async => unsupportedUri
              ? PickerTestFile(
                  name: 'synthetic.tagshelf',
                  uri: Uri.parse('content://synthetic/42'),
                )
              : null,
        );
        await pump(tester);
        await tap(tester, 'Restore from backup');
        expect(find.text('Review restore'), findsNothing);
        verifyNever(
          () => service.prepareRestore(
            any(),
            cancellation: any(named: 'cancellation'),
            onProgress: any(named: 'onProgress'),
          ),
        );
        verifyNever(
          () => service.restore(
            any(),
            cancellation: any(named: 'cancellation'),
            folderName: any(named: 'folderName'),
          ),
        );
      },
    );
  }

  testWidgets(
    'rapid export taps start only one operation and cancelled destination disposes private archive',
    (tester) async {
      final operation = Completer<File>();
      when(
        () => service.createBackup(
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
          onMissingRecords: any(named: 'onMissingRecords'),
        ),
      ).thenAnswer((_) => operation.future);
      await pump(tester);
      expect(find.textContaining('not encrypted'), findsOneWidget);
      await tester.ensureVisible(find.text('Save backup'));
      await tester.tap(find.text('Save backup'));
      await tester.tap(find.text('Save backup'));
      await acceptPlaintext(tester);
      verify(
        () => service.createBackup(
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
          onMissingRecords: any(named: 'onMissingRecords'),
        ),
      ).called(1);
      operation.complete(chosen);
      await tester.pumpAndSettle();
      verify(() => service.disposeExport(chosen)).called(1);
      expect(find.text('Backup saved'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  group('記録と実体の食い違い', () {
    void stubBackup(Future<File> Function(void Function(int)) answer) =>
        when(
          () => service.createBackup(
            cancellation: any(named: 'cancellation'),
            onProgress: any(named: 'onProgress'),
            onMissingRecords: any(named: 'onMissingRecords'),
          ),
        ).thenAnswer(
          (invocation) => answer(
            invocation.namedArguments[#onMissingRecords] as void Function(int),
          ),
        );

    testWidgets('見つからない項目を記録だけ含めたら、件数を添えて知らせる', (tester) async {
      final dirs = (await tester.runAsync(
        () => Future.wait([
          Directory.systemTemp.createTemp('backup_private_'),
          Directory.systemTemp.createTemp('backup_destination_'),
        ]),
      ))!;
      addTearDown(
        () => tester.runAsync(
          () => Future.wait(dirs.map((d) => d.delete(recursive: true))),
        ),
      );
      final archive = File(p.join(dirs[0].path, 'private.tagshelf'));
      await tester.runAsync(() => archive.writeAsString('backup'));
      when(
        () => picker.getDirectoryPath(dialogTitle: any(named: 'dialogTitle')),
      ).thenAnswer((_) async => dirs[1].path);
      stubBackup((onMissing) async {
        onMissing(2);
        return archive;
      });
      const message =
          'Backup saved. 2 items that could not be found are included as '
          'records only.';
      await pump(tester);

      await tester.ensureVisible(find.text('Save backup'));
      await tester.tap(find.text('Save backup'));
      await acceptPlaintext(tester);
      for (var i = 0; i < 50 && find.text(message).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      expect(find.text(message), findsOneWidget);
      expect(find.text('Backup saved'), findsNothing);
    });

    testWidgets('記録どうしの矛盾は、保存先や空き容量のせいにしない', (tester) async {
      stubBackup(
        (_) async =>
            throw const LibraryBackupInconsistent('Invalid file parent'),
      );
      await pump(tester);

      await tap(tester, 'Save backup');
      await tap(tester, 'Save without encryption');

      expect(
        find.text(
          'Could not create a backup because the library records do not '
          'agree with each other. Nothing was written, and your library was '
          'not changed.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Check free space'), findsNothing);
      verifyNever(
        () => picker.getDirectoryPath(dialogTitle: any(named: 'dialogTitle')),
      );
    });
  });

  group('書き出す前の確認', () {
    const refused = 'Your identity was not confirmed, so no backup was saved.';

    setUp(() {
      when(
        () => service.createBackup(
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
          onMissingRecords: any(named: 'onMissingRecords'),
        ),
      ).thenAnswer((_) async => chosen);
      when(() => security.hasPasscode())
          .thenAnswer((_) async => Result.success(true));
    });

    void verifyNothingExported() {
      verifyNever(
        () => service.createBackup(
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
          onMissingRecords: any(named: 'onMissingRecords'),
        ),
      );
      verifyNever(
        () => picker.getDirectoryPath(dialogTitle: any(named: 'dialogTitle')),
      );
    }

    void verifyExportedOnce() => verify(
      () => service.createBackup(
        cancellation: any(named: 'cancellation'),
        onProgress: any(named: 'onProgress'),
        onMissingRecords: any(named: 'onMissingRecords'),
      ),
    ).called(1);

    Future<PrivacySettings> locked() async =>
        const PrivacySettings(isAppLockEnabled: true);

    testWidgets('アプリロックが有効なら、認証するまで書き出さない', (tester) async {
      await pump(tester, settings: locked);

      await tap(tester, 'Save backup');
      expect(find.text('Unlock'), findsOneWidget);
      verifyNothingExported();

      await tap(tester, 'Unlock');
      verifyExportedOnce();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('認証をやめたら何も書き出さず、もう一度試せる', (tester) async {
      await pump(tester, settings: locked);

      await tap(tester, 'Save backup');
      await tap(tester, 'Give up');

      verifyNothingExported();
      expect(find.text(refused), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      await tap(tester, 'Save backup');
      await tap(tester, 'Unlock');
      verifyExportedOnce();
      expect(find.text(refused), findsNothing);
    });

    testWidgets('パスコードの有無を読めなければ書き出さず、知らせる', (tester) async {
      when(
        () => security.hasPasscode(),
      ).thenAnswer((_) async => Result.failure(AppError.auth('read failed')));
      await pump(tester, settings: locked);

      await tap(tester, 'Save backup');

      verifyNothingExported();
      expect(find.text(refused), findsOneWidget);
    });

    testWidgets('プライバシー設定を読めなければ書き出さず、知らせる', (tester) async {
      await pump(tester, settings: () async => throw StateError('broken'));

      await tap(tester, 'Save backup');

      verifyNothingExported();
      expect(find.text(refused), findsOneWidget);
    });

    testWidgets('アプリロックが無効なら、平文で非表示の項目も含むと示して承諾を求める', (tester) async {
      await pump(tester);

      await tap(tester, 'Save backup');
      expect(find.text('This backup is not encrypted'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('hidden, archived'),
        ),
        findsOneWidget,
      );
      verifyNothingExported();

      await tester.tap(find.byTooltip('Cancel').last);
      await tester.pumpAndSettle();
      verifyNothingExported();

      await tap(tester, 'Save backup');
      await tap(tester, 'Save without encryption');
      verifyExportedOnce();
    });
  });

  for (final locale in const [Locale('ja'), Locale('en')]) {
    testWidgets('$locale 320dp・文字200%でも注意と復元の取消に届く', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, locale: locale);
      final l10n = AppLocalizations.of(
        tester.element(find.byType(LibraryBackupPage)),
      )!;
      final scrollable = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> reveal(String text, double delta) async {
        await tester.scrollUntilVisible(
          find.text(text),
          delta,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text(text).hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      await reveal(l10n.libraryBackupNoticeTitle, 300);
      await reveal(l10n.libraryBackupChoose, -300);
      await tap(tester, l10n.libraryBackupChoose);
      await reveal(l10n.libraryBackupCancelPreview, 300);
      await tap(tester, l10n.libraryBackupCancelPreview);
      expect(find.text(l10n.libraryBackupRestorePreview), findsNothing);
      verifyNever(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'restore preview never imports until confirmed; cancellation returns safely',
    (tester) async {
      await pump(tester);
      await tap(tester, 'Restore from backup');
      expect(find.text('Review restore'), findsOneWidget);
      expect(find.textContaining('2 files'), findsOneWidget);
      verifyNever(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      );
      await tap(tester, 'Return without adding');
      expect(find.text('Review restore'), findsNothing);
      verifyNever(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      );
    },
  );

  testWidgets(
    'commit failure keeps the chosen file for retry and requires confirmation again',
    (tester) async {
      when(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      ).thenAnswer((_) async {
        throw const FileSystemException('disk full');
      });
      await pump(tester);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');
      expect(find.text('Retry'), findsOneWidget);
      await tap(tester, 'Retry');
      expect(find.text('Review restore'), findsOneWidget);
      verify(
        () => picker.pickFile(
          type: FileType.custom,
          allowedExtensions: any(named: 'allowedExtensions'),
        ),
      ).called(1);
      final validations = verify(
        () => service.prepareRestore(
          captureAny(),
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
        ),
      );
      validations.called(2);
      expect(
        validations.captured.cast<File>().map((file) => file.path).toList(),
        [chosen.path, chosen.path],
      );
      verify(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      ).called(1);
      expect(tester.takeException(), isNull);
    },
  );

  group('復元の競合', () {
    void stubConflict(List<LibraryRestoreConflictEntry> entries) => when(
      () => service.restore(
        any(),
        cancellation: any(named: 'cancellation'),
        folderName: any(named: 'folderName'),
      ),
    ).thenAnswer((_) async => throw LibraryRestoreConflict(entries));

    Future<void> confirmRestore(
      WidgetTester tester, {
      bool secretMode = false,
    }) async {
      await pump(tester, secretMode: secretMode);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');
    }

    const entries = [
      LibraryRestoreConflictEntry(name: 'Morning lake'),
      LibraryRestoreConflictEntry(name: 'Old receipt', isTrashed: true),
      LibraryRestoreConflictEntry(name: 'Secret diary', isHidden: true),
    ];

    testWidgets('重なった項目と次の手順を示し、非表示の名前は出さない', (tester) async {
      stubConflict(entries);
      await confirmRestore(tester);

      expect(find.textContaining('• Morning lake'), findsOneWidget);
      expect(find.textContaining('• Old receipt (in Trash)'), findsOneWidget);
      expect(find.textContaining('• Hidden items: 1'), findsOneWidget);
      expect(find.textContaining('Delete permanently'), findsOneWidget);
      expect(find.textContaining('Secret diary'), findsNothing);
      expect(find.textContaining('Check free space'), findsNothing);
      // 長い理由の下にあるので、スクロールしてから確かめる。
      await tester.scrollUntilVisible(
        find.text('Retry'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('非表示を表示している間は、名前も示す', (tester) async {
      stubConflict(entries);
      await confirmRestore(tester, secretMode: true);

      expect(find.textContaining('• Secret diary'), findsOneWidget);
      expect(find.textContaining('Hidden items'), findsNothing);
    });

    testWidgets('多いときは、残りを件数で示す', (tester) async {
      stubConflict([
        for (var i = 1; i <= 7; i++)
          LibraryRestoreConflictEntry(name: 'File $i'),
      ]);
      await confirmRestore(tester);

      expect(find.textContaining('• File 5'), findsOneWidget);
      expect(find.textContaining('File 6'), findsNothing);
      expect(find.textContaining('• 2 more'), findsOneWidget);
    });
  });

  testWidgets(
    'committed cleanup warning preserves success and usable actions',
    (tester) async {
      var disposals = 0;
      prepared = preview(
        dispose: () async {
          disposals++;
          throw const FileSystemException('cleanup unavailable');
        },
      );
      when(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      ).thenAnswer(
        (_) async => const LibraryRestoreResult(
          addedItems: 2,
          skippedItems: 1,
          cleanupIncomplete: true,
        ),
      );
      await pump(tester);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');
      expect(
        find.text('Restored. Added 2 items; kept 1 existing item.'),
        findsOneWidget,
      );
      expect(find.textContaining('Restoration is complete.'), findsOneWidget);
      expect(find.textContaining('Could not complete'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      expect(disposals, 0); // committed service already attempted cleanup
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Save backup'),
                matching: find.byWidgetPredicate(
                  (widget) => widget is FilledButton,
                ),
              ),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'capacity failure during preview is retryable without calling it a damaged backup',
    (tester) async {
      var attempts = 0;
      when(
        () => service.prepareRestore(
          any(),
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
        ),
      ).thenAnswer((_) async {
        if (attempts++ == 0) throw const FileSystemException('no space');
        return prepared;
      });
      await pump(tester);
      await tap(tester, 'Restore from backup');
      expect(find.textContaining('Could not verify'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      await tap(tester, 'Retry');
      expect(find.text('Review restore'), findsOneWidget);
      verify(
        () => picker.pickFile(
          type: FileType.custom,
          allowedExtensions: any(named: 'allowedExtensions'),
        ),
      ).called(1);
      verifyNever(
        () => service.restore(
          any(),
          cancellation: any(named: 'cancellation'),
          folderName: any(named: 'folderName'),
        ),
      );
    },
  );

  group('読み込めないバックアップの案内', () {
    for (final (name, error, locale, message)
        in <(String, Object, String, String)>[
          (
            '新しい版は、アプリの更新を案内する（ja）',
            const LibraryBackupNewerVersion(),
            'ja',
            'このバックアップは、新しいバージョンのCharmShelfで作られています。'
                'CharmShelfを最新版に更新してから、もう一度選んでください。'
                'ライブラリのデータは変更していません。',
          ),
          (
            '新しい版は、アプリの更新を案内する（en）',
            const LibraryBackupNewerVersion(),
            'en',
            'This backup was made with a newer version of CharmShelf. Update '
                'CharmShelf to the latest version, then choose it again. Your '
                'library has not changed.',
          ),
          (
            '壊れたファイルの文は変えない（ja）',
            const FormatException('damaged'),
            'ja',
            'バックアップを確認できませんでした。CharmShelfで作成した完全なバックアップを'
                '選び直してください。ライブラリのデータは変更していません。',
          ),
          (
            '壊れたファイルの文は変えない（en）',
            const FormatException('damaged'),
            'en',
            'Could not verify the backup. Choose a complete backup created by '
                'CharmShelf. Your library has not changed.',
          ),
        ]) {
      testWidgets(name, (tester) async {
        when(
          () => service.prepareRestore(
            any(),
            cancellation: any(named: 'cancellation'),
            onProgress: any(named: 'onProgress'),
          ),
        ).thenAnswer((_) async => throw error);
        await pump(tester, locale: Locale(locale));

        await tester.ensureVisible(find.byIcon(Icons.restore_outlined));
        await tester.tap(find.byIcon(Icons.restore_outlined));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        // 同じファイルを読み直しても結果は変わらないので、選び直しだけを出す。
        expect(
          find.ancestor(
            of: find.byIcon(Icons.folder_open_outlined),
            matching: find.byWidgetPredicate((w) => w is TextButton),
          ),
          findsOneWidget,
        );
        expect(copies.removed, [chosen.path]);
        verifyNever(
          () => service.restore(
            any(),
            cancellation: any(named: 'cancellation'),
            folderName: any(named: 'folderName'),
          ),
        );
      });
    }
  });

  testWidgets('preview cleanup failure stays usable and can be retried', (
    tester,
  ) async {
    var attempts = 0;
    prepared = preview(
      dispose: () async {
        if (attempts++ == 0) {
          throw const FileSystemException('temporary cleanup failure');
        }
      },
    );
    await pump(tester);
    await tap(tester, 'Restore from backup');
    await tap(tester, 'Return without adding');
    expect(find.text('Review restore'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tap(tester, 'Return without adding');
    expect(find.text('Review restore'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('端末の選択画面が作った複製', () {
    void failRestore() => when(
      () => service.restore(
        any(),
        cancellation: any(named: 'cancellation'),
        folderName: any(named: 'folderName'),
      ),
    ).thenAnswer((_) async => throw const FileSystemException('disk full'));

    void answerPreview(Future<PreparedLibraryBackup> Function() answer) => when(
      () => service.prepareRestore(
        any(),
        cancellation: any(named: 'cancellation'),
        onProgress: any(named: 'onProgress'),
      ),
    ).thenAnswer((_) => answer());

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }

    testWidgets('確認を待つ間は残し、復元できたら消す', (tester) async {
      await pump(tester);
      await tap(tester, 'Restore from backup');
      expect(copies.removed, isEmpty);

      await tap(tester, 'Add this backup to my library');

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('追加せずに戻ったら消す', (tester) async {
      await pump(tester);
      await tap(tester, 'Restore from backup');

      await tap(tester, 'Return without adding');

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('復元に失敗したら再試行のために残し、画面を閉じると消す', (tester) async {
      failRestore();
      await pump(tester);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');
      await tap(tester, 'Retry');
      expect(find.text('Review restore'), findsOneWidget);
      expect(copies.removed, isEmpty);

      await leave(tester);

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('再試行を出している間に保存を始めたら消す', (tester) async {
      failRestore();
      when(
        () => service.createBackup(
          cancellation: any(named: 'cancellation'),
          onProgress: any(named: 'onProgress'),
          onMissingRecords: any(named: 'onMissingRecords'),
        ),
      ).thenAnswer((_) async => throw const LibraryBackupCancelled());
      await pump(tester);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');
      expect(copies.removed, isEmpty);

      await tap(tester, 'Save backup');
      await acceptPlaintext(tester);

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('保存の承諾をやめたら、再試行と複製を残す', (tester) async {
      failRestore();
      await pump(tester);
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');

      await tap(tester, 'Save backup');
      await tester.tap(find.byTooltip('Cancel').last);
      await tester.pumpAndSettle();

      expect(find.text('Retry'), findsOneWidget);
      expect(copies.removed, isEmpty);
    });

    testWidgets('本人確認をやめたら、再試行は出さず複製を消す', (tester) async {
      failRestore();
      when(() => security.hasPasscode())
          .thenAnswer((_) async => Result.success(true));
      await pump(
        tester,
        settings: () async => const PrivacySettings(isAppLockEnabled: true),
      );
      await tap(tester, 'Restore from backup');
      await tap(tester, 'Add this backup to my library');

      await tap(tester, 'Save backup');
      await tap(tester, 'Give up');

      expect(find.text('Retry'), findsNothing);
      expect(copies.removed, [chosen.path]);
    });

    testWidgets('壊れたファイルは再試行しないので、すぐ消す', (tester) async {
      answerPreview(() async => throw const FormatException('damaged'));
      await pump(tester);

      await tap(tester, 'Restore from backup');

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('確認を中止したら消す', (tester) async {
      answerPreview(() async => throw const LibraryBackupCancelled());
      await pump(tester);

      await tap(tester, 'Restore from backup');

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('選び直したら、前の複製を消す', (tester) async {
      answerPreview(() async => throw const FileSystemException('no space'));
      await pump(tester);
      await tap(tester, 'Restore from backup');
      expect(copies.removed, isEmpty);

      await tap(tester, 'Restore from backup');

      expect(copies.removed, [chosen.path]);
    });

    testWidgets('読み込み中に画面が消えても、読み終えるまで残す', (tester) async {
      final reading = Completer<PreparedLibraryBackup>();
      answerPreview(() => reading.future);
      await pump(tester);
      await tester.ensureVisible(find.text('Restore from backup'));
      await tester.tap(find.text('Restore from backup'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(copies.removed, isEmpty);

      reading.complete(prepared);
      await tester.pumpAndSettle();

      expect(copies.removed, [chosen.path]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('復元後に消せなければ、一時ファイルが残ったと知らせる', (tester) async {
      copies.failure = const FileSystemException('busy');
      await pump(tester);
      await tap(tester, 'Restore from backup');

      await tap(tester, 'Add this backup to my library');

      expect(find.textContaining('Restoration is complete.'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
