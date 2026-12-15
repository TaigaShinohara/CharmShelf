import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';

part 'archived_collections_provider.g.dart';

@riverpod
Future<List<MediaCollection>> archivedCollections(
  Ref ref,
) async {
  try {
    final repository = await ref.watch(mediaRepositoryProvider.future);

    final result = await repository.getArchivedCollections();

    final collections = result.when(
      success: (collections) {
        return collections
            .where((c) => c.type != CollectionType.externalFolder)
            .toList();
      },
      failure: (error) {
        final enriched = error
            .withContext('archivedCollectionsProvider.invoke');
        AppLogger.w(LogTag.provider, 'アーカイブコレクション取得失敗', enriched);
        throw enriched;
      },
    );
    return collections;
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
