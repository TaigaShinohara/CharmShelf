import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/isar_provider.dart';
import '../../../library/data/repositories/viewing_history_repository.dart';
import '../../../library/domain/models/media_item.dart';
import '../../../library/domain/models/recently_opened_file.dart';
import '../../../library/presentation/providers/secret_mode_provider.dart';

final viewingHistoryRepositoryProvider =
    FutureProvider<ViewingHistoryRepository>((ref) async {
      return ViewingHistoryRepository(await ref.watch(isarProvider.future));
    });

final recentlyOpenedFilesProvider =
    StreamProvider.autoDispose<List<RecentlyOpenedFile>>((ref) async* {
      final includeHidden = ref.watch(secretModeProvider).value ?? false;
      final repository = await ref.watch(
        viewingHistoryRepositoryProvider.future,
      );
      yield* repository.watchRecent(
        sourceType: MediaSourceType.localCopy,
        includeHidden: includeHidden,
        limit: 5,
      );
    });

final recentFilesHistoryProvider =
    StreamProvider.autoDispose<List<RecentlyOpenedFile>>((ref) async* {
      final hidden = ref.watch(secretModeProvider).value ?? false;
      final repository = await ref.watch(
        viewingHistoryRepositoryProvider.future,
      );
      yield* repository.watchRecent(
        sourceType: MediaSourceType.localCopy,
        includeHidden: hidden,
        limit: 20,
      );
    });

Future<ReadingProgress?> loadReadingProgress(
  Future<ViewingHistoryRepository> repository,
  MediaItem item,
  File file,
) async {
  try {
    return await (await repository).progress(item, file);
  } catch (_) {
    return null;
  }
}
