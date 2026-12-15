# video_thumbnail ローカルパッチ

- 基準版: `0.5.6`
- 公式メタデータ: https://pub.dev/api/packages/video_thumbnail/versions/0.5.6
- 公式archive: https://pub.dev/api/archives/video_thumbnail-0.5.6.tar.gz
- Archive SHA-256: `181a0c205b353918954a881f53a3441476b9e301641688a581e0c13f00dc588b`（2026-12-14に公開メタデータと取得内容を照合）

## 保持する差分

公式archiveとの差分は次のとおり。`lib/`、AndroidのJava実装とmanifest、`pubspec.yaml`、`LICENSE`は同一。

- iOSをSwiftPM構成にする。`ios/Classes/VideoThumbnailPlugin.h` / `.m` を内容を変えずに `ios/video_thumbnail/Sources/video_thumbnail/` へ移し、`ios/video_thumbnail/Package.swift`（Swift tools 5.9、iOS 12.0、`libwebp-Xcode` 1.5.0以上）を追加した。podspecは `source_files` と公開ヘッダーの場所を移動先に合わせ、最低版を8.0から12.0にした。理由はiOSのネイティブ依存をSwift Package Managerへ一本化しているため。
- `android/build.gradle` は `jcenter()` を `mavenCentral()` へ置き換え、`compileSdkVersion` を33から36にした。理由はAGP 8.13のAAR metadata検査。min / target SDKと実行時の挙動は変えていない。

次は同梱しない: `example/`、`android/` のGradle wrapper設定・`settings.gradle`、`test/`、`grep`、`video_file.png`、`video_url.png`。

## 復帰の条件

公式版がSwiftPMと同じAndroidのビルド設定に対応し、動画サムネイルをRelease buildで検証できたら戻す。

## 確認

`scripts/maintenance/path_override_upstream_hashes.json` はAndroidの実装と `lib/` が上流と一致することを検査する。iOSのファイルと `build.gradle` はこの検査の対象外。更新時は公式archiveのハッシュ、上の差分、Android debug / Release(R8)、iOSのビルドを確認する。実際の動画からの生成は実端末で別に確認する。
