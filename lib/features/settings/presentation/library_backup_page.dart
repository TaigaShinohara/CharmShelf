import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:private_shelf/shared/widgets/app_bar/premium_app_bar.dart';
import 'package:private_shelf/shared/widgets/dialogs/dialog_actions.dart';

import 'dart:async';

import '../../../core/providers/shared_preferences_provider.dart';
import '../../../core/providers/tab_navigation_provider.dart';

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/logger/app_logger.dart';
import '../../../core/logger/log_tag.dart';
import '../../../gen_l10n/app_localizations.dart';
import '../../library/data/services/external_storage_service.dart';
import '../../library/data/services/library_backup_service.dart';
import '../../library/data/services/library_backup_destination.dart';
import '../../library/data/services/library_backup_picker_copies.dart';
import '../../library/domain/models/library_backup.dart';
import '../../library/presentation/providers/secret_mode_provider.dart';
import '../../security/presentation/utils/security_action_guard.dart';
import '../domain/models/privacy_settings.dart';
import 'providers/privacy_settings_provider.dart';

import 'package:private_shelf/shared/widgets/icon/charm_icon.dart';

class LibraryBackupPage extends ConsumerStatefulWidget {
  const LibraryBackupPage({super.key});

  @override
  ConsumerState<LibraryBackupPage> createState() => _LibraryBackupPageState();
}

class _LibraryBackupPageState extends ConsumerState<LibraryBackupPage> {
  bool _busy = false;
  bool _confirming = false;
  bool _canCancel = false;
  bool _invalid = false;
  String? _status;
  static const savedAtKey = 'backup.lastSuccessfulExport';
  DateTime? _savedAt;
  bool _showLibrary = false;
  String? _error;
  int _completed = 0;
  int _total = 0;
  PreparedLibraryBackup? _prepared;
  File? _restoreSource;
  LibraryBackupPickerCopies? _pickerCopies;
  LibraryBackupCancellation? _cancellation;

  @override
  void dispose() {
    _cancellation?.isCancelled = true;
    final prepared = _prepared;
    if (prepared != null) {
      prepared.dispose().catchError((Object error, StackTrace stack) {
        AppLogger.e(
          LogTag.storage,
          'Backup preview cleanup failed',
          error,
          stack,
        );
      });
    }
    // A running operation still reads the file; it cleans up when it ends.
    if (!_busy) unawaited(_discardSource());
    super.dispose();
  }

  /// Forgets the chosen backup and deletes the picker's copy of it. A copy that
  /// could not be deleted is tried again at the next start.
  Future<bool> _discardSource() async {
    final source = _restoreSource;
    _restoreSource = null;
    if (source == null) return true;
    try {
      await _pickerCopies?.remove(source);
      return true;
    } catch (error, stack) {
      AppLogger.e(
        LogTag.storage,
        'Backup picker copy cleanup failed',
        error,
        stack,
      );
      return false;
    }
  }

  /// The chosen backup is only read again when a retry is offered after a
  /// failure, or when the preview is still waiting for confirmation.
  Future<void> _discardUnusedSource() async {
    final needed =
        mounted && !_invalid && (_prepared != null || _error != null);
    if (!needed) await _discardSource();
  }

  void _progress(int completed, int total) {
    if (!mounted) return;
    setState(() {
      _completed = completed;
      _total = total;
    });
  }

  void _begin(String status) {
    setState(() {
      _busy = true;
      _canCancel = true;
      _error = null;
      _invalid = false;
      _showLibrary = false;
      _status = status;
      _completed = 0;
      _total = 0;
      _cancellation = LibraryBackupCancellation();
    });
  }

  void _finish() {
    if (mounted) {
      setState(() {
        _busy = false;
        _canCancel = false;
        _cancellation = null;
      });
    }
  }

