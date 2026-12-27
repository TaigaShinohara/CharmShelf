import 'dart:async';

import '../../../settings/presentation/providers/privacy_settings_provider.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/shared_preferences_provider.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../gen_l10n/app_localizations.dart';
import '../../../../shared/widgets/tag/app_tag.dart';
import '../../../library/domain/models/collection.dart';
import '../../../../shared/widgets/feedback/app_snackbar.dart';
import '../../../library/domain/models/media_item.dart';
import '../../../library/domain/models/recently_opened_file.dart';
import '../../../library/presentation/screens/charm_shelf.dart';
import '../../../library/presentation/styles/tag_styles.dart';
import '../../../library/presentation/widgets/action_sheet/controllers/library_action_sheet_controller.dart';
import 'recent_history_widgets.dart';
import 'recent_collection_card.dart';

import 'package:private_shelf/shared/widgets/icon/charm_icon.dart';

List<MediaItem> revisitWorks(
  List<MediaItem> works,
  Set<String> excluded,
  DateTime now, {
  List<RecentlyOpenedFile> history = const [],
  Set<String> deferred = const {},
}) {
  final seen = {...excluded};
  final unfinished = <String>{};
  final counts = <String, int>{};
  final related = <int>{};
  for (final entry in history) {
    if (entry.item.isHidden ||
        entry.item.isTrashed ||
        entry.item.isArchived ||
        entry.catalog?.isHidden == true) {
      continue;
    }
    final path = entry.catalog?.path ?? entry.item.path;
    counts[path] = (counts[path] ?? 0) + 1;
    if (entry.hasProgress) unfinished.add(path);
    final links = entry.catalog?.tags;
    if (links != null && links.isLoaded) {
      related.addAll(links.where((t) => !t.isHidden).map((t) => t.id));
    }
  }
  final candidates = <(int, DateTime, MediaItem)>[];
  for (final item in works) {
    if (!canBrowseCatalog(item) || deferred.contains(revisitKey(item))) {
      continue;
    }
    final c = item.collection.value!;
    // 一度も開いていない作品は、棚に入れた日から数える。
    final viewed = c.lastViewedAt ?? item.addedAt;
    if (now.difference(viewed).inDays < 7 || !seen.add(c.path)) {
      continue;
    }
    final affinity =
        c.tags.isLoaded &&
        c.tags.any((t) => !t.isHidden && related.contains(t.id));
    final score =
        (c.isFavorite ? 2 : 0) +
        (unfinished.contains(c.path) ? 2 : 0) +
        (affinity ? 1 : 0) +
        ((counts[c.path] ?? 0) > 1 ? 1 : 0);
    candidates.add((score, viewed, item));
  }
  candidates.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    if (byScore != 0) return byScore;
    final byDate = a.$2.compareTo(b.$2);
    return byDate != 0 ? byDate : a.$3.path.compareTo(b.$3.path);
  });

  // Keep selections stable within a local calendar day, including DST changes.
  final day = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(2026)).inDays;
  if (candidates.isEmpty) {
    return [];
  }
  // One work every third day, alternate pairs, and avoid overlap with three.
  if (candidates.length == 1) {
    return day % 3 == 0 ? [candidates.single.$3] : [];
  }
  if (candidates.length <= 3) {
    return [candidates[day % candidates.length].$3];
  }
  final start = day * 2 % candidates.length;
  return [
    for (var i = 0; i < 2; i++) candidates[(start + i) % candidates.length].$3,
  ];
}

/// 棚を眺めるための作品。日ごとに顔ぶれを変え、その日のうちは変えない。
List<MediaItem> todaysWorks(List<MediaItem> works, DateTime now) {
  const count = 4;
  if (works.length <= count) return works;
  final day = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(2026)).inDays;
  final start = day * count % works.length;
  return [for (var i = 0; i < count; i++) works[(start + i) % works.length]];
}

