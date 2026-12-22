import 'package:private_shelf/core/feedback/snackbar_service.dart';
import 'package:private_shelf/core/feedback/snackbar_config.dart';

import 'dart:io';

import '../../../library/data/repositories/viewing_history_repository.dart';

import 'recent_history_widgets.dart';
import '../../../library/presentation/widgets/work_artwork.dart';
import 'recent_collection_card.dart';
import '../../../library/presentation/widgets/file_action_sheet.dart';
import '../../../../shared/widgets/sheets/app_bottom_sheet.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/providers/path_provider.dart';
import '../../../library/presentation/helpers/catalog_navigation_helper.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../gen_l10n/app_localizations.dart';
import '../../../library/domain/models/media_item.dart';
import '../../../library/domain/models/recently_opened_file.dart';

import '../../../library/presentation/providers/external_thumbnail_provider.dart';
import '../../../library/presentation/providers/player_notifier.dart';
import '../../../library/presentation/providers/secret_mode_provider.dart';
import '../../../library/presentation/providers/viewing_history_provider.dart';
import '../../../settings/presentation/providers/privacy_settings_provider.dart';

// One undo slot per app session, scoped to the exact file.
final _previousPosition = Provider((ref) => <String, ReadingProgress>{});

enum _PositionChange { restart, restore }

class LastOpenedFileCard extends ConsumerStatefulWidget {
  const LastOpenedFileCard({super.key, required this.entry});
  final RecentlyOpenedFile entry;

  MediaItem get item => entry.item;

  @override
  ConsumerState<LastOpenedFileCard> createState() => _LastOpenedFileCardState();
}

class _LastOpenedFileCardState extends ConsumerState<LastOpenedFileCard> {
  bool _opening = false;

