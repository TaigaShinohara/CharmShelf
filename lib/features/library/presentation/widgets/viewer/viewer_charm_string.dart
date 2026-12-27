import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/tag/app_tag.dart';

import '../../../domain/models/media_item.dart';
import '../../helpers/media_viewer_action_helper.dart';
import '../../providers/tag_facet_view_model.dart';
import '../../styles/tag_styles.dart';
import '../action_sheet/controllers/library_action_sheet_controller.dart';

/// 開いている作品に下がっているチャーム。付けた結果がその場で見える。
class ViewerCharmString extends ConsumerWidget {
  const ViewerCharmString({super.key, required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = MediaViewerActionHelper.watchWork(ref, item);
    if (work == null || !work.tags.isLoaded) return const SizedBox.shrink();
    final charms = work.tags.where((tag) => !tag.isHidden).toList();
    if (charms.isEmpty) return const SizedBox.shrink();
    final facets = ref.watch(tagFacetByIdProvider);
    return Semantics(
      button: true,
      label: AppLocalizations.of(context)!
          .shelfCharmTarget(work.alias ?? work.title),
      child: InkWell(
        onTap: () =>
            LibraryActionSheetController(ref)
                .showTagDialog(context, work, besideWork: true),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: AppTagWrap(
            spacing: 8,
            children: [
              for (final tag in charms)
                AppTag(
                  label: tag.name,
                  size: AppTagSize.large,
                  color: tag.getEffectiveColor(context, facets[tag.facetId]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
