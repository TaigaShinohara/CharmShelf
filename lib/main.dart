import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'app/app.dart';
import 'app/initialization_flow.dart';
import 'app/fresh_start_scope.dart';
import 'features/onboarding/data/fresh_start_service.dart';
import 'app/startup_bootstrap.dart';
import 'core/config/feature_flags.dart';
import 'core/debug/dip.dart';
import 'core/error/crash_report_service.dart';
import 'core/error/error_handler.dart';
import 'core/logger/app_logger.dart';
import 'core/logger/log_tag.dart';
import 'core/performance/image_cache_policy.dart';
import 'core/providers/path_provider.dart';
import 'core/services/local_notification_service.dart';
import 'core/services/license_service.dart';
import 'core/services/app_review_service.dart';
import 'core/services/private_storage_service.dart';
import 'core/services/secure_storage_service.dart';
import 'core/services/stale_credential_cleanup.dart';
import 'core/system/system_ui_service.dart';
import 'core/watch/watch_os_service.dart';
import 'features/security/data/repositories/security_repository_impl.dart';
import 'features/security/presentation/providers/security_repository_provider.dart';
import 'features/security/presentation/providers/security_guard_provider.dart';
import 'features/settings/data/repositories/privacy_repository.dart';
import 'features/settings/presentation/providers/privacy_settings_provider.dart';

Future<void> _runBestEffortInit(
  String label,
  Future<void> Function() task,
) async {
  try {
    await task();
  } catch (error, stackTrace) {
    AppLogger.w(LogTag.lifecycle, '初期化に失敗: $label', error, stackTrace);
  }
}

Future<void> _runAfterFirstFrameInit(SharedPreferences prefs) async {
  await Future.wait([
    _runBestEffortInit('audio_background', () async {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.tsmusic.privateshelf.channel.audio',
        androidNotificationChannelName: 'Audio playback',
        androidNotificationIcon: 'drawable/ic_notification',
        androidNotificationOngoing: false,
      );
    }),
    _runBestEffortInit(
      'responsive_orientation',
      () => SystemUIService.setResponsiveOrientations(),
    ),
    if (FeatureFlags.enableWatchOs)
      _runBestEffortInit(
        'watch_os',
        () => WatchOsService.instance.initialize(),
      ),
    _runBestEffortInit(
      'crash_report',
      () => CrashReportService.instance.initialize(),
    ),
    _runBestEffortInit(
      'local_notification',
      () => LocalNotificationService().init(),
    ),
    if (FeatureFlags.enableAppReview)
      _runBestEffortInit(
        'app_review_launch',
        () => AppReviewService().recordAppLaunch(prefs),
      ),
  ]);
  AppLogger.d(LogTag.app, '初回フレーム後の補助サービス初期化を完了');
}

Future<StartupDependencies> _loadCriticalDependencies() async {
  final results = await Future.wait<Object>([
    SharedPreferences.getInstance(),
    PrivateStorageService.prepare(),
  ], eagerError: false);
  // A confirmed reset must finish before old PIN/settings or legacy recovery
  // can expose partially cleared data. No marker means no storage work.
  final recoveryContainer = ProviderContainer(retry: (_, _) => null);
  try {
    await recoveryContainer.read(freshStartServiceProvider).recoverPending();
  } finally {
    recoveryContainer.dispose();
  }
  final prefs = results[0] as SharedPreferences;
  final privateStorageDir = results[1] as Directory;
  // iOS の Keychain は再インストール後も残る。PIN を読む前に、再インストール直後と
  // 判断できる場合だけ古い資格情報を片付ける。例外は投げず、判断できなければ触れない。
  await StaleCredentialCleanup.run(
    prefs: prefs,
    hasAppData: () => StaleCredentialCleanup.hasIsarDatabase(privateStorageDir),
    deleteCredentials: SecureStorageService().deleteAll,
  );
  return (prefs: prefs, privateStorageDir: privateStorageDir);
}

Widget _buildMainApp(
  SharedPreferences prefs,
  Directory privateStorageDir,
  VoidCallback onStartupReady,
) {
  return FreshStartScope(
    overrides: [
      privacyRepositoryProvider.overrideWith((ref) => PrivacyRepository(prefs)),
      securityRepositoryProvider.overrideWith(
        (ref) => ref.watch(securityRepositoryImplProvider),
      ),
      appDocumentsPathSyncProvider.overrideWith(
        (ref) => privateStorageDir.path,
      ),
    ],
    child: _StartupReadyObserver(onReady: onStartupReady, child: const MyApp()),
  );
}

class _StartupReadyObserver extends ConsumerWidget {
  const _StartupReadyObserver({required this.onReady, required this.child});

  final VoidCallback onReady;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guard = ref.watch(securityGuardProvider);
    final flow = guard.value == true
        ? ref.watch(initializationFlowAsyncProvider)
        : null;
    if (guard.hasError ||
        guard.value == false ||
        (flow != null &&
            (flow.hasError ||
                (flow.hasValue && flow.value != InitFlowState.launch)))) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onReady());
    }
    return child;
  }
}

void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();

    // ── 画像キャッシュの最適化 ──
    // 通常時はメモリを抑え、ビューワー表示中だけ専用リースで一時的に拡張する。
    AppImageCachePolicy.apply(PaintingBinding.instance.imageCache);

    // ── システム初期化（runApp前に高速で完了させる） ──
    AppLogger.separator('アプリ起動');
    AppLogger.i(LogTag.lifecycle, 'アプリを起動しています...');
    GlobalErrorHandler.install();
    AppLogger.d(LogTag.app, 'グローバルエラーハンドラーをインストール');

    SystemUIService.setImmersiveStatusBar();

    // ライセンス登録はメモリ上の同期処理なので、Future として待機しない。
    LicenseService.registerCustomLicenses();

    if (FeatureFlags.enableDip) {
      initializeDip();
      AppLogger.d(LogTag.app, 'DIP（開発者パネル）を初期化');
    }

    // 先にFlutterのスプラッシュを描画し、必須依存はその裏で準備する。
    runApp(
      StartupBootstrap(
        loadDependencies: _loadCriticalDependencies,
        buildMainApp: (dependencies, onStartupReady) => _buildMainApp(
          dependencies.prefs,
          dependencies.privateStorageDir,
          onStartupReady,
        ),
        onDependenciesReady: (dependencies) =>
            unawaited(_runAfterFirstFrameInit(dependencies.prefs)),
      ),
    );
  }, (error, stack) => GlobalErrorHandler.handleZoneError(error, stack));
}
