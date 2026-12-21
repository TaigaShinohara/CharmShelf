import 'package:private_shelf/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../gen_l10n/app_localizations.dart';
import '../../../../shared/widgets/tag/app_tag.dart';
import '../../../samples/domain/sample_catalog.dart';

/// 初回の案内の絵。3ページとも同じ旅行の写真を使い、フォルダがカタログになり、
/// チャームがつき、元のファイルが残る流れを1本の話として見せる。
/// 選択は案内の中だけに留め、ライブラリへの登録や再生は行わない。
List<String> _photos(BuildContext context) =>
    SampleCatalog.forLocale(Localizations.localeOf(context).languageCode)
        .firstWhere((sample) => sample.kind == SampleKind.photos)
        .assets;

enum SampleCharm {
  travel(Colors.blue),
  unwind(Colors.green);

  const SampleCharm(this.color);
  final Color color;

  String label(AppLocalizations l10n) => switch (this) {
    travel => l10n.onboardingCharmTravel,
    unwind => l10n.onboardingCharmUnwind,
  };
}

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

/// 2ページ目: 旅の写真に、題材や気分の目印を付けてみる。
class OnboardingCharmScene extends StatelessWidget {
  const OnboardingCharmScene({
    super.key,
    required this.selected,
    required this.onToggle,
  });

  final Set<SampleCharm> selected;
  final ValueChanged<SampleCharm> onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      key: const ValueKey('onboarding-scene-charms'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTagWrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final charm in SampleCharm.values)
              AppTag(
                key: ValueKey(charm),
                label: charm.label(l10n),
                size: AppTagSize.xLarge,
                maxLines: null,
                color: charm.color,
                isSelected: selected.contains(charm),
                onTap: () => onToggle(charm),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _Catalog(
          photos: _photos(context),
          charms: SampleCharm.values.where(selected.contains).toList(),
        ),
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
  final List<SampleCharm> charms;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
    final charmRow = AppTagWrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final charm in charms)
          AppTag(
            label: charm.label(l10n),
            maxLines: null,
            size: AppTagSize.medium,
            color: charm.color,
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
