# Jedit 1.22 (261011.0) リリースノート

前バージョン: 1.21 (260930.0)

不具合の修正 1 件 (大きなプレーンテキストが開かない・印刷できない・すべて置換が遅い)。

対象コミット: 3809e6f (2026-10-10) 〜 5a08d0b (2026-10-11) の 2 件。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・数 MB を超える大きなプレーンテキストを開けない、印刷パネルが開かない、検索バーの「すべて置換」に非常に時間がかかる、といった問題を修正しました。
```

## App Store "What's New" (English)

```
Fixed
• Large plain text files of several megabytes could fail to open, the Print panel could fail to appear, and Replace All in the find bar could take a very long time.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。数 MB の大きなテキストファイルもすばやく開けるようになりました。印刷も「すべて置換」も待たされません。縦書きにも強く、軽快に動きます。
```

日本語 代替:

```
無料で使える日本語テキストエディタ。大きなログやデータファイルもすばやく開いて、そのまま印刷・一括置換できます。縦書き・ルビにも対応しています。
```

English (推奨):

```
A free, fast text editor for macOS. Multi-megabyte text files now open quickly, print reliably, and Replace All finishes in a flash.
```

English 代替:

```
Free text editor for macOS. Open big logs and data files in a moment, then print them or replace text all at once.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 3809e6f | 2026-10-10 | 大きなプレーンテキストが開かない・印刷できない・すべて置換が遅い問題を修正 | 修正 |
| 5a08d0b | 2026-10-11 | Script メニューの項目にショートカットを割り当てられるように | 内部 (Pro 用の下地) |

対応する Jedit Pro のリリースは 1.10 (2610011.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.22 / CURRENT_PROJECT_VERSION = 261011.0)。
- 5a08d0b は Pro のショートカット設定のための下地 (Script メニュー項目への identifier 付与・
  起動時の構築・キー入力時の照合)。割り当てる UI は Pro にしかないため、無料版では
  ユーザーから見える変化はない。リリースノートには載せていない。
  副次的に、⌘ 系のキー入力のたびにスクリプトフォルダを読み直していた処理がなくなった。
- 大きなプレーンテキストの修正は 5MB の TSV (530 万字) で確認。読み込み 2.9 秒 → 0.3 秒。
  原因は全文へのフォント適用が属性ラン数の 2 乗で遅くなっていたこと。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
