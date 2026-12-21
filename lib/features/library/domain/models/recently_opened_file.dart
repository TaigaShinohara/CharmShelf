import 'collection.dart';
import 'media_item.dart';

/// A visible history entry and its current catalog, without persisted UI state.
class RecentlyOpenedFile {
  const RecentlyOpenedFile({
    required this.item,
    this.catalog,
    this.hasProgress = false,
  });
  final bool hasProgress;

  final MediaItem item;
  final MediaCollection? catalog;
}
