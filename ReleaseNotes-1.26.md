# Jedit 1.26 (261116.0) リリースノート

前バージョン: 1.25 (261106.0)

不具合の修正 3 件 (スプリット時の選択範囲 / スプリット後の入力フォント / 「選択部分へジャンプ」)。

対象コミット: 09a0dbf 〜 f1b3bfd (2026-11-10 〜 2026-11-16) の 3 件。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・ウインドウをスプリット (分割) しているとき、片方のペインで変えた選択範囲が、もう一方のペインに反映されない問題を修正しました。どちらのペインでも同じ範囲が選択された状態になります。
・プレーンテキストの書類で、ウインドウをスプリット (分割) したあとや、通常表示とページ表示を切り替えたあとに入力した文字が、書類の基本フォントではなく Helvetica になる問題を修正しました。
・検索メニューの「選択部分へジャンプ」(⌘J) が、選択部分が画面内に見えているときに効かない問題を修正しました。選択部分が見えていても、画面の中央へスクロールします。
```

## App Store "What's New" (English)

```
Fixed
• When a window was split, changing the selection in one pane was not reflected in the other pane. Both panes now show the same selection.
• In plain text documents, text typed after splitting a window, or after switching between the normal and page views, appeared in Helvetica instead of the document's basic font.
• Find > Jump to Selection (⌘J) did nothing when the selection was already visible. It now scrolls the selection to the center of the window even when it is on screen.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

今回は修正だけのリリースなので、1.25 のものをそのまま使ってよい。差し替える場合:

日本語:

```
無料で使える日本語テキストエディタ。ウインドウを分割して書類の離れた 2 か所を見比べながら編集でき、選択範囲は両方のペインで揃います。新規タブ (⇧⌘N)、縦書き、ルビ、読み上げにも対応しています。
```

English:

```
A free text editor for macOS. Split a window to edit two parts of a document with the selection kept in sync. Tabs, vertical text, ruby and read-aloud included.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 09a0dbf | 2026-11-10 | 「選択部分へジャンプ」(選択を表示領域の中央へ) が選択が見えていると効かないのを修正 | 修正 |
| 0445669 | 2026-11-14 | スプリット時に選択範囲がペイン間で同期しないのを修正 | 修正 |
| f1b3bfd | 2026-11-16 | スプリット後に入力した文字が Helvetica になるのを修正 | 修正 |

対応する Jedit Pro のリリースは 1.14 (2611016.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.26 /
  CURRENT_PROJECT_VERSION = 261116.0)。2026-11-16 時点で project.pbxproj は未コミット。
- スプリットの選択範囲: 2 つのペインは同じ本文を別々のレイアウトで表示しているため、AppKit は
  選択範囲を共有しない。操作中のペインの選択範囲を 0.1 秒後にもう一方へ写す (Jedit Ω と同じ)。
  日本語入力の変換中は、確定してから写す。写すのは選択範囲だけ。
- スプリット後の Helvetica: スプリットや表示モードの切り替えではテキストビューを作り直すが、
  新しいビューに入力属性 (フォント・文字色・段落スタイル) を引き継いでいなかった。作りたての
  ビューの入力フォントは Helvetica 12 で、プレーンテキストではカーソルを動かしても本文の
  フォントに切り替わらない。作り直す前のビューから控えて引き継ぐ。基本フォントが何であっても
  起きていた (報告は Osaka)。リッチテキストの挙動は変えていない。
- 「選択部分へジャンプ」: 入力中の勝手なスクロールを抑えるガードが、選択が既に画面内にある
  スクロール要求を不要とみなして捨てていた。このコマンドは利用者のスクロール操作として通す。
- ヘルプマニュアルは変更なし。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
