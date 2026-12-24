import '../features/library/presentation/providers/legacy_migration_provider.dart';
import '../features/onboarding/presentation/legacy_welcome_screen.dart';
import '../features/onboarding/data/fresh_start_service.dart';

import 'dart:async';

import 'package:isar/isar.dart';

import '../core/database/database_open_guard.dart';
import '../core/database/database_snapshot_service.dart';
import '../core/services/private_storage_service.dart';
import '../core/providers/isar_provider.dart';

import '../features/samples/presentation/sample_preview_screen.dart';

import 'package:material_ui/material_ui.dart';

import '../features/library/presentation/screens/legacy_migration_screen.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/config/feature_flags.dart';
import '../core/logger/app_logger.dart';
import '../core/logger/log_tag.dart';
import '../core/services/operation_journal_service.dart';
import '../features/library/data/services/operation_recovery_service.dart';
import '../core/feedback/feedback_providers.dart';
import '../core/providers/shared_preferences_provider.dart';
import '../core/providers/tab_navigation_provider.dart';
import '../core/router/deep_link_handler.dart';
import '../core/services/app_review_service.dart';
import '../core/services/version_check_service.dart';
import '../features/home/presentation/home_page.dart';
import '../features/onboarding/presentation/onboarding_screen.dart';
import '../features/security/presentation/providers/security_guard_provider.dart';
import '../features/tab_navigation/presentation/main_tab_page.dart';
import '../features/library/presentation/providers/data_restore_provider.dart';
import '../features/library/presentation/screens/data_restore_screen.dart';
import '../gen_l10n/app_localizations.dart';
import 'initialization_flow.dart';

/// ディープリンクのナビゲーションを処理します
///
/// タブ画面内のルートはタブインデックスで切り替え、
/// それ以外のルートはGoRouterで直接遷移します。
void _handleDeepLinkNavigation(
  BuildContext context,
  WidgetRef ref,
  String location,
) {
  switch (DeepLinkHandler.tabTargetFor(location)) {
    case DeepLinkTabTarget.library:
      ref.read(currentTabIndexProvider.notifier).goToLibrary();
    case DeepLinkTabTarget.home:
      ref.read(currentTabIndexProvider.notifier).goToHome();
    case DeepLinkTabTarget.preserve:
      // 設定等のグローバル画面では、戻ったときのタブを勝手に変更しない。
      context.push(location);
  }
}

/// 保留中のディープリンクを処理します
Future<void> _processPendingDeepLink(
  BuildContext context,
  WidgetRef ref,
  String location,
) async {
  // 先にクリアして、同じリンクでループしないようにする
  await ref.read(deepLinkHandlerProvider).clearPending(ref);
  if (!context.mounted) return;

  _handleDeepLinkNavigation(context, ref, location);
}

class InitializationFlowScreen extends ConsumerWidget {
  const InitializationFlowScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final securityGuard = ref.watch(securityGuardProvider);
    if (securityGuard.hasError) {
      return _StartupFlowError(
        onRetry: () => ref.invalidate(securityGuardProvider),
      );
    }
    if (securityGuard.isLoading) {
      return const _InitializationProgress();
    }

    final flow = ref.watch(initializationFlowAsyncProvider);

    // ディープリンク: 受信監視を起動（初回のみ）
    if (FeatureFlags.enableDeepLink) {
      ref.read(deepLinkHandlerProvider).ensureStarted(ref);
    }

    // 初期化フローの状態変化を画面遷移として扱い、触覚フィードバックを出す
    // AsyncValueを監視し、データが確定（ready）したタイミングで実行
    ref.listen(initializationFlowAsyncProvider, (prev, next) async {
      final prevState = prev?.asData?.value;
      final nextState = next.asData?.value;
      if (nextState == null) return;
      if (prevState == nextState) return;

      unawaited(ref.read(feedbackServiceProvider).lightImpact());

      // ready になったタイミングでの処理
      if (nextState == InitFlowState.ready &&
          !ref.read(legacyScreenOpenProvider)) {
        // 保留中のディープリンクがあれば処理
        final pending = ref.read(pendingDeepLinkLocationProvider);
        if (pending != null && pending.isNotEmpty) {
          await _processPendingDeepLink(context, ref, pending);
        }

        if (!context.mounted) return;

        try {
          // 強制アップデート（最優先）
          if (FeatureFlags.enableForceUpdate) {
            await VersionCheckService().showForceUpdateDialogIfNeeded(context);
          }

          // レビュー促進
          if (FeatureFlags.enableAppReview) {
            final prefs = await ref.read(sharedPreferencesProvider.future);
            if (!context.mounted) return;
            await AppReviewService().maybePromptReview(context, prefs);
          }
        } catch (_) {
          // best effort
        }
      }
    });

