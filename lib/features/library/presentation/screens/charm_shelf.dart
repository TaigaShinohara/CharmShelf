import '../../domain/models/collection.dart';

import 'package:private_shelf/shared/widgets/app_bar/premium_app_bar.dart';

import 'dart:math';

import 'archive_screen.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/features/home/presentation/widgets/recent_collection_card.dart';
import 'package:private_shelf/shared/widgets/sheets/app_bottom_sheet.dart';

import '../widgets/collection_action_sheet.dart';
import '../widgets/action_sheet/controllers/library_action_sheet_controller.dart';

import 'package:private_shelf/shared/widgets/tag/app_tag.dart';

import '../../data/repositories/media_repository_provider.dart';
import '../../domain/models/media_filter.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/tag.dart';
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

/// 棚の作品に付いているチャーム。よく付けているものから並べる。
final shelfCharmsProvider = Provider.autoDispose<List<CharmCount>>((ref) {
  final works = ref.watch(shelfCatalogsProvider(null)).asData?.value ?? [];
  return countCharms([
    for (final work in works)
      if (work.collection.value!.tags.isLoaded) work.collection.value!.tags,
  ]);
});

/// この一か月に開いた作品に、二つ以上共通するチャーム。
/// 棚全体の多い順とは別に、いまの好みを映す。
final recentCharmsProvider = Provider.autoDispose<List<CharmCount>>((ref) {
  final works = ref.watch(shelfCatalogsProvider(null)).asData?.value ?? [];
  final since = DateTime.now().subtract(const Duration(days: 30));
  return countCharms([
    for (final work in works)
      if (work.collection.value!.lastViewedAt?.isAfter(since) == true &&
          work.collection.value!.tags.isLoaded)
        work.collection.value!.tags,
  ]).where((charm) => charm.count > 1).take(3).toList();
});

typedef CharmCount = ({Tag tag, int count});

