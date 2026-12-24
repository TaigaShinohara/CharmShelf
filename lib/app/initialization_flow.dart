import '../core/services/storage_operation_gate.dart';

import 'package:isar/isar.dart';

import '../core/providers/isar_provider.dart';
import '../features/library/domain/models/reference_migration.dart';

import 'dart:async';

import '../features/library/presentation/providers/legacy_migration_provider.dart';
import '../features/library/presentation/providers/reference_migration_provider.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';
import 'package:private_shelf/features/library/presentation/providers/template_collection_provider.dart';

import '../core/config/feature_flags.dart';
import '../core/logger/app_logger.dart';
import '../core/logger/log_tag.dart';
import '../core/database/database_snapshot_service.dart';
import '../core/database/migration_helper.dart';
import '../core/preferences/app_preferences.dart';
import '../core/providers/shared_preferences_provider.dart';
import '../core/services/file_service.dart';
import '../core/services/operation_journal_service.dart';
import '../features/library/data/repositories/media_repository_provider.dart';
import '../features/library/data/services/operation_recovery_service.dart';
import '../features/library/data/services/external_storage_service.dart';
import '../features/library/data/services/library_backup_picker_copies.dart';
import '../features/library/data/services/library_backup_service.dart';
import '../features/library/data/services/library_database_integrity_service_provider.dart';
import '../features/settings/data/services/storage_clear_service.dart';
import '../core/providers/tutorial_providers.dart';

import '../features/library/presentation/providers/data_restore_provider.dart';
import '../features/onboarding/data/fresh_start_service.dart';
import '../features/library/data/services/legacy_migration_service.dart';
import 'fresh_start_scope.dart';

enum InitFlowState {
  launch,
  operationsBlocked,
  recoveryWarning,
  restorePrompt,
  welcome,
  onboarding,
  ready,
}

/// 起動時の保守の版。
///
/// - 1: タグ初期値の補正、既存のカタログの修復
/// - 2: 版1で修復を終えた端末に残った、旧ウェルカムフォルダのパスの付け替え
/// - 3: 旧版の復元が逆向きや途中までで保存した、チャームの祖先の修復
const currentStartupMaintenanceVersion = 3;

/// 版3の修復。終わらなければ `false` を返し、次の起動で再試行する。
final tagAncestorRepairRunnerProvider = Provider<Future<bool> Function()>((
  ref,
) {
  return () async {
    try {
      final service = await ref.read(
        libraryDatabaseIntegrityServiceProvider.future,
      );
      return await service.repairTagAncestors();
    } catch (e, st) {
      AppLogger.w(LogTag.lifecycle, 'チャームの祖先の修復に失敗', e, st);
      return false;
    }
  };
});
/// データベースの自動控えを作る（前回から24時間以上たっていれば）。
///
/// 起動処理が終わった後に裏で動かし、失敗しても起動は止めない。
final databaseSnapshotRunnerProvider = Provider<Future<void> Function()>((
  ref,
) {
  return () async {
    try {
      final isar = await ref.read(isarProvider.future);
      final service = await ref.read(databaseSnapshotServiceProvider.future);
      await service.takeIfDue(isar);
    } catch (e, st) {
      AppLogger.w(LogTag.db, 'データベースの自動控えを作れませんでした', e, st);
    }
  };
});

final operationRecoveryEnabledProvider = Provider<bool>((ref) => true);
final storageClearRecoveryEnabledProvider = Provider<bool>((ref) => true);
final missingCommittedTrashCountProvider = StateProvider<int>((ref) => 0);

/// 起動時に元に戻せなかった操作。空でなければ、汎用のエラーではなく
/// 中身の確認と再試行・脇に置く選択を示す。
final blockedOperationsProvider = StateProvider<List<BlockedOperation>>(
  (ref) => const [],
);

/// 元に戻せなかった操作の記録を脇に置く。記録もファイルも消さない。
final operationSetAsideRunnerProvider =
    Provider<Future<void> Function(Set<String> ids)>((ref) {
      return (ids) => ref.read(operationJournalServiceProvider).setAside(ids);
    });
final freshStartRecoveryRunnerProvider = Provider<Future<bool> Function()>(
  (ref) =>
      () => ref.read(freshStartServiceProvider).recoverPending(),
);
final freshStartRunnerProvider = Provider<Future<void> Function(String)>(
  (ref) =>
      (choice) => ref.read(freshStartServiceProvider).start(choice),
);

