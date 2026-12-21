import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/dialogs/confirm_dialog.dart';

import '../../data/repositories/media_repository_provider.dart';
import '../../domain/models/collection.dart';
import '../../domain/models/media_item.dart';

/// Count only affected files and folders, never disclose descendant names.
({int release, int keep}) releaseCounts(
  MediaCollection root,
  Iterable<MediaItem> items, {
  required bool archive,
}) {
  final source = root.uid ?? 'local:${root.id}';
  var release = 0;
  var keep = 0;
  for (final item in items) {
    if (!(archive ? item.isArchived : item.isHidden)) continue;
    if ((archive ? item.archivedByCatalog : item.hiddenByCatalog) == source) {
      release++;
    } else {
      keep++;
    }
  }
  return (release: release, keep: keep);
}

Future<bool> confirmCatalogRelease(
  BuildContext context,
  WidgetRef ref,
  MediaCollection root, {
  required bool archive,
  bool alwaysConfirm = false,
}) async {
  final l = AppLocalizations.of(context)!;
  final title = archive ? l.commonUnarchive : l.hiddenItemsUnhide;
  final name = root.alias ?? root.title;
  final message = archive
      ? l.libraryUnarchiveConfirmMessage(name)
      : l.hiddenItemsUnhideConfirmMessage(name);
  String? detail;
  if (root.type == CollectionType.folder && root.favoriteItem == null) {
    try {
      final repo = await ref.read(mediaRepositoryProvider.future);
      final result = await repo.getDescendants(root.path, includeTrashed: true);
      if (result.isFailure) throw result.errorOrNull!;
      final counts = releaseCounts(root, result.dataOrNull!, archive: archive);
      if (counts.keep > 0) {
        detail = l.shelfKeep('${counts.release}', '${counts.keep}');
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.commonErrorOccurred)));
      }
      return false;
    }
  }
  if (!context.mounted) return false;
  if (!alwaysConfirm && detail == null) return true;
  return showConfirmDialog(
    context,
    title: title,
    message: [message, ?detail].join('\n\n'),
    confirmLabel: title,
    cancelLabel: l.commonCancel,
  );
}
