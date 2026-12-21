import 'package:material_ui/material_ui.dart';

import '../../../gen_l10n/app_localizations.dart';
import '../../../shared/widgets/onboarding/onboarding_page.dart';
import '../../../shared/widgets/onboarding/onboarding_view.dart';
import 'widgets/onboarding_journey.dart';
import 'widgets/onboarding_scenes.dart';

/// 初回の案内。3ページを順に見てから始める。飛ばす操作は置かない。
///
/// 1ページ1つのことだけを伝える: カタログ、チャーム、元のファイル。
/// 設定から開いたとき（[preview]）は、最後のボタンで閉じるだけにする。
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onComplete,
    this.onTrySample,
    this.preview = false,
    this.afterWelcome = false,
  });

  final VoidCallback onComplete;
  final VoidCallback? onTrySample;
  final bool preview;
  // Retained for the existing initialization flow, without resetting its state.
  final bool afterWelcome;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _page = 0;
  final _selected = {SampleCharm.travel};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return OnboardingView(
      onPageChanged: (index) => setState(() => _page = index),
      completionLabel: widget.preview
          ? l10n.onboardingClose
          : l10n.onboardingStart,
      secondaryActionLabel: l10n.onboardingTrySample,
      onSecondaryAction: widget.preview ? null : widget.onTrySample,
      onComplete: widget.onComplete,
      pages: [
        OnboardingPage(
          title: l10n.onboardingCatalogTitle,
          description: l10n.onboardingCatalogMessage,
          icon: Icons.folder_outlined,
          descriptionBeforeContent: true,
          content: JourneyMotion(
            scene: 'catalog',
            active: _page == 0,
            child: const OnboardingCatalogScene(),
          ),
        ),
        OnboardingPage(
          title: l10n.onboardingTaggingTitle,
          description: l10n.onboardingTaggingMessage,
          icon: Icons.sell_outlined,
          descriptionBeforeContent: true,
          content: JourneyMotion(
            scene: 'charms',
            active: _page == 1,
            child: OnboardingCharmScene(
              selected: _selected,
              onToggle: (charm) => setState(() {
                if (!_selected.remove(charm)) _selected.add(charm);
              }),
            ),
          ),
        ),
        OnboardingPage(
          title: l10n.onboardingOriginalTitle,
          description: l10n.onboardingOriginalMessage,
          label: l10n.onboardingDataLimits,
          icon: Icons.copy_outlined,
          descriptionBeforeContent: true,
          content: JourneyMotion(
            scene: 'original',
            active: _page == 2,
            child: const OnboardingOriginalScene(),
          ),
        ),
      ],
    );
  }
}
