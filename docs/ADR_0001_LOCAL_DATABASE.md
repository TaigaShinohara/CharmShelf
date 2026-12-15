# ADR 0001: ローカルDB（Isar 3）の中長期の保守方針

- 状態: **提案**
- 作成日: 2026-12-14
- 決定者: リポジトリの持ち主（未決定。この文書は比較と推奨案を示すもので、何も決定しません）

## 背景

アプリの永続データは Isar 3.1.0+1 に保存しています。3.1.0+1 は本家 `isar` の最新の安定版ですが、公開は 2023-04-25 です。以後は 4.0.0 の開発版（最後は 2023-08-21 の 4.0.0-dev.14）しか出ておらず、本家の README も V4 は本番利用できないとして 3 系の利用を案内しています。そのため次をこのリポジトリで抱えています。

| 対象 | 抱えている内容 |
|---|---|
| [`patches/isar_flutter_libs`](../patches/isar_flutter_libs/ANDROID_16KB_BUILD.md) | ネイティブ core（約39MB）を同梱。Android は 16KB ページ対応とパス除去のため再ビルドし、iOS には SwiftPM 構成を追加 |
| [`patches/isar_generator`](../patches/isar_generator/README.patch.md) | 生成器の3ファイルを analyzer 14 / build 4 / source_gen 4 へ移植 |
| [`check_isar_codegen_compatibility.py`](../scripts/maintenance/check_isar_codegen_compatibility.py) | 生成テンプレートと、全7モデルの生成結果の一致を CI で検査 |
| [由来記録](NATIVE_PROVENANCE.md)・依存台帳（[DEPENDENCY_OVERRIDES.md](DEPENDENCY_OVERRIDES.md)） | Isar と libmdbx の取得元、hash、notice |

アプリ側の利用範囲（2026-12-14 時点）:

- コレクションは7個（`MediaItem`、`MediaCollection`、`Tag`、`TagFacet`、`StorageRef`、`ViewingHistory`、`ReferenceMigration`）。embedded オブジェクトはありません。
- `lib/` の生成物を除く34ファイルと、`test/`・`integration_test/` の48ファイルが `package:isar/isar.dart` を直接 import しています。
- `IsarLinks`・`@Backlink`、複数の索引（unique + replace を含む）、`enumerated`（順序値で保存）を使っています。
- `Tag.facetId`・`Tag.parentId`・`Tag.ancestorIds`・`Tag.key`・`MediaCollection.lastViewedItemId` は、Isar の整数 `Id` を値として保持します。

現時点で、利用者に見える不具合がこの構成から出ているわけではありません。問題は中長期の保守です。

- OS やツールチェーンの要件が変わるたびに、自分で追随する必要があります。Google Play は 2027-02-01 から、16KB ページに対応しない更新を受け付けないとしています（現在の同梱バイナリは静的検査で適合）。
- 再ビルド手順があるのは Android だけです。iOS・macOS・Linux・Windows には、要件が変わったときにバイナリを作り直す手順がありません（Linux と Windows は公式配布と同一であることを[由来記録](NATIVE_PROVENANCE.md)で確認済み）。
- libmdbx は 0.12.4 で固定され、以後の修正を取り込んでいません。
- analyzer の major 更新のたびに、生成器の移植を直す可能性があります。

## 判断の基準

1. 既存の利用者データを失わないこと。移行前のデータを残し、失敗したら再試行できること。
2. 既存のバックアップ（`TagShelf library` version 1）を引き続き復元できること。
3. 保守の手間（自前のパッチとネイティブビルド）。
4. 公開 MIT リポジトリとして配布できるライセンス。
5. 作業量。

## 選択肢

### A. Isar 3.1.0+1 の自前保守を続ける

- **データ移行:** なし。データ面の危険は最も小さいです。
- **作業量:** 当面は0。要件変更のたびに対応が発生し、量は読めません。
- **リスク:** 上流の修正は期待できません。Android 以外のネイティブは作り直せる状態になっておらず、DB エンジン内部の不具合は自分で直すことになります。
- **ライセンス:** Isar は Apache-2.0、libmdbx 0.12.4 は OpenLDAP Public License 2.8（対応済み）。

### B. コミュニティ版 `isar_community`（3系の fork）へ移る

`isar_community` は本家の fork で、README は 3 系の不具合修正と小さな更新が中心と説明しています。最新は 3.4.1（2026-10-13）で、生成器は analyzer 8以上15未満・build 4・source_gen 4 に対応します。変更履歴には Android 16KB 対応（3.2.0-dev.1）、iOS/macOS の SwiftPM 対応（3.4.0）、libmdbx 0.13 系への更新があります。

