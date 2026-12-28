import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:private_shelf/core/config/feature_flags.dart';
import 'package:private_shelf/features/home/presentation/providers/home_library_items_provider.dart';
import 'package:private_shelf/features/library/presentation/screens/internal_library_screen.dart';
import 'package:private_shelf/features/library/presentation/providers/library_fab_visibility_provider.dart';
import 'package:private_shelf/core/providers/tutorial_providers.dart';
import 'package:private_shelf/features/library/presentation/dialogs/import_picker_guide_dialog.dart';

import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/tutorial/tutorial_catalog.dart';
import 'package:private_shelf/shared/widgets/tutorial/tutorial_overlay.dart';

/// ライブラリ画面のエントリーポイント。
/// 取り込み済みコピーのライブラリを表示する。
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  void _listenForLibraryTutorialReview(BuildContext context, WidgetRef ref) {
    ref.listen(tutorialReviewRequestProvider, (previous, next) {
      if (next == null) return;
      if (next.id != TutorialIds.firstHide &&
          next.id != TutorialIds.firstArchive &&
          next.id != TutorialIds.importPicker) {
        return;
      }
      final token = next.token;
      final id = next.id;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        if (ref.read(tutorialReviewRequestProvider)?.token != token) return;
        if (id == TutorialIds.importPicker) {
          await ImportPickerGuideDialog.showPreview(context);
        } else {
          final l10n = AppLocalizations.of(context)!;
          await TutorialOverlay.show(
            context,
            ref: ref,
            tutorialId: id,
            preview: true,
            steps: id == TutorialIds.firstHide
                ? hideTutorialSteps(l10n)
                : archiveTutorialSteps(l10n),
          );
        }
        if (ref.read(tutorialReviewRequestProvider)?.token == token) {
          ref.read(tutorialReviewRequestProvider.notifier).clear();
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    const child = InternalLibraryScreen();

    final l10n = AppLocalizations.of(context)!;
    final review = ref.watch(tutorialReviewRequestProvider);
    final previewLibrary = review?.id == TutorialIds.library;
    _listenForLibraryTutorialReview(context, ref);
    // 空の棚には取り込みの操作がもう出ている。案内を重ねて隠さず、
    // 作品が入ってから探し方だけを伝える。
    final tutorials = ref.watch(tutorialStateProvider).value;
    final tutorialPending =
        FeatureFlags.enableTutorial &&
        tutorials != null &&
        !(tutorials[TutorialIds.library] ?? false);
    final showTutorial =
        tutorialPending &&
        (ref.watch(homeLibraryItemsProvider).value?.isNotEmpty ?? false);
    final steps = libraryTutorialSteps(l10n);

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (!FeatureFlags.enableLibraryFabAutoHide) return false;

        if (notification is ScrollUpdateNotification) {
          final delta = notification.scrollDelta ?? 0;
          if (delta > 2.0) {
            // 下スクロール: 非表示
            ref.read(libraryFabVisibilityProvider.notifier).hide();
          } else if (delta < -2.0) {
            // 上スクロール: 表示
            ref.read(libraryFabVisibilityProvider.notifier).show();
          }
        }
        return false;
      },
      child: TutorialOverlay(
        enabled: showTutorial || previewLibrary,
        preview: previewLibrary,
        onPreviewDismissed: () {
          ref.read(tutorialReviewRequestProvider.notifier).clear();
        },
        tutorialId: TutorialIds.library,
        steps: previewLibrary ? steps : steps.sublist(1),
        child: child,
      ),
    );
  }
}
