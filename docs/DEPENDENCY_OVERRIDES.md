# ローカル依存パッチ監査台帳

採用済みの直接依存パッチは `dependencies` のpath参照を正本とし、間接依存パッチは `dependency_overrides` で参照します。新しい公式版へ更新する際は、ローカル版との差分を確認し、Android/iOSビルドと全テストが通れば対応するpath参照・overrideを公式版へ戻します。

| パッケージ | 基準バージョン | 主な対象 | fork理由・復帰条件 |
|---|---:|---|---|
| isar_flutter_libs | 3.1.0+1 | Android/iOS/Desktop | 現行Flutter・ビルドツール、iOS SwiftPM互換、およびAndroid 16KB page size対応。公式版で同等修正後に復帰 |
| shared_storage | 0.8.1 | Android | namespace/AGP互換。`listFiles` はカーソルなし・`EXTRA_ERROR`・例外をストリームのエラーとして返す（黙って空や一部の一覧にしない）。公式版がAGP 8以降へ対応し、同じ失敗通知を確認後に復帰 |
| audio_service | 0.18.19 | Android/iOS | 現行プラットフォームビルド互換。公式版検証後に復帰 |
| audio_session | 0.2.4 | iOS | 中断通知の `wasSuspended` 取得を、非推奨キーの置換先へOS版ごとに切り替える。ほかのruntime・manifest・マイク権限の扱いは上流と同じ。公式版が同等の扱いになり、iOSのビルドと音声回帰を検証後に復帰 |
| objective_c | 9.6.2 | iOS/macOS（build hook） | `hook/build.dart` にコンパイル時のpath置換フラグを足し、生成物にビルド機の個人pathを残さない。`lib/`・`src/` は上流と同じ。公式版の生成物がarchive検査を通ることを確認できたら復帰 |
| device_info_plus | 13.3.0 | Android/iOS/Desktop/Web | 現行ビルド設定互換、WindowsのWin32Result/bool/文字列・registry3 API対応。公式版検証後に復帰 |
| android_file_picker | 2.1.1 | Android | parentは公式file_picker13.3.0を採用。アプリ独自cancelPendingRequestと、キャンセル後の旧ActivityResult・IO完了を新しい選択へ混入させない識別を保持。`file_picker_platform_interface` 4.5.0向けに `saveFile` のシグネチャだけを合わせる。公式実装が同等契約を持ち合成回帰と実機を検証後に復帰 |
| flutter_image_compress_common | 1.1.1 | 共通 | SwiftPMでMantle 2.2.0、SDWebImage 5.21.7、ローカルSDWebImageWebPCoder 0.15.0を固定。公式版で同等構成をRelease検証後に復帰 |
| SDWebImageWebPCoder | 0.15.0 | iOS | pubパッケージではなく、flutter_image_compress_commonがSwiftPMのローカル依存として使うsource。SwiftPM manifestを固定し、ICCProfileの非推奨警告を解消。同パッチを公式版へ戻す時点で見直す |
| libwebp-Xcode | 1.5.0（libwebp v1.5.0） | iOS | pubパッケージではなく、SDWebImageWebPCoderがSwiftPMのローカル依存として使うsource。上流はlibwebpをgitサブモジュールで取得し、クリーンビルドごとの取得に手元で約15分かかったため、ビルドに使う部分をそのまま同梱する（内容の変更なし）。SDWebImageWebPCoderを公式版へ戻す時点で一緒に見直す |
| flutter_local_notifications | 22.3.3 | Android/iOS/macOS/Linux/Windows/Web | 公式runtimeを保持し、Linux8.0.2へのpathとFlutterFramework単一リンクのmanifest差分を維持。platform_interface12/timezone0.11を同一graphで検証。単一リンク構成を公式版で検証後に復帰 |
| flutter_local_notifications_linux | 8.0.2 | Linux | DBus0.8の制約は公式対応済み、runtime/pubspecも原版一致。wire-value回帰を保持し、通知parentと同じgraphを候補計算へ渡すためpath参照を維持 |
| in_app_review | 2.0.12 | Android/iOS | 現行ストアSDK互換。公式版検証後に復帰 |
| local_auth_darwin | 2.0.5 | iOS/macOS | 現行Xcode/認証API互換。公式版検証後に復帰 |
| open_file_android | 1.1.0 | Android | 外部アプリへ渡す権限を、受け取るActivityへの読み取りだけにする（上流は対応する全アプリへ読み書きを付与し取り消さない）。公式版が同じ範囲に限るようになれば復帰 |
| open_file_ios | 1.1.0 | iOS | 公式runtimeへrebaseし、FlutterFramework単一リンクのSwiftPM構成を維持。公式版で同等構成を検証後に復帰 |
| permission_handler_apple | 9.6.4 | iOS/macOS | 公式runtimeへrebaseし、SwiftPMのcamera/photos/notificationsのみ許可する既存構成を維持。権限範囲と単一リンクを公式版で検証後に復帰 |
| shared_preferences_foundation | 2.6.0 | iOS/macOS | アプリ内設定の保存先に合わせてUserDefaultsの理由をCA92.1とする |
| path_provider_foundation | 2.5.1 | iOS/macOS | SDK個別のPrivacy Manifestが付属するSwiftPM版に固定。FFI版での同梱方法が確定した時点で見直す |
| downloadsfolder | 2.0.0-pre.1 | iOS/Android/Desktop | iOS SwiftPMマニフェスト追加。公式版に同等マニフェストが入り、Android/Dart差分なしとReleaseで検証できたら復帰 |
| secure_application | 4.1.0 | iOS/Android/Web/Windows | iOS SwiftPM化、UISceneごとの非active保護、複数window解除へ移行。覆いはsceneが前面へ戻った時点でも外し、ロック画面に残さない。AndroidはAGP 8.13のAAR metadata検査に合わせcompile SDK 36を使用（min/target SDKとruntimeは維持）。公式版で同等挙動をSimulator/実機で検証できたら復帰 |
| video_thumbnail | 0.5.6 | iOS/Android | iOS SwiftPMマニフェスト追加。AndroidはAGP 8.13のAAR metadata検査に合わせcompile SDK 36を使用（min/target SDKとruntimeは維持）。公式版に同等対応が入り、動画サムネイルをReleaseで検証できたら復帰 |
| share_plus | 13.3.1 | Android/iOS/Desktop/Web | 現行ビルド設定互換、WindowsのRtlGetVersion/NTSTATUS/Arenaと登録分岐をwin32 6対応。公式版検証後に復帰 |
| pdfium_dart | 0.4.4 | Android/macOS/Windows/host test | 公式版はPDFium（chromium/8125）のtgzをダウンロード時だけSHA-256で照合し、展開済みのライブラリは無検査で再利用する。フックが走るたびに書庫を照合し、照合済みの書庫から展開し直す。公式版が展開済みのライブラリを無検査で使わなくなったら復帰 |
| wakelock_plus | 1.8.2 | Linux/Windows（他platform原版保持） | DBus 0.8系とpackage_info_plus 10系/win32 6系に統一、Windowsのtyped EXECUTION_STATE対応。Androidのテストが起動するよう、Gradle 9が自動で入れなくなったJUnit Platformのランチャーをテスト用に追加。公式版で同じ依存graphとInhibit/Close互換を検証後に復帰 |
| isar_generator | 3.1.0+1 | 開発時コード生成 | analyzer14/build4/source_gen4へ接続する3ファイルのみ移植。Isar3の保存形式・native・14生成テンプレートを維持し、全7モデルの生成トークン一致と合成DBを検証。公式生成器が同等toolchainに対応後に復帰 |
| flutter_secure_storage | 11.2.0 | Android（他OSは公式実装） | 旧ESP/RSA-AES形式の読取と暗号化journalを用いた再試行可能な移行を追加。データ消去によるエラー回避を禁止。詳細と検証は移行記録を参照 |


