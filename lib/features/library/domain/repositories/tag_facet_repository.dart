import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';

abstract class TagFacetRepository {
  Future<Result<void, AppError>> save(TagFacet facet);

  /// 保存済みの Facet を書き込みトランザクションの中で読み直し、IDごとの変更を
  /// 反映して、まとめて保存する。
  ///
  /// 既存の Facet の更新には [save] ではなくこちらを使う。読み込み済みの Facet を
  /// 丸ごと保存すると、その間の別の更新が消える。変更では変えたい項目だけを
  /// 変える。削除済みの Facet は復活させず読み飛ばすが、[requiredId] の Facet が
  /// 削除済みなら、何も書かずに失敗を返す。
  Future<Result<void, AppError>> updateAll(
    Map<int, void Function(TagFacet current)> changes, {
    int? requiredId,
  });

  Future<Result<TagFacet?, AppError>> getById(int id);
  Future<Result<TagFacet?, AppError>> getByName(String name);
  Future<Result<List<TagFacet>, AppError>> getAll();
  Stream<List<TagFacet>> watchFacets();
  Future<Result<void, AppError>> delete(int id);

  /// Facet配下のタグを移管してから、元Facetを単一トランザクションで削除する。
  Future<Result<void, AppError>> deleteAndReassignTags(
    int id,
    TagFacet replacement,
  );
}
