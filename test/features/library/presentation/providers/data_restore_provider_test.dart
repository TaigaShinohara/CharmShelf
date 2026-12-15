import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/services/data_restore_service.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/restorable_data_summary.dart';
import 'package:private_shelf/features/library/presentation/providers/data_restore_provider.dart';

class _MockExternalStorage extends Mock implements ExternalStorageService {}

class _MockRestoreService extends Mock implements DataRestoreService {}

typedef _RestoreResult =
    Result<
      ({int restoredTagsAndCols, int addedFiles, int updatedFiles}),
      AppError
    >;

void main() {
  test('Androidの自動検出は空として完了し公開フォルダ選択を要求しない', () async {
    final container = ProviderContainer(
      overrides: [dataRestoreIsAndroidProvider.overrideWithValue(true)],
    );
    addTearDown(container.dispose);

    final result = await container
        .read(dataRestoreNotifierProvider.notifier)
        .detect();

    expect(result.isSuccess, isTrue);
    expect(result.dataOrNull, RestorableDataSummary.empty);
    expect(
      container.read(dataRestoreNotifierProvider).status,
      DataRestoreStatus.idle,
    );
  });

  test('手動復元を選ぶとフォルダ選択待ちになる', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container
        .read(dataRestoreNotifierProvider.notifier)
        .prepareManualFolderRestore();

    expect(
      container.read(dataRestoreNotifierProvider).status,
      DataRestoreStatus.permissionRequired,
    );
  });

  group('Androidの復元元フォルダ', () {
    final folder = Uri.parse(
      'content://com.android.externalstorage.documents/tree/primary%3ABackup',
    );
    late _MockExternalStorage storage;
    late _MockRestoreService restoreService;
    late ProviderContainer container;

    setUpAll(() => registerFallbackValue(Uri()));

    setUp(() {
      storage = _MockExternalStorage();
      restoreService = _MockRestoreService();
      when(() => storage.pickFolder(readOnly: true))
          .thenAnswer((_) async => folder);
      when(() => storage.releasePersistedAccess(any()))
          .thenAnswer((_) async {});
      container = ProviderContainer(
        overrides: [
          dataRestoreIsAndroidProvider.overrideWithValue(true),
          externalStorageServiceProvider.overrideWith((ref) async => storage),
          dataRestoreServiceProvider.overrideWith(
            (ref) async => restoreService,
          ),
        ],
      );
      addTearDown(container.dispose);
    });

    void stubRestore(Future<_RestoreResult> Function() body) {
      when(
        () => restoreService.restore(
          sourceUri: any(named: 'sourceUri'),
          onProgress: any(named: 'onProgress'),
        ),
      ).thenAnswer((_) => body());
    }

    test('読み取り専用で選び、復元が成功したら権限を解放する', () async {
      stubRestore(
        () async => Result.success((
          restoredTagsAndCols: 1,
          addedFiles: 2,
          updatedFiles: 0,
        )),
      );

      final result = await container
          .read(dataRestoreNotifierProvider.notifier)
          .executeRestore();

      expect(result.isSuccess, isTrue);
      verify(() => storage.pickFolder(readOnly: true)).called(1);
      verify(() => storage.releasePersistedAccess(folder)).called(1);
      expect(
        container.read(dataRestoreNotifierProvider).status,
        DataRestoreStatus.success,
      );
    });

    test('復元が失敗しても権限を解放し、失敗を返す', () async {
      stubRestore(() async => Result.failure(AppError.database('復元に失敗しました')));

      final result = await container
          .read(dataRestoreNotifierProvider.notifier)
          .executeRestore();

      expect(result.isFailure, isTrue);
      verify(() => storage.releasePersistedAccess(folder)).called(1);
      expect(
        container.read(dataRestoreNotifierProvider).status,
        DataRestoreStatus.error,
      );
    });

    test('復元が例外で終わっても権限を解放し、失敗を返す', () async {
      stubRestore(() async => throw StateError('boom'));

      final result = await container
          .read(dataRestoreNotifierProvider.notifier)
          .executeRestore();

      expect(result.isFailure, isTrue);
      verify(() => storage.releasePersistedAccess(folder)).called(1);
      expect(
        container.read(dataRestoreNotifierProvider).status,
        DataRestoreStatus.error,
      );
    });

    test('選択を取り消したときは解放する権限がなく、再選択を待つ', () async {
      when(() => storage.pickFolder(readOnly: true))
          .thenAnswer((_) async => null);

      final result = await container
          .read(dataRestoreNotifierProvider.notifier)
          .executeRestore();

      expect(result.isFailure, isTrue);
      verifyNever(() => storage.releasePersistedAccess(any()));
      verifyNever(
        () => restoreService.restore(
          sourceUri: any(named: 'sourceUri'),
          onProgress: any(named: 'onProgress'),
        ),
      );
      expect(
        container.read(dataRestoreNotifierProvider).status,
        DataRestoreStatus.permissionRequired,
      );
    });

    test('解放に失敗しても復元の結果は変えない', () async {
      when(() => storage.releasePersistedAccess(any()))
          .thenThrow(StateError('release failed'));
      stubRestore(
        () async => Result.success((
          restoredTagsAndCols: 0,
          addedFiles: 1,
          updatedFiles: 0,
        )),
      );

      final result = await container
          .read(dataRestoreNotifierProvider.notifier)
          .executeRestore();

      expect(result.isSuccess, isTrue);
      expect(
        container.read(dataRestoreNotifierProvider).status,
        DataRestoreStatus.success,
      );
    });

    test('失敗したあとの再試行はフォルダを選び直し、二度目も解放する', () async {
      var calls = 0;
      stubRestore(() async {
        calls++;
        return calls == 1
            ? Result.failure(AppError.database('復元に失敗しました'))
            : Result.success((
                restoredTagsAndCols: 0,
                addedFiles: 1,
                updatedFiles: 0,
              ));
      });
      final notifier = container.read(dataRestoreNotifierProvider.notifier);

      expect((await notifier.executeRestore()).isFailure, isTrue);
      expect((await notifier.executeRestore()).isSuccess, isTrue);

      verify(() => storage.pickFolder(readOnly: true)).called(2);
      verify(() => storage.releasePersistedAccess(folder)).called(2);
    });
  });
}
