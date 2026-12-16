import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';

abstract class TagRepository {
  /// タグを保存（新規・更新）
  Future<Result<void, AppError>> save(Tag tag);

  /// 複数のタグを一括保存（単一トランザクション）
  Future<Result<void, AppError>> saveAll(List<Tag> tags);

  /// 保存済みのタグを書き込みトランザクションの中で読み直し、IDごとの変更を
  /// 反映して、まとめて保存する。
  ///
  /// 既存のタグの更新には [save] や [saveAll] ではなくこちらを使う。読み込み済みの
  /// タグを丸ごと保存すると、その間の別の更新が消える。変更では変えたい項目だけを
  /// 変える。削除済みのタグは復活させず読み飛ばすが、[requiredId] のタグが
  /// 削除済みなら、何も書かずに失敗を返す。
  Future<Result<void, AppError>> updateAll(
    Map<int, void Function(Tag current)> changes, {
    int? requiredId,
  });

  /// IDで取得
  Future<Result<Tag?, AppError>> getById(int id);

  /// キーで取得
  Future<Result<Tag?, AppError>> getByKey(String key);

  /// 全件取得
  Future<Result<List<Tag>, AppError>> getAll();

  /// タグ一覧を監視
  Stream<List<Tag>> watchTags();

  /// Facetで取得
  Future<Result<List<Tag>, AppError>> getByFacetId(int facetId);

  /// Levelで取得
  Future<Result<List<Tag>, AppError>> getByFacetAndLevel(
    int facetId,
    int level,
  );

  /// 子タグ取得
  Future<Result<List<Tag>, AppError>> getChildren(int parentId);

  /// 削除
  Future<Result<void, AppError>> delete(int id);

  /// タグの使用回数を全件再計算する
  Future<Result<void, AppError>> recalculateUsageCounts();
}