typedef OperationRecoveryRunner = Future<Result<void, AppError>> Function();
typedef StorageClearRecoveryRunner = Future<Result<void, AppError>> Function();

final storageClearRecoveryRunnerProvider = Provider<StorageClearRecoveryRunner>(
  (ref) {
    return () async {
      final service = await ref.read(storageClearServiceProvider.future);
      return service.recoverPendingClear();
    };
  },
);

final operationRecoveryRunnerProvider = Provider<OperationRecoveryRunner>((
  ref,
) {
  return () async {
    // 前回の結果を残さない。途中で失敗しても、古い一覧を出さないようにする。
    ref.read(blockedOperationsProvider.notifier).state = const [];
    final repository = await ref.read(mediaRepositoryProvider.future);
    final externalStorage = await ref.read(
      externalStorageServiceProvider.future,
    );
    final recovery = OperationRecoveryService(
      ref.read(operationJournalServiceProvider),
      ref.read(fileServiceProvider),
      repository,
      releaseExternalAccess: externalStorage.releasePersistedAccess,
      allowMissingCommittedTrash: true,
      additionalProtectedTrashIds: () async {
        final db = await ref.read(isarProvider.future);
        return (await db.referenceMigrations.where().findAll())
            .map((r) => r.key)
            .toSet();
      },
    );
    final result = await recovery.recover();
    ref.read(missingCommittedTrashCountProvider.notifier).state =
        result.isSuccess ? recovery.missingCommittedTrashCount : 0;
    ref.read(blockedOperationsProvider.notifier).state =
        recovery.blockedOperations;
    return result;
  };
});

/// 書き出した後、確定する前に止まった復元と、強制終了で残ったバックアップの
/// 作業領域（展開した平文のコピー）、端末の選択画面が作ったまま残った
/// バックアップの複製を片付ける。
///
/// 失敗しても起動は止めない。片付けられなかった領域は同期が取り込まず、
/// 次のバックアップ・復元の前にもう一度片付けて、失敗はそこで示す。
typedef InterruptedRestoreRecoveryRunner = Future<void> Function();

final interruptedRestoreRecoveryRunnerProvider =
    Provider<InterruptedRestoreRecoveryRunner>((ref) {
      return () async {
        try {
          final service = await ref.read(libraryBackupServiceProvider.future);
          await service.recoverInterruptedRestores();
        } catch (e, st) {
          AppLogger.w(LogTag.lifecycle, '中断した復元の片付けに失敗しました', e, st);
        }
        try {
          final copies = await ref.read(
            libraryBackupPickerCopiesProvider.future,
          );
          await copies?.removeAll();
        } catch (e, st) {
          AppLogger.w(LogTag.lifecycle, 'バックアップの複製の片付けに失敗しました', e, st);
        }
      };
    });

/// 放棄した参照移行の作業コピーを片付ける。
///
/// 失敗しても起動は止めない。記録は残るので、次の起動でやり直す。
typedef AbandonedMigrationCleanupRunner = Future<void> Function();

final abandonedMigrationCleanupRunnerProvider =
    Provider<AbandonedMigrationCleanupRunner>((ref) {
      return () async {
        try {
          final service = await ref.read(
            referenceMigrationServiceProvider.future,
          );
          await service.discardAbandonedCopies();
        } catch (e, st) {
          AppLogger.w(LogTag.lifecycle, '放棄した作業コピーの片付けに失敗しました', e, st);
        }
      };
    });

/// 移行が完了しているのに残っている、旧データ移行のフォルダの永続権限を解放する。
/// 完了時に解放するようになる前の版で移行を終えた端末のためのもの。
///
/// 失敗しても起動は止めない。権限は残るので、次の起動でやり直す。
typedef CompletedLegacyAccessReleaseRunner = Future<void> Function();

final completedLegacyAccessReleaseRunnerProvider =
    Provider<CompletedLegacyAccessReleaseRunner>((ref) {
      return () async {
        try {
          final service = await ref.read(legacyMigrationServiceProvider.future);
          await service.releaseCompletedAccess();
        } catch (e, st) {
          AppLogger.w(LogTag.lifecycle, '完了した旧データ移行のフォルダ権限を解放できませんでした', e, st);
        }
      };
    });

