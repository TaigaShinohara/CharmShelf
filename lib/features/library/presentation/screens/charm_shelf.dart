import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:private_shelf/core/router/app_router.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/catalog_tile.dart';
import 'package:private_shelf/shared/widgets/tag/app_tag.dart';

import '../../data/repositories/media_repository_provider.dart';
import '../../domain/models/media_filter.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/tag.dart';
import '../../domain/models/viewer_source_context.dart';
import '../helpers/catalog_navigation_helper.dart';
import '../providers/tag_view_model.dart';
import '../styles/tag_styles.dart';
import '../widgets/tag_form_sheet.dart';

/// An independent query keeps the originating folder, filters and scroll intact.
final shelfCatalogsProvider = StreamProvider.autoDispose
    .family<List<MediaItem>, int?>((ref, tagId) async* {
      final repo = await ref.watch(mediaRepositoryProvider.future);
      if (!ref.mounted) return;
      yield* repo
          .watchAll(
            filter: MediaFilter(
              onlyCatalogs: true,
              sourceType: MediaSourceType.localCopy,
              tagIds: tagId == null ? null : [tagId],
            ),
          )
          .map(
            (items) => items.where(canBrowseCatalog).toList(growable: false),
          );
    });

bool canBrowseCatalog(MediaItem item) {
  final catalog = item.collection.value;
  return !item.isHidden &&
      !item.isArchived &&
      !item.isTrashed &&
      !item.isMissing &&
      catalog != null &&
      catalog.path == item.path &&
      catalog.isCatalog &&
      !catalog.isExternal &&
      !catalog.isHidden &&
      !catalog.isArchived &&
      !catalog.isTrashed;
}

Future<void> openShelfWork(
  BuildContext context,
  WidgetRef ref,
  MediaItem item,
) async {
  final repo = await ref.read(mediaRepositoryProvider.future);
  final current = (await repo.getById(item.id)).dataOrNull;
  final live = (await repo.getCollectionByPath(item.path)).dataOrNull;
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  if (live == null ||
      live.path != item.path ||
      live.id != item.collection.value?.id ||
      !live.isCatalog ||
      live.isExternal ||
      live.isHidden ||
      live.isArchived ||
      live.isTrashed ||
      current == null ||
      current.path != item.path ||
      (item.uid != null && current.uid != item.uid) ||
      current.isHidden ||
      current.isArchived ||
      current.isTrashed ||
      current.isMissing ||
      !canBrowseCatalog(item)) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.homeRecentUnavailable),
      ),
    );
    return;
  }
  if (item.type == MediaType.folder) {
    await openFolderCatalogViewer(
      context: context,
      ref: ref,
      folder: current,
      collection: live,
      visibleOnly: true,
      onEmpty: () => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.libraryNoItems)),
      ),
    );
  } else {
    await MediaViewerRoute(
      id: item.id,
      $extra: ViewerRouteArgs(
        initialItem: item,
        sourceContext: ViewerSourceContext.customList([item]),
      ),
    ).push<void>(context);
  }
}

void browseCharms(BuildContext context, [Tag? tag]) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => CharmShelfPage(initialId: tag?.id)),
  );
}

class CharmShelfPage extends ConsumerStatefulWidget {
  const CharmShelfPage({super.key, this.initialId});
  final int? initialId;
  @override
  ConsumerState<CharmShelfPage> createState() => _CharmShelfPageState();
}