現行の採用graphは [pubspec.yaml](../pubspec.yaml) と [pubspec.lock](../pubspec.lock) を正本とします。各パッチの変更箇所と上流へ戻す条件は、対応する `patches/` 内の `README.patch*` とライセンスを確認してください。

file_pickerは公式13.3.0のfederated実装を採用します。`file_picker_platform_interface` 4.4.0と4.5.0は `saveFile` に引数を足したため、各platform実装は同じ世代へまとめて上げる必要があります（linux 2.1.0、windows 2.2.0、web 4.3.0、darwin 2.4.4、androidはパッチで対応）。darwinは、iOSの保存処理と一時ファイルの扱いを変えないよう、4.5.0対応のbackportである2.4.4に留めています（2.5系以降は `clearTemporaryFiles` の範囲などが変わる）。未使用の旧file_pickerパッチとDKImagePickerController・DKPhotoGallery・SwiftyGifソースは公開スナップショットから除外しています。

## 更新時の確認

- Flutterは `pubspec.yaml` で固定した3.50.3を使用し、変更する依存と必要な推移依存だけを更新します。
- 上流の版、差分、取得元、hash、ライセンス・著作権表示を保持します。適用条件と対応platformを各パッチへ記録してください。
- モデル生成・静的解析・関連テスト・対象platformのビルドを確認します。hostで検証した結果と実OS・実端末での結果を区別してください。
- iOSのSwiftPM構成と権限を変更する際は、manifest、Info.plist、FlutterFrameworkのリンク構成をまとめて確認します。
- 公式版へ戻す際は、既存パッチの動作契約と依存graphを比較し、復帰理由と未検証範囲を記録します。