/// 初期化フローの「状態マシン」
///
/// このテンプレでは SharedPreferences に完了状態を保存し、
/// 中断しても再開できるようにします。
class InitializationFlowNotifier extends AsyncNotifier<InitFlowState> {
  static const _templateCollectionInitializedKey =
      'template_collection_initialized';

  // 初期化タスクのメモ化（プロセス生存期間中、一度だけ実行を保証）
  Future<void>? _initTask;

  bool _recoveryWarningAcknowledged = false;
  bool _legacyRequested = false;

  @override
  Future<InitFlowState> build() async {
    ref.keepAlive();

    // This marker survives internal file and preference clearing. It takes
    // priority over legacy records, whose files may already have been removed.
    await ref.read(freshStartRecoveryRunnerProvider).call();

    // An unfinished legacy write takes priority over reconciliation.
    if (ref.read(dataRestoreIsAndroidProvider)) {
      final record = await ref.read(legacyMigrationRecordProvider.future);
      StorageOperationGate.recoveryRequired = record?.requiresRecovery ?? false;
      if (record?.requiresRecovery == true) return InitFlowState.restorePrompt;
    }

    // 1. 必須の初期化処理（マイグレーション、操作復旧）を実行
    try {
      await (_initTask ??= _ensureInitialized());
    } catch (e) {
      _initTask = null; // リトライ可能にするためキャッシュをクリア
      rethrow;
    }

    if (ref.read(blockedOperationsProvider).isNotEmpty) {
      return InitFlowState.operationsBlocked;
    }

    if (!_recoveryWarningAcknowledged &&
        ref.read(missingCommittedTrashCountProvider) > 0) {
      return InitFlowState.recoveryWarning;
    }

    AppLogger.i(LogTag.lifecycle, '初期化フローの状態判定を開始');
    final stopwatch = AppLogger.startTimer(LogTag.lifecycle, '状態判定');

    final prefs = await ref.read(sharedPreferencesProvider.future);

    if (ref.read(dataRestoreIsAndroidProvider)) {
      if (_legacyRequested) return InitFlowState.restorePrompt;
      final welcomeHandled =
          prefs.getBool(AppPreferences.legacyWelcomeHandledKey) ?? false;
      final alreadyOnboarded =
          prefs.getBool(AppPreferences.onboardingCompletedKey) ?? false;
      if (!alreadyOnboarded &&
          prefs.getString(AppPreferences.legacyEntryChoiceKey) == 'transfer') {
        return InitFlowState.restorePrompt;
      }
      if (!welcomeHandled && !alreadyOnboarded) return InitFlowState.welcome;
      await _ensureLibraryMaintenance();
      final onboardingDone =
          prefs.getBool(AppPreferences.onboardingCompletedKey) ?? false;
      return FeatureFlags.enableOnboarding && !onboardingDone
          ? InitFlowState.onboarding
          : InitFlowState.ready;
    }

    // 2. 状態遷移判定
    // 3.1 復元可能データの検出（新規・再インストール時）
    final storedRestoreHandled = prefs.getBool(
      AppPreferences.restorePromptHandledKey,
    );
    final onboardingDone =
        prefs.getBool(AppPreferences.onboardingCompletedKey) ?? false;

    // 復元確認キーの導入前から利用している端末では、キーが存在しないだけで
    // Androidの公開フォルダ確認を初回導線として再表示しない。
    // 明示的に false の場合と、オンボーディングも未完了の新規・再インストール時は
    // 従来どおり復元確認を行う。
    final restoreHandled = storedRestoreHandled ?? onboardingDone;
    if (storedRestoreHandled == null && onboardingDone) {
      await prefs.setBool(AppPreferences.restorePromptHandledKey, true);
    }
    if (!restoreHandled) {
      final detection = await ref
          .read(dataRestoreNotifierProvider.notifier)
          .detect();
      if (detection.isFailure) {
        final restoreState = ref.read(dataRestoreNotifierProvider);
        if (restoreState.status == DataRestoreStatus.permissionRequired) {
          AppLogger.i(LogTag.lifecycle, '状態: 公開フォルダ確認の権限案内へ遷移');
          AppLogger.endTimer(LogTag.lifecycle, '状態判定', stopwatch);
          return InitFlowState.restorePrompt;
        }
        // 権限待ちや一時的なI/O失敗は「データなし」ではない。完了フラグを
        // 保存せず、次回起動時に再検出できる状態を維持する。
        AppLogger.w(
          LogTag.lifecycle,
          '復元可能データを確認できなかったため次回起動時に再試行します: '
          '${detection.errorOrNull?.message}',
        );
        throw StateError('復元できるデータを確認できませんでした。再試行してください。');
      } else {
        final summary = detection.dataOrNull!;
        if (summary.hasRestorableData && summary.hasAnyItems) {
          AppLogger.i(LogTag.lifecycle, '状態: データ復元通知画面へ遷移');
          AppLogger.endTimer(LogTag.lifecycle, '状態判定', stopwatch);
          return InitFlowState.restorePrompt;
        }

        // 検出が正常終了し、復元対象が存在しない場合だけ完了扱いにする。
        await prefs.setBool(AppPreferences.restorePromptHandledKey, true);
      }
    }

    if (FeatureFlags.enableOnboarding) {
      if (!onboardingDone) {
        AppLogger.i(LogTag.lifecycle, '状態: オンボーディング画面へ遷移');
        AppLogger.endTimer(LogTag.lifecycle, '状態判定', stopwatch);
        return InitFlowState.onboarding;
      }
    }

    AppLogger.i(LogTag.lifecycle, '状態: 準備完了、メイン画面へ遷移');
    AppLogger.endTimer(LogTag.lifecycle, '状態判定', stopwatch);
    return InitFlowState.ready;
  }

