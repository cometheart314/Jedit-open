# Jedit 1.23 (261015.0) リリースノート

前バージョン: 1.22 (261011.0)

不具合の修正 3 件 (大きなプレーンテキストを開くのが遅い / CRLF を判定できない /
大きな選択での表示遅れとスクロールで固まる)。

対象コミット: 1535803 〜 5eb4146 (いずれも 2026-10-14) の 2 件。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・大きなプレーンテキストを開くのに時間がかかる問題を修正しました。
・改行コードが CR+LF の書類で、改行コードが正しく判定されない問題を修正しました。
・大きな書類で全文を選択したときに選択の表示が遅れる問題と、全文を選択したままスクロールすると固まる問題を修正しました。
```

## App Store "What's New" (English)

```
Fixed
• Large plain text files took a long time to open.
• The line ending of documents using CR+LF was not detected correctly.
• In large documents, the selection could appear late after Select All, and scrolling with everything selected could freeze the app.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。大きなテキストファイルがさらに速く開けるようになり、全文選択やスクロールも引っかからなくなりました。Windows の CR+LF 改行の書類も正しく扱えます。
```

日本語 代替:

```
無料で使える日本語テキストエディタ。数万行のログやデータファイルも、開く・全選択する・スクロールする、どれもすばやく。縦書き・ルビにも対応しています。
```

English (推奨):

```
A free, fast text editor for macOS. Big text files open faster, Select All and scrolling stay smooth, and Windows-style CR+LF line endings are detected correctly.
```

English 代替:

```
Free text editor for macOS. Open, select and scroll through tens of thousands of lines without the wait.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 1535803 | 2026-10-14 | 大きなプレーンテキストを開くのが遅い問題と、CRLF の改行コードを判定できない問題を修正 | 修正 |
| 5eb4146 | 2026-10-14 | 大きな範囲を選択したときの選択表示の遅れと、全選択中のスクロールで固まる問題を修正 | 修正 |

対応する Jedit Pro のリリースは 1.11 (2610015.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.23 / CURRENT_PROJECT_VERSION = 261015.0)。
- 開くのが遅い件: ウィンドウ表示時の textView.font / textColor が全文に当て直され、
  フォント代替で細かく分かれた本文で O(ラン数²) になっていた (7 万行の TSV で約 3 秒)。
  1.22 の読み込み側の修正に続く、ウィンドウ側の修正。
- CRLF: 改行コード判定が "\r\n" を 1 文字 (Character) として扱っていたため、CRLF を
  一度も検出できていなかった。UTF-16 単位で数えるよう修正。
- エンコーディング判定の変更 (プリセット拡張属性のエンコーディングを検証付きで採用、
  確実な UTF-8 はその場で確定) は高速化の一部として入っている。判定結果が変わるのは
  拡張属性の値が本文と往復一致する場合だけなので、リリースノートには個別に載せていない。
- 選択表示の遅れ: 7 万行のリッチテキストの ⌘A で約 0.5 秒。5 万字以上の選択では
  フォントパネル・ルーラーの更新を描画後に 1 回にまとめる。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
