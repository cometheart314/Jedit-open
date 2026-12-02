# Jedit 1.27 (261202.0) リリースノート

前バージョン: 1.26 (261116.0)

新機能・改良 2 件 (検索欄のフォント設定 / 本文の上下の余白) と、不具合の修正 8 件。

対象コミット: e25c8da 〜 6c4ad58 (2026-11-23 〜 2026-12-02) の 9 件。

## App Store「このバージョンの新機能」(日本語)

```
【新機能・改良】
・検索バーの検索欄と置換欄のフォントを選べるようにしました。「設定 > 一般 > 詳細」の「検索欄のフォント」で、フォントとサイズ (9〜36 ポイント) を指定できます。大きなサイズを選ぶと、検索バーの高さもそれに合わせて広がります。
・ウインドウ表示で、本文の上下に少し余白を設けました。1 行目がルーラーやウインドウの枠に貼り付いて見えなくなります。

【不具合の修正】
・ウインドウをスプリット (分割) したり解除したりすると、表示が書類の先頭に戻り、選択範囲も外れる問題を修正しました。見ていた場所と選択範囲をそのまま保ちます。
・ページ表示でスプリットすると、2 つ目のペインでページが途中までしか表示されない問題を修正しました。
・表示メニューの拡大・縮小で、表示領域の上端にあった行がずれる問題を修正しました。倍率を変えても同じ行が上端に残ります。
・検索バーに行を丸ごとコピーした文字列をペーストすると、末尾に見えないスペースが残って検索が一致しない問題を修正しました。
・検索バーの欄で、「自動置換」をオフにしていても引用符などが自動的に置き換わる問題を修正しました。
・検索バーの欄より長い文字列を入れると、一部が表示も編集もできなくなる問題を修正しました。
・検索バーの欄にカーソルを入れた直後や文字列を選択したときに、正規表現のカラーリングが消える問題を修正しました。
・プレーンテキストの書類で、選択した部分の文字色やカラーリングが消える問題を修正しました。
```

## App Store "What's New" (English)

```
New and Improved
• You can now choose the font of the find and replace fields in the Find bar. Set the font and size (9 to 36 points) with "Find field font" in Settings > General > Advanced. The Find bar grows taller to fit a larger size.
• In the normal (window) view, the text now has a small margin above and below it, so the first line no longer sits right against the ruler or the window edge.

Fixed
• Splitting or unsplitting a window scrolled the document back to the top and cleared the selection. The position you were viewing and the selection are now kept.
• Splitting a window in page view left the second pane showing only part of the pages.
• Zoom In and Zoom Out in the View menu moved the line at the top of the visible area. The same line now stays at the top after zooming.
• Pasting a whole copied line into the Find bar left an invisible trailing space, so the search found nothing.
• Quotes and dashes typed in the Find bar were replaced automatically even when Substitutions were turned off.
• Text longer than the find or replace field could not be fully seen or edited.
• Regular expression coloring in the Find bar disappeared right after clicking into a field or selecting its text.
• In plain text documents, selected text lost its text color and syntax coloring.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語:

```
無料で使える日本語テキストエディタ。検索バーの文字を好きなフォントと大きさにでき、正規表現も読みやすくなりました。ウインドウを分割しても拡大・縮小しても、見ていた場所を見失いません。縦書き、ルビ、読み上げにも対応しています。
```

English:

```
A free text editor for macOS. Pick the font and size of the Find bar, and keep your place when you split a window or zoom. Tabs, vertical text and ruby included.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| e25c8da | 2026-11-23 | ページ表示でスプリットすると 2 つ目のペインのページが途中までしか作られないのを修正 | 修正 |
| 038bc52 | 2026-11-23 | スプリット時に表示位置・選択範囲・フォーカスが失われるのを修正 | 修正 |
| b34f0b7 | 2026-11-23 | 拡大・縮小で表示領域の上端の行がずれるのを修正 | 修正 |
| c358e6a | 2026-11-29 | 検索バーに改行付きの文字列をペーストすると末尾にスペースが残るのを修正 | 修正 |
| 05ae528 | 2026-12-01 | 検索・置換の欄でスマート引用符などの自動置換が働くのを修正 | 修正 |
| 8001fd0 | 2026-12-02 | ヘルプマニュアルに「検索欄のフォント」の設定を追記 | マニュアル |
| 7e075f5 | 2026-12-02 | ウィンドウ表示の本文の上下に 5pt の余白を設ける | 改良 |
| 16e205a | 2026-12-02 | プレーンテキストで選択した部分の文字色が消えるのを修正 | 修正 |
| 6c4ad58 | 2026-12-02 | 検索欄・置換欄のフォントを設定できるように (検索欄の折り返しとカラーリング消失の修正を含む) | 新機能・修正 |

対応する Jedit Pro のリリースは 1.15 (2612002.0)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.27 /
  CURRENT_PROJECT_VERSION = 261202.0)。2026-12-02 時点で project.pbxproj は未コミット。
- 検索欄のフォント: 未設定のあいだは従来の見た目 (検索欄 14pt・置換欄 12pt のシステムフォント)
  のまま。設定すると検索欄と置換欄の両方が同じフォント・サイズになる。「リセット」で標準に戻る。
  選んだフォントがその Mac に無いとき (別の Mac の設定を読み込んだ場合など) は標準で表示する。
  標準の高さに収まらない大きさでは、検索欄の枠と文字を自前で描く。
- 本文の上下の余白: 5pt (Jedit Ω と同じ値)。ウィンドウ表示だけで、ページ表示は従来どおり。
  縦書きでも上下 (行頭・行末側) に付く。固定幅の折り返しは指定文字数ちょうどのまま。
  既存の書類も開いたときの見え方が 5pt ぶん変わる。
- スプリットの表示位置: カーソルのあるペインで上端に見えていた行の文字位置と選択範囲を控え、
  作り直した全ペインへ適用する。フォーカスはカーソルのあったペインへ戻す。
  レイアウトが済むまで 0.1 秒おきに合わせ直し、利用者が操作したら手を引く。
- 拡大・縮小: 対象はメニューの拡大・縮小・実際のサイズと倍率ポップアップ。
  ピンチ操作は指の位置を基準にするので従来どおり。
- 検索バーへのペースト: 取り除くのは前後の改行だけ。途中の改行は従来どおりスペースになる。
- 検索バーの自動置換: 検索・置換の欄では常にオフ。欄にカーソルがある間は、編集メニューの
  自動置換の 4 項目がチェックなしのグレーアウトになる。あわせて、「以下の自動置換は
  リッチテキストでのみ有効」がオンのプレーンテキスト書類でも、効かない 4 項目を選べなくした。
- 選択部分の文字色: 選択範囲は背景色だけで示し、文字の色は変えない (リッチテキストと同じ)。
- ヘルプマニュアル (日英) を更新: 16.1.3 詳細に「検索欄のフォント」を追加し、スクリーンショットを
  差し替え。9.1 検索バーに設定への案内を追加。ヘルプ書類の zip は日付比較で更新されるので、
  既存ユーザーにも反映される。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
