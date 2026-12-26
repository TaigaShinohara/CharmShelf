import 'package:private_shelf/core/error/app_error.dart';
import 'package:private_shelf/core/error/result.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/folder_summary.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/inherited_visibility.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/storage_ref.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';

abstract class MediaRepository {
  /// メディアを保存（新規・更新）
  Future<Result<void, AppError>> save(MediaItem item);

  /// 保存済みの項目を書き込みトランザクションの中で読み直し、[change] を反映して保存する。
  ///
  /// 既存の項目の更新には [save] ではなくこちらを使う。読み込み済みの項目を
  /// 丸ごと保存すると、その間の別の更新が消える。[change] では変えたい項目だけを
  /// 変更する。項目が削除済みなら、復活させず失敗を返す。
  Future<Result<MediaItem, AppError>> updateItem(
    int id,
    void Function(MediaItem current) change,
  );

  /// [updateItem] の一括版。[ids] のうち削除済みの項目は、復活させず読み飛ばす。
  Future<Result<void, AppError>> updateItems(
    List<int> ids,
    void Function(MediaItem current) change,
  );

  /// 取り込み元がまだ記録されていない項目に、[originalPath] を記録する。
  ///
  /// ほかの項目は、保存済みの内容のまま変えない。
  Future<Result<void, AppError>> recordOriginalPath(
    int id,
    String originalPath,
  );

  /// 生成済みサムネイルのパスだけを保存し、一覧監視を再実行しない。
  Future<Result<void, AppError>> saveGeneratedThumbnailPath(
    int id,
    String itemPath,
    String thumbnailPath,
  );

  /// 複数のメディアを一括保存
  Future<Result<void, AppError>> saveAll(List<MediaItem> items);

  /// IDで取得
  Future<Result<MediaItem?, AppError>> getById(int id);

  /// UIDで取得
  Future<Result<MediaItem?, AppError>> getByUid(String uid);

  /// 全件取得（検証用・初期ロード用）
  Future<Result<List<MediaItem>, AppError>> getAll({MediaFilter? filter});

  Future<Result<List<MediaItem>, AppError>> getPage({
    required MediaFilter filter,
    required int offset,
    required int limit,
  });

  /// Invalidates an open page session; does not load any file or tag data.
  Stream<void> watchLibraryChanges({required MediaFilter filter});

  /// 検索条件に応じたメディアのストリームを取得
  Stream<List<MediaItem>> watchAll({MediaFilter? filter});

  /// 最近閲覧した項目を、フィルター適用後の閲覧日時順で取得する。
  Future<Result<List<MediaItem>, AppError>> getRecentMedia({
    int limit = 10,
    MediaSourceType? sourceType,
    bool? isHidden,
  });

  /// 最近閲覧した項目を、全件ロードせずに監視する。
  Stream<List<MediaItem>> watchRecentMedia({
    int limit = 10,
    MediaSourceType? sourceType,
    bool? isHidden,
  });

  /// 削除
  Future<Result<void, AppError>> delete(int id);

  /// 一括削除
  Future<Result<void, AppError>> deleteAll(List<int> ids);

  /// アイテム・カタログ・関連参照を単一DBトランザクションで削除する。
  Future<Result<void, AppError>> deleteGraph(
    List<int> itemIds,
    List<int> collectionIds,
  );

  /// アイテム・カタロググラフを復元可能なごみ箱状態へ移す。
  Future<Result<void, AppError>> moveGraphToTrash(
    List<int> itemIds,
    List<int> collectionIds, {
    required int rootItemId,
    required String? trashPath,
    required DateTime trashedAt,
  });

  /// ごみ箱一覧に表示する削除ルートを取得する。
  Future<Result<List<MediaItem>, AppError>> getTrashedRoots();

  /// 単一の削除操作に属するごみ箱内アイテムを取得する。
  Future<Result<List<MediaItem>, AppError>> getTrashedItems(String rootPath);

  /// 単一の削除操作に属するごみ箱内カタログを取得する。
  Future<Result<List<MediaCollection>, AppError>> getTrashedCollections(
    String rootPath,
  );

  /// 復元対象と同じパスを持つ通常項目・カタログを取得する。
  Future<Result<List<String>, AppError>> getTrashRestoreConflicts(
    String rootPath,
  );

  /// [targetPathById]（書き込むカタログのIDと、書き込み先のパス）のうち、
  /// ほかのごみ箱のカタログがすでに使っているパスを返す。
  ///
  /// カタログの path は一意索引なので、そのまま書き込むとごみ箱の記録が置き換わる。
  /// 物理ファイルを動かす前に確かめるために使う。
  Future<Result<List<String>, AppError>> getTrashedCatalogConflicts(
    Map<int, String> targetPathById,
  );

  /// [oldPath] とその中のカタログを [newPath] 側へ移すとき（移動・改名・複製）、
  /// 一緒に移らないごみ箱のカタログがすでに使っている移動先のパスを返す。
  Future<Result<List<String>, AppError>> getTrashedCatalogMoveConflicts(
    String oldPath,
    String newPath,
  );