List<CharmCount> countCharms(Iterable<Iterable<Tag>> works) {
  final tags = <int, Tag>{};
  final counts = <int, int>{};
  for (final charms in works) {
    for (final tag in charms) {
      if (tag.isHidden) continue;
      tags[tag.id] = tag;
      counts[tag.id] = (counts[tag.id] ?? 0) + 1;
    }
  }
  return [for (final tag in tags.values) (tag: tag, count: counts[tag.id]!)]
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : a.tag.name.compareTo(b.tag.name);
    });
}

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
  MediaItem item, {
  MediaCollection? expected,
}) async {
  final repo = await ref.read(mediaRepositoryProvider.future);
  final current = (await repo.getById(item.id)).dataOrNull;
  final live = (await repo.getCollectionByPath(item.path)).dataOrNull;
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  if (live == null ||
      live.path != item.path ||
      live.id != (expected ?? item.collection.value)?.id ||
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
      (expected == null && !canBrowseCatalog(item))) {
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
    await openShelfFile(context, ref, current);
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
  bool choosing = false;
  final additional = <int>{};
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tags = ref.watch(visibleTagListProvider);
    final charm = tags.asData?.value.where((t) => t.id == selected).firstOrNull;
    return Scaffold(
      appBar: PremiumAppBar(
        titleText: charm == null
            ? l.shelfExplore
            : l.shelfCharmTitle(charm.name),
      ),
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
              final shelf = ref.watch(shelfCharmsProvider);
              final order = {
                for (final (i, entry) in shelf.indexed) entry.tag.id: i,
              };
              final counts = {
                for (final entry in shelf) entry.tag.id: entry.count,
              };
              final lately = query.isEmpty
                  ? ref.watch(recentCharmsProvider)
                  : const <CharmCount>[];
              // よく付けているチャームを先に。自分の好みがそのまま並ぶ。
              final matches =
                  all
                      .where((t) => t.name.toLowerCase().contains(query))
                      .toList()
                    ..sort((a, b) {
                      final byUse = (order[a.id] ?? order.length).compareTo(
                        order[b.id] ?? order.length,
                      );
                      return byUse != 0 ? byUse : a.name.compareTo(b.name);
                    });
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
                  if (lately.isNotEmpty) ...[
                    _CharmHeading(l.shelfLately),
                    AppTagWrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        for (final (:tag, count: _) in lately)
                          AppTag(
                            label: tag.name,
                            size: AppTagSize.xLarge,
                            maxLines: null,
                            color: tag.getEffectiveColor(context, null),
                            onTap: () => browseCharms(context, tag),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _CharmHeading(l.shelfAllCharms),
                  ],
                  AppTagWrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      for (final tag in matches)
                        AppTag(
                          label: tag.name,
                          size: AppTagSize.large,
                          maxLines: null,
                          count: '${counts[tag.id] ?? 0}',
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
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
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
                      if (works.asData?.value.length case final count?
                          when count > 0)
                        Text(
                          l.shelfWorks(count),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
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
                      final filters = available.length <= 1
                          ? <int>{}
                          : additional.intersection(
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
                      final scale =
                          MediaQuery.textScalerOf(context).scale(16) / 16;
                      final picking =
                          choosing && items.isEmpty && filters.isEmpty;
                      final display = picking
                          ? (ref
                                    .watch(shelfCatalogsProvider(null))
                                    .asData
                                    ?.value ??
                                <MediaItem>[])
                          : items;
                      return CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (picking)
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => choosing = false),
                                    child: Text(l.commonCancel),
                                  ),
                                if (available.length > 1 &&
                                    choices.isNotEmpty) ...[
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      8,
                                      16,
                                      0,
                                    ),
                                    child: Text(
                                      l.shelfNarrow,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge,
                                    ),
                                  ),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: AppTagWrap(
                                      children: [
                                        for (final t in choices)
                                          AppTag(
                                            label: t.name,
                                            size: AppTagSize.large,
                                            color: t.getEffectiveColor(
                                              context,
                                              null,
                                            ),
                                            isSelected: filters.contains(t.id),
                                            onTap: () => setState(() {
                                              if (!additional.remove(t.id)) {
                                                additional.add(t.id);
                                              }
                                            }),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                                if (items.isEmpty &&
                                    !picking &&
                                    filters.isEmpty)
                                  Column(
                                    children: [
                                      const SizedBox(height: 24),
                                      Text(l.shelfNoMatches),
                                      const SizedBox(height: 12),
                                      FilledButton.icon(
                                        icon: const Icon(Icons.add),
                                        onPressed: () =>
                                            setState(() => choosing = true),
                                        label: Text(l.shelfAddWork),
                                      ),
                                      TextButton(
                                        onPressed: () => Navigator.push(
                                          context,
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const ArchiveScreen(),
                                          ),
                                        ),
                                        child: Text(l.archiveTitle),
                                      ),
                                    ],
                                  )
                                else if (items.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text(
                                      picking && display.isNotEmpty
                                          ? l.shelfPickWork
                                          : l.shelfNoMatches,
                                    ),
                                  )
                                else if (items.length > 1)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      12,
                                      16,
                                      0,
                                    ),
                                    child: OutlinedButton.icon(
                                      icon: const Icon(Icons.shuffle_outlined),
                                      label: Text(l.shelfChoose),
                                      onPressed: () => openShelfWork(
                                        context,
                                        ref,
                                        items[Random.secure().nextInt(
                                          items.length,
                                        )],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.all(16),
                            sliver: SliverLayoutBuilder(
                              builder: (context, constraints) {
                                final columns =
                                    (constraints.crossAxisExtent /
                                            (scale >= 1.6 ? 220 : 156))
                                        .floor()
                                        .clamp(1, display.length.clamp(1, 5));
                                final width =
                                    (constraints.crossAxisExtent -
                                        (columns - 1) * 12) /
                                    columns;
                                return SliverGrid.builder(
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        mainAxisSpacing: 16,
                                        crossAxisSpacing: 12,
                                        mainAxisExtent:
                                            (width * .75).clamp(0.0, 208.0) +
                                            26 +
                                            94 * scale,
                                      ),
                                  itemCount: display.length,
                                  itemBuilder: (context, index) {
                                    final item = display[index];
                                    final work = item.collection.value!;
                                    return RecentCollectionCard(
                                      key: ValueKey(work.path),
                                      collection: work,
                                      onTap: () {
                                        if (picking) {
                                          LibraryActionSheetController(ref)
                                              .showTagDialog(context, work)
                                              .whenComplete(() {
                                                if (mounted) {
                                                  setState(
                                                    () => choosing = false,
                                                  );
                                                }
                                              });
                                        } else {
                                          openShelfWork(context, ref, item);
                                        }
                                      },
                                      onActions: () => showAppBottomSheet<void>(
                                        context,
                                        title: work.title,
                                        child: CollectionActionSheet(
                                          collectionPath: work.path,
                                          initialTitle: work.title,
                                          item: item,
                                        ),
                                      ),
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
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CharmHeading extends StatelessWidget {
  const _CharmHeading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}
