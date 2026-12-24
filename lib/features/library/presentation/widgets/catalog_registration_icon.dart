import 'package:material_ui/material_ui.dart';

import '../../../../shared/widgets/icon/catalogize_icon.dart';

/// 元のフォルダ・ファイルがカタログになることを示すアイコン。
/// フォルダ（ファイル）の角にチャームが下がった形で表す。
class CatalogRegistrationIcon extends StatelessWidget {
  const CatalogRegistrationIcon.folder({super.key, this.color})
    : isFolder = true;
  const CatalogRegistrationIcon.file({super.key, this.color})
    : isFolder = false;

  final bool isFolder;

  /// 塗りつぶしボタン等では、その面に対応する前景色を渡す。
  /// 未指定なら周りの IconTheme の色を使う。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return isFolder
        ? CatalogizeIcon.outlined(color: color)
        : CatalogizeIcon.file(color: color);
  }
}