  /// 指定ルート配下のアイテム・カタログをごみ箱状態から復元する。
  Future<Result<void, AppError>> restoreGraphFromTrash(
    String rootPath, {
    String? targetRootPath,
    String? targetParentPath,
  });

  /// 親フォルダパスで取得（階層表示用）
  Future<Result<List<MediaItem>, AppError>> getByParentPath(String? parentPath);

  /// 削除など、フォルダの中身をまとめて扱う操作の対象にする直下の子を取得する。
  ///
  /// 表示用の [getByParentPath] はアーカイブ済みの項目を除くので、操作には
  /// 使わない。ここではアーカイブ・非表示・見つからない項目も含め、
  /// ごみ箱の項目だけを除く。並びはパス順で、カタログやタグは読み込まない。
  Future<Result<List<MediaItem>, AppError>> getGraphChildren(String parentPath);

  /// Direct file candidates only; no collection/tag hydration or display sort.
  Future<Result<List<MediaItem>, AppError>> getCoverCandidates(
    String parentPath,
  );

  /// パスで取得
  ///
  /// 既定では使用中の項目だけを返す。ごみ箱の項目は元のパスのまま残るので、
  /// 同じパスに作り直した項目と取り違えないようにする。ごみ箱の項目も
  /// 必要なとき（外部のアクセス権を解放してよいかの確認など）だけ
  /// [includeTrashed] を true にする。
  Future<Result<MediaItem?, AppError>> getByPath(
    String path, {
    bool includeTrashed = false,
  });

  /// ピン留めされたコレクションを取得
  Future<Result<List<MediaCollection>, AppError>> getPinnedCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// ピン留めされたコレクションを監視
  Stream<List<MediaCollection>> watchPinnedCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// お気に入り登録されたコレクションを取得
  Future<Result<List<MediaCollection>, AppError>> getFavoriteCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// お気に入り登録されたコレクションを監視
  Stream<List<MediaCollection>> watchFavoriteCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// アーカイブされたコレクションを取得
  Future<Result<List<MediaCollection>, AppError>> getArchivedCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// アーカイブされたコレクションを監視
  Stream<List<MediaCollection>> watchArchivedCollections({
    CollectionType? type,
    bool? isHidden,
  });

  /// 非表示にされたコレクションを取得
  Future<Result<List<MediaCollection>, AppError>> getHiddenCollections({
    CollectionType? type,
    bool? isArchived,
  });

  /// 非表示にされたコレクションを監視
  Stream<List<MediaCollection>> watchHiddenCollections({
    CollectionType? type,
    bool? isArchived,
  });

  /// 非表示にされたアイテムを監視
  Stream<List<MediaItem>> watchHiddenItems({bool? isArchived});

  /// 最近閲覧したコレクションを取得（lastViewedAt降順）
  Future<Result<List<MediaCollection>, AppError>> getRecentlyViewedCollections({
    int limit = 10,
    bool? isExternal,
    bool? isHidden,
  });

  /// 最近閲覧したコレクションを監視
  Stream<List<MediaCollection>> watchRecentlyViewedCollections({
    int limit = 10,
    bool? isExternal,
    bool? isHidden,
  });

  /// コレクションを保存
  Future<Result<void, AppError>> saveCollection(MediaCollection collection);

  /// 保存済みの棚を書き込みトランザクションの中で読み直し、[change] を反映して保存する。
  ///
  /// 既存の棚の更新には [saveCollection] ではなくこちらを使う。読み込み済みの棚を
  /// 丸ごと保存すると、その間の別の更新が消える。[change] では変えたい項目だけを
  /// 変更する。棚が削除済みなら、復活させず失敗を返す。
  Future<Result<MediaCollection, AppError>> updateCollection(
    int id,
    void Function(MediaCollection current) change,
  );

  /// 棚 [collectionId] と、その中のすべての棚・項目（ごみ箱にある子孫と、
  /// 棚と同じパスのフォルダ項目を含む）に、一つの書き込みトランザクションで
  /// 変更を当てる。
  ///
  /// 非表示・アーカイブのように、棚とその中身がそろっていないと意味が変わる
  /// 状態に使う。どれか一つでも書けなければ何も変えずに失敗を返すので、
  /// 棚だけ非表示で中身が通常の一覧に残る、といった途中の状態にならない。
  /// [changeCollection] と [changeItem] ではパスを変えない。
  Future<Result<void, AppError>> updateCollectionTree(
    int collectionId, {
    required void Function(MediaCollection current) changeCollection,
    required void Function(MediaItem current) changeItem,
  });

  /// 登録解除とタグの使用回数・関連解除を同じトランザクションで保存する。
  /// ファイル、メモ、表示名、お気に入りは保持し、確定した状態を返す。
  Future<Result<MediaCollection?, AppError>> decatalogifyCollection(int id);

  /// ビューワーの最終閲覧位置だけを単一トランザクションで更新する。
  /// [repairLinks] が false なら、棚全体のリンク修復を省く。ただし閲覧中の項目が
  /// 棚につながっていなければ、指定にかかわらず修復する。
  Future<Result<bool, AppError>> updateCollectionLastViewed(
    String path, {
    required int itemId,
    required DateTime viewedAt,
    bool repairLinks = true,
  });

