import 'package:path/path.dart' as p;

import '../../../library/domain/models/media_filter.dart';
import '../../../library/domain/models/media_item.dart';
import '../../../library/presentation/providers/secret_mode_provider.dart';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';

part 'archived_collections_provider.g.dart';

@riverpod
Future<List<MediaCollection>> archivedCollections(Ref ref) async {
  try {
    final showHidden = ref.watch(secretModeProvider).asData?.value == true;
    final repository = await ref.watch(mediaRepositoryProvider.future);
    final visible = await repository.getArchivedCollections();
    if (visible.isFailure) throw visible.errorOrNull!;
    final all = [...visible.dataOrNull!];
    if (showHidden) {
      final hidden = await repository.getArchivedCollections(isHidden: true);
      if (hidden.isFailure) throw hidden.errorOrNull!;
      all.addAll(hidden.dataOrNull!);
    }
    final files = await repository.getAll(
      filter: MediaFilter(
        sourceType: MediaSourceType.localCopy,
        isArchived: true,
        isHidden: showHidden ? null : false,
      ),
    );
    if (files.isFailure) throw files.errorOrNull!;
    final paths = all.map((entry) => entry.path).toSet();
    for (final item in files.dataOrNull!) {
      if (!paths.add(item.path)) continue;
      all.add(
        MediaCollection()
          ..path = item.path
          ..title = p.basename(item.path)
          ..isHidden = item.isHidden
          ..type = item.type == MediaType.folder
              ? CollectionType.folder
              : CollectionType.file
          ..favoriteItem = item,
      );
    }
    return all.where((entry) {
      if (entry.type == CollectionType.externalFolder) return false;
      var path = p.dirname(entry.path);
      while (path != p.dirname(path)) {
        if (paths.contains(path)) return false;
        path = p.dirname(path);
      }
      return true;
    }).toList();
  } catch (error, stack) {
    if (error is AppError) rethrow;

    final appError = AppError.unknown(
      'アーカイブコレクションの取得で予期せぬエラーが発生しました',
      severity: ErrorSeverity.warning,
      original: error,
      stackTrace: stack,
      context: 'archivedCollectionsProvider.catch',
    );
    AppLogger.e(LogTag.provider, 'アーカイブコレクション取得で例外発生', error, stack);
    throw appError;
  }
}
