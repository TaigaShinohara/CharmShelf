# shared_storage ローカルパッチ

- 基準版: `0.8.1`
- 公式メタデータ: https://pub.dev/api/packages/shared_storage/versions/0.8.1
- 公式archive: https://pub.dev/api/archives/shared_storage-0.8.1.tar.gz
- Archive SHA-256: `cf20428d06af065311b71e09cbfbbfe431e979a3bf9180001c1952129b7c708f`（2026-12-14に公開メタデータと取得内容を照合）

pub.devでは開発終了（discontinued）と表示される。

## 保持する差分

公式archiveとの差分は次のとおり。`lib/`、AndroidManifest、`pubspec.yaml`、`LICENSE`は同一。

### ビルド設定

- `android/build.gradle`: `jcenter()` を `mavenCentral()` へ置き換え、`namespace` を追加し、`compileSdkVersion` を30から34にし、Java / Kotlinの出力をJVM 17にした。`kotlin-android` は適用しない（[台帳のBuilt-in Kotlin](../../docs/DEPENDENCY_OVERRIDES.md#built-in-kotlin)）。理由は現行のAGPでビルドするため。
- `analysis_options.yaml`: `build/**` と `android/**` を解析対象から外した。

### 選択画面（`DocumentFileApi.kt`）

- 呼び出しごとに使い回さないrequest codeを割り当てる。取り消した選択画面の結果が、次の呼び出しを完了させないため。
- 同時に開けるのは1件。2件目は `already_active` のエラーを返す（上流は結果を返さない）。Activityがない、または起動に失敗した場合は `PICKER_UNAVAILABLE` を返す。
- `cancelAllRequests` を追加した。呼び出し時とchannelの停止時に、開いている選択画面を閉じ、待っている呼び出しを `null` で完了する。アプリは `import_picker_notification_helper.dart` から呼ぶ。
- 取り消し、結果なし、URIなしは `null` を返す。`content` 以外のURIはエラーにする。
- 永続権限は、要求した範囲のうちproviderが許可したものだけを取得し、読み取りが許可されなければエラーにする。途中で失敗した場合は、その呼び出しで新しく取得した権限だけを解放する。エラーは `TREE_PERMISSION_FAILED` / `DOCUMENT_PERMISSION_FAILED` で、解放できなかった権限は `unreleasedUriGrants` に入れる。上流のフォルダ選択は、`grantWritePermission` が偽のとき書き込みだけを要求していた。
- 初期位置のURIは `DocumentFile.fromTreeUri` で変換せず、そのまま渡す。

### その他

- `SharedStoragePlugin.kt`: 構成変更で再接続したとき、Activity結果の受け取りを再開する。
- `DocumentCommon.kt`: ファイルの大きさは `OpenableColumns.SIZE` から読み、providerが返さない場合は `null` にする（`DocumentFile.length()` は0を返す）。大きさ不明の遠隔ファイルを空ファイルとして取り込まないため。
- `StorageAccessFrameworkConstant.kt`: `cancelAllRequests` の定数を追加した。
- `DocumentCommon.kt` / `DocumentFileApi.kt`: `listFiles` は、カーソルなし・`EXTRA_ERROR`・列挙中の例外を `LIST_FILES_FAILED` のストリームエラーで返す。上流はカーソルなしを空のフォルダとして返し、欠けた一覧を完全な一覧として扱わせるため。

`pubspec.lock` は公式archiveにないファイル。`example/` は同梱しない。

## 復帰の条件

台帳の条件は「公式版がAGP 8以降へ対応後に復帰」。公式版は開発終了のため、置き換える場合は、上の選択画面・権限・大きさの扱いを保てる後継を用意し、取り込みと参照フォルダを実端末で検証する。

## 確認

このパッチのKotlinはネイティブの単体テストを持たず、上流ハッシュの自動検査の対象でもない。Dart側の扱いは `test/features/library/presentation/helpers/system_file_picker_test.dart` などで確認する。更新時は公式archiveのハッシュ、上の差分、Android debug / Release(R8)を確認し、選択・取り消し・永続権限・再起動後の読み取りは実端末で確認する。