- **データ移行:** 形式の変換は不要になる見込みです。ソースの比較では次を確認しました。
  - Isar のファイル形式の版（`ISAR_FILE_VERSION = 2`）と libmdbx のデータ形式の版（`MDBX_DATA_VERSION 3`）は同じです。
  - libmdbx の**ロックファイルの版は 5 から 6 へ変わっています**。
  - **実際のDBを開く確認はしていません。** 特に、更新後に書いたDBを旧版で開き直せるか（戻せるか）は不明です。
- **作業量（見積もり）:** 3〜7日。import 先の置換、コード再生成、互換検査の基準更新、2つのパッチの削除、`prepare_host_isar.py`・CI・再ビルド用スクリプトの整理、license notice の再生成、各OSの確認。
- **リスク:**
  - 直近12か月の commit 30件のうち29件が1人で、保守が止まる可能性があります。
  - libmdbx は `isar-community/libmdbx` の独自タグ（`v0.13.8-temp-upstream-fix`）を使っています。
  - pub.dev のビルド済みバイナリを使うと、現在の「固定ソースから作った」という由来の記録が弱くなります。source からの再ビルドか、hash 固定での受け入れかを決める必要があります。
  - 配布バイナリの 16KB アライン、含まれるパス文字列、notice 作成に必要な依存一覧は未確認です。
- **ライセンス:** Isar 部分は Apache-2.0。参照している libmdbx 0.13.8 の `LICENSE` は Apache-2.0 です。

### C. SQLite（drift）へ移る

drift は型付きの SQLite ラッパーで、最新は 2.36.0（2026-12-09）です。段階的なスキーマ移行とそのテストを生成する仕組みがあります。SQLite は `sqlite3` パッケージが build hooks で同梱します。

- **データ移行:** 全件のコピーが必要です。移行版のアプリは Isar と drift の両方を持ち、整数 `Id` を保ったまま7コレクションとリンクをコピーし、件数と関係を照合してから切り替えます。
- **作業量（見積もり）:** 4〜8週間。モデル、リポジトリ、クエリ（`.filter()` は `lib/` に約100行）、トランザクション、テスト、移行処理を書き直します。
- **リスク:** 変更範囲が広く、ごみ箱・参照移行・バックアップ復元の安全条件を作り直すことになります。さらに、**旧版から直接更新する利用者がいる間は Isar の読み取り（＝今のパッチ）を残す必要があり、保守の負担はすぐには消えません。**
- **ライセンス:** drift と `sqlite3` は MIT、SQLite 本体は public domain。
- **利点:** 上流の活動と利用者が多く、データ形式が長期にわたり安定しています。

### D. ObjectBox へ移る

- **データ移行と作業量:** C と同程度の全件コピーと書き直しが必要です。
- **ライセンス:** Dart のバインディングは Apache-2.0 ですが、ネイティブ core は独自の ObjectBox Binary Licence です。条文は、取消可能で再許諾できない利用許諾とし、改変や解析を禁じています。公開 MIT リポジトリとして独占ライセンスの PDF SDK を外した経緯と合いません。
- **判断:** 推奨しません。

### E. Isar 4 系（本家の開発版、または `isar_plus`）へ移る

- 本家の 4.0.0 は開発版のままで、本番利用できないと明記されています。
- `isar_plus`（v4 系の別 fork、1.3.9、2026-08-04）は、移行手順書で v3 のDBを開けないと説明しています。旧ランタイムで読み出して新DBへ入れ直す必要があります。
- **判断:** C と同じ移行の危険を負う一方で、移行先の安定性は低いため、推奨しません。

## 比較

| | A 自前保守 | B isar_community | C drift | D ObjectBox | E Isar 4 系 |
|---|---|---|---|---|---|
| データのコピー | 不要 | 不要の見込み（要確認） | 必要 | 必要 | 必要 |
| 作業量（見積もり） | 随時 | 3〜7日 | 4〜8週間 | 4〜8週間 | 2〜6週間 |
| 移行後の自前パッチ | 2件 | 0件が目標 | 旧版の読取が残る間は2件 | 同左 | 同左 |
| 保守の担い手 | 自分 | 少人数（実質1人） | 活発 | 企業 | 開発版または少人数 |
| ライセンス上の懸念 | なし | なし（notice 更新） | なし | 独自バイナリ | なし（未精査） |

作業量は、上の利用範囲からの概算です。試作や計測はしていません。

## 推奨案

**B（`isar_community`）への移行を、下の互換性確認に合格することを条件に推奨します。** 不合格なら A を続けます。C は今は行わず、見直しの条件に当たった場合の移行先の第一候補とします。D と E は採りません。

理由: データのコピーなしで、生成器の移植と同梱バイナリという2つの自前保守を手放せる見込みがあるためです。ただし保守者が少ないため、恒久的な解決ではありません。

### 段階

