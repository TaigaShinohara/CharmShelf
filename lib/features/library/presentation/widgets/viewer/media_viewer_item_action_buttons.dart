import '../action_sheet/controllers/library_action_sheet_controller.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/viewer_source_context.dart';
import 'package:private_shelf/features/library/presentation/helpers/media_viewer_action_helper.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/media_item_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/media_viewer_view_model.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/icon/charm_icon.dart';

/// 閲覧画面のファイル操作（リスト・情報・サムネイル・お気に入り・その他）。
class MediaViewerItemActionButtons extends ConsumerWidget {
  final MediaItem item;
  final ViewerSourceContext? sourceContext;
  final VoidCallback onBackToCatalogContents;
  final bool expanded;

  const MediaViewerItemActionButtons({
    super.key,
    required this.item,
    required this.sourceContext,
    required this.onBackToCatalogContents,
    this.expanded = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final asyncItem = ref.watch(mediaItemProvider(item.id));
    final currentItemDetail =
        asyncItem.asData?.value ?? asyncItem.value ?? item;
    final linkedCollection = currentItemDetail.collection.value;
    final directCollection = ref
        .watch(collectionNotifierProvider(item.path))
        .asData
        ?.value;
    final latestCollection =
        MediaViewerActionHelper.resolveWorkCollectionForItem(
          item,
          linkedCollection: linkedCollection,
          directCollection: directCollection,
        );
    final isFav = latestCollection?.isFavorite ?? false;
    final work = MediaViewerActionHelper.watchWork(ref, currentItemDetail);
    void showInfo() =>
        MediaViewerActionHelper.showItemInfo(context, currentItemDetail);

    return Row(
      mainAxisAlignment: expanded
          ? MainAxisAlignment.spaceEvenly
          : MainAxisAlignment.start,
      mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (sourceContext?.kind == ViewerSourceKind.catalog)
          IconButton(
            key: const ValueKey('viewer-back-to-catalog-contents'),
            icon: const Icon(Icons.view_list_outlined),
            tooltip: l10n.viewerBackToCatalogContents,
            onPressed: onBackToCatalogContents,
          ),
        // 画面を広く使う閲覧では、下がっているチャーム自体が入口になる。
        // 情報は、作品があるときはその他の操作へ。
        if (work != null && expanded)
          IconButton(
            key: const ValueKey('viewer-charm'),
            icon: const CharmIcon(),
            tooltip: l10n.shelfCharmTarget(work.alias ?? work.title),
            onPressed: () =>
                LibraryActionSheetController(ref)
                    .showTagDialog(context, work, besideWork: true),
          )
        else if (work == null)
          IconButton(
            key: const ValueKey('viewer-file-info'),
            icon: const Icon(Icons.info_outline),
            tooltip: l10n.viewerShowInfo,
            onPressed: showInfo,
          ),
        if (item.isVideo)
          IconButton(
            icon: const Icon(Icons.center_focus_weak_outlined),
            tooltip: l10n.viewerSetThumbnail,
            onPressed: () => MediaViewerActionHelper.showThumbnailOptions(
              context,
              ref,
              item,
            ),
          ),
        if (latestCollection == null && !item.requiresSourceAccess)
          IconButton(
            tooltip: currentItemDetail.isFavorite
                ? l10n.shelfFileUnfav
                : l10n.shelfFileFav,
            icon: Icon(
              currentItemDetail.isFavorite
                  ? Icons.favorite
                  : Icons.favorite_border,
            ),
            onPressed: () =>
                LibraryActionSheetController(ref)
                    .toggleItemFavorite(context, currentItemDetail),
          ),
        if (latestCollection != null)
          IconButton(
            tooltip: isFav
                ? l10n.settingsCollectionUnfavorite
                : l10n.settingsCollectionFavorite,
            icon: Icon(
              isFav ? Icons.favorite : Icons.favorite_border,
              color: isFav ? Theme.of(context).colorScheme.error : null,
            ),
            onPressed: () async {
              await ref
                  .read(mediaViewerViewModelProvider.notifier)
                  .toggleFavorite(latestCollection, item);
            },
          ),
        IconButton(
          tooltip: l10n.libraryMoreActions,
          icon: const Icon(Icons.more_vert_outlined),
          onPressed: () => MediaViewerActionHelper.showViewerActions(
            context,
            ref,
            currentItemDetail,
            onShowInfo: work == null ? null : showInfo,
          ),
        ),
      ],
    );
  }
}
