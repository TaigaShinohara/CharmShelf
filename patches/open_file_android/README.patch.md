# open_file_android ローカルパッチ

- 基準版: `1.1.0`
- 公式archive: https://pub.dev/api/archives/open_file_android-1.1.0.tar.gz
- Archive SHA-256: `f48a342b0347bf82bebf68c752f5cfce162965ce8449c5ecdafc406d294aa63d`（`pubspec.lock`・pub cacheの記録と一致）

## 保持する差分

`OpenFilePlugin.startActivity()` が外部アプリへ渡す権限を、読み取りだけ、かつIntentを受け取るActivityだけにする。

上流はIntentに読み取り・書き込みの両フラグを付けたうえ、対応する全アプリへ `grantUriPermission` で同じ権限を配り、取り消さない。アプリ管理の原本を開くため、相手以外のアプリが読める状態や、書き換えられる状態を残してはならない。書き込みフラグと全アプリへの付与ループを削除し、使わなくなったimportを外す。Intentの `FLAG_GRANT_READ_URI_PERMISSION` は、アプリ選択画面を経由しても選ばれた相手に一時的に渡る。

外部アプリは開いたファイルを上書き保存できない。これは意図した制限である。

FileProviderの設定（`res/xml/filepaths.xml`、`exported="false"`）とDart側は上流のまま。取り込みから除いたのは `example/`・`test/` と、ビルドに使わない `android/gradle/wrapper/` だけである。ライセンスは同梱の `LICENSE` を正とする。

## 上流へ戻す条件

公式版が、読み取りだけを相手に限って渡すようになったとき（または指定できるようになったとき）。`test/features/library/open_file_android_grant_test.dart` が通ることと、実機で外部アプリから開けることを確かめて戻す。
