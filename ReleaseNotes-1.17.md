# Jedit 1.17 (260908.0) リリースノート

前バージョン: 1.16 (260904.0)

エンコーディングまわりの仕様修正・不具合修正が中心 (8 件)。
表のセル編集で表の枠が壊れる不具合の修正を含む。

対象コミット: 48a474a (2026-09-05) 〜 2d2d5bd (2026-09-07) の 10 件。

## App Store「このバージョンの新機能」(日本語)

```
【新機能】
・ツールバーに「BOM」を追加しました。Unicode 系のプレーンテキスト書類で BOM の有無を切り替えられます。既定では表示されないので「ツールバーをカスタマイズ...」から追加してください。

【不具合の修正】
・表のセルに文字を入力すると表の枠が壊れる問題を修正しました。2 列目以降のセルで、隣のセルの段落設定を引き継いでいたのが原因です。あわせて、表の中の Tab / Shift+Tab / Return を標準の動作（セル間の移動・セル内の改行）に戻しました。
・保存時のエンコーディングの指定が効かない問題を修正しました。ツールバー・書類情報パネル・保存パネルでその書類に指定したエンコーディング／改行コード／BOM を最優先で使い、指定がないときだけ設定の固定値を使います。また、リッチテキストをプレーンテキストに変換したときに、設定の保存エンコーディング・改行コード・BOM が反映されるようになりました（従来は UTF-8 / LF / BOM なしの固定でした）。
・エンコーディングを判別できないファイルを開いたときの選択ダイアログに、選択肢が 1 つしか出ないことがある問題を修正しました。判定候補の下に、エンコーディングリストの全項目を並べます。選んだエンコーディングで読めなかったときは理由を表示して選び直せます。
・Jedit Ω の設定ファイルを「すべての設定を読み込む」で読み込むと設定が壊れ、保存のたびにエンコーディング名が空欄の警告が出る問題を修正しました。Jedit 以外の設定ファイルは読み込まず、値の内容も検証します。
・行番号の欄が、行数が少ない書類でも必要以上に広い問題を修正しました。
・「新規書類」設定で「エンコーディング」のラベルが途中で切れていた問題を修正しました。

【その他】
・エンコーディングリストの初期状態を日本語環境向けに見直しました（Unicode 系・日本語系・西欧系の 8 種）。すでにお使いの方の設定は変わりません。必要なエンコーディングは「エンコーディングリストをカスタマイズ...」で追加できます。
・エンコーディング設定の説明（ツールチップ）を実際の動作に合わせて書き直しました。
```

## App Store "What's New" (English)

```
New
• Added a BOM item to the toolbar. It turns the byte order mark on and off for plain-text documents in Unicode encodings. It is not shown by default — add it from "Customize Toolbar...".

Fixed
• Typing in a table cell could break the table's borders. Cells after the first column inherited the paragraph settings of the neighboring cell. Tab, Shift-Tab, and Return inside a table now behave the standard way again (move between cells, new line within a cell).
• The save encoding you picked was ignored. The encoding, line endings, and BOM you set for a document in the toolbar, the Document Info panel, or the Save panel now take priority; the fixed value from Preferences is used only when the document has no explicit setting. Converting rich text to plain text now applies the save encoding, line endings, and BOM from Preferences as well (it used to be hard-wired to UTF-8 / LF / no BOM).
• When opening a file whose encoding could not be determined, the encoding dialog sometimes offered only one choice. The full encoding list now appears below the detected candidates, and if the file cannot be read in the encoding you chose, Jedit explains why and lets you pick again.
• Loading a Jedit Ω settings file with "Load All Settings" corrupted preferences and produced a warning with a blank encoding name on every save. Settings files from other apps are now rejected, and values are validated.
• The line number gutter was wider than necessary in documents with few lines.
• In New Document preferences, the "Encoding" label was clipped.

Other
• Revised the default encoding list for Japanese users (eight entries: Unicode, Japanese, and Western). Existing settings are untouched; add any encoding you need from "Customize Encoding List...".
• Rewrote the tooltips in Encodings preferences to match how the settings actually behave.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨・97 文字):

```
軽快に使える無料の日本語テキストエディタ。表のセルを編集すると枠が壊れる問題と、保存エンコーディングの指定が効かない問題を修正しました。読めないファイルのエンコーディングも一覧から選び直せます。
```

日本語 代替 (エンコーディング推し・101 文字):

```
エンコーディングまわりを見直しました。書類ごとに指定した保存エンコーディングが最優先になり、判別できないファイルは一覧から選び直せます。ツールバーには BOM 項目を追加。無料の日本語テキストエディタ。
```

English (推奨・164 字):

```
A free, fast text editor for macOS. Typing in a table no longer breaks its borders, the save encoding you pick is honored, and unknown files reopen in any encoding.
```

English 代替 (150 字):

```
Free text editor for macOS. Fixed table borders breaking as you type, save encodings being ignored, and encoding dialogs that offered only one choice.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 48a474a | 2026-09-05 | 新規書類設定のエンコーディングラベルが切れる問題を修正 | 修正 |
| 8a9446b | 2026-09-06 | エンコーディングリストの初期状態を日本語環境向けに見直し | その他 |
| ab06a7d | 2026-09-06 | 行番号ガターが桁数の少ないときに広すぎる問題を修正 | 修正 |
| 36d3494 | 2026-09-06 | 設定の読み込みで他アプリの設定ファイルを弾くガードを追加 | 修正 |
| 09ffa7d | 2026-09-06 | 保存時のエンコーディングを書類自身の値に統一 | 修正 |
| 7919cd9 | 2026-09-06 | ツールバーに BOM アイテムを追加 | 新機能 |
| e86b150 | 2026-09-06 | エンコーディング選択ダイアログに全エンコーディングを並べる | 修正 |
| 8a163bb | 2026-09-06 | エンコーディング設定のツールチップを実際の挙動に合わせる | その他 |
| 80b0510 | 2026-09-06 | 保存エンコーディングの指定を復活させ、書類ごとの指定を優先する | 修正 |
| 2d2d5bd | 2026-09-07 | 表のセルを編集すると表の枠が壊れる問題を修正 | 修正 |

対応する Jedit Pro のリリースは 1.05 (2609008.0)。

## 提出時のメモ

- ユーザー報告に基づく修正が 2 件 (Ω 設定ファイルの読み込みでエンコーディングが壊れる /
  エンコーディング選択ダイアログの選択肢が 1 つしかない)。
- 保存エンコーディングは「書類ごとの明示指定 > 設定の固定値 > 書類の値」の優先順位。
  Jedit Ω・テキストエディットとは異なり、設定の固定値が既存ファイルにも効く
  (マニュアルの記述に合わせた)。
- エンコーディングリストの初期値変更は新規ユーザーのみ。既存ユーザーの UserDefaults は
  そのまま。自動判別の候補はハードコードで別管理のため、判別能力は変わらない。
- プライバシー申告・課金まわりは 1.16 から無変更。
