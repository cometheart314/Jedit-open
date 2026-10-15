# Jedit 1.21 (260930.0) リリースノート

前バージョン: 1.20 (260926.1)

不具合の修正 1 件 (macOS 27 で書類を開いた直後の表示のはみ出し)。

対象コミット: a137b77 (2026-09-29) の 1 件。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・macOS 27 で行番号を表示していると、書類を開いた直後に本文がスクロールバーの下にはみ出し、横スクロールバーが表示されることがある問題を修正しました。
```

## App Store "What's New" (English)

```
Fixed
• On macOS 27 with line numbers showing, text could run under the scroll bar and a horizontal scroll bar could appear right after opening a document.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。macOS 27 で、行番号を表示した書類を開いた直後に横スクロールバーが出てしまう問題を修正しました。入力中の自動保存をオフにできる設定もあります。
```

日本語 代替 (安定性推し):

```
macOS 27 にも対応した、無料で使える日本語テキストエディタ。行番号を表示していても、書類を開いた直後から行がウインドウ幅でぴたりと折り返されます。縦書きにも強く、軽快に動きます。
```

English (推奨):

```
A free, fast text editor for macOS. This update fixes a stray horizontal scroll bar on macOS 27 when opening documents with line numbers showing.
```

English 代替:

```
Free text editor for macOS, ready for macOS 27. With line numbers on, lines wrap to the window width from the moment a document opens.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| a137b77 | 2026-09-29 | 書類を開いた直後に本文がスクロールバーの下にはみ出す問題を修正 (macOS 27) | 修正 |

対応する Jedit Pro のリリースは 1.09 (2609030.0)。Pro 1.09 の他の修正 (構文カラーリング・
漢字をひらがなに変換・マルチ検索・置換) は Pro 専用機能なので無料版には含まれない。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.21 / CURRENT_PROJECT_VERSION = 260930.0)。
- 1.20 の行番号の修正 (167ed39) の取りこぼし。行番号表示で書類を開くと、tile の時点で
  スクローラーがまだ overlay のままのことがあり、重なりの除去が素通りしていた。
  macOS 27 の実機で解消を確認済み (Pro で確認。共通コード)。
- macOS 27 で入力中にカーソルの行が画面中央へ飛ぶ件 (Pro 1.09 で修正) は構文カラーリングが
  原因で、カラーリングのない無料版では起きない。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
