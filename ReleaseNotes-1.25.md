# Jedit 1.25 (261106.0) リリースノート

前バージョン: 1.24 (261021.0)

新機能・改良 4 件 (新規タブ / Open パネルの「タブで開く」/ 読み上げの esc 中止 /
読み上げを止めたときのキャレット位置)。

対象コミット: 59be9b3 〜 a75b676 (2026-11-06) の 5 件。

## App Store「このバージョンの新機能」(日本語)

```
【新機能・改良】
・ファイルメニューの「新規」を「新規ウインドウ」に名前を変え、その下に「新規タブ」(⇧⌘N) を追加しました。サブメニューは「新規ウインドウ」と同じで、選んだプリセットやクリップボードの新規書類を、前面のウインドウのタブとして開きます。
・ファイルを開くダイアログに「タブで開く」チェックボックスを追加しました。オンにすると、選んだファイルを前面のウインドウのタブとして開きます。チェックの状態は次回も保持されます。
・読み上げ中に esc キーを押すと、読み上げを中止できるようにしました。
・読み上げを途中で止めたとき (「読み上げを停止」または esc キー) は、読み上げ終わった語の末尾にキャレットを置くようにしました。続きからすぐに読み上げを再開できます。
```

## App Store "What's New" (English)

```
New and Improved
• File > New is now File > New Window, and a new File > New Tab (⇧⌘N) sits below it. Its submenu is the same as New Window, so you can open a new document from any preset or from the clipboard as a tab of the frontmost window.
• The Open dialog has a new "Open in Tab" checkbox. When it is on, the files you choose open as tabs of the frontmost window. The setting is remembered for next time.
• Pressing esc while text is being read aloud now stops speech.
• When you stop speech partway (Stop Speaking or esc), the insertion point now moves to the end of the last word read, so you can pick up from there.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
無料で使える日本語テキストエディタ。新規タブ (⇧⌘N) と、開くダイアログの「タブで開く」で、書類をひとつのウインドウにまとめられます。読み上げは esc で中止でき、止めた語にキャレットが残ります。
```

日本語 代替:

```
聞きながら直せる無料のテキストエディタ。読み上げは esc で中止でき、止めた語の末尾にキャレットが残るので、そのまま書き直せます。縦書き・ルビにも対応しています。
```

English (推奨):

```
A free text editor for macOS. Open documents in tabs with New Tab (⇧⌘N) or "Open in Tab", and press esc to stop read-aloud right at the last word read.
```

English 代替:

```
Listen and edit: press esc to stop read-aloud and pick up editing right at the last word read. Free, fast, with tabs, vertical text and ruby support.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 59be9b3 | 2026-11-06 | 「新規」を「新規ウインドウ」に変え、「新規タブ」(⇧⌘N) と Open パネルの「タブで開く」を追加 | 新機能 |
| da9193d | 2026-11-06 | 読み上げ中に esc で中止、停止時はキャレットを読み上げ終わった位置に置く | 新機能・改良 |
| 24465fa | 2026-11-06 | ヘルプマニュアルに今回の変更を追記 | マニュアル |
| 9c6f4fb | 2026-11-06 | ヘルプマニュアルの 17 章以降のブックマークを作り直し | マニュアル |
| a75b676 | 2026-11-06 | 日本語版ヘルプマニュアルを圧縮し直し、先頭から開くように | マニュアル |

対応する Jedit Pro のリリースは 1.13 (2611006.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.25 /
  CURRENT_PROJECT_VERSION = 261106.0)。2026-11-06 時点で project.pbxproj は未コミット。
- 「新規ウインドウ」は従来の「新規」と同じ動き。システム設定「書類をタブで開く」が
  「常に」なら、こちらもタブで開く。メニュー項目の識別子 (menu.file.new) は従来どおり。
- 「新規タブ」と「タブで開く」は、前面にエディタのウインドウが無ければ通常のウインドウで開く。
- 読み上げの esc は、日本語入力で変換中のときは変換の取り消しに使われる (読み上げは止めない)。
  読み上げ中にクリックなどでキャレットを動かしていた場合は、その位置を優先する。
- ヘルプマニュアル (日英) を更新: 新規タブ、タブで開く、読み上げの esc 中止とキャレット位置、
  ショートカット一覧。マニュアルには Pro 専用の項目 (拡張検索・置換、Google の英単語の
  カタカナ読み) も 🅿 付きで載る (従来どおり共通のマニュアル)。17 章以降のブックマークも
  作り直し済み。ヘルプ書類の zip は日付比較で更新されるので、既存ユーザーにも反映される。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
