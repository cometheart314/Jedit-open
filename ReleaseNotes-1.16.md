# Jedit 1.16 (ビルド番号は提出時に設定) リリースノート

前バージョン: 1.15 (260827.0)

## App Store「このバージョンの新機能」(日本語)

```
【新機能】
・エンコーディング設定に「エンコーディングリストをカスタマイズ...」ボタンを追加しました。これまではエンコーディングのポップアップの末尾からしか開けなかったカスタマイズパネルを、設定パネルから直接開けます。

【不具合の修正】
・大きな書類で「すべてを選択」すると 15 秒ほど反応しなくなる問題を修正しました。9 万字の書類でも一瞬で選択できます。
・システム設定 > 外観 で「スクロールバーの表示」が「内容のスクロール時のみ」のとき、書類ウィンドウのスクロールバーにつまみが表示されない問題を修正しました。あわせて、スクロールバーの設定を変えた直後に行番号が消えたままになる問題も直しました。
・分割表示にしたとき、分割線が中央にならず片側に寄っていた問題を修正しました。分割をやめてもう一度分割したときは、前回の分割比率を復元します（左右・上下それぞれ記憶します）。
・Markdown の引用の中にコードブロックを書くと、``` の行がそのまま本文として表示される問題を修正しました。あわせて、ダークモードでコードブロックの背景だけ明るいままだった問題、~~~ のフェンスや 4 個以上のフェンスが使えなかった問題、保存すると言語指定やコードブロック内の空行が失われる問題も直しました。

【その他】
・「新規書類 > 表示」の不可視文字のラベルを、表示メニューに合わせて「段落区切り」から「改行」に変更しました。
```

## App Store "What's New" (English)

```
New
• Added a "Customize Encoding List..." button to Encodings preferences. The customization panel used to be reachable only from the last item of the encoding pop-up; now you can open it straight from the preference pane.

Fixed
• Select All froze the app for about 15 seconds in large documents. A 90,000-character document now selects instantly.
• The scroll bar had no visible knob when System Settings > Appearance > "Show scroll bars" was set to "When scrolling". Line numbers could also stay blank right after changing that setting.
• The divider was off-center the first time you split a window. Splitting again now restores the ratio you last used (kept separately for side-by-side and stacked splits).
• In Markdown, a fenced code block inside a blockquote showed its ``` lines as body text. Also fixed: the code block background stayed light in Dark Mode, ~~~ fences (and fences of four or more characters) were not recognized, and saving dropped the language tag and blank lines inside code blocks.

Other
• In New Document > View, the invisible-character label now reads "Return" instead of "Paragraph Break", matching the View menu.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨・96 文字):

```
軽快に使える無料の日本語テキストエディタ。大きな書類の全選択が一瞬で終わるようになり、スクロールバーのつまみが出ない問題も解消しました。分割表示は中央から始まり、前回の分割比率を覚えています。
```

日本語 代替 (更新内容を先頭に・108 文字):

```
9 万字の書類でも「すべてを選択」が一瞬に。スクロールバーのつまみが出ない問題、Markdown の引用内コードブロックの表示崩れも直しました。分割表示は中央から始まり前回の比率を復元。無料の日本語テキストエディタ。
```

English (推奨・169 字):

```
A free, fast text editor for macOS. Select All is instant again in large documents, scroll bar knobs show up as they should, and split view opens centered and remembers.
```

English 代替 (161 字):

```
Free text editor for macOS. Faster Select All in big files, working scroll bar knobs, centered splits that remember their ratio, and better Markdown code blocks.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| dd80d06 | 2026-08-31 | スプリットの初期位置を中央にし、前回の分割比率を復元 | 修正 |
| 1169517 | 2026-08-31 | カーソルのあるテキストビューを追跡する仕組みを追加 | 内部 (ノート記載なし) |
| 36e2806 | 2026-09-03 | 大きな書類の全選択で 15 秒フリーズするのを修正 | 修正 |
| 78828bf | 2026-09-03 | スクロールバーのつまみが表示されないのを修正 | 修正 |
| ae35a0b | 2026-09-03 | エンコーディング設定に「エンコーディングリストをカスタマイズ...」ボタンを追加 | 新機能 |
| a774f02 | 2026-09-03 | 引用の中のフェンス付きコードブロックが本文として表示されるのを修正 | 修正 |
| e76c2bf | 2026-09-03 | 新規書類設定の不可視文字ラベル「段落区切り」を「改行」に修正 | その他 |

## 提出時のメモ

- 1169517 はカーソル位置のテキストビュー追跡を足しただけで、無料版に見た目の変化はない
  (Pro のスマートインデックスのジャンプ先修正に使う)。リリースノートには載せていない。
- プライバシー申告は 1.15 で「データを収集しません」に更新済み。今回変更なし。
- 既知の未対応: Markdown のリスト項目の中のコードブロックがリストのインデントに入らない。

対応する Jedit Pro のリリースは 1.04。
