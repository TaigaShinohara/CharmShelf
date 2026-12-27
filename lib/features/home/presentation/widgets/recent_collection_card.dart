import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/providers/path_provider.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../library/domain/models/collection.dart';
import '../../../library/presentation/providers/collection_cover_thumbnail_provider.dart';
import '../../../settings/presentation/providers/privacy_settings_provider.dart';
import '../../../../shared/widgets/tag/app_tag.dart';
import '../../../library/presentation/styles/tag_styles.dart';
import 'recent_history_widgets.dart';

class RecentCollectionCard extends ConsumerWidget {
  const RecentCollectionCard({
    super.key,
    required this.collection,
    required this.onTap,
    required this.onActions,
  });
  final MediaCollection collection;
  final VoidCallback onTap;
  final VoidCallback onActions;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alias = collection.alias?.trim() ?? '';
    // 見本を隠す設定では、作品の中身が伝わるチャームも出さない。
    final private =
        ref
            .watch(privacySettingsNotifierProvider)
            .value
            ?.useSecretThumbnailMode ??
        true;
    return RecentHistoryCard(
      title: alias.isEmpty ? collection.title : alias,
      subtitle: alias.isEmpty || alias == collection.title
          ? ''
          : collection.title,
      preview: ShelfCover(collection: collection),
      onTap: onTap,
      onActions: onActions,
      charms: [
        if (!private && collection.tags.isLoaded)
          for (final tag in collection.tags.where((t) => !t.isHidden).take(4))
            AppTag(
              label: tag.name,
              size: AppTagSize.medium,
              color: tag.getEffectiveColor(context, null),
            ),
      ],
      badges: [
        if (collection.isHidden)
          const _Badge(icon: Icons.visibility_off_outlined),
        if (collection.isFavorite) const _Badge(icon: Icons.favorite_outlined),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon});
  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.all(2),
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: 16),
  );
}

class ShelfCover extends ConsumerWidget {
  const ShelfCover({super.key, required this.collection, this.placeholder});
  final Widget? placeholder;
  final MediaCollection collection;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden =
        ref
            .watch(privacySettingsNotifierProvider)
            .value
            ?.useSecretThumbnailMode ??
        true;
    final fallback =
        placeholder ??
        ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(
            child: Icon(Icons.shelves, size: AppIconSize.xxl),
          ),
        );
    var preview = fallback;
    if (!hidden) {
      final cover = ref
          .watch(collectionCoverThumbnailProvider(collection))
          .value;
      if (cover is FileCoverData) {
        final docs = ref.watch(appDocumentsPathSyncProvider);
        preview = Image.file(
          File(p.join(docs, cover.relativePath)),
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 512,
          errorBuilder: (_, _, _) => fallback,
        );
      } else if (cover is MemoryCoverData) {
        preview = Image.memory(
          cover.bytes,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          cacheWidth: 512,
          errorBuilder: (_, _, _) => fallback,
        );
      }
    }

    return preview;
  }
}