1. **互換性の確認（合格が条件。別ブランチで実施し、利用者のデータは使わない）**
   - 現行版で合成データのDB（全7コレクション、リンク、索引、enum、ごみ箱、移行 journal、日本語と大きめの件数）を作る。
   - 候補版で開き、全件・リンク・検索・書き込み・再起動を確認する。候補版が書いたDBを現行版で開き直せるかも記録する。
   - Android（4KB と 16KB）と iOS の実機または Simulator で確認する。ホストのテストだけで合格にしない。
   - バイナリの 16KB アライン、hash、パス文字列、ライセンスと依存一覧を確認する。
2. **移行**
   - 新しい core で初めて開く前に、閉じた状態の `default.isar` を私有領域へコピーし、hash を確認する。OSのバックアップ対象から外す。
   - コピーできない（空き容量不足など）場合は開かず、理由を示して再試行できるようにする。
   - 開くのに失敗した場合は、コピーと元のDBを消さない。空のDBを作り直して続行しない。
   - コピーは、少なくとも次の版を問題なく配布できるまで残し、削除の時期を決めて扱う（非表示項目やパスを含む個人データのため）。
3. **後片付け**
   - 2つのパッチ、関連スクリプト、notice、由来記録、依存台帳を更新する。
   - 既存の version 1 バックアップを復元できることをテストで確認する。

### どの案でも守ること

- **アプリ内バックアップを、DB移行の手段にしない。** 現在の形式は利用者データの持ち出し用で、整数 `Id`、`originalPath`、`StorageRef` の元の内容、`ReferenceMigration` の journal を含みません。外部参照がある場合は作成自体を拒否します。
- 移行前のバックアップ作成を利用者に案内するのはよいですが、それを唯一の退避先にしません。
- 移行は再実行できるようにし、途中終了しても元データが残る順序にします。

## 見直しの条件

次のいずれかが起きたら、この方針を見直します。

- Flutter / Dart / analyzer の更新で、生成器またはネイティブが使えなくなった。
- OS やストアの要件で、再ビルド手順のないプラットフォームのバイナリを作り直す必要が出た。
- `libisar` / libmdbx に起因する破損やクラッシュが確認された。
- `isar_community` が12か月以上リリースされない、または必要な要件に対応しない（B を採った場合）。

## 持ち主に決めてほしいこと

1. 推奨案（条件付きで B）を採るか、A を続けるか。
2. B の場合、pub.dev のビルド済みバイナリを受け入れるか、固定ソースから再ビルドするか。
3. 互換性確認をいつ行うか（2027-02-01 の Google Play の要件は、現在のバイナリでも満たす見込みのため、急ぐ理由にはなりません）。

## 出典

いずれも 2026-12-14 に確認しました。

- pub.dev: [isar](https://pub.dev/packages/isar/versions)、[isar_community](https://pub.dev/packages/isar_community)、[isar_community_generator](https://pub.dev/packages/isar_community_generator)、[isar_plus](https://pub.dev/packages/isar_plus)、[drift](https://pub.dev/packages/drift)、[sqlite3](https://pub.dev/packages/sqlite3)、[objectbox](https://pub.dev/packages/objectbox)
- [isar/isar README](https://github.com/isar/isar#readme)
- [isar-community README](https://github.com/isar-community/isar-community#readme)、[変更履歴](https://github.com/isar-community/isar-community/blob/v3/packages/isar_community/CHANGELOG.md)、[本家 3.1.0+1 との差分](https://github.com/isar-community/isar-community/compare/6643d064abf22606b6c6a741ea873e4781115ef4...v3)
- ファイル形式の版: [isar-community の schema_manager.rs](https://github.com/isar-community/isar-community/blob/v3/packages/isar_core/src/schema/schema_manager.rs)、[libmdbx 0.12.4 の internals.h](https://github.com/isar/libmdbx/blob/v0.12.4/src/internals.h)、[0.13.8 の layout-dxb.h](https://github.com/isar-community/libmdbx/blob/v0.13.8-temp-upstream-fix/src/layout-dxb.h) と [layout-lck.h](https://github.com/isar-community/libmdbx/blob/v0.13.8-temp-upstream-fix/src/layout-lck.h)、[LICENSE](https://github.com/isar-community/libmdbx/blob/v0.13.8-temp-upstream-fix/LICENSE)
- [isar_plus の Isar 3 移行手順](https://github.com/ahmtydn/isar_plus/blob/HEAD/docs/isar-plus-docs/content/docs/recipes/migrate_from_isar3.mdx)
- [drift の移行機能](https://drift.simonbinder.eu/migrations/)、[SQLite の著作権](https://sqlite.org/copyright.html)
- [ObjectBox FAQ](https://objectbox.io/faq/)、[ObjectBox Binary Licence](https://objectbox.io/?p=31788)
- [Android の 16KB ページサイズ対応](https://developer.android.com/guide/practices/page-sizes)
