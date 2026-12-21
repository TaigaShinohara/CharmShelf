# 画面と操作の一覧

2026-12-21。対象は利用者が開く Flutter の画面と、その中で完結する選択・確認・エラー表示。画面名は実装のクラス名。端末のファイル選択や生体認証など OS が描画する部分、開発者専用の診断ツールは対象外。表は実装の照合記録で、実機の試験結果は含まない。

## 画面ごとの判断

[アート方針](ART_DIRECTION.md)と[Taigaのデザイン原則](https://github.com/TaigaShinohara/taiga-design-principles-skill)に従い、最初に見る対象と、その後に必要な操作を分ける。「維持」は表現や動作に役割があり、その箇所の個別変更を見送ったもの。

| 画面 | 最初に見る対象 | 適用内容・維持の理由 |
| --- | --- | --- |
| AppSplashScreen | 起動状態 | ロゴと時間がかかる場合の状態通知を維持。短い起動時に説明を足さない |
| InitializationFlowScreen | 中断した処理 | 見出しを読み上げで識別可能に。件数と保留の影響は維持 |
| StartupFailureApp | 起動できない理由 | StatusHeading に統一。再試行とその結果を維持 |
| OnboardingScreen | カタログ、チャーム、元ファイルの順に一つずつ | 3場面の実演とひもに下がる目印を維持。各ページに独立した見出しがある |
| LegacyWelcomeScreen | 新規開始か引き継ぎか | 選択に関係するフォルダのアイコンと共通見出し。初期化の確認は維持 |
| LegacyMigrationScreen | 移行対象と進捗 | 共通見出しを使用。削除確認、失敗と再開を分離したままにする |
| DataRestoreScreen | 復元の段階 | アイコン周囲の影とグラデーションを除去。権限、検出件数、再試行は維持 |
| ReferenceMigrationScreen | 接続し直す参照先 | 共通ヘッダーを適用。件数、容量不明、選択した場所の違いを残す |
| MainTabPage | 現在のタブ | 戻る位置と操作の反応を維持。タブ内の画面にヘッダーを委ねる |
| HomePage | 最近の作品、初回は取り込み | 前回の案内を維持。履歴とカタログの全件一覧（_CollectionCatalogListPage）にも共通ヘッダーを適用 |
| SamplePreviewScreen | 選んだ見本 | 説明を弱め、選択した内容を見出しに。写真・絵・音楽・文章の切替を維持 |
| DeviceFilesScreen | 端末内の候補 | 権限と代替手段を短い文に分け、空状態を統一。DeviceAccessPanel は許可結果とエラーを通知 |
| ImportSourceScreen | 取り込み元 | 共通ヘッダーを適用。選べない理由と参照先の違いを残す |
| ImportSelectionScreen | 選択名と取り込み方法 | フォルダ名とまとめ方を分離。容量と登録状態を折り返し、実行前にコピーの影響を示す |
| ImportResultsScreen | 取り込めた項目 | 共通ヘッダーと空状態を適用。利用できない項目の扱いを維持 |
| LibraryScreen / InternalLibraryScreen | 表紙とファイル | 表紙、グリッドとリスト、選択状態、絞り込み条件を維持。共通ヘッダーと操作シートを適用 |
| MoveDestinationScreen | 移動・コピー先 | 共通ヘッダーとフォルダ選択の余白を整理。現在地、移動元と選択不可を区別 |
| TagManagementScreen | チャームの名前と分類 | 前回の空状態を維持。作成と編集、分類の見出しを揃える |
| ArchiveScreen | 保管中の項目 | 共通ヘッダーと空状態を使用。戻す操作を維持 |
| TrashScreen | 復元・完全削除の対象 | 共通ヘッダーと確認ダイアログを適用。不可逆な操作の警告を維持 |
| MediaViewerScreen | 開いた作品 | 画像・音声・動画・PDFは作品の上で操作を読める配色を維持。テキストの容量警告をスクロール可能にし、未対応形式の情報を折り返す。失敗理由の重複を除去 |
| LockScreen / AppUnlockScreen | 認証 | パスコード入力と再設定の振り分けを維持。認証前に作品を見せない |
| PasscodeScreen | 入力状況 | 共通ヘッダーを適用。入力のマスク、照合結果、再試行制限を維持 |
| AppLockRecoveryScreen | 再設定の必要性 | 共通見出しを使用。文字拡大時も縦にスクロールして操作できる |
| SettingsPage / PrivacySettingsPage | 設定名と現在値 | 前回の共通行と今回のヘッダーを適用。ロックや非表示の条件は維持 |
| StorageSettingsPage | 保存領域と対象 | 共通見出しと設定行を適用。元ファイルとアプリ管理データの区別を維持 |
| LibraryBackupPage | 保存・復元の対象 | 仕組み図を概要文に統合。暗号化されないこと、非表示項目、除外対象、復元先を残す。件数・容量の表示は一度だけ |
| TutorialListPage | 見直す手順 | 共通ヘッダーと設定行を適用。実際の操作場所で見直す導線を維持 |
| HelpPage | 探している質問 | 見出しの色付き台座を除去。項目間は余白と見出しで区別 |
| InfoPage | 利用規約などの本文 | 記事アイコンと重複する区切り線を除去。本文、リンク、選択操作は維持 |
| TipPage | 金額と支援の選択 | 絵文字の台座を除去。価格、確認、キャンセル、処理中表示は維持 |

## 補助画面

| 種類 | 対象と判断 |
| --- | --- |
| 取り込み・権限 | ImportPickerGuideDialog はコピーと原本の扱いを先に伝える。通知許可、スキャン中止、取り込み結果は選択肢と進捗を維持 |
| ファイル操作 | CollectionActionSheet、FileActionSheet の共通行と見出しを整理。通常の操作と危険な操作を区別。FolderPickerDialog は二重枠を除去 |
| 作成・編集 | CreateFolderDialog、RenameItemDialog、MediaNotesEditorDialog は名前、入力、取消、保存を維持。MediaThumbnailPreviewDialog はプレビューを優先 |
| 分類・絞り込み | TagFormSheet、FacetFormSheet、FilterSheet に共通見出し。色選択は輪郭とチェックを維持。TagImportSheet、BulkTagSelectorSheet、タグ選択、LibrarySortDialog は選択数や競合を見分ける表示を維持 |
| 設定と進行状況 | 言語・テーマ・ページ送り方向の選択、StorageClearProgressDialog、SyncProgressDialog は現在値と処理状態を維持。端末の権限画面を模倣しない |
| 確認・エラー | 入力・未保存・確認・選択・ページ式ダイアログとボトムシートは共通タイトル、操作の余白、読み上げを優先。PDFパスワード・外部リンクや削除前の確認は省略しない |
| 手順案内 | TutorialOverlay は段階と重要度を維持。重複する囲みを減らし、操作を折り返す。長い説明は縦にスクロールできる |

## 次回の確認

日本語・英語、ライト・ダーク、320dp・文字200%で、選択名と次の操作が読めるかを確認する。初見の人には「元のファイルを残して取り込む」「チャームを付ける」「復元前に追加先を確かめる」を試してもらう。説明の理解や安心感は自動テストから判断しない。
