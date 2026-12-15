# isar_flutter_libs ローカルパッチ

- 基準版: `3.1.0+1`
- 公式メタデータ: https://pub.dev/api/packages/isar_flutter_libs/versions/3.1.0%2B1
- 公式archive: https://pub.dev/api/archives/isar_flutter_libs-3.1.0%2B1.tar.gz
- Archive SHA-256: `bc6768cc4b9c61aabff77152e7f33b4b17d2fc93134f7af1c3dd51500fe8d5e8`（2026-12-14に公開メタデータと取得内容を照合）

## 保持する差分

公式archiveとの差分は次のとおり。`lib/`、macOS・Linux・Windows（バイナリを含む）、`pubspec.yaml`、`LICENSE`は同一。

- `android/build.gradle`: `namespace` を追加し、`compileSdkVersion` を30から34にした。現行のAGPでビルドするため。
- `android/src/main/jniLibs/*/libisar.so`（4 ABI）: 16KB page size対応と、ビルド元のパスの置換のためにIsar 3.1.0+1から再ビルドした。入力、手順、出力のハッシュは [ANDROID_16KB_BUILD.md](ANDROID_16KB_BUILD.md)。
- iOSをSwiftPM構成にする。
  - `ios/isar.xcframework` を `ios/isar_flutter_libs/` の下へ移した。3ファイル（`Info.plist` と2つの `libisar.a`）は内容が同一。
  - `ios/Classes/` のSwiftプラグインとObjective-Cラッパーを、Objective-Cだけのプラグインへまとめた。上流と同じく登録処理は何もせず、静的ライブラリのsymbolを参照するメソッドだけを持つ。`IsarFlutterLibsPlugin.h` と `binding.h` は内容が同一。
  - `Package.swift`（Swift tools 5.9、iOS 12.0、binary target）を追加し、podspecの参照先を移動先に合わせた。podspecのiOS 11.0指定は変えていない。

`ANDROID_16KB_BUILD.md` と `pubspec.lock` は公式archiveにないファイル。

## バイナリの出所

同梱する全バイナリのSHA-256と、公式archiveと一致するかどうかは [native_binary_provenance.json](../../assets/licenses/native_binary_provenance.json) に記録する。`python3 scripts/maintenance/check_patch_records.py` が、実ファイルと記録の一致を検査する。Androidのバイナリを作り直した場合は、`ANDROID_16KB_BUILD.md` と記録の両方を更新する。

## 復帰の条件

公式版が現行のFlutter・ビルドツール、iOSのSwiftPM、Androidの16KB page sizeに同等の対応をし、保存済みデータベースを開き直せることを確認できたら戻す。

## 確認

Androidは `dart run scripts/maintenance/check_android_elf_alignment.dart` とパッケージ後の既存データベースの再読み込み、iOSはビルドと起動を確認する。Linux / Windowsの実行時の挙動は未検証。
