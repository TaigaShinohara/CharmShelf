import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../gen_l10n/app_localizations.dart';
import '../../../../shared/widgets/icon/charm_icon.dart';
import '../../../samples/domain/sample_catalog.dart';

/// 初回の案内の絵。3ページとも同じ旅行の写真を使い、フォルダがカタログになり、
/// チャームがつき、元のファイルが残る流れを1本の話として見せる。
/// 絵は読み取り専用で、ライブラリへの登録や再生は行わない。
List<String> _photos(BuildContext context) =>
    SampleCatalog.forLocale(Localizations.localeOf(context).languageCode)
        .firstWhere((sample) => sample.kind == SampleKind.photos)
        .assets;

/// 1ページ目: フォルダを取り込むと、表紙つきのカタログになる。
class OnboardingCatalogScene extends StatelessWidget {
  const OnboardingCatalogScene({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final photos = _photos(context);
    return Column(
      key: const ValueKey('onboarding-scene-catalog'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SceneLabel(l10n.onboardingSceneFolder),
        _PhotoFolder(photos: photos),
        const _Arrow(icon: Icons.south_outlined),
        _SceneLabel(l10n.onboardingSceneCatalog),
        _Catalog(photos: photos, charms: const []),
      ],
    );
  }
}

/// 2ページ目: 同じカタログにチャームがつき、チャームを押すと絞り込まれる。
class OnboardingCharmScene extends StatelessWidget {
  const OnboardingCharmScene({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final travel = l10n.onboardingCharmTravel;
    final landscape = l10n.onboardingCharmLandscape;
    return Column(
      key: const ValueKey('onboarding-scene-charms'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Charm(
                label: travel,
                background: colors.primary,
                foreground: colors.onPrimary,
              ),
              _Charm(
                label: landscape,
                background: colors.surfaceContainerHighest,
                foreground: colors.onSurfaceVariant,
              ),
              _Charm(
                label: l10n.onboardingCatalogChoiceMusic,
                background: colors.surfaceContainerHighest,
                foreground: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Catalog(photos: _photos(context), charms: [travel, landscape]),
      ],
    );
  }
}

/// 3ページ目: 元のフォルダは残り、アプリの中にコピーができる。
class OnboardingOriginalScene extends StatelessWidget {
  const OnboardingOriginalScene({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final photos = _photos(context);
    return Column(
      key: const ValueKey('onboarding-scene-original'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SceneLabel(l10n.onboardingExampleOriginal),
        _PhotoFolder(photos: photos),
        const _Arrow(icon: Icons.copy_outlined),
        _SceneLabel(l10n.onboardingExampleCopy),
        _Catalog(photos: photos, charms: const []),
      ],
    );
  }
}

class _SceneLabel extends StatelessWidget {
  const _SceneLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: ExcludeSemantics(
      child: Icon(icon, size: 24, color: Theme.of(context).colorScheme.primary),
    ),
  );
}

class _PhotoFolder extends StatelessWidget {
  const _PhotoFolder({required this.photos});

  final List<String> photos;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 56,
              height: 7,
              margin: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(AppRadius.sm),
                ),
                border: Border.all(color: colors.outlineVariant),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Row(
              children: [
                for (var index = 0; index < photos.length; index++) ...[
                  if (index > 0) const SizedBox(width: 6),
                  Expanded(child: _Photo(asset: photos[index], height: 52)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// アプリのカタログと同じ形: 表紙、名前、中のファイル、チャーム。
class _Catalog extends StatelessWidget {
  const _Catalog({required this.photos, required this.charms});

  final List<String> photos;
  final List<String> charms;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final charmRow = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final charm in charms)
          _Charm(
            label: charm,
            background: colors.secondaryContainer,
            foreground: colors.onSecondaryContainer,
            small: true,
          ),
      ],
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.onboardingExampleMemory,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var index = 0; index < photos.length; index++) ...[
              if (index > 0) const SizedBox(width: 5),
              SizedBox(
                width: 26,
                child: _Photo(asset: photos[index], height: 24),
              ),
            ],
          ],
        ),
        if (charms.isNotEmpty && !largeText) ...[
          const SizedBox(height: 8),
          charmRow,
        ],
      ],
    );
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 76,
                  child: _Photo(asset: photos.first, height: 104),
                ),
                const SizedBox(width: 10),
                Expanded(child: details),
              ],
            ),
            if (charms.isNotEmpty && largeText) ...[
              const SizedBox(height: 8),
              charmRow,
            ],
          ],
        ),
      ),
    );
  }
}

class _Charm extends StatelessWidget {
  const _Charm({
    required this.label,
    required this.background,
    required this.foreground,
    this.small = false,
  });

  final String label;
  final Color background;
  final Color foreground;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.full),
      ),
      child: Padding(
        padding: small
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CharmIcon(size: small ? 14 : 18, color: foreground),
            SizedBox(width: small ? 4 : 6),
            Flexible(
              child: Text(
                label,
                style: (small ? textTheme.labelMedium : textTheme.labelLarge)
                    ?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.asset, required this.height});

  final String asset;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: SizedBox(
        height: height,
        child: Image.asset(
          asset,
          fit: BoxFit.cover,
          cacheWidth: 320,
          errorBuilder: (context, error, stackTrace) => ColoredBox(
            color: colors.surfaceContainerLow,
            child: Center(
              child: Icon(
                Icons.photo_outlined,
                size: height < 32 ? 16 : 24,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
