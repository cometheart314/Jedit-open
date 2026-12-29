# Jedit 1.29 (261229.0) リリースノート

前バージョン: 1.28 (261211.0)

新機能・改良 7 件 (Markdown の画像 / Markdown の記法メニュー / Markdown のソース表示からの復帰 /
縦書きのホイールスクロール / 置換欄への複数行ペースト / 折り返し行のインデント /
設定ファイルの書き出し元) と、不具合の修正 12 件。

対象コミット: 40e0c49 〜 3b75ecd (2026-12-12 〜 2026-12-28)。

## App Store「このバージョンの新機能」(日本語)

```
【新機能・改良】
・Markdown 書類で、相対パスで指定した画像を表示できるようにしました。画像を読み込めないときは、ツールバーの下に出る「アクセスを許可…」で画像のフォルダを選んでください。許可したフォルダは「設定 > Markdown の画像」で追加・削除できます。
・Markdown のソースを編集しているとき、コンテキストメニューの「Markdown」から、見出し、強調、リスト、引用、コードブロック、表、リンク、画像などの記法を入力できるようにしました。
・Markdown のソース表示で「編集を禁止」を選ぶと、レンダリング表示に戻るようにしました。
・縦書きの書類で、マウスホイールを回すと文章の進む方向へ横にスクロールするようにしました。shift キーを押しながら回すと縦にスクロールします。
・検索バーの置換欄にも、複数行の文字列をペーストできるようにしました。検索欄と同じく改行を「\n」に置き換え、正規表現として、ペーストした文字どおりに置換します。
・プレーンテキストの「折り返し行のインデント」を、各段落の行頭の空白の幅を基準にするようにしました。字下げした段落でも、折り返した行がきれいに揃います。負の値も指定できます。
・「すべての設定を読み込む」で、設定ファイルを書き出したアプリ、バージョン、日時を確認できるようにしました。

【不具合の修正】
・日本語の入力中に、表示が少しずつずれたり、画面が大きく飛んだり、書類の末尾で跳ねたりする問題を修正しました。
・「行を折り返さない」の書類で、長い行の末尾に入力するとキャレットが端に隠れる問題を修正しました。
・「禁則処理をしない」のとき、絵文字が行末に来ると固まることがある問題を修正しました。
・プレーンテキストの書類を上書き保存すると、元のエンコーディングではなく、設定で指定した保存時のエンコーディングに変わることがある問題を修正しました。
・Markdown をソース表示で保存すると、新規書類用のエンコーディングで書き出され、開けなくなることがある問題を修正しました。
・ISO-2022-JP のテキストファイルが、UTF-8 と判定されて文字化けすることがある問題を修正しました。
・幅を割合で指定した表が、開いたりコピー＆ペーストしたりすると 2.5 倍の幅になり、保存のたびに広がる問題を修正しました。
・表の中に表があるとき、外側の表の罫線や次の段落が、内側の表に重なることがある問題を修正しました。
・ダークモードで、明るい背景色の表のセルの文字が白くなって読めない問題を修正しました。
・表の中で行番号が重なって表示される問題を修正しました。
・空行にルーラーで設定したタブが、文字を入力すると消える問題を修正しました。
・縦書きで、不可視文字が行の中心からずれて表示される問題を修正しました。
```

## App Store "What's New" (English)