    // ディープリンク: ready の時だけ遷移（未完了なら保留）
    ref.listen(pendingDeepLinkLocationProvider, (prev, next) async {
      if (next == null || next.isEmpty) return;
      final state = ref.read(initializationFlowProvider);
      if (state != InitFlowState.ready || ref.read(legacyScreenOpenProvider)) {
        return;
      }

      await _processPendingDeepLink(context, ref, next);
    });

    ref.listen(legacyScreenOpenProvider, (previous, open) async {
      if (!open &&
          ref.read(initializationFlowProvider) == InitFlowState.ready) {
        final pending = ref.read(pendingDeepLinkLocationProvider);
        if (pending != null && pending.isNotEmpty) {
          await _processPendingDeepLink(context, ref, pending);
        }
      }
    });

    return flow.when(
      skipLoadingOnRefresh: true,
      loading: () => const _InitializationProgress(),
      error: (e, st) =>
          _StartupFlowError(onRetry: () => unawaited(_retryStartup(ref))),
      data: (state) {
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: switch (state) {
            InitFlowState.launch => const _InitializationProgress(),
            InitFlowState.operationsBlocked => StartupOperationsBlocked(
              operations: ref.watch(blockedOperationsProvider),
              onRetry: ref
                  .read(initializationFlowAsyncProvider.notifier)
                  .retryRecovery,
              onSetAside: ref
                  .read(initializationFlowAsyncProvider.notifier)
                  .setAsideBlockedOperations,
            ),
            InitFlowState.recoveryWarning => StartupRecoveryWarning(
              count: ref.watch(missingCommittedTrashCountProvider),
              onContinue: ref
                  .read(initializationFlowAsyncProvider.notifier)
                  .acknowledgeRecoveryWarning,
              onRetry: ref
                  .read(initializationFlowAsyncProvider.notifier)
                  .retryRecovery,
            ),
            InitFlowState.welcome => LegacyWelcomeScreen(
              hasResidualData: () =>
                  ref.read(freshStartServiceProvider).hasResidualData(),
              onChoice: (choice) => ref
                  .read(initializationFlowAsyncProvider.notifier)
                  .chooseLegacyEntry(choice),
            ),
            InitFlowState.restorePrompt =>
              ref.watch(dataRestoreIsAndroidProvider)
                  ? LegacyMigrationScreen(
                      onDeferred: () => ref
                          .read(initializationFlowAsyncProvider.notifier)
                          .deferLegacyTransfer(),
                      onCompleted: () => ref
                          .read(initializationFlowAsyncProvider.notifier)
                          .completeRestorePrompt(),
                    )
                  : DataRestoreScreen(
                      key: const ValueKey('restore_prompt'),
                      summary: ref.watch(dataRestoreNotifierProvider).summary,
                      onRestoreCompleted: () => ref
                          .read(initializationFlowAsyncProvider.notifier)
                          .completeRestorePrompt(restored: true),
                      onSkipped: () => ref
                          .read(initializationFlowAsyncProvider.notifier)
                          .completeRestorePrompt(restored: false),
                    ),
            InitFlowState.onboarding => OnboardingScreen(
              key: const ValueKey('onboarding'),
              afterWelcome: ref.watch(dataRestoreIsAndroidProvider),
              onTrySample: () {
                final navigator = Navigator.of(context);
                unawaited(() async {
                  final addFiles = await navigator.push<bool>(
                    MaterialPageRoute(
                      builder: (sampleContext) => SamplePreviewScreen(
                        onAddFiles: () => Navigator.of(sampleContext).pop(true),
                      ),
                    ),
                  );
                  if (!context.mounted) return;
                  if (addFiles == true) {
                    ref
                        .read(pendingLibraryLaunchActionProvider.notifier)
                        .requestImportFile();
                    ref.read(currentTabIndexProvider.notifier).goToLibrary();
                  }
                  await ref
                      .read(initializationFlowAsyncProvider.notifier)
                      .completeOnboarding();
                }());
              },
              onComplete: () {
                ref.read(currentTabIndexProvider.notifier).goToLibrary();
                ref
                    .read(pendingLibraryLaunchActionProvider.notifier)
                    .requestAddMenu();
                unawaited(() async {
                  await ref
                      .read(initializationFlowAsyncProvider.notifier)
                      .completeOnboarding();
                }());
              },
            ),
            InitFlowState.ready =>
              FeatureFlags.enableTabBar
                  ? const MainTabPage(key: ValueKey('tabs'))
                  : const HomePage(key: ValueKey('home')),
          },
        );
      },
    );
  }
}

