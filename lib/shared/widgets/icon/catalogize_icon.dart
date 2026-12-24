import 'themed_svg_icon.dart';

/// Shared catalog symbol: a folder with a small charm hanging at its corner.
class CatalogizeIcon extends ThemedSvgIcon {
  /// Solid version for selected states and small badges.
  const CatalogizeIcon({super.key, super.size, super.color})
    : super('assets/images/icon/catalogize.svg');

  const CatalogizeIcon.outlined({super.key, super.size, super.color})
    : super('assets/images/icon/catalogize_outline.svg');

  /// A single file made into a catalog.
  const CatalogizeIcon.file({super.key, super.size, super.color})
    : super('assets/images/icon/catalog_file.svg');

  const CatalogizeIcon.release({super.key, super.size, super.color})
    : super('assets/images/icon/catalog_release.svg');
}
