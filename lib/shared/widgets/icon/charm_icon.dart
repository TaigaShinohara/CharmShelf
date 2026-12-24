import 'themed_svg_icon.dart';

/// Shared symbol for charms: a tilted label hanging from a ring, drawn like
/// the bracelet charm chip. Search and filter use the standard Material icons.
class CharmIcon extends ThemedSvgIcon {
  const CharmIcon({super.key, super.size, super.color})
    : super('assets/images/icon/charm.svg');

  /// Selected or active state.
  const CharmIcon.filled({super.key, super.size, super.color})
    : super('assets/images/icon/charm_filled.svg');

  /// Adding charms, to one item or to a selection.
  const CharmIcon.add({super.key, super.size, super.color})
    : super('assets/images/icon/charm_add.svg');
}
