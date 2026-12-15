import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'secret_mode_provider.g.dart';

// シークレットモード（非表示項目を表示する状態）。
//
// 端末に保存しない、そのアプリの起動中だけの状態。アプリを再起動したときと、
// アプリロックでロックされたとき（[reset]）に、オフへ戻る。非表示項目を
// 見せたまま、ロックや再起動をまたがせないため。
//
// 以前の版は `library_hidden_mode` に保存していた。その値は今は読まない。
@Riverpod(keepAlive: true)
class SecretMode extends _$SecretMode {
  @override
  FutureOr<bool> build() => false;

  /// シークレット表示のオンオフを切り替える
  Future<void> toggle() async {
    state = AsyncData(!(state.value ?? false));
  }

  /// シークレット表示をオフに戻す。ロックされたときに呼ぶ。
  void reset() {
    if (state.value == false) return;
    state = const AsyncData(false);
  }
}