class _InitializationProgress extends StatelessWidget {
  const _InitializationProgress();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Semantics(
        liveRegion: true,
        label: AppLocalizations.of(context)?.startupPreparingData,
        child: const CircularProgressIndicator(),
      ),
    ),
  );
}

/// 起動をやり直す。
///
/// データベースを開けなかったときは、その失敗が保持されたままになるので、
/// 開き直させる。そうしないと、容量を空けた後でも再試行が同じ失敗を返す。
Future<void> _retryStartup(WidgetRef ref) async {
  if (ref.read(isarProvider.exists) && ref.read(isarProvider).hasError) {
    // 続けて開き終わらなかったときも、利用者が選んだならもう 1 回だけ開く。
    try {
      await DatabaseOpenGuard(
        databaseDirectory: await getPrivateStorageDirectory(),
      ).allowRetry();
    } on Object catch (e, st) {
      AppLogger.w(LogTag.db, 'データベースを開く記録を戻せませんでした', e, st);
    }
    if (ref.read(sharedPreferencesProvider.exists) &&
        ref.read(sharedPreferencesProvider).hasError) {
      ref.invalidate(sharedPreferencesProvider);
    }
    ref.invalidate(isarProvider);
  }
  ref.invalidate(initializationFlowAsyncProvider);
}

class _StartupFlowError extends ConsumerStatefulWidget {
  const _StartupFlowError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  ConsumerState<_StartupFlowError> createState() => _StartupFlowErrorState();
}

class _StartupFlowErrorState extends ConsumerState<_StartupFlowError> {
  bool _restoring = false;
  bool _restoreFailed = false;

  Future<void> _restoreSnapshot() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.startupDatabaseRestoreConfirmTitle),
        content: Text(l10n.startupDatabaseRestoreConfirmMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.startupDatabaseRestore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _restoring = true;
      _restoreFailed = false;
    });
    var restored = false;
    try {
      // 開けなかったデータベースは閉じたまま。開いていれば入れ替えない。
      if (Isar.getInstance() == null) {
        final service = await ref.read(databaseSnapshotServiceProvider.future);
        restored = await service.restoreLatest() != null;
      }
    } catch (e, st) {
      AppLogger.e(LogTag.db, 'データベースを控えから戻せませんでした', e, st);
    }
    if (!mounted) return;
    setState(() {
      _restoring = false;
      _restoreFailed = !restored;
    });
    if (restored) await _retryStartup(ref);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final databaseFailed = ref.watch(
      isarProvider.select((state) => state.hasError),
    );
    final canRestore =
        databaseFailed &&
        (ref.watch(databaseSnapshotAvailableProvider).asData?.value ?? false);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 48,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  databaseFailed && l10n != null
                      ? l10n.startupDatabaseUnreadableTitle
                      : l10n?.errorUnknown ?? 'Initialization failed',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (databaseFailed && l10n != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    l10n.startupDatabaseUnreadableMessage,
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _restoring ? null : widget.onRetry,
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(l10n?.commonRetry ?? 'Retry'),
                ),
                if (canRestore && l10n != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _restoring ? null : _restoreSnapshot,
                    child: Text(l10n.startupDatabaseRestore),
                  ),
                ],
                if (_restoreFailed && l10n != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    l10n.startupDatabaseRestoreFailed,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// アプリロック内で表示する、完了済みごみ箱項目の欠損案内。
class StartupRecoveryWarning extends StatelessWidget {
  const StartupRecoveryWarning({
    super.key,
    required this.count,
    required this.onContinue,
    required this.onRetry,
  });

  final int count;
  final VoidCallback onContinue;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              l10n.startupTrashMissingTitle,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 16),
            Text(l10n.startupTrashMissingMessage(count)),
            const SizedBox(height: 24),
            OutlinedButton(onPressed: onRetry, child: Text(l10n.commonRetry)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: onContinue,
              child: Text(l10n.startupTrashMissingContinue),
            ),
          ],
        ),
      ),
    );
  }
}