  /// 書き出すファイルは暗号化されず、非表示の項目も含む。アプリロックが
  /// 有効なら本人確認を、無効なら内容を示したうえでの承諾を求める。
  Future<bool> _confirmExport(AppLocalizations l10n) async {
    PrivacySettings? settings;
    try {
      settings = await ref.read(privacySettingsNotifierProvider.future);
    } catch (error, stack) {
      AppLogger.e(LogTag.auth, 'Backup export check failed', error, stack);
    }
    if (!mounted) return false;

    if (settings != null && !settings.isAppLockEnabled) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text(l10n.libraryBackupPlaintextTitle),
          content: Text(l10n.libraryBackupPlaintextMessage),
          actions: [
            DialogActionRow(
              leading: DialogCloseButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                semanticLabel: l10n.commonCancel,
              ),
              trailing: FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(l10n.libraryBackupPlaintextConfirm),
              ),
            ),
          ],
        ),
      );
      return accepted == true;
    }

    final authenticated =
        settings != null &&
        await SecurityActionGuard.requireAuth(
          context,
          ref,
          title: l10n.libraryBackupCreate,
        );
    if (!authenticated && mounted) {
      // 復元の失敗に付く「再試行」が、この知らせに付かないようにする。
      // 復元の確認待ちなら、失敗後の再試行に使うので複製を残す。
      if (_prepared == null) unawaited(_discardSource());
      setState(() {
        _invalid = false;
        _status = null;
        _error = l10n.libraryBackupAuthRequired;
      });
    }
    return authenticated;
  }

  Future<void> _export() async {
    if (_busy || _confirming) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _confirming = true);
    var confirmed = false;
    try {
      confirmed = await _confirmExport(l10n);
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
    if (!confirmed || !mounted) return;
    unawaited(_discardSource());
    _begin(l10n.libraryBackupCreating);
    final cancellation = _cancellation!;
    LibraryBackupService? service;
    File? archive;
    Uri? folder;
    ExternalStorageService? external;
    var missingRecords = 0;
    try {
      final backupService = await ref.read(libraryBackupServiceProvider.future);
      service = backupService;
      final completedArchive = await backupService.createBackup(
        cancellation: cancellation,
        onProgress: _progress,
        onMissingRecords: (count) => missingRecords = count,
      );
      archive = completedArchive;
      cancellation.check();
      if (!mounted) return;
      final name =
          'CharmShelf-${DateFormat('yyyyMMdd-HHmmss').format(DateTime.now())}-${const Uuid().v4()}.tagshelf';
      if (Platform.isAndroid || Platform.isIOS) {
        final externalStorage = await ref.read(
          externalStorageServiceProvider.future,
        );
        external = externalStorage;
        final chosenFolder = await externalStorage.pickFolder(
          persistAccess: false,
        );
        folder = chosenFolder;
        if (chosenFolder == null) {
          _status = null;
          return;
        }
        cancellation.check();
        if (!mounted) return;
        setState(() {
          _canCancel = false;
          _status = l10n.libraryBackupSaving;
          _total = 0;
        });
        await LibraryBackupDestination.save(
          archive: completedArchive,
          folder: chosenFolder,
          fileName: name,
          externalStorage: externalStorage,
        );
      } else {
        final directory = await FilePicker.getDirectoryPath(
          dialogTitle: l10n.libraryBackupChooseDestination,
        );
        if (directory == null) {
          _status = null;
          return;
        }
        cancellation.check();
        if (!mounted) return;
        setState(() {
          _canCancel = false;
          _status = l10n.libraryBackupSaving;
          _total = 0;
        });
        await LibraryBackupDestination.save(
          archive: completedArchive,
          folder: Uri.directory(directory),
          fileName: name,
        );
      }
      if (mounted) {
        final now = DateTime.now();
        _savedAt = now;
        try {
          final prefs = await ref.read(sharedPreferencesProvider.future);
          await prefs.setInt(savedAtKey, now.millisecondsSinceEpoch);
        } catch (_) {
          // Export succeeded independently of the local date preference.
        }
      }
      if (mounted) {
        setState(() {
          _status = missingRecords > 0
              ? l10n.libraryBackupCompletedWithMissing(missingRecords)
              : l10n.libraryBackupCompleted;
        });
      }
    } on LibraryBackupCancelled {
      if (mounted) {
        setState(() {
          _status = null;
        });
      }
    } catch (error, stack) {
      AppLogger.e(
        LogTag.storage,
        'Portable library backup failed',
        error,
        stack,
      );
      if (mounted) {
        setState(() {
          _error = switch (error) {
            LibraryBackupInconsistent() => l10n.libraryBackupInconsistent,
            FormatException(:final message)
                when message.startsWith('External references') =>
              l10n.libraryBackupExternal,
            _ => l10n.libraryBackupFailed,
          };
          _status = null;
        });
      }
    } finally {
      try {
        if (folder != null && (Platform.isIOS || Platform.isAndroid)) {
          await external?.releaseTemporaryFolder(folder);
        }
        if (archive != null) await service?.disposeExport(archive);
      } catch (error, stack) {
        AppLogger.e(
          LogTag.storage,
          'Backup temporary cleanup failed',
          error,
          stack,
        );
        if (mounted) {
          setState(() {
            _error = l10n.libraryBackupFailed;
          });
        }
      } finally {
        _finish();
      }
    }
  }

  Future<void> _chooseRestore({File? source}) async {
    if (_busy || _confirming) return;
    final l10n = AppLocalizations.of(context)!;
    _begin(l10n.libraryBackupValidating);
    try {
      var selected = source;
      if (selected == null) {
        final copies = await ref.read(libraryBackupPickerCopiesProvider.future);
        final selection = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['tagshelf'],
        );
        if (selection == null) {
          _status = null;
          return;
        }
        final path = selection.path;
        if (path == null) {
          throw const FileSystemException('Backup file could not be opened');
        }
        selected = File(path);
        await _discardSource();
        _pickerCopies = copies;
        _restoreSource = selected;
      }
      final service = await ref.read(libraryBackupServiceProvider.future);
      _restoreSource = selected;
      final prepared = await service.prepareRestore(
        selected,
        cancellation: _cancellation,
        onProgress: _progress,
      );
      if (!mounted) {
        await prepared.dispose();
        return;
      }
      await _prepared?.dispose();
      setState(() {
        _prepared = prepared;
        _restoreSource = selected;
        _status = null;
        _invalid = false;
      });
    } on LibraryBackupCancelled {
      if (mounted) {
        setState(() {
          _status = null;
        });
      }
    } catch (error, stack) {
      AppLogger.e(
        LogTag.storage,
        'Portable backup validation failed',
        error,
        stack,
      );
      if (mounted) {
        setState(() {
          _error = switch (error) {
            LibraryBackupNewerVersion() => l10n.libraryBackupNewerVersion,
            FormatException() => l10n.libraryBackupInvalid,
            _ => l10n.libraryBackupFailed,
          };
          _status = null;
          // Reading the same file again would fail the same way.
          _invalid =
              error is FormatException || error is LibraryBackupNewerVersion;
        });
      }
    } finally {
      await _discardUnusedSource();
      _finish();
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    final prepared = _prepared;
    if (prepared == null) return;
    final l10n = AppLocalizations.of(context)!;
    final folderName = l10n.libraryBackupFolderName(
      DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
          .format(prepared.createdAt.toLocal()),
    );
    _begin(l10n.libraryBackupRestoring);
    var restored = false;
    try {
      final service = await ref.read(libraryBackupServiceProvider.future);
      final result = await service.restore(
        prepared,
        cancellation: _cancellation,
        folderName: folderName,
      );
      restored = true;
      final discarded = await _discardSource();
      if (mounted) {
        setState(() {
          _showLibrary = true;
          _status = [
            l10n.libraryBackupRestoreCompleted(
              result.addedItems,
              result.skippedItems,
            ),
            if (result.unregisteredFiles > 0)
              l10n.libraryBackupRestoreUnregistered(result.unregisteredFiles),
          ].join('\n');
          _error = result.cleanupIncomplete || !discarded
              ? l10n.libraryBackupCleanupIncomplete
              : null;
        });
      }
    } on LibraryBackupCancelled {
      if (mounted) {
        setState(() {
          _status = null;
        });
      }
    } catch (error, stack) {
      AppLogger.e(
        LogTag.storage,
        'Portable library restore failed',
        error,
        stack,
      );
      if (mounted) {
        setState(() {
          _error = error is LibraryRestoreConflict
              ? _conflictMessage(l10n, error)
              : l10n.libraryBackupFailed;
          _status = null;
          _invalid = false;
        });
      }
    } finally {
      try {
        if (!restored) await prepared.dispose();
      } catch (error, stack) {
        AppLogger.e(
          LogTag.storage,
          'Restore temporary cleanup failed',
          error,
          stack,
        );
        if (mounted) {
          setState(() {
            _error = l10n.libraryBackupFailed;
          });
        }
      } finally {
        if (mounted) {
          setState(() {
            _prepared = null;
          });
        }
        await _discardUnusedSource();
        _finish();
      }
    }
  }

  /// Says what to clear before retrying. Hidden items are named only while
  /// hidden content is being shown.
  String _conflictMessage(
    AppLocalizations l10n,
    LibraryRestoreConflict conflict,
  ) {
    const maxNames = 5;
    final showHidden = ref.read(secretModeProvider).value ?? false;
    final named = [
      for (final entry in conflict.entries)
        if (showHidden || !entry.isHidden) entry,
    ];
    final hidden = conflict.entries.length - named.length;
    return l10n.libraryBackupConflict(
      [
        for (final entry in named.take(maxNames))
          entry.isTrashed
              ? l10n.libraryBackupConflictTrashedItem(entry.name)
              : l10n.libraryBackupConflictItem(entry.name),
        if (named.length > maxNames)
          l10n.libraryBackupConflictMore(named.length - maxNames),
        if (hidden > 0) l10n.libraryBackupConflictHidden(hidden),
      ].join('\n'),
    );
  }

  Future<void> _cancelPreview() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context)!;
    _begin(l10n.libraryBackupValidating);
    try {
      await _prepared?.dispose();
      if (mounted) {
        setState(() {
          _prepared = null;
          _status = null;
          _error = null;
        });
      }
    } catch (error, stack) {
      AppLogger.e(
        LogTag.storage,
        'Backup preview cleanup failed',
        error,
        stack,
      );
      if (mounted) {
        setState(() {
          _error = l10n.libraryBackupFailed;
          _status = null;
        });
      }
    } finally {
      await _discardUnusedSource();
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final prepared = _prepared;
    final millis = ref
        .watch(sharedPreferencesProvider)
        .asData
        ?.value
        .getInt(savedAtKey);
    final saved =
        _savedAt ??
        (millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis));
    // Kept loaded so a restore conflict knows whether to name hidden items.
    ref.watch(secretModeProvider);

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: PremiumAppBar(titleText: l10n.libraryBackupTitle),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
          children: [
            if (prepared != null) ...[
              _buildRestorePreviewSection(
                context: context,
                prepared: prepared,
                colorScheme: colorScheme,
                textTheme: textTheme,
                l10n: l10n,
              ),
            ] else ...[
              // 保存前に対象と取り扱い上の注意を示す。
              _buildOverview(
                colorScheme: colorScheme,
                textTheme: textTheme,
                l10n: l10n,
              ),
              const SizedBox(height: 12),

              if (saved != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    l10n.shelfLastBackup(
                      DateFormat.yMMMd(
                        Localizations.localeOf(context).toLanguageTag(),
                      ).add_Hm().format(saved),
                    ),
                  ),
                ),
              // 2. メインアクション（保存 & 復元ボタン）
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy || _confirming ? null : _export,
                  icon: const Icon(Icons.save_alt_outlined),
                  label: Text(l10n.libraryBackupCreate),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy || _confirming ? null : _chooseRestore,
                  icon: const Icon(Icons.restore_outlined),
                  label: Text(l10n.libraryBackupChoose),
                ),
              ),
            ],

            // 進行中インジケータ（アクションの直下に配置）
            if (_busy) ...[
              const SizedBox(height: 12),
              _buildProgressCard(
                colorScheme: colorScheme,
                textTheme: textTheme,
                l10n: l10n,
              ),
            ],

            // 完了ステータス表示（アクションの直下に配置）
            if (_showLibrary && !_busy)
              TextButton.icon(
                onPressed: () {
                  ref.read(currentTabIndexProvider.notifier).goToLibrary();
                  Navigator.of(context).popUntil((route) => route.isFirst);
                },
                icon: const Icon(Icons.shelves),
                label: Text(l10n.shelfRestored(l10n.libraryTitle)),
              ),
            if (_status != null && !_busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer.withValues(
                        alpha: 0.35,
                      ),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(
                        color: colorScheme.primary.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outlined,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _status!,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // エラー表示（アクションの直下に配置）
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(
                        color: colorScheme.error.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_outlined,
                          color: colorScheme.error,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: colorScheme.onErrorContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // 不正ファイル時の再選択ボタン
            if (_invalid && !_busy)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: TextButton.icon(
                    onPressed: _chooseRestore,
                    icon: const Icon(Icons.folder_open_outlined),
                    label: Text(l10n.libraryBackupChoose),
                  ),
                ),
              ),

            // エラー時のリトライボタン
            if (_error != null &&
                !_invalid &&
                !_busy &&
                _restoreSource != null &&
                _prepared == null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: TextButton(
                    onPressed: () => _chooseRestore(source: _restoreSource),
                    child: Text(l10n.commonRetry),
                  ),
                ),
              ),

            // 通常モード時のみ、アクションの後に詳細ガイドを表示
            if (prepared == null) ...[
              const SizedBox(height: 16),

              // 3. バックアップに含まれるもの
              _buildIncludedSection(
                colorScheme: colorScheme,
                textTheme: textTheme,
                l10n: l10n,
              ),
              const SizedBox(height: 14),

              // 4. 初心者向け安心設計＆知っておきたい注意点
              _buildGuideSection(
                colorScheme: colorScheme,
                textTheme: textTheme,
                l10n: l10n,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOverview({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required AppLocalizations l10n,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.libraryBackupDescription, style: textTheme.bodyLarge),
        AppSpacing.gapVerticalMd,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.shield_outlined,
              size: AppIconSize.md,
              color: colorScheme.onSurface,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                l10n.libraryBackupPrivacy,
                style: textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// バックアップに含まれるもの
  Widget _buildIncludedSection({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required AppLocalizations l10n,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            l10n.libraryBackupIncludedTitle,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        Card(
          color: colorScheme.surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.radiusLg),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildIncludedItem(
                  icon: Icons.folder_open_outlined,
                  title: l10n.libraryBackupIncludedFilesTitle,
                  subtitle: l10n.libraryBackupIncludedFilesSubtitle,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
                const SizedBox(height: 8),
                _buildIncludedItem(
                  icon: Icons.sell_outlined,
                  iconWidget: const CharmIcon(),
                  title: l10n.libraryBackupIncludedCharmsTitle,
                  subtitle: l10n.libraryBackupIncludedCharmsSubtitle,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
                const SizedBox(height: 8),
                _buildIncludedItem(
                  icon: Icons.history_toggle_off_outlined,
                  title: l10n.libraryBackupIncludedStatusTitle,
                  subtitle: l10n.libraryBackupIncludedStatusSubtitle,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
                const SizedBox(height: 8),
                _buildIncludedItem(
                  icon: Icons.visibility_off_outlined,
                  title: l10n.libraryBackupIncludedHiddenTitle,
                  subtitle: l10n.libraryBackupIncludedHiddenSubtitle,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.remove_circle_outline_outlined,
                        size: 15,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.libraryBackupExcludedNotice,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIncludedItem({
    required IconData icon,
    Widget? iconWidget,
    required String title,
    required String subtitle,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTheme(
            data: IconThemeData(
              size: AppIconSize.lg,
              color: colorScheme.onSurfaceVariant,
            ),
            child: iconWidget ?? Icon(icon),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 復元先と保存時の注意
  Widget _buildGuideSection({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required AppLocalizations l10n,
  }) {
    return Column(
      children: [
        // 安心ポイントカード
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: colorScheme.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.shield_outlined,
                  color: Colors.white,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.libraryBackupSafetyTitle,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      l10n.libraryBackupSafetyDescription,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 注意点カード
        Card(
          color: colorScheme.surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.radiusLg),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          l10n.libraryBackupNoticeTitle,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _buildNoticeRow(
                  icon: Icons.sync_disabled_outlined,
                  text: l10n.libraryBackupNoticeManual,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
                const SizedBox(height: 6),
                _buildNoticeRow(
                  icon: Icons.link_off_outlined,
                  text: l10n.libraryBackupNoticeExternal,
                  colorScheme: colorScheme,
                  textTheme: textTheme,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNoticeRow({
    required IconData icon,
    required String text,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }

  /// 復元プレビュー画面（prepared != null）
  Widget _buildRestorePreviewSection({
    required BuildContext context,
    required PreparedLibraryBackup prepared,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required AppLocalizations l10n,
  }) {
    final folderName = l10n.libraryBackupFolderName(
      DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
          .format(prepared.createdAt.toLocal()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: colorScheme.surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.radiusLg),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Icon(
                        Icons.task_alt_outlined,
                        color: colorScheme.onPrimaryContainer,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.libraryBackupRestorePreview,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            l10n.libraryBackupRestorePreviewSubtitle,
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    Text(
                      l10n.libraryBackupMetricDate,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      DateFormat.yMMMd(
                        Localizations.localeOf(context).toLanguageTag(),
                      ).add_Hm().format(prepared.createdAt.toLocal()),
                      style: textTheme.bodyMedium,
                    ),
                  ],
                ),
                AppSpacing.gapVerticalSm,
                Text(
                  l10n.libraryBackupSummary(
                    prepared.fileCount,
                    prepared.tagCount,
                    _size(prepared.totalBytes),
                  ),
                  style: textTheme.titleMedium,
                ),
              ],
            ),
          ),
        ),
        AppSpacing.gapVerticalMd,

        // 復元先のフォルダ案内カード
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: colorScheme.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.create_new_folder_outlined,
                color: colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      folderName,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.libraryBackupRestoreExplanation,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _busy ? null : _restore,
            child: Text(l10n.libraryBackupRestoreConfirm),
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _busy ? null : _cancelPreview,
            child: Text(l10n.libraryBackupCancelPreview),
          ),
        ),
      ],
    );
  }

  /// 進行中カード
  Widget _buildProgressCard({
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required AppLocalizations l10n,
  }) {
    return Card(
      color: colorScheme.surfaceContainerHigh,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _status ?? '',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _total > 0 ? _completed / _total : null,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            if (_total > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '$_completed / $_total',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            if (_canCancel) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: () {
                  _cancellation?.isCancelled = true;
                  setState(() {
                    _canCancel = false;
                  });
                },
                child: Text(l10n.libraryBackupCancel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _size(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
}