```
New and Improved
• Markdown documents can now show images specified by a relative path. If the images can't be read, click "Allow Access…" below the toolbar and choose their folder. You can add or remove allowed folders in Settings > Markdown Images.
• When you edit Markdown source, the new Markdown submenu in the context menu inserts headings, emphasis, lists, quotes, code blocks, tables, links, images and more.
• Choosing Prevent Editing while viewing Markdown source now returns to the rendered view.
• In vertical text, turning the mouse wheel now scrolls sideways in the reading direction. Hold Shift to scroll up and down.
• You can now paste multiple lines into the replace field of the Find bar. As in the find field, line breaks become "\n" and the text is used exactly as pasted, in regular expression mode.
• In plain text, Wrapped Line Indent is now measured from the leading white space of each paragraph, so wrapped lines align neatly in indented paragraphs too. Negative values are allowed.
• Import All Settings now shows which app and version exported the settings file, and when.

Fixed
• While typing Japanese, the text could drift little by little, jump a long way, or bounce at the end of the document.
• With Don't Wrap Line, the insertion point could be hidden at the edge when typing at the end of a long line.
• With line breaking rules turned off, Jedit could freeze when an emoji fell at the end of a line.
• Saving an existing plain text document could change its encoding to the one chosen for saving in Settings.
• Markdown saved from the source view could be written in the encoding for new documents and then fail to open.
• ISO-2022-JP text files could be detected as UTF-8 and appear garbled.
• Tables with a percentage width became 2.5 times wider when opened or copied and pasted, and kept growing with each save.
• With a table inside another table, the outer border and the next paragraph could overlap the inner table.
• In Dark Mode, text in table cells with a light background turned white and was unreadable.
• Line numbers overlapped inside tables.
• Tab stops set with the ruler on an empty line disappeared when you started typing.
• In vertical text, invisible characters were drawn off the center of the line.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語:

```
無料で使える日本語テキストエディタ。Markdown の画像を表示でき、見出しやリスト、表もメニューから入力できます。日本語入力中の画面のずれも直しました。縦書きはマウスホイールで読み進められます。ルビ、読み上げにも対応しています。
```

English:

```
A free text editor for macOS. See images in Markdown, insert headings, lists and tables from a menu, and scroll vertical text with the mouse wheel. Ruby included.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 40e0c49 | 2026-12-12 | 設定ファイルに書き出し元を記録し、読み込み時に確かめる | 改良 |
| 7483ce1 | 2026-12-12 | ISO-2022-JP のファイルを拡張属性がなくても判定する | 修正 |
| d8167ec | 2026-12-12 | 割合で指定した表の幅が、開くと 2.5 倍になるのを直す | 修正 |
| 7499e0c | 2026-12-12 | 表の中で行番号が重なるのを直す | 修正 |
| ba5ad7b | 2026-12-12 | ダークモードで明るい背景の表のセルの文字が読めないのを直す | 修正 |
| 2d40013 | 2026-12-12 | 入れ子の表に外のセルの罫線と次の段落が重なるのを直す | 修正 |
| c1ed186 | 2026-12-12 | 割合で指定した表の幅が、コピーとペーストで 2.5 倍になるのを直す | 修正 |
| 13e60a3 | 2026-12-15 | Markdown の相対パスの画像を、フォルダへのアクセスを許可して表示 | 新機能 |
| 5346b4b | 2026-12-15 | Markdown のソース表示を書き込み禁止にしたらレンダリング表示に戻す | 改良 |
| 45f5c12 | 2026-12-16 | コンテキストメニューから Markdown の記法を入れる | 新機能 |
| 16cbee5 | 2026-12-16 | Markdown のソース表示での保存時のエンコーディングを直す | 修正 |
| 5b25dc7 | 2026-12-17 | 縦書きの不可視文字の位置を直す | 修正 |
| 1c099b6 | 2026-12-18 | 折り返し行のインデントを、行頭の空白の幅 + 増減値にする | 改良 |
| 1c23c23 | 2026-12-18 | 「折り返し行のインデント…」にオンのときチェックを付ける | 改良 (上の項目に含む) |
| 2745807 | 2026-12-21 | プレーンテキストの上書き保存で、エンコーディングが変わるのを直す (#5) | 修正 |
| 60c2a93 | 2026-12-21 | 単体テストのテストホストとモジュール名を直す (#6) | テストのみ |
| e752785 | 2026-12-21 | UI テストのあとシステムの外観がダークのまま残るのを直す (#7) | テストのみ |
| 1b69b30 | 2026-12-23 | 置換欄への複数行ペーストも正規表現に変換する | 改良 |
| 320d47d | 2026-12-23 | 複数行ペーストの変換関数の警告を直す | 内部 |
| 5e62b2c | 2026-12-23 | 縦書きのとき、マウスホイールで横スクロールする | 改良 |
| 4a9f345, 21feed6 | 2026-12-23 | 縦書きのホイールスクロールのテスト | テストのみ |
| ee108d6 | 2026-12-24 | 空行にルーラーで設定したタブが消えるのを修正 | 修正 |
| 9b92f7e | 2026-12-24 | 空行のタブのテストを直す | テストのみ |
| a76c573 | 2026-12-24 | 「禁則処理をしない」で絵文字が行末に来ると固まるのを修正 | 修正 |
| 2308892 | 2026-12-28 | 日本語入力中に表示が少しずつ下がるのを修正 | 修正 |
| 3c81ac9 | 2026-12-28 | 入力中に画面が大きく飛ぶ・書類の末尾で跳ねるのを修正 | 修正 |
| 3b75ecd | 2026-12-28 | 「折り返さない」の長い行の末尾でキャレットが隠れるのを直す | 修正 |

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.29 /
  CURRENT_PROJECT_VERSION = 261229.0)。2026-12-29 時点で project.pbxproj は未コミット。
- 入力中のスクロールの修正 (2308892、3c81ac9) は横書きだけが対象。
- 縦書きのホイールスクロールは、マウスホイールだけが対象。トラックパッドと Magic Mouse は従来どおり。
- 置換欄への複数行ペーストは、1.28 の「置換欄では従来どおり改行をスペースにします」からの変更。
  正規表現がすでにオンのときも、検索欄・置換欄ともエスケープして貼るようになった (1.28 の検索欄はエスケープしなかった)。
- ヘルプマニュアル (日英) を更新: 16.13「Markdown の画像」、19.4「Markdown の画像を表示する」、
  19.5「Markdown の記法を入力する」を新設し、16.6 と 19.2 に追記。スクリーンショットは追加していない。
