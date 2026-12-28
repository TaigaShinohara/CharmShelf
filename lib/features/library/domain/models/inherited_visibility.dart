import 'collection.dart';
import 'media_item.dart';

/// 上のフォルダから引き継ぐ非表示・アーカイブと、その解除元。
///
/// 後からフォルダに入る項目には、状態だけでなく「どの棚が付けたか」も残す。
/// 残さないと個別に隠したものと区別できず、棚を解除しても隠れたままになる。
class InheritedVisibility {
  const InheritedVisibility({
    this.hidden = false,
    this.archived = false,
    this.hiddenBy,
    this.archivedBy,
  });

  static const none = InheritedVisibility();

  final bool hidden;
  final bool archived;

  /// 解除したときに一緒に戻す棚。棚の記録がないフォルダから引き継ぐときは null。
  final String? hiddenBy;
  final String? archivedBy;

  bool get isComplete => hidden && archived;

  /// 棚が中の項目へ付ける解除元の値。
  static String sourceOf(MediaCollection collection) =>
      collection.uid ?? 'local:${collection.id}';

  /// 近いフォルダから順に重ねる。先に見つけた、より近いフォルダの状態を優先する。
  InheritedVisibility underCollection(MediaCollection collection) => _under(
    isHidden: collection.isHidden,
    isArchived: collection.isArchived,
    // 棚自身に解除元がなければ、その棚が隠したもの。
    hiddenBy: collection.hiddenByCatalog ?? sourceOf(collection),
    archivedBy: collection.archivedByCatalog ?? sourceOf(collection),
  );

  InheritedVisibility underFolder(MediaItem folder) => _under(
    isHidden: folder.isHidden,
    isArchived: folder.isArchived,
    hiddenBy: folder.hiddenByCatalog,
    archivedBy: folder.archivedByCatalog,
  );

  InheritedVisibility _under({
    required bool isHidden,
    required bool isArchived,
    required String? hiddenBy,
    required String? archivedBy,
  }) => InheritedVisibility(
    hidden: hidden || isHidden,
    archived: archived || isArchived,
    hiddenBy: !hidden && isHidden ? hiddenBy : this.hiddenBy,
    archivedBy: !archived && isArchived ? archivedBy : this.archivedBy,
  );

  /// すでに隠れている項目は、それを隠した元（個別の選択を含む）を変えない。
  void applyToItem(MediaItem item) {
    if (hidden && !item.isHidden) {
      item
        ..isHidden = true
        ..hiddenByCatalog = hiddenBy;
    }
    if (archived && !item.isArchived) {
      item
        ..isArchived = true
        ..archivedByCatalog = archivedBy;
    }
  }

  /// [applyToItem] と同じ。
  void applyToCollection(MediaCollection collection) {
    if (hidden && !collection.isHidden) {
      collection
        ..isHidden = true
        ..hiddenByCatalog = hiddenBy;
    }
    if (archived && !collection.isArchived) {
      collection
        ..isArchived = true
        ..archivedByCatalog = archivedBy;
    }
  }
}
