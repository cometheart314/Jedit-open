# Jedit 1.19 (260922.0) リリースノート

前バージョン: 1.18 (260918.0)

入力中の勝手スクロールと、タブキー・ページ表示の背景色に関する不具合の修正 (3 件)。
新機能の追加はなし。

対象コミット: 4b7f621 (2026-09-21) 〜 9d44d14 (2026-09-21) の 3 件。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・書類の途中で文字を入力すると画面が勝手にスクロールし、入力位置を見失う問題を修正しました（横書き）。ルーラーや行番号を表示しているときに起きやすかったもので、入力のたびにスクロールバーが揺れることもなくなります。
・ページ表示で背景色を指定した書類を開き直すと、本文の背景が白になる問題を修正しました。
・1 行の中の一部を選択して Tab キーを押すと、選択範囲がタブに置き換わらず、行全体が字下げされる問題を修正しました。
```

## App Store "What's New" (English)

```
Fixed
• Typing in the middle of a document could make the view scroll on its own so you lost your place (horizontal text). This happened most often with the ruler or line numbers showing, and the scroll bar no longer jitters as you type.
• In page view, reopening a document with a custom background color showed the body text on a white background.
• Selecting part of a single line and pressing Tab indented the whole line instead of replacing the selection with a tab.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。書類の途中で入力すると画面が勝手にスクロールして入力位置を見失う問題を修正しました。ページ表示の背景色や、Tab キーでの選択範囲の置き換えも直っています。
```

日本語 代替 (入力まわり推し):

```
長い書類の途中でも、落ち着いて入力できるようになりました。打つたびに画面が勝手にスクロールすることがなくなります。無料で使える、縦書きにも強い日本語テキストエディタ。
```

English (推奨):

```
A free, fast text editor for macOS. Typing in the middle of a long document no longer scrolls the view away from where you are writing.
```

English 代替:

```
Free text editor for macOS. Fixed the view jumping while you type, white page backgrounds after reopening, and Tab not replacing a selection.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 4b7f621 | 2026-09-21 | 行の一部を選択してタブキーを押すと選択範囲が置き換わらずタブが挿入される問題を修正 | 修正 |
| b0995a9 | 2026-09-21 | ページ表示でカスタム背景色の書類を開き直すと本文の背景が白になる問題を修正 | 修正 |
| 9d44d14 | 2026-09-21 | 書類の途中で入力すると勝手にスクロールして入力位置を見失う問題を修正 | 修正 |

対応する Jedit Pro のリリースは 1.07。

## 提出時のメモ

- スクロール修正の中身は「本文の幅が揺れて全文レイアウトが捨てられる」ことへの対策
  (ルーラーのアクセサリビュー付け外し抑止 / 行番号ガター幅を桁数変化時のみ変更)
  と、スクロールのガード見直し。横書きのみ。縦書きの保存位置ずれは未解決のまま持ち越し。
- 行番号ガターの幅の決め方を変えたため、行番号表示時の見た目 (ガター幅) が
  わずかに変わる可能性がある。桁数が変わる境目 (99→100 行など) で幅が変わるのは仕様。
- Page Down / Page Up キー等のスクロールがガードで止められていないか、提出前に確認すること。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
