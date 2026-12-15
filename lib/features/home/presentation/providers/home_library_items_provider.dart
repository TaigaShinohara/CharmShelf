import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../library/data/repositories/media_repository_provider.dart';
import '../../../library/domain/models/media_filter.dart';
import '../../../library/domain/models/media_item.dart';

part 'home_library_items_provider.g.dart';

@riverpod
Stream<List<MediaItem>> homeLibraryItems(Ref ref) async* {
  final repository = await ref.watch(mediaRepositoryProvider.future);
  yield* repository.watchAll(
    filter: const MediaFilter(
      sourceType: MediaSourceType.localCopy,
      isArchived: false,
      limit: 1,
    ),
  );
}