  /// マイグレーション・操作復旧・既存データの保守を一度だけ実行する。
  Future<void> _ensureInitialized() async {
    // 0. Isar DBスキーママイグレーション
    try {
      await IsarMigrationHelper().runMigrations();
    } catch (e, st) {
      AppLogger.e(LogTag.lifecycle, 'DBマイグレーションに失敗しました', e, st);
      rethrow;
    }

    // 中断されたストレージ消去は、通常の操作復旧や既存データの保守より先に
    // 完了させる。残存ファイルが同期で再登録されることを防ぐ。
    if (ref.read(storageClearRecoveryEnabledProvider)) {
      try {
        final recoveryResult = await ref
            .read(storageClearRecoveryRunnerProvider)
            .call();
        if (recoveryResult.isFailure) {
          throw recoveryResult.errorOrNull!;
        }
      } catch (e, st) {
        AppLogger.e(LogTag.lifecycle, '起動時ストレージ消去復旧に失敗しました', e, st);
        rethrow;
      }
    }

    if (ref.read(operationRecoveryEnabledProvider)) {
      try {
        final recoveryResult = await ref
            .read(operationRecoveryRunnerProvider)
            .call();
        if (recoveryResult.isFailure) {
          // 元に戻せない操作が分かっていれば、ここで止めて利用者に選んでもらう。
          // 残りの起動処理は、再試行か脇に置いた後にもう一度行う。
          if (ref.read(blockedOperationsProvider).isNotEmpty) return;
          throw recoveryResult.errorOrNull!;
        }
      } catch (e, st) {
        AppLogger.e(LogTag.lifecycle, '起動時ジャーナル復旧に失敗しました', e, st);
        rethrow;
      }
      await ref.read(interruptedRestoreRecoveryRunnerProvider).call();
      await ref.read(abandonedMigrationCleanupRunnerProvider).call();
    }

    // 操作の復旧が終わってから行う。復旧できずに止まったときは、上で抜けている。
    if (ref.read(dataRestoreIsAndroidProvider)) {
      await ref.read(completedLegacyAccessReleaseRunnerProvider).call();
    } else {
      await _ensureLibraryMaintenance();
    }

    // 復旧と保守が終わった状態を控える。画面の表示は待たせない。
    unawaited(ref.read(databaseSnapshotRunnerProvider).call());
  }

