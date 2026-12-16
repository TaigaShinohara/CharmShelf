import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/data/repositories/tag_facet_repository_provider.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/application/use_cases/tag_use_cases.dart';

part 'tag_facet_view_model.g.dart';

/// タグファセットをIDでO(1)参照するための共有マッププロバイダー
final tagFacetByIdProvider = Provider<Map<int, TagFacet>>((ref) {
  final facets = ref.watch(tagFacetListViewModelProvider).value;
  if (facets == null || facets.isEmpty) return const {};
  return {for (final facet in facets) facet.id: facet};
});

@riverpod
class TagFacetListViewModel extends _$TagFacetListViewModel {
  @override
  Stream<List<TagFacet>> build() {
    return Stream.fromFuture(
      ref.watch(tagFacetRepositoryProvider.future),
    ).asyncExpand((repo) => repo.watchFacets());
  }

  Future<void> addFacet(String name, {int? colorValue, int? sortOrder}) async {
    final useCase = ref.read(createTagFacetUseCaseProvider);
    final result = await useCase.invoke(
      name,
      colorValue: colorValue,
      sortOrder: sortOrder,
    );
    if (result is Success) {
      ref.invalidateSelf();
    } else if (result is Failure<TagFacet, AppError>) {
      throw result.error;
    }
  }

  Future<void> updateFacet(
    TagFacet facet, {
    required String name,
    int? colorValue,
    int? sortOrder,
  }) async {
    final useCase = ref.read(updateTagFacetUseCaseProvider);
    final result = await useCase.invoke(
      facet,
      name: name,
      colorValue: colorValue,
      sortOrder: sortOrder,
    );
    if (result is Success) {
      ref.invalidateSelf();
    } else if (result is Failure<void, AppError>) {
      throw result.error;
    }
  }

  Future<void> deleteFacet(int id) async {
    final useCase = ref.read(deleteTagFacetUseCaseProvider);
    final result = await useCase.invoke(id);
    if (result is Success) {
      ref.invalidateSelf();
    } else if (result is Failure<void, AppError>) {
      throw result.error;
    }
  }

  Future<void> reorderFacets(List<TagFacet> ordered) async {
    final repo = await ref.read(tagFacetRepositoryProvider.future);
    // 一覧は読み込んだ時点の内容なので、書き戻さず、並び順だけを書く。
    final result = await repo.updateAll({
      for (final (index, facet) in ordered.indexed)
        facet.id: (current) => current.sortOrder = index,
    });
    if (result is Failure<void, AppError>) {
      throw result.error;
    }
    for (final (index, facet) in ordered.indexed) {
      facet.sortOrder = index;
    }
    ref.invalidateSelf();
  }
}
