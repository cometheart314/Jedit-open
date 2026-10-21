# Jedit 1.24 (261021.0) リリースノート

前バージョン: 1.23 (261015.0)

新機能・改良 3 件 (読み上げの一時停止 / 段落区切りの不可視文字表示 / 検索バーの履歴) と、
不具合の修正 3 件 (末尾が NUL のファイルが開けない / リンクから開いた書類が保存できなくなる /
メニュー名と用語の不統一)。

対象コミット: 0194bc0 (2026-10-18) 〜 c43a30c (2026-10-21) の 6 件。

## App Store「このバージョンの新機能」(日本語)

```
【新機能・改良】
・読み上げ中にスペースキーを押している間は、読み上げが一時停止するようにしました。キーを離すと続きから再開します。
・段落区切り (U+2029) を不可視文字として ¶ で表示できるようにしました。「表示 > 不可視文字を表示」と、設定「新規書類 > 表示」で切り替えられます。
・検索バーの置換も履歴に残るようにしました。履歴から選ぶと、大文字と小文字の区別・正規表現・単語単位の検索オプションも元に戻ります。

【不具合の修正】
・末尾が NUL 文字で埋まったテキストファイルが「フォーマットが正しくありません」と表示されて開けない問題を修正しました。
・タグジャンプのリンクから開いた書類が、途中から保存できなくなることがある問題を修正しました。
・行セパレーター (U+2028) の呼び名がメニューや設定ごとに異なっていたのを「行セパレーター」に統一しました。また「編集 > 挿入」で段落区切りを挿入する項目が「改行」という名前になっていたのを「段落区切り」に直しました。
```

## App Store "What's New" (English)

```
New and Improved
• Holding down the Space bar while text is being read aloud now pauses speech. Release the key to continue from where it stopped.
• Paragraph separators (U+2029) can now be shown as ¶. Turn this on in View > Show Invisibles, or in Settings > New Document > View.
• Replacements made from the Find bar are now saved to the history. Choosing a history item also restores its search options (case sensitivity, regular expressions and whole words).

Fixed
• Text files padded with NUL characters at the end could not be opened ("The file isn't in the correct format").
• Documents opened from a tag jump link could stop saving partway through editing.
• The line separator (U+2028) had different names in different menus and settings; it is now consistently called "Line Separator".
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
無料で使える日本語テキストエディタ。読み上げはスペースキーを押している間だけ一時停止できるようになりました。段落区切りの表示や検索バーの置換履歴にも対応し、末尾が NUL のファイルも開けます。
```

日本語 代替:

```
聞きながら直せる無料のテキストエディタ。読み上げ中はスペースキーを押している間だけ一時停止。気になったところで止めて、すぐ続きから聞けます。縦書き・ルビにも対応しています。
```

English (推奨):

```
A free text editor for macOS. Hold the Space bar to pause read-aloud, show paragraph separators as ¶, and reuse your Find bar replacements from the history.
```

English 代替:

```
Listen and edit: hold the Space bar to pause read-aloud and release to pick up where it stopped. Free, fast, with vertical text and ruby support.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 0194bc0 | 2026-10-18 | リンクから開いた書類が途中で保存できなくなる問題を修正 | 修正 |
| cfeddd2 | 2026-10-19 | 検索バーの置換を置換履歴に記録し、検索オプションも履歴に保存して復元するように変更 | 改良 |
| d8b8cd1 | 2026-10-19 | 入力欄の編集中に、本文の代わりに入力欄のフィールドエディタを操作対象にしてしまう問題を修正 | 修正 (内部) |
| 38de379 | 2026-10-20 | 読み上げ中にスペースキーを押している間は読み上げを一時停止するように変更 | 新機能 |
| 3728268 | 2026-10-20 | 末尾が NUL で埋まったテキストファイルが開けない問題を修正 | 修正 |
| c43a30c | 2026-10-21 | 段落区切りを不可視文字として個別に表示、行セパレーターの用語を統一、マニュアル更新 | 新機能・修正 |

対応する Jedit Pro のリリースは 1.12 (2610021.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.24 / CURRENT_PROJECT_VERSION = 261021.0)。
- d8b8cd1 は、ユーザーから見える影響が Pro のマルチ検索 (最前面の書類の置換) だけなので、
  無料版のノートには載せていない。
- 段落区切りの不可視文字: 項目の無い既存の設定・書類を開くと「改行」の値を引き継ぐので、
  更新しても表示は変わらない。以後は「改行」と別に切り替えられる。
- 末尾 NUL: BOM がある・本文側にも NUL がある・NUL が 1 バイトだけ・全部 NUL のときは
  取り除かない (UTF-16/32 の正当な末尾 0x00 を壊さないため)。
- ヘルプマニュアル (日英) を更新: 行セパレーター・段落区切りの記述、読み上げの一時停止。
  ヘルプ書類の zip は日付比較で更新されるので、既存ユーザーにも反映される。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