/// 日付ではなく、どれくらい離れていたかで伝える。
String revisitElapsed(AppLocalizations l, DateTime? viewed, DateTime now) {
  if (viewed == null) return l.shelfUnopened;
  final days = now.difference(viewed).inDays;
  if (days < 30) return l.shelfDaysSince(days);
  if (days < 365) return l.shelfMonthsSince((days ~/ 30).clamp(1, 11));
  return l.shelfYearsSince(days ~/ 365);
}

String revisitKey(MediaItem item) =>
    item.uid ?? 'id-${item.id}-${item.addedAt.microsecondsSinceEpoch}';
const _skipKey = 'home.revisit.until';
final revisitClockProvider = Provider.autoDispose<DateTime>((ref) {
  final now = DateTime.now();
  final timer = Timer(
    DateTime(now.year, now.month, now.day + 1).difference(now),
    ref.invalidateSelf,
  );
  ref.onDispose(timer.cancel);
  return now;
});
final deferredWorksProvider = Provider.autoDispose<Set<String>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider).asData?.value;
  final now = ref.watch(revisitClockProvider);
  return activeDeferrals(
    prefs?.getStringList(_skipKey) ?? [],
    now,
  ).keys.toSet();
});
Map<String, int> activeDeferrals(List<String> values, DateTime now) {
  final result = <String, int>{};
  for (final raw in values) {
    final split = raw.indexOf(':');
    if (split < 1) {
      continue;
    }
    final until = int.tryParse(raw.substring(0, split));
    if (until != null && until > now.millisecondsSinceEpoch) {
      result[raw.substring(split + 1)] = until;
    }
  }
  return result;
}

class ShelfFocus extends Notifier<String?> {
  @override
  String? build() => null;
  void show(String? path) => state = path;
}

final shelfFocusProvider = NotifierProvider<ShelfFocus, String?>(
  ShelfFocus.new,
);
final revisitVisibleProvider = FutureProvider.autoDispose<bool>((ref) async {
  final prefs = await ref.watch(sharedPreferencesProvider.future);
  return prefs.getBool(HomeDiscovery.preference) ?? true;
});

