import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:private_shelf/core/logger/app_logger.dart';
import 'package:private_shelf/core/logger/log_tag.dart';
import 'package:private_shelf/core/services/operation_journal_service.dart';
import 'package:private_shelf/features/library/application/use_cases/remove_external_folder_reference_use_case.dart';
import 'package:private_shelf/features/library/data/repositories/media_repository_provider.dart';
import 'package:private_shelf/features/library/data/services/external_storage_service.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/presentation/providers/collection_provider.dart';

part 'external_folder_remover_provider.g.dart';

/// 旧バージョンが登録した外部参照フォルダの登録を解除する。
///
/// 外部参照の新規登録はできない。既存の利用者の端末に残った登録だけを、
/// 原本を触らずにデータベースの参照として取り除く。
class ExternalFolderRemover {
  const ExternalFolderRemover(this._ref);

  final Ref _ref;

  Future<RemoveExternalFolderReferenceOutcome> removeFolder(
    MediaCollection folder,
  ) async {
    final storageService = await _ref.read(
      externalStorageServiceProvider.future,
    );
    final repo = await _ref.read(mediaRepositoryProvider.future);
    final useCase = RemoveExternalFolderReferenceUseCase(
      repo,
      _ref.read(operationJournalServiceProvider),
      storageService.releasePersistedAccess,
    );
    final result = await useCase.invoke(folder);
    if (result.isFailure) throw result.errorOrNull!;

    AppLogger.d(LogTag.storage, '外部フォルダ登録解除: ${folder.title}');
    _ref.invalidate(collectionNotifierProvider(folder.path));

    return result.dataOrNull!;
  }
}

/// 解除の途中で破棄されないように保持する。
@Riverpod(keepAlive: true)
ExternalFolderRemover externalFolderRemover(Ref ref) =>
    ExternalFolderRemover(ref);