  Future<void> _open({_PositionChange? change}) async {
    if (_opening) return;
    final requestedUid = widget.item.uid;
    setState(() => _opening = true);
    try {
      final repository = await ref.read(
        viewingHistoryRepositoryProvider.future,
      );
      if (!mounted) return;
      final hidden = ref.read(secretModeProvider).value ?? false;
      final item = await repository.resolve(
        requestedUid ?? '',
        sourceType: MediaSourceType.localCopy,
        includeHidden: hidden,
      );
      if (!mounted) return;
      // A lock change while the asynchronous check runs invalidates it.
      if (hidden != (ref.read(secretModeProvider).value ?? false)) {
        return;
      }
      if (item == null) {
        _unavailable();
        return;
      }
      final undo = ref.read(_previousPosition);
      final previous = undo[item.uid];
      if (change != null) {
        final progress = await repository.progress(
          item,
          File(p.join(ref.read(appDocumentsPathSyncProvider), item.path)),
        );
        if (!mounted ||
            progress == null ||
            hidden != (ref.read(secretModeProvider).value ?? false)) {
          return;
        }
        if (change == _PositionChange.restart) {
          if (progress.page == null && progress.seconds == null) return;
          await progress.writePosition();
          undo
            ..clear()
            ..[item.uid!] = progress;
        } else {
          if (previous == null || previous.identity != progress.identity) {
            undo.remove(item.uid);
            _unavailable();
            return;
          }
          await progress.writePosition(
            page: previous.page,
            seconds: previous.seconds,
          );
          undo.remove(item.uid);
        }
        if (!mounted ||
            hidden != (ref.read(secretModeProvider).value ?? false)) {
          return;
        }
      }
      final player = ref.read(playerNotifierProvider);
      if (player.currentItem?.uid == item.uid && player.currentItem != null) {
        if (change != null) {
          await ref
              .read(playerNotifierProvider.notifier)
              .seekToPosition(
                Duration(
                  seconds: change == _PositionChange.restart
                      ? 0
                      : previous?.seconds ?? 0,
                ),
              );
          if (!mounted) return;
        }
        ref.read(playerNotifierProvider.notifier).expand();
      } else {
        await openShelfFile(context, ref, item);
      }
    } catch (_) {
      if (mounted) _unavailable();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _showActions() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final hidden = ref.read(secretModeProvider).value ?? false;
      final repository = await ref.read(
        viewingHistoryRepositoryProvider.future,
      );
      final item = await repository.resolve(
        widget.item.uid ?? '',
        sourceType: MediaSourceType.localCopy,
        includeHidden: hidden,
      );
      if (!mounted || hidden != (ref.read(secretModeProvider).value ?? false)) {
        return;
      }
      if (item == null) {
        _unavailable();
        return;
      }
      final change = await showAppBottomSheet<_PositionChange>(
        context,
        showCloseButton: true,
        child: Builder(
          builder: (sheet) => FileActionSheet(
            item: item,
            onRestart: widget.entry.hasProgress
                ? () => Navigator.pop(sheet, _PositionChange.restart)
                : null,
            onRestorePosition: ref.read(_previousPosition).containsKey(item.uid)
                ? () => Navigator.pop(sheet, _PositionChange.restore)
                : null,
          ),
        ),
      );
      if (change != null && mounted) {
        _opening = false;
        await _open(change: change);
      }
    } catch (_) {
      if (mounted) _unavailable();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _unavailable() {
    ref.invalidate(recentlyOpenedFilesProvider);
    ref.invalidate(recentFilesHistoryProvider);
    showAppSnackBar(
      context,
      message: AppLocalizations.of(context)!.homeRecentUnavailable,
      type: SnackBarType.warning,
    );
  }

  @override
  Widget build(BuildContext context) {
    final filename = p.basename(widget.item.path);
    final name = p.basenameWithoutExtension(filename);
    final extension = p.extension(filename).replaceFirst('.', '').toUpperCase();
    final catalog = widget.entry.catalog;
    final alias = catalog?.alias?.trim() ?? '';
    final isFileCatalog = catalog?.path == widget.item.path;
    final title = isFileCatalog && alias.isNotEmpty ? alias : name;
    final catalogName = catalog == null
        ? ''
        : alias.isNotEmpty
        ? alias
        : catalog.title;
    final duplicateName =
        catalogName == title || catalogName == filename || catalogName == name;
    Widget card(String label) => RecentHistoryCard(
      title: title,
      subtitle: isFileCatalog || duplicateName ? '' : catalogName,
      metadata: label,

      preview: widget.item.isVideo || widget.item.isAudio
          ? SizedBox.expand(
              key: const ValueKey('home-recent-preview'),
              child: WorkArtwork(
                item: widget.item,
                catalog: catalog,
                onShelf: true,
                iconSize: 48,
              ),
            )
          : catalog != null &&
                widget.item.isPdf &&
                !catalog.isExternal &&
                !catalog.isHidden
          ? ShelfCover(collection: catalog)
          : _RecentFilePreview(item: widget.item),
      tapKey: const ValueKey('home-open-recent'),
      onTap: _opening ? null : _open,
      onActions: _opening ? null : _showActions,
    );
    if (!widget.entry.hasProgress) return card(extension);
    final l = AppLocalizations.of(context)!;
    return FutureBuilder<ReadingProgress?>(
      future: loadReadingProgress(
        ref.watch(viewingHistoryRepositoryProvider.future),
        widget.item,
        File(p.join(ref.watch(appDocumentsPathSyncProvider), widget.item.path)),
      ),
      builder: (context, snapshot) {
        final page = snapshot.data?.page;
        final seconds = snapshot.data?.seconds;
        if (page == null && seconds == null) return card(extension);
        return card(
          page != null
              ? l.shelfPage(page)
              : l.shelfTime(
                  '${seconds! ~/ 60}:${(seconds % 60).toString().padLeft(2, "0")}',
                ),
        );
      },
    );
  }
}

class _RecentFilePreview extends ConsumerWidget {
  const _RecentFilePreview({required this.item});

  final MediaItem item;

  static const _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.bmp',
    '.webp',
    '.heic',
    '.heif',
    '.tif',
    '.tiff',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final hidePicture = ref.watch(
      privacySettingsNotifierProvider.select(
        (settings) => settings.value?.useSecretThumbnailMode ?? true,
      ),
    );
    final picture = hidePicture ? null : _picture(context, ref);

    return ColoredBox(
      key: const ValueKey('home-recent-preview'),
      color: scheme.surfaceContainerHighest,
      child: SizedBox.expand(child: picture ?? _fallback(context)),
    );
  }

  Widget? _picture(BuildContext context, WidgetRef ref) {
    final relativePath = item.thumbnailPath?.isNotEmpty == true
        ? item.thumbnailPath
        : item.isImage && item.sourceType != MediaSourceType.externalReference
        ? item.path
        : null;
    if (relativePath != null) {
      return _localPicture(context, ref, relativePath);
    }
    if (item.sourceType == MediaSourceType.externalReference &&
        item.type == MediaType.file &&
        (item.isImage || item.isVideo)) {
      return _externalPicture(context, ref);
    }
    return null;
  }

  Widget _localPicture(
    BuildContext context,
    WidgetRef ref,
    String relativePath,
  ) {
    final docsPath = ref.watch(appDocumentsPathSyncProvider);
    final file = File(p.join(docsPath, relativePath));
    final ext = p.extension(file.path).toLowerCase();
    if (!_imageExtensions.contains(ext)) {
      return _fallback(context);
    }
    return Image.file(
      file,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      cacheWidth: 512,
      errorBuilder: (context, error, stackTrace) => _fallback(context),
    );
  }

  Widget _externalPicture(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(externalThumbnailProvider(item));
    return bytes.when(
      data: (data) {
        if (data == null || data.isEmpty) return _fallback(context);
        return Image.memory(
          data,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 512,
          errorBuilder: (context, error, stackTrace) => _fallback(context),
        );
      },
      loading: () => _fallback(context),
      error: (error, stackTrace) => _fallback(context),
    );
  }

  Widget _fallback(BuildContext context) {
    return Icon(
      _iconFor(item),
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      size: AppIconSize.xxl,
    );
  }

  IconData _iconFor(MediaItem item) {
    if (item.type == MediaType.folder) return Icons.folder_outlined;
    if (item.isVideo) return Icons.movie_outlined;
    if (item.isAudio) return Icons.audiotrack_outlined;
    if (item.isImage) return Icons.image_outlined;
    if (item.isDocument) return Icons.description_outlined;
    return Icons.insert_drive_file_outlined;
  }
}