class _CharmShelfPageState extends ConsumerState<CharmShelfPage> {
  int? get selected => widget.initialId;
  String query = '';
  final additional = <int>{};
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tags = ref.watch(visibleTagListProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.shelfExplore)),
      body: SafeArea(
        child: tags.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: TextButton(
              onPressed: () => ref.invalidate(tagListViewModelProvider),
              child: Text(l.commonRetry),
            ),
          ),
          data: (all) {
            final active = all.where((t) => t.id == selected).firstOrNull;
            if (active == null) {
              final matches = all
                  .where((t) => t.name.toLowerCase().contains(query))
                  .toList();
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (all.isNotEmpty)
                    TextField(
                      decoration: InputDecoration(
                        hintText: l.tagSearchHint,
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (v) =>
                          setState(() => query = v.toLowerCase().trim()),
                    ),
                  const SizedBox(height: 16),
                  if (matches.isEmpty)
                    Text(
                      all.isEmpty
                          ? l.tagEmptyGuideSubtitle
                          : l.tagNoTagsMessage,
                    ),
                  AppTagWrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      for (final tag in matches)
                        AppTag(
                          label: tag.name,
                          size: AppTagSize.large,
                          maxLines: null,
                          color: tag.getEffectiveColor(context, null),
                          onTap: () => browseCharms(context, tag),
                        ),
                    ],
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(l.tagCreate),
                    onPressed: () => showTagFormSheet(context),
                  ),
                ],
              );
            }
            final works = ref.watch(shelfCatalogsProvider(active.id));
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Flexible(
                        child: AppTag(
                          label: active.name,
                          size: AppTagSize.large,
                          maxLines: 2,
                          color: active.getEffectiveColor(context, null),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(l.shelfAcross)),
                    ],
                  ),
                ),
                Expanded(
                  child: works.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (_, _) => Center(
                      child: TextButton(
                        onPressed: () =>
                            ref.invalidate(shelfCatalogsProvider(active.id)),
                        child: Text(l.commonRetry),
                      ),
                    ),
                    data: (available) {
                      final eligible = {
                        for (final work in available)
                          if (work.collection.value!.tags.isLoaded)
                            for (final tag in work.collection.value!.tags)
                              if (!tag.isHidden) tag.id,
                      };
                      final choices = all
                          .where(
                            (t) =>
                                t.id != active.id &&
                                eligible.contains(t.id) &&
                                !t.isHidden,
                          )
                          .toList();
                      final filters = additional.intersection(
                        choices.map((t) => t.id).toSet(),
                      );
                      final items = available.where((item) {
                        final tags = item.collection.value!.tags;
                        return filters.isEmpty ||
                            (tags.isLoaded &&
                                tags
                                    .map((t) => t.id)
                                    .toSet()
                                    .containsAll(filters));
                      }).toList();
                      return ListView.builder(
                        itemCount: items.length + 1,
                        itemBuilder: (context, row) {
                          if (row == 0) {
                            return Column(
                              children: [
                                if (choices.isNotEmpty) ...[
                                  Text(l.shelfMatchAll),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (final t in choices)
                                          Padding(
                                            padding: const EdgeInsets.all(4),
                                            child: FilterChip(
                                              label: Text(t.name),
                                              selected: filters.contains(t.id),
                                              onSelected: (value) =>
                                                  setState(() {
                                                    if (value) {
                                                      additional.add(t.id);
                                                    } else {
                                                      additional.remove(t.id);
                                                    }
                                                  }),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                                if (items.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(l.shelfNoMatches),
                                  )
                                else
                                  TextButton.icon(
                                    icon: const Icon(Icons.shuffle),
                                    label: Text(l.shelfChoose),
                                    onPressed: () => openShelfWork(
                                      context,
                                      ref,
                                      items[Random.secure().nextInt(
                                        items.length,
                                      )],
                                    ),
                                  ),
                              ],
                            );
                          }
                          final index = row - 1;
                          final item = items[index];
                          final c = item.collection.value!;
                          return CatalogTile(
                            path: c.path,
                            title: c.title,
                            alias: c.alias,
                            item: item,
                            coverImagePath: c.coverImagePath,
                            isFavorite: c.isFavorite,
                            tier: c.mediaTier,
                            onTap: () => openShelfWork(context, ref, item),
                            onBrowseTag: (tag) {
                              if (tag.id != active.id) {
                                browseCharms(context, tag);
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
