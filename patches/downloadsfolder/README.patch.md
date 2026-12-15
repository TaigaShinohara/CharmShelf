# downloadsfolder ローカルパッチ

- 基準版: `2.0.0-pre.1`
- 公式メタデータ: https://pub.dev/api/packages/downloadsfolder/versions/2.0.0-pre.1
- 公式archive: https://pub.dev/api/archives/downloadsfolder-2.0.0-pre.1.tar.gz
- Archive SHA-256: `619071a22b1987ecf41f2f16f3965074bcf682646264e6bccd16d9b2acb4cee3`（2026-12-14に公開メタデータと取得内容を照合）

## 保持する差分

公式archiveとの差分は次のとおり。`lib/`、Androidの実装とmanifest、macOS、Windowsの実装、`pubspec.yaml`、`LICENSE`は同一。

- iOSをSwiftPM構成にする。`ios/Classes/DownloadsfolderPlugin.swift` を内容を変えずに `ios/downloadsfolder/Sources/downloadsfolder/` へ移し、`ios/downloadsfolder/Package.swift`（Swift tools 5.9、iOS 12.0）を追加した。`ios/downloadsfolder.podspec` は `source_files` を移動先に合わせた。podspecのiOS 11.0指定は変えていない。理由はiOSのネイティブ依存をSwift Package Managerへ一本化しているため。
- `android/build.gradle` は `kotlin-android` の適用と `kotlinOptions` を外し、`kotlin.compilerOptions`（JVM 17）へ置き換えた。理由はAGP内蔵のKotlinでビルドするため（[台帳](../../docs/DEPENDENCY_OVERRIDES.md#built-in-kotlin)）。

次は同梱しない: `example/`、`android/` のGradle wrapper・`gradlew`・`settings.gradle`、`android/src/test/`、`windows/test/`。

## 復帰の条件

公式版がiOSのSwiftPMマニフェストとBuilt-in Kotlinの両方に対応し、置き換えた構成をRelease buildで検証できたら公式版へ戻す。2026-12-14時点の公式の最新は2.0.0（台帳の「Built-in Kotlin」の表のとおり、Built-in Kotlinには対応）。

## 確認

`scripts/maintenance/path_override_upstream_hashes.json` はAndroidの実装と `lib/` が上流と一致することを検査する。iOSのファイルと `build.gradle` はこの検査の対象外。更新時は公式archiveのハッシュ、上の差分、Android debug / Release(R8)、iOSのビルドを確認する。ダウンロード先への書き出しは実端末で別に確認する。
