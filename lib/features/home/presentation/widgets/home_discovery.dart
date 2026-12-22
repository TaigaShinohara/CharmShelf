import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/shared_preferences_provider.dart';
import '../../../../gen_l10n/app_localizations.dart';
import '../../../../shared/widgets/tag/app_tag.dart';
import '../../../library/domain/models/collection.dart';
import '../../../library/domain/models/media_item.dart';
import '../../../library/domain/models/tag.dart';
import '../../../library/presentation/screens/charm_shelf.dart';
import '../../../library/presentation/styles/tag_styles.dart';
import '../../../library/presentation/widgets/action_sheet/controllers/library_action_sheet_controller.dart';
import 'recent_history_widgets.dart';
import 'recent_collection_card.dart';

List<MediaItem> revisitWorks(
  List<MediaItem> works,
  Set<String> excluded,
  DateTime now,
) {
  final seen = {...excluded};
  final eligible =
      works.where((item) {
        if (!canBrowseCatalog(item)) return false;
        final c = item.collection.value!;
        return !c.isFavorite &&
            c.lastViewedAt != null &&
            now.difference(c.lastViewedAt!).inDays >= 7 &&
            seen.add(c.path);
      }).toList()..sort(
        (a, b) => a.collection.value!.lastViewedAt!.compareTo(
          b.collection.value!.lastViewedAt!,
        ),
      );
  return eligible.take(2).toList();
}

final revisitVisibleProvider = FutureProvider.autoDispose<bool>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  return prefs.getBool(HomeDiscovery.preference) ?? true;
});

class HomeDiscovery extends ConsumerWidget {
  const HomeDiscovery({
    super.key,
    required this.excluded,
    required this.onActions,
  });
  final Set<String> excluded;
  final ValueChanged<MediaCollection> onActions;
  static const preference = 'home.showRevisit';
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final works = ref.watch(shelfCatalogsProvider(null)).asData?.value ?? [];
    final prefs = ref.watch(sharedPreferencesProvider).asData?.value;
    final enabled = ref.watch(revisitVisibleProvider).asData?.value ?? false;
    final again = revisitWorks(works, excluded, DateTime.now());
    final tags = <int, Tag>{};
    for (final item in works) {
      final links = item.collection.value!.tags;
      if (links.isLoaded) {
        for (final t in links) {
          if (!t.isHidden) tags[t.id] = t;
        }
      }
      if (tags.length >= 5) break;
    }
    final first = works.length == 1 ? works.single : null;
    final featured = works
        .where(
          (w) =>
              !excluded.contains(w.path) &&
              !w.collection.value!.isFavorite &&
              !again.contains(w) &&
              w != first,
        )
        .take(4)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (first != null &&
            !excluded.contains(first.path) &&
            !first.collection.value!.isFavorite)
          RecentHistoryGrid(
            children: [
              RecentCollectionCard(
                collection: first.collection.value!,
                onTap: () => openShelfWork(context, ref, first),
                onActions: () => onActions(first.collection.value!),
              ),
            ],
          ),
        if (first != null && tags.isEmpty)
          TextButton.icon(
            onPressed: () =>
                LibraryActionSheetController(ref)
                    .showTagDialog(context, first.collection.value!),
            icon: const Icon(Icons.sell_outlined),
            label: Text(l.shelfFirst),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  onPressed: () => browseCharms(context),
                  icon: const Icon(Icons.sell_outlined),
                  label: Text(tags.isEmpty ? l.shelfExplore : l.shelfMood),
                ),
              ),
              if ((again.isNotEmpty || !enabled) && prefs != null)
                IconButton(
                  tooltip: l.shelfShowAgain,
                  isSelected: enabled,
                  icon: Icon(enabled ? Icons.visibility : Icons.visibility_off),
                  onPressed: () async {
                    await prefs.setBool(preference, !enabled);
                    if (context.mounted) {
                      ref.invalidate(revisitVisibleProvider);
                    }
                  },
                ),
            ],
          ),
        ),
        if (tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AppTagWrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final t in tags.values.take(5))
                  AppTag(
                    label: t.name,
                    size: AppTagSize.large,
                    color: t.getEffectiveColor(context, null),
                    onTap: () => browseCharms(context, t),
                  ),
              ],
            ),
          ),
        if (featured.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: RecentHistoryGrid(
              children: [
                for (final item in featured)
                  RecentCollectionCard(
                    collection: item.collection.value!,
                    onTap: () => openShelfWork(context, ref, item),
                    onActions: () => onActions(item.collection.value!),
                  ),
              ],
            ),
          ),
        if (enabled && again.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              l.shelfAgain,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          RecentHistoryGrid(
            children: [
              for (final item in again)
                RecentCollectionCard(
                  collection: item.collection.value!,
                  onTap: () => openShelfWork(context, ref, item),
                  onActions: () => onActions(item.collection.value!),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
