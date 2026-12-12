# Flutter Gradle configuration-cache patch

基準はプロジェクトで固定するFlutter 3.50.3（framework revision `493b58a7f9`）のSDKソース。共有SDKは変更しない。`build.gradle.kts`の`expectedSources`に、差し替える4つのtaskソースと上流build設定のSHA-256を固定し、不一致なら停止する。

## 2026-12-12のrebase

パッチなしの3.50.3で`--configuration-cache`を指定すると、`:app:compileFlutterBuildDebug`が実行時に`Task.project`を参照して失敗するため、パッチは引き続き必要。

一方、最低SDK検査とAPKコピーは上流がConfiguration Cache対応に直したので、`FlutterPlugin.kt`と`DependencyVersionChecker.kt`の差し替えを削除し、SDKのソースをそのまま使う。残る差し替えは`tasks/`の4ファイルだけで、この4ファイルの上流は3.47.9から変更なし。build設定の依存版（Kotlin Gradle plugin・kotlinx.serialization・AGP・MockK）は3.50.3の上流に合わせた。SDK由来の依存版・ライセンスは保持する。

ローカル差分はConfiguration Cacheが禁止する実行時のProject参照を取り除くためのもの。注入したObjectFactory/ProjectLayout/ExecOperationsを使う。

統合後は通常Androidビルドに加え、`--configuration-cache`厳格検査の保存・再利用、Dartソース変更の再ビルド、APKコピーを検証する。SDK guardの一致とビルド成功・cache再利用は別々の証拠として記録する。

`flutter_build.d`は構成時にも読むため、Dartソースの変更でこのファイルが書き換わると、次の1回は構成キャッシュを作り直す。変更がなければ再利用される。
