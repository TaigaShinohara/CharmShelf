import 'package:private_shelf/shared/widgets/app_bar/premium_app_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;

import '../../../../gen_l10n/app_localizations.dart';
import '../../../../shared/widgets/tag/app_tag.dart';

/// Shared presentation for both kinds of home history.
class RecentHistorySection<T> extends ConsumerWidget {
  const RecentHistorySection({
    super.key,
    required this.title,
    required this.icon,
    required this.provider,
    required this.itemBuilder,
    this.listProvider,
    this.fullPage = false,
    this.preview,
    this.compact = false,
  });
  final String title;
  final Widget icon;
  final ProviderBase<AsyncValue<List<T>>> provider;
  final ProviderBase<AsyncValue<List<T>>>? listProvider;
  final Widget Function(BuildContext, T) itemBuilder;
  final bool fullPage;

  /// ホームで、表紙を左に置いた低いカードにする。
  final bool compact;
  final List<T> Function(List<T>)? preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(provider);
    final l10n = AppLocalizations.of(context)!;
    final items = state.value;
    final shown = items == null
        ? <T>[]
        : preview?.call(items) ?? items.take(4).toList();
    if (!fullPage &&
        !state.isLoading &&
        !state.hasError &&
        items != null &&
        shown.isEmpty) {
      return const SizedBox.shrink();
    }
    final body = state.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: false,
      data: (items) => !fullPage && shown.isEmpty
          ? const SizedBox.shrink()
          : items.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.homeRecentHistoryEmpty),
            )
          : RecentHistoryGrid(
              compact: compact && !fullPage,
              children: [
                for (final item in fullPage ? items.take(20) : shown)
                  itemBuilder(context, item),
              ],
            ),
      loading: () => const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(l10n.commonErrorOccurred),
            TextButton.icon(
              onPressed: () => ref.invalidate(provider),
              icon: const Icon(Icons.refresh_outlined),
              label: Text(l10n.commonRetry),
            ),
          ],
        ),
      ),
    );
    if (fullPage) {
      return Scaffold(
        appBar: PremiumAppBar(titleText: title),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.homeRecentHistoryLimit,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                body,
              ],
            ),
          ),
        ),
      );
    }
    final showsMore =
        (!state.isLoading || state.isRefreshing) &&
        !state.hasError &&
        (items?.length ?? 0) > shown.length;
    final largeText = MediaQuery.textScalerOf(context).scale(1) >= 1.6;
    final more = TextButton(
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/home/recent-history'),
          builder: (_) => RecentHistorySection<T>(
            title: title,
            icon: icon,
            provider: listProvider ?? provider,
            itemBuilder: itemBuilder,
            fullPage: true,
          ),
        ),
      ),
      child: Text(l10n.homeSeeMore),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  IconTheme(
                    data: IconThemeData(
                      size: 20,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    child: icon,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (showsMore && !largeText) more,
                ],
              ),
            ),
          ),
          // 大きい文字では見出しと並べると一文字ずつ折れるため、下に置く。
          if (showsMore && largeText)
            Align(alignment: AlignmentDirectional.centerEnd, child: more),
          body,
        ],
      ),
    );
  }
}

class RecentHistoryGrid extends StatelessWidget {
  const RecentHistoryGrid({
    super.key,
    required this.children,
    this.compact = false,
  });
  final bool compact;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final columns =
            ((constraints.maxWidth + 8) / ((scale >= 1.6 ? 200 : 144) + 8))
                .floor()
                .clamp(1, children.length.clamp(1, 4));
        final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
        // 大きい文字では横に並べず、通常のカードで読めるようにする。
        final height = compact && scale < 1.6
            ? 16 + 80 * scale
            : (width * .75).clamp(0.0, 208.0) + 26 + 94 * scale;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final child in children)
              SizedBox(width: width, height: height, child: child),
          ],
        );
      },
    ),
  );
}

class RecentHistoryCard extends StatelessWidget {
  const RecentHistoryCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.preview,
    required this.onTap,
    required this.onActions,
    this.metadata = '',

    this.tapKey,
    this.badges = const [],
    this.charms = const [],
  });
  final String title;
  final String subtitle;
  final String metadata;

  final Widget preview;
  final VoidCallback? onTap;
  final VoidCallback? onActions;
  final Key? tapKey;
  final List<Widget> badges;

  /// 表紙の下に、ひもで下げるチャーム。
  final List<Widget> charms;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              button: true,
              enabled: onTap != null,
              label: [
                title,
                subtitle,
                metadata,
              ].where((part) => part.isNotEmpty).join(', '),
              child: InkWell(
                key: tapKey,
                onTap: onTap,
                onLongPress: onActions,
                child: ExcludeSemantics(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final details = _details(theme);
                      final image = Stack(
                        fit: StackFit.expand,
                        children: [
                          preview,
                          if (badges.isNotEmpty)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: Row(children: badges),
                            ),
                        ],
                      );
                      if (constraints.maxHeight < constraints.maxWidth * .6) {
                        return Row(
                          children: [
                            AspectRatio(aspectRatio: 1, child: image),
                            Expanded(child: _details(theme, dense: true)),
                          ],
                        );
                      }
                      if (subtitle.isEmpty && metadata.isEmpty) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: image),
                            if (charms.isNotEmpty) _charmString(context),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 52),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  8,
                                  48,
                                  8,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    title,
                                    style: theme.textTheme.titleSmall,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: image),
                          if (charms.isNotEmpty) _charmString(context),
                          details,
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: IconButton(
              onPressed: onActions,
              tooltip: AppLocalizations.of(context)!.libraryMoreActions,
              icon: const Icon(Icons.more_vert_outlined),
            ),
          ),
        ],
      ),
    );
  }

  /// 一行に収まる分だけ見せる。続きは作品の操作から確かめられる。
  Widget _charmString(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
    child: SizedBox(
      height: 16 + MediaQuery.textScalerOf(context).scale(18),
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.topStart,
          maxHeight: double.infinity,
          child: AppTagWrap(spacing: 4, children: charms),
        ),
      ),
    ),
  );

  Widget _details(ThemeData theme, {bool dense = false}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(12, dense ? 0 : 12, 12, 0),
        child: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge,
        ),
      ),
      const SizedBox(height: 2),
      Padding(
        padding: EdgeInsets.fromLTRB(12, dense ? 0 : 4, 48, dense ? 0 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: dense ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            if (metadata.isNotEmpty)
              Text(
                metadata,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    ],
  );
}