/// 起動時に元に戻せなかった操作の案内。中身を種類ごとに示し、再試行するか、
/// 記録とファイルを消さずに脇に置いて続けるかを選べるようにする。
class StartupOperationsBlocked extends StatefulWidget {
  const StartupOperationsBlocked({
    super.key,
    required this.operations,
    required this.onRetry,
    required this.onSetAside,
  });

  final List<BlockedOperation> operations;
  final VoidCallback onRetry;
  final Future<void> Function() onSetAside;

  @override
  State<StartupOperationsBlocked> createState() =>
      _StartupOperationsBlockedState();
}

class _StartupOperationsBlockedState extends State<StartupOperationsBlocked> {
  // やり直しの読み込み中は一覧が空になる。直前の中身を出し続ける。
  late List<BlockedOperation> _operations = widget.operations;
  bool _settingAside = false;
  bool _failed = false;

  @override
  void didUpdateWidget(StartupOperationsBlocked oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 起動処理をやり直した結果、まだ残っていれば、もう一度選べるようにする。
    if (widget.operations.isNotEmpty &&
        !identical(widget.operations, oldWidget.operations)) {
      _operations = widget.operations;
      _settingAside = false;
    }
  }

  Future<void> _setAside() async {
    setState(() {
      _settingAside = true;
      _failed = false;
    });
    try {
      await widget.onSetAside();
    } catch (e, st) {
      AppLogger.w(LogTag.lifecycle, '操作の記録を脇に置けませんでした', e, st);
      if (mounted) {
        setState(() {
          _settingAside = false;
          _failed = true;
        });
      }
    }
  }

  static String _kindLabel(AppLocalizations l10n, OperationKind? kind) =>
      switch (kind) {
        OperationKind.delete => l10n.startupOperationKindDelete,
        OperationKind.import => l10n.startupOperationKindImport,
        OperationKind.move => l10n.startupOperationKindMove,
        OperationKind.createFolder => l10n.startupOperationKindCreateFolder,
        OperationKind.duplicate => l10n.startupOperationKindDuplicate,
        OperationKind.removeExternalFolderReference =>
          l10n.startupOperationKindRemoveExternalFolder,
        null => l10n.startupOperationKindUnreadable,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final counts = <OperationKind?, int>{};
    for (final operation in _operations) {
      counts.update(operation.kind, (count) => count + 1, ifAbsent: () => 1);
    }
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.startupOperationsBlockedTitle,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(l10n.startupOperationsBlockedMessage(_operations.length)),
            const SizedBox(height: 16),
            for (final entry in counts.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const Icon(Icons.history_outlined, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.startupOperationsBlockedEntry(
                          _kindLabel(l10n, entry.key),
                          entry.value,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Text(
              l10n.startupOperationsBlockedSetAsideNote,
              style: theme.textTheme.bodySmall,
            ),
            if (_failed) ...[
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  l10n.startupOperationsBlockedSetAsideFailed,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ],
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: _settingAside ? null : widget.onRetry,
              child: Text(l10n.commonRetry),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _settingAside ? null : _setAside,
              child: Text(l10n.startupOperationsBlockedSetAside),
            ),
          ],
        ),
      ),
    );
  }
}
