import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/providers/path_provider.dart';
import '../../../home/presentation/widgets/recent_collection_card.dart';
import '../../../settings/presentation/providers/privacy_settings_provider.dart';
import '../../domain/models/collection.dart';
import '../../domain/models/media_item.dart';
import '../providers/collection_provider.dart';

String workTitle(MediaItem item, [MediaCollection? work]) {
  final alias = work?.alias?.trim();
  if (work?.path == item.path && alias != null && alias.isNotEmpty) {
    return alias;
  }
  final filename = p.basename(item.path);
  final title = work?.title.trim();
  if (work?.path == item.path &&
      title != null &&
      title.isNotEmpty &&
      title != filename) {
    return title;
  }
  return p.basenameWithoutExtension(filename).replaceAll('_', ' ');
}

/// Shared by the player, its collapsed state and the history card.
class WorkArtwork extends ConsumerWidget {
  const WorkArtwork({
    super.key,
    required this.item,
    this.catalog,
    this.iconSize = 24,
    this.onShelf = false,
  });
  final MediaItem item;
  final MediaCollection? catalog;
  final double iconSize;
  final bool onShelf;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = Center(
      child: Icon(
        item.isVideo ? Icons.videocam_outlined : Icons.music_note_outlined,
        size: iconSize,
      ),
    );
    if ((ref
                .watch(privacySettingsNotifierProvider)
                .value
                ?.useSecretThumbnailMode ??
            true) ||
        item.isHidden ||
        item.isTrashed ||
        item.isArchived ||
        item.requiresSourceAccess) {
      return fallback;
    }
    final own = item.collection.value;
    final work =
        catalog ??
        (own?.isCatalog == true
            ? own
            : item.parentPath == null
            ? null
            : ref
                  .watch(parentCatalogProvider(parentPath: item.parentPath))
                  .asData
                  ?.value);
    if (work != null &&
        (work.isHidden ||
            work.isArchived ||
            work.isTrashed ||
            work.isExternal)) {
      return fallback;
    }
    final manual = work?.coverImagePath?.isNotEmpty == true;
    // Never substitute a random frame for the chosen video cover on Home.
    if (onShelf && item.isVideo && !manual) return fallback;
    final jacket = work == null
        ? fallback
        : ShelfCover(collection: work, placeholder: fallback);
    final path = item.thumbnailPath;
    if (manual ||
        path == null ||
        path.isEmpty ||
        p.isAbsolute(path) ||
        p.split(path).contains('..') ||
        !{
          '.jpg',
          '.jpeg',
          '.png',
          '.webp',
          '.heic',
          '.gif',
        }.contains(p.extension(path).toLowerCase())) {
      return jacket;
    }
    final docs = ref.watch(appDocumentsPathSyncProvider);
    return Image.file(
      File(p.join(docs, path)),
      fit: BoxFit.cover,
      cacheWidth: iconSize > 30 ? 768 : 256,
      errorBuilder: (_, _, _) => jacket,
    );
  }
}