  Future<void> _ensureLibraryMaintenance() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    // 新しい棚は本人のファイルとタグから始める。見本は読み取り専用の
    // プレビュー、プリセットは明示的な取り込みだけで利用できる。
    // 過去に投入した見本や、ユーザーが付けたお気に入りは削除しない。
    await _runStartupMaintenance(
      prefs,
      canRepairTemplates:
          prefs.getBool(_templateCollectionInitializedKey) ?? false,
    );
  }

  Future<void> _runStartupMaintenance(
    SharedPreferences prefs, {
    required bool canRepairTemplates,
  }) async {
    final storedVersion =
        prefs.getInt(AppPreferences.startupMaintenanceVersionKey) ?? 0;
    // 新しい版のアプリが保存した記録は、ここで戻り、巻き戻さない。
    if (storedVersion >= currentStartupMaintenanceVersion) return;

    var completedVersion = storedVersion;
    if (completedVersion < 1 &&
        await _runInitialMaintenance(canRepairTemplates: canRepairTemplates)) {
      completedVersion = 1;
    }
    if (completedVersion == 1 &&
        (!canRepairTemplates || await _repairStaleWelcomePaths())) {
      completedVersion = 2;
    }
    // チャームの祖先はフォルダの記録によらず直せるので、前の段が終わらない
    // 端末でも実行する。版は前の段まで終わってから進める。
    final ancestorsRepaired = await ref
        .read(tagAncestorRepairRunnerProvider)
        .call();
    if (completedVersion == 2 && ancestorsRepaired) completedVersion = 3;

    // 途中の版まで終わっていれば保存し、次回は残りだけを再試行する。
    if (completedVersion > storedVersion) {
      final saved = await prefs.setInt(
        AppPreferences.startupMaintenanceVersionKey,
        completedVersion,
      );
      if (saved) {
        AppLogger.i(LogTag.lifecycle, '起動メンテナンス完了 (version: $completedVersion)');
      } else {
        AppLogger.w(LogTag.lifecycle, '起動メンテナンスの完了状態を保存できませんでした');
      }
    }
  }

  Future<bool> _repairStaleWelcomePaths() async {
    try {
      final templateService = await ref.read(
        templateCollectionServiceProvider.future,
      );
      return await templateService.repairStaleWelcomePaths();
    } catch (e, st) {
      AppLogger.w(LogTag.lifecycle, 'テンプレートカタログの修復に失敗', e, st);
      return false;
    }
  }

  Future<bool> _runInitialMaintenance({
    required bool canRepairTemplates,
  }) async {
    var succeeded = true;

    // 旧バージョンのタグ初期値・階層祖先を一度だけ補正する。
    try {
      final ensureUseCase = ref.read(ensureTagDefaultsUseCaseProvider);
      final result = await ensureUseCase.invoke();
      if (result.isFailure) {
        succeeded = false;
        AppLogger.w(
          LogTag.lifecycle,
          'タグ初期値の自動補正に失敗しました: ${result.errorOrNull}',
        );
      }
    } catch (e, st) {
      succeeded = false;
      AppLogger.w(LogTag.lifecycle, 'タグ初期値の自動補正に失敗しました', e, st);
    }

    // 既存環境の保守は維持するが、新規環境の完了条件にはしない。
    if (canRepairTemplates) {
      try {
        final templateService = await ref.read(
          templateCollectionServiceProvider.future,
        );
        // 同じIsarインスタンスへ書き込む可能性があるため、修復は直列で実行する。
        final repairResults = [
          await templateService.repairLegacyCovers(),
          await templateService.repairLegacyWelcomeDirectory(),
          await templateService.repairInvalidRootCollections(),
        ];
        if (repairResults.any((result) => !result)) {
          succeeded = false;
        }
      } catch (e, st) {
        succeeded = false;
        AppLogger.w(LogTag.lifecycle, 'テンプレートカタログの修復に失敗', e, st);
      }
    }

    return succeeded;
  }

  void acknowledgeRecoveryWarning() {
    if (state.asData?.value != InitFlowState.recoveryWarning) return;
    _recoveryWarningAcknowledged = true;
    ref.invalidateSelf();
  }

  /// 元に戻せなかった操作の記録を脇に置き、起動時の処理をやり直す。
  Future<void> setAsideBlockedOperations() async {
    if (state.asData?.value != InitFlowState.operationsBlocked) return;
    final ids = {
      for (final operation in ref.read(blockedOperationsProvider)) operation.id,
    };
    await ref.read(operationSetAsideRunnerProvider).call(ids);
    retryRecovery();
  }

  void retryRecovery() {
    _initTask = null;
    _recoveryWarningAcknowledged = false;
    ref.invalidateSelf();
  }

  Future<void> _saveEntryChoice(String choice) async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    if (!await prefs.setString(AppPreferences.legacyEntryChoiceKey, choice) ||
        !await prefs.setBool(AppPreferences.legacyWelcomeHandledKey, true)) {
      throw StateError('Could not save the startup choice');
    }
  }

  Future<void> chooseLegacyEntry(String choice) async {
    if (!{'first', 'transfer', 'fresh'}.contains(choice)) {
      throw ArgumentError.value(choice);
    }
    if (state.asData?.value != InitFlowState.welcome ||
        !ref.read(dataRestoreIsAndroidProvider)) {
      throw StateError('A fresh start is only available at first launch');
    }
    if (choice != 'transfer') {
      await ref.read(freshStartRunnerProvider).call(choice);
      StorageOperationGate.recoveryRequired = false;
      _legacyRequested = false;
      _initTask = null;
      ref.invalidateSelf();
      ref.read(freshStartCompletedCallbackProvider).call();
      return;
    }
    await _saveEntryChoice(choice);
    _legacyRequested = true;
    ref.invalidateSelf();
  }

  Future<void> deferLegacyTransfer() async {
    if (state.asData?.value != InitFlowState.restorePrompt) return;
    ref.invalidate(legacyMigrationRecordProvider);
    final record = await ref.read(legacyMigrationRecordProvider.future);
    if (record?.requiresRecovery == true) return;
    final prefs = await ref.read(sharedPreferencesProvider.future);
    // Continuation/settings users never have their onboarding state cleared.
    if (prefs.getBool(AppPreferences.onboardingCompletedKey) == true) {
      _legacyRequested = false;
      ref.invalidateSelf();
      return;
    }
    if (!await prefs.remove(AppPreferences.legacyWelcomeHandledKey) ||
        !await prefs.remove(AppPreferences.legacyEntryChoiceKey)) {
      throw StateError('Could not return to the startup choice');
    }
    _legacyRequested = false;
    ref.invalidateSelf();
  }

  /// 復元確認を完了にする。保存に失敗したときだけ `false` を返す。
  ///
  /// 保存に失敗（`false`）したときは画面を進めず `false` を返す。進めると、
  /// 次の起動で復元確認や初回案内がもう一度表示される。
  Future<bool> completeRestorePrompt({bool restored = false}) async {
    if (ref.read(dataRestoreIsAndroidProvider)) {
      ref.invalidate(legacyMigrationRecordProvider);
      final record = await ref.read(legacyMigrationRecordProvider.future);
      if (record?.requiresRecovery == true) return true;
      if (record?.completedOutcome != LegacyOutcome.restored) {
        await deferLegacyTransfer();
        return true;
      }
      await _saveEntryChoice('later');
      _legacyRequested = false;
      await completeOnboarding();
      return true;
    }
    AppLogger.i(LogTag.lifecycle, 'データ復元プロンプト完了 (復元実行: $restored)');
    final prefs = await ref.read(sharedPreferencesProvider.future);
    if (!await prefs.setBool(AppPreferences.restorePromptHandledKey, true)) {
      return false;
    }
    if (restored) {
      if (!await prefs.setBool(AppPreferences.onboardingCompletedKey, true)) {
        return false;
      }
      final tutorialNotifier = ref.read(tutorialStateProvider.notifier);
      await tutorialNotifier.complete('library');
      await tutorialNotifier.complete('home');
    }
    ref.invalidateSelf();
    return true;
  }

  Future<void> completeOnboarding({bool skipped = false}) async {
    AppLogger.i(LogTag.lifecycle, 'オンボーディング完了');
    final prefs = await ref.read(sharedPreferencesProvider.future);
    if (!await prefs.setBool(AppPreferences.onboardingCompletedKey, true)) {
      throw StateError('Could not save onboarding completion');
    }
    await prefs.setInt(
      AppPreferences.lastSelectedTabKey,
      AppPreferences.libraryTabIndex,
    );
    // 「スキップ」は案内をまとめて閉じる操作として扱い、直後に別の
    // チュートリアルを重ねて表示しない。
    final tutorialNotifier = ref.read(tutorialStateProvider.notifier);
    await tutorialNotifier.complete('library');
    await tutorialNotifier.complete('home');
    ref.invalidateSelf();
  }
}

final initializationFlowAsyncProvider =
    AsyncNotifierProvider<InitializationFlowNotifier, InitFlowState>(
      InitializationFlowNotifier.new,
    );

/// 互換性Provider（常に値が欲しい場面用）
final initializationFlowProvider = Provider<InitFlowState>((ref) {
  return ref.watch(initializationFlowAsyncProvider).value ??
      InitFlowState.launch;
});