上流ソースとの対応とIsar生成器の互換性は、次の既存検査を利用できます。

```sh
python3 scripts/maintenance/check_path_override_upstream.py
python3 scripts/maintenance/check_isar_codegen_compatibility.py
python3 scripts/maintenance/check_patch_records.py
```

`check_patch_records.py` は、`pubspec.yaml` のpath参照と `dependency_overrides` の全パッケージおよび `patches/` の全ディレクトリが上の台帳にあること、各ディレクトリに `README.patch*` があること、`patches/` のネイティブバイナリが[出所の記録](../assets/licenses/native_binary_provenance.json)と一致することを検査します。

[第三者ライセンス一覧](../THIRD_PARTY_NOTICES.md)とアプリ内の完全なnotice snapshotも更新してください。[native由来情報](NATIVE_PROVENANCE.md)にはIsar・PDFiumの取得元とnotice再生成手順を記載しています。Isar Androidバイナリ固有の変更は[16KB対応の記録](../patches/isar_flutter_libs/ANDROID_16KB_BUILD.md)を確認してください。

## iOSのカメラ・マイク利用目的文と image_picker の削除

アプリにはカメラ撮影・録音の画面がなく、`lib/` は `image_picker` を呼びませんでした。そこで `image_picker`（`image_picker_ios`・`image_picker_android` ほかplatform実装を含む）を `pubspec.yaml` から外し、`image_picker_ios` のパッチ（`patches/image_picker_ios`）も削除しました。あわせて、`Info.plist` と `en.lproj`・`ja.lproj` の `InfoPlist.strings` から `NSCameraUsageDescription` と `NSMicrophoneUsageDescription` を外しています。

以前この2つのキーを残していた理由は、バイナリに残るカメラ・マイクAPIの参照が、`NSCameraUsageDescription` なしでApp Storeへアップロードされると「Missing Purpose String（ITMS-90683）」になるおそれがあったためです。参照の出どころは次の3つで、いずれも解消しました。

- `image_picker_ios`: `CameraPermissionChecker.swift` で撮影権限を確認・要求し、撮影ピッカーは動画に音声を含められました。パッチごと削除しました。
- `permission_handler_apple`: 固定許可リスト（[Package.swift](../patches/permission_handler_apple/ios/permission_handler_apple/Package.swift)）の `PERMISSION_CAMERA=1` が `AudioVideoPermissionStrategy` のカメラ分岐を有効にしていました。`lib/` は `Permission.camera` を使わないため、`0` にしました。`PERMISSION_MICROPHONE` は元から `0` です。
- `audio_session`: `AUDIO_SESSION_MICROPHONE=0` で、マイク関連のコードを元からコンパイルから外しています。

削除の時点で、解決済みの依存を調べ、ほかにカメラ・マイクAPIを参照するiOSプラグインがないことを確かめています（`file_picker_darwin` なども対象）。Androidは、`image_picker_android` のmanifestが足していたのは `FileProvider` とGoogle Play servicesのフォトピッカー用 `service` だけで、`uses-permission` はなく、アプリの `AndroidManifest.xml` にも `CAMERA` はありません。権限は変わりません。

`scripts/maintenance/check_ios_archive.py` は、残る3つの利用目的文（`NSPhotoLibraryUsageDescription`・`NSPhotoLibraryAddUsageDescription`・`NSFaceIDUsageDescription`）がArchive内でソースと一致することを検査します。

