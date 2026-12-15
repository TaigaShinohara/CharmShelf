# secure_application ローカルパッチ

- 基準版: `4.1.0`
- 公式メタデータ: https://pub.dev/api/packages/secure_application/versions/4.1.0
- 公式archive: https://pub.dev/api/archives/secure_application-4.1.0.tar.gz
- Archive SHA-256: `1476f2a8df44ed9617bf42f51a1fce2ab0b83bfd4ea58983a5f7d3748b356ef3`（2026-12-14に公開メタデータと取得内容を照合）

## 保持する差分

公式archiveとの差分は次のとおり。`lib/`、Android・Windows・Webの実装、`LICENSE`は同一。

### iOS

SwiftPM構成にし、UISceneに対応させる。

- `ios/Classes/` の Objective-C ラッパー（`SecureApplicationPlugin.h` / `.m`）を外し、`pubspec.yaml` のiOS `pluginClass` を `SwiftSecureApplicationPlugin` にした。Swiftは `ios/secure_application/Sources/secure_application/` へ置き、`Package.swift`（Swift tools 5.9、iOS 13.0）を追加した。podspecは `source_files` を移動先に合わせ、最低版を8.0から13.0にした。
- 画面の保護は、上流の `applicationWillResignActive`（最初の非表示でないwindowだけ）から、`UIScene.willDeactivateNotification` の監視へ変えた。対象sceneのkey window（なければ通常levelの表示中window、それもなければ表示中window）へ、上流と同じ色ビューとぼかし（tag 99699 / 99698）を重ねる。
- 上流にあったバックグラウンドタスク、`snapshotView`、`RunLoop` による0.5秒の待機はない。
- `secure` は、その時点で前面でないsceneもすぐに覆う。`open` は覆いを外す。`unlock` は接続中の全sceneの全windowから0.5秒で外す。
- `UIScene.didActivateNotification` でも、そのsceneの覆いを0.5秒で外す。覆いは非activeの間だけのもので、残すとロック画面を隠してPINを押せなくなる。消えかけの途中で再び非activeになった場合は覆い直す。フェードアウトが終わる（途中で取り消される場合を含む）たびに、インスタンスの `fadeOutDidEnd` を呼ぶ。単体テストが固定の待ち時間の代わりに使う観測口で、アプリの挙動は変えない。
- 各メソッドは `result` を返す（上流は呼ばない）。`lock` は何もせず成功を返し、未知のメソッドは `FlutterMethodNotImplemented` を返す。

理由はiOSのネイティブ依存をSwift Package Managerへ一本化し、複数windowを持つUIScene構成で保護と解除を行うため。

### Android

`android/build.gradle` は `kotlin-android` の適用と `kotlinOptions` を外して `kotlin.compilerOptions`（JVM 11）へ置き換え、`compileSdkVersion` を31から36にした。理由はAGP内蔵のKotlin（[台帳](../../docs/DEPENDENCY_OVERRIDES.md#built-in-kotlin)）と、AGP 8.13のAAR metadata検査。min / target SDKと実行時の挙動は変えていない。

次は同梱しない: `example/`、`android/` のGradle wrapper設定・`settings.gradle`、`test/`、説明用の画像。

## 復帰の条件

公式版がSwiftPM、UISceneごとの保護、複数windowの解除、Built-in Kotlinに対応し、同じ挙動をSimulatorと実機で検証できたら戻す。

## 確認

`scripts/maintenance/path_override_upstream_hashes.json` はAndroidの実装と `lib/` が上流と一致することを検査する。iOSのSwiftと `build.gradle` はこの検査の対象外。`ios/RunnerTests/RunnerTests.swift` はwindowの選び方と、前面へ戻ったときに覆いが外れること（消えかけでの再非activeを含む）を確認する。フェードの結果は `fadeOutDidEnd` で待ち、テストはsceneがactiveになってから始める（起動中の本物のactivate通知が覆いを消すため）。アプリ切替画面に内容が写らないことと、ロック解除の見た目は実端末で別に確認する。
