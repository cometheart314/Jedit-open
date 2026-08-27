# Jedit 1.15 (260827.0) リリースノート

前バージョン: 1.14 (260811.0)

## App Store「このバージョンの新機能」(日本語)

```
【新機能】
・置換バーに「選択域」ボタンを追加しました。選択した範囲に完全に収まるものだけを一括置換します。置換で文字数が変わっても選択範囲を選び直すので、そのまま続けて操作できます。
・印刷パネルで「選択部分」を選べるようになりました。選択している範囲だけを印刷できます。
・一般設定 > 表示に「文末の余白」を追加しました。書類の末尾より先までスクロールできるようになり、最終行を画面の中ほどに置いて編集できます（ウィンドウ表示のとき）。

【不具合の修正】
・ページ設定の「スケール」が印刷とページ表示に反映されない問題を修正しました。50% を指定すると 1 ページに入る本文が増え、文字が小さく印刷されます。
・ルーラーを表示すると 1 行目がルーラーの陰に隠れてしまう問題を修正しました。書類を開くたび、ウィンドウの大きさを変えるたびに起きていた問題です。
・縦書きの書類で、保存するたびに表示位置がずれる問題を修正しました。
・数式のあとに「=」を入力すると答えが入るなど、macOS が本文中で直接提供する機能が使えなかった問題を修正しました。

【その他】
・起動時のアプリ内メッセージの確認と、利用状況の集計を廃止しました。
```

## App Store "What's New" (English)

```
New
• Added a "Selection" button to the replace bar. It replaces only the matches that fall entirely within your selection, and keeps the selection intact as text grows or shrinks so you can keep working.
• The print panel now offers "Selection" so you can print just the selected text.
• Added "End Margin" to General Preferences > View. You can now scroll past the end of the document and edit the last line in the middle of the screen (in window view).

Fixed
• The "Scale" setting in Page Setup had no effect on printing or page view. At 50% a page now holds more text and prints smaller, as expected.
• The first line was hidden behind the ruler whenever the ruler was shown — on opening a document, resizing the window, or turning the ruler on.
• In vertical writing, the view scrolled out of place on every save.
• Inline features macOS provides directly in text (such as typing "=" after a formula to get the answer) did not work.

Other
• Removed the in-app message check and usage statistics collection at launch.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| eeb3760 | 2026-08-17 | 置換バーに「選択域」ボタンを追加 | 新機能 |
| 46ba066 | 2026-08-17 | 通常サイズの書類で writingToolsBehavior を .complete に戻す | 修正 |
| 702dcf1 | 2026-08-17 | ルーラー表示時に 1 行目がルーラーの陰に隠れる不具合を修正 | 修正 |
| 87eae94 | 2026-08-18 | 一般設定 > 表示に「文末の余白」を追加 | 新機能 |
| 1503fa9 | 2026-08-18 | 縦書きで保存のたびに表示位置がずれる不具合を修正 | 修正 |
| 4853330 | 2026-08-20 | 印刷パネルの「選択部分」で選択範囲だけを印刷できるようにした | 新機能 |
| b4042ea | 2026-08-20 | 起動時のアプリ内メッセージ確認と DAU 統計収集を廃止 | その他 |
| 3e4a23a | 2026-08-27 | ページ設定のスケールが印刷とページ表示に反映されない不具合を修正 | 修正 |

## 提出時のメモ

- b4042ea でネットワーク経由の利用状況集計を完全に廃止し、docs/{ja,en}/privacy.html も更新済み。
  App Store Connect のプライバシー申告が旧記載のままなら見直すこと。

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨・106 文字):

```
軽快に使える無料の日本語テキストエディタ。今回は選択範囲だけの一括置換と印刷に対応し、ページ設定の「スケール」が印刷・ページ表示に正しく反映されるようになりました。文末の余白で最終行も画面の中ほどで編集できます。
```

日本語 代替 (更新内容を先頭に・112 文字):

```
選択した範囲だけを一括置換・印刷できるようになりました。ページ設定の「スケール」が印刷とページ表示に反映されるようになり、縮小印刷が思いどおりに。文末の余白で最終行も画面の中ほどで編集できます。無料の日本語テキストエディタ。
```

English (推奨・163 字):

```
A free, fast text editor for macOS. New: replace and print within a selection, Page Setup scale that actually applies, and End Margin for room after the last line.
```

English 代替 (168 字):

```
Free text editor for macOS. Replace and print just what you selected, Page Setup scaling applies to printing and page view, and End Margin lets you scroll past the end.
```

対応する Jedit Pro のリリースは 1.03 (2608027.0)。