ライセンスの扱い: `image_picker` 系の8パッケージと、`image_picker` だけが必要としていた推移依存の `file_selector_linux`・`file_selector_macos`・`file_selector_platform_interface`・`file_selector_windows`（計12個、`pubspec.lock` から消えたもの）は、Flutter Authorsの3-clause BSDを同梱していました。依存から外したので、[第三者ライセンス一覧](../THIRD_PARTY_NOTICES.md)、`assets/licenses/third_party_notices.json`、`assets/licenses/ios_native_licenses.json` から該当エントリを外しています。同じライセンス文は `flutter.dev` の他パッケージが引き続き同梱しています。`image_picker_ios` パッチの基準版（0.8.13+13）、公式archiveのSHA-256（`57255225702ace8c81b8d92c1de6a04b60ee9befa6dab242b10a7612116886fd`）、ファイルごとの由来hashは、削除前のGit履歴（`scripts/maintenance/path_override_upstream_hashes.json` と `patches/image_picker_ios/README.patch.md`）に残っています。

審査で理由を質問されたら、上記を答えとします。将来、撮影や録音を使う依存を足すときは、先にカメラ・マイクの利用目的文（Info.plistと両言語の `InfoPlist.strings`）を戻し、`check_ios_archive.py` の検査対象にも加えてください。

## material_ui・cupertino_ui

Flutter 3.50で `package:flutter/material.dart` と `cupertino.dart` が非推奨になったため、アプリは `material_ui`・`cupertino_ui` を使います。

| 項目 | 内容 | 見直す条件 |
|---|---|---|
| material_ui 1.11.1 / cupertino_ui 1.1.7 | 版を固定。chewie 1.18.1が求める下限で、1.12.0以降はダイアログ・ボトムシート・Drawer背景の既定色が54%黒から32%の `scrim` へ変わる | 背景色の変更を受け入れるか、テーマで指定してから上げる |
| `MaterialUiCompatibilityBridge`（`lib/app/app.dart`） | 旧ライブラリを使う依存へテーマと旧 `MaterialLocalizations` を渡す。ないとMarkdown本文の文字選択が `No MaterialLocalizations found` で失敗する（`test/app/legacy_material_bridge_test.dart`） | 旧ライブラリを使う依存がなくなったら削除する |
| `markdownStyleSheetFromTheme` | flutter_markdown_plusの `fromTheme` が旧 `ThemeData` しか受け取らないため、同じ既定値を組み立てる | flutter_markdown_plusがmaterial_uiへ対応したら `fromTheme` に戻す |

## Built-in Kotlin

AndroidはAGP内蔵のKotlinでビルドします（`android/gradle.properties` の `android.builtInKotlin=true`）。`android/settings.gradle.kts` の `org.jetbrains.kotlin.android`（`apply false`）は適用せず、Kotlinの版の指定にだけ使います。次のパッチはこの構成に合わせてビルドスクリプトを変えています。公式版が同じ構成に対応し、debug / Releaseビルドで確認できた変更から外します。

| パッケージ | 変更 | 公式版の状況（2026-12-13） |
|---|---|---|
| in_app_review 2.0.12 | KGPを適用せず、`kotlinOptions` を `kotlin.compilerOptions` へ置換（JVM 11） | 未対応。対応PRは未マージ |
| secure_application 4.1.0 | 同上（JVM 11） | 未対応。Issue #67がopen |
| shared_storage 0.8.1 | 同上（JVM 17） | discontinuedで、リポジトリはアーカイブ済み。対応版は出ない見込み |
| downloadsfolder 2.0.0-pre.1 | 同上（JVM 17） | 2.0.0が対応。版の更新はiOSのSwiftPMパッチの見直しと合わせて行う |
| flutter_image_compress_common 1.1.1 | KGPを適用する分岐を `apply plugin:` から `pluginManager.apply` へ変更 | 1.1.1はBuilt-in Kotlin対応だが、Flutterの文字列検査が `apply plugin:` を拾って警告する |

## Flutter Gradleプラグイン

`android/flutter_gradle/` はConfiguration Cacheを明示指定した場合の専用パッチです。通常のビルドはSDKのプラグインを使います。Flutter 3.50.3でもSDKのプラグインだけではConfiguration Cacheが失敗するため、タスク系の4ファイルを差し替えています。[パッチの説明](../android/flutter_gradle/README.patch.md)と同ディレクトリのLICENSEを保持し、SDK更新時は元ソースhash・APKコピー・cache保存と再利用を確認してください。共有Flutter SDKは変更しません。

## Public PDF reader

The public fork uses MIT-licensed pdfrx instead of the previous proprietary PDF SDK. External links are confirmed in the application and limited to http, https, mailto and tel. Internal document destinations remain in the viewer. Original files are never deleted by PDF rendering.