  /// コレクション上のタグ付けをトグル（使用回数更新を含む）
  ///
  /// 引数の棚とタグは対象の特定にだけ使い、DBの最新の内容へ反映する。
  Future<Result<void, AppError>> toggleTagOnCollection(
    MediaCollection collection,
    Tag tag,
  );

  /// コレクションのタグを指定されたタグ一覧に同期（差分の usageCount 更新を含む一括処理）
  ///
  /// 引数の棚とタグは対象の特定にだけ使い、DBの最新の内容へ反映する。
  Future<Result<void, AppError>> syncTagsOnCollection(
    MediaCollection collection,
    List<Tag> targetTags,
  );

  /// UIDでコレクション取得
  /// 複数の棚へ、複数のタグをまとめて付ける（[add] が false なら外す）。
  ///
  /// 引数の棚とタグは対象の特定にだけ使い、DBの最新の内容へ反映する。
  /// 使用回数の更新を含め、すべて反映するか、何も変えないかのどちらかになる。
  Future<Result<void, AppError>> updateTagsOnCollections(
    List<MediaCollection> collections,
    List<Tag> tags, {
    required bool add,
  });

  Future<Result<MediaCollection?, AppError>> getCollectionByUid(String uid);

  /// パスでコレクションを取得
  ///
  /// 既定では使用中のカタログだけを返す。ごみ箱のカタログは元のパスのまま
  /// 残るので、同じパスに作り直したフォルダの操作がそちらに効かないようにする。
  Future<Result<MediaCollection?, AppError>> getCollectionByPath(
    String path, {
    bool includeTrashed = false,
  });

  /// 外部参照コレクション一覧を取得
  Future<Result<List<MediaCollection>, AppError>> getExternalCollections({
    MediaFilter? filter,
  });

  /// コレクションを削除
  Future<Result<void, AppError>> deleteCollection(int id);

  /// StorageRef を保存
  Future<Result<void, AppError>> saveStorageRef(StorageRef ref);

  /// UIDでStorageRef取得
  Future<Result<StorageRef?, AppError>> getStorageRefByUid(String uid);

  /// 所有者に紐づくStorageRef取得
  Future<Result<List<StorageRef>, AppError>> getStorageRefsByOwner(
    String ownerUid,
    StorageOwnerType ownerType,
  );

  /// StorageRef を削除
  Future<Result<void, AppError>> deleteStorageRef(int id);

  /// 移動したディレクトリ配下のアイテムのパスを再帰的に更新
  Future<Result<void, AppError>> updatePathsForMovedDirectory(
    String oldPath,
    String newPath,
  );

  /// カバー画像として使用されているコレクションの画像パスを更新
  Future<Result<void, AppError>> updateCoverImagePath(
    String oldPath,
    String newPath,
  );

  /// 指定されたパス配下のコレクションを取得 (再帰的)
  ///
  /// 既定では使用中のものだけを返す。同じパスに作り直したフォルダの下には、
  /// 前のフォルダのごみ箱の記録が残っていることがある。
  Future<Result<List<MediaCollection>, AppError>> getDescendantCollections(
    String path, {
    bool includeTrashed = false,
  });

  /// 指定されたパス配下のアイテムを取得 (再帰的)
  ///
  /// 既定では使用中のものだけを返す（[getDescendantCollections] と同じ）。
  Future<Result<List<MediaItem>, AppError>> getDescendants(
    String path, {
    bool includeTrashed = false,
  });

  /// [parentPath] のフォルダか、その上のフォルダのどれかが非表示・アーカイブなら
  /// それぞれ true と、解除したときに一緒に戻す棚を返す。後からフォルダに入る項目へ引き継ぐ状態を決めるのに使う。
  /// 非表示・アーカイブは切り替えた時点で中の項目へ写すため、後から入る項目にも
  /// 同じ状態を付けないと、通常の一覧や検索に出てしまう。
  Future<Result<InheritedVisibility, AppError>> getInheritedVisibility(
    String? parentPath,
  );

  /// 動画の指定位置でサムネイルを更新
  Future<Result<void, AppError>> updateThumbnail(int id, int positionMs);

  /// カタログ情報ヘッダーの展開状態を更新
  Future<Result<void, AppError>> updateCollectionHeaderExpanded(
    int id,
    bool expanded,
  );

  /// IDでコレクションを取得
  Future<Result<MediaCollection?, AppError>> getCollectionById(int id);

  /// フォルダ直下のサマリー情報（件数・代表画像）を高速に取得
  /// 一覧と揃えるため、ごみ箱とアーカイブ済みの項目は含めない。
  Future<Result<FolderSummary, AppError>> getFolderSummary(
    String folderPath, {
    bool? isHidden,
  });

  /// 条件に一致するアイテムが1件以上存在するか確認
  Future<Result<bool, AppError>> hasAnyItems({
    MediaSourceType? sourceType,
    bool? isArchived,
    bool? isHidden,
  });

  /// アイテム存在状況を監視
  Stream<bool> watchHasAnyItems({
    MediaSourceType? sourceType,
    bool? isArchived,
    bool? isHidden,
  });
}