class HomeDiscovery extends ConsumerWidget {
  const HomeDiscovery({
    super.key,
    required this.excluded,
    required this.again,
    required this.onActions,
  });
  final Set<String> excluded;
  final List<MediaItem> again;
  final ValueChanged<MediaCollection> onActions;
  static const preference = 'home.showRevisit';
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final works = ref.watch(shelfCatalogsProvider(null)).asData?.value ?? [];
    final prefs = ref.watch(sharedPreferencesProvider).asData?.value;
    final deferred = ref.watch(deferredWorksProvider);
    final enabled = ref.watch(revisitVisibleProvider).asData?.value ?? false;
    final tags = ref.watch(shelfCharmsProvider);
    final now = ref.watch(revisitClockProvider);
    final first =
        works.length == 1 &&
            !deferred.contains(revisitKey(works.single)) &&
            (!enabled || again.isEmpty)
        ? works.single
        : null;
    final featured = todaysWorks(
      works
          .where(
            (w) =>
                !excluded.contains(w.path) &&
                !deferred.contains(revisitKey(w)) &&
                !w.collection.value!.isFavorite &&
                (!enabled || !again.contains(w)) &&
                w != first,
          )
          .toList(),
      now,
    );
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
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton.icon(
              onPressed: () => LibraryActionSheetController(
                ref,
              ).showTagDialog(context, first.collection.value!, guided: true),
              icon: const CharmIcon(),
              label: Text(l.shelfFirst),
            ),
          ),
        if (first == null || tags.isNotEmpty)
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
                    icon: const CharmIcon(),
                    label: Text(tags.isEmpty ? l.shelfExplore : l.shelfMood),
                  ),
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
                for (final (tag: t, count: _) in tags.take(8))
                  AppTag(
                    label: t.name,
                    size: AppTagSize.large,
                    color: t.getEffectiveColor(context, null),
                    onTap: () => browseCharms(context, t),
                  ),
              ],
            ),
          ),
        if (again.isNotEmpty || (!enabled && works.length > 1)) ...[
          _Heading(
            l.shelfAgain,
            trailing: prefs == null
                ? null
                : IconButton(
                    tooltip: l.shelfShowAgain,
                    isSelected: enabled,
                    icon: Icon(
                      enabled
                          ? Icons.expand_less_outlined
                          : Icons.expand_more_outlined,
                    ),
                    onPressed: () async {
                      await prefs.setBool(preference, !enabled);
                      if (context.mounted) {
                        ref.invalidate(revisitVisibleProvider);
                      }
                    },
                  ),
          ),
          for (final item in again)
            _RevisitRow(
              item: item,
              onSkip: () async {
                if (prefs == null) {
                  return;
                }
                final now = DateTime.now();
                final values = activeDeferrals(
                  prefs.getStringList(_skipKey) ?? [],
                  now,
                );
                values[revisitKey(item)] = DateTime(
                  now.year,
                  now.month,
                  now.day + 7,
                ).millisecondsSinceEpoch;
                try {
                  final saved = await prefs.setStringList(_skipKey, [
                    for (final e in values.entries) '${e.value}:${e.key}',
                  ]);
                  if (!saved) {
                    throw StateError('Preference not saved');
                  }
                  if (context.mounted) {
                    // 行が消えたあとも、元に戻す操作から更新できるようにする。
                    final container = ProviderScope.containerOf(
                      context,
                      listen: false,
                    );
                    container.invalidate(deferredWorksProvider);
                    AppSnackBarMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(l.shelfSkipped),
                        action: SnackBarAction(
                          label: l.commonUndo,
                          onPressed: () async {
                            final current = activeDeferrals(
                              prefs.getStringList(_skipKey) ?? [],
                              DateTime.now(),
                            )..remove(revisitKey(item));
                            await prefs.setStringList(_skipKey, [
                              for (final e in current.entries)
                                '${e.value}:${e.key}',
                            ]);
                            container.invalidate(deferredWorksProvider);
                          },
                        ),
                      ),
                    );
                  }
                } catch (_) {
                  if (context.mounted) {
                    AppSnackBarMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l.commonErrorOccurred)),
                    );
                  }
                }
              },
            ),
        ],
        if (featured.isNotEmpty) ...[
          _Heading(l.shelfToday),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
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
        ],
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 4, 4),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                text,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}

/// 再会の一枚。表紙と、離れていた長さと、自分の言葉を並べる。
class _RevisitRow extends ConsumerWidget {
  const _RevisitRow({required this.item, required this.onSkip});
  final MediaItem item;
  final VoidCallback onSkip;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final c = item.collection.value!;
    final private =
        ref
            .watch(privacySettingsNotifierProvider)
            .value
            ?.useSecretThumbnailMode ??
        true;
    final notes = c.notes?.trim() ?? '';
    return InkWell(
      onTap: () => openShelfWork(context, ref, item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: AppRadius.radiusMd,
              child: SizedBox(
                width: 96,
                height: 120,
                child: ShelfCover(collection: c),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    revisitElapsed(
                      l,
                      c.lastViewedAt,
                      ref.watch(revisitClockProvider),
                    ),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    c.alias?.trim().isNotEmpty == true ? c.alias! : c.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  if (!private && notes.isNotEmpty)
                    Text(
                      notes,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (!private && c.tags.isLoaded)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: AppTagWrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final tag
                              in c.tags.where((t) => !t.isHidden).take(3))
                            AppTag(
                              label: tag.name,
                              size: AppTagSize.medium,
                              color: tag.getEffectiveColor(context, null),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: l.shelfSkipWeek,
              onPressed: onSkip,
              icon: const Icon(Icons.snooze_outlined),
            ),
          ],
        ),
      ),
    );
  }
}
