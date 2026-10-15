# Jedit 1.18 (260918.0) リリースノート

前バージョン: 1.17 (260908.0)

日本語入力まわりのスクロール不具合と、バージョン履歴が保存されない不具合の修正 (3 件)。
新機能の追加はなし。

対象コミット: 1aafb56 (2026-09-10) 〜 6a2c08a (2026-09-13) の 4 件
(うち 1 件は Pro 版向けの拡張点追加で、無料版の動作に変更なし)。

## App Store「このバージョンの新機能」(日本語)

```
【不具合の修正】
・日本語を入力しているときに画面が勝手に下へスクロールし、1 行目が押し出される問題を修正しました（横書き）。変換のたびに表示位置がずれることがなくなります。
・ルーラーを表示しているとき、ウインドウの端の行に入力した文字がルーラーの下に隠れたままスクロールしない問題を修正しました（縦書き）。
・書類のバージョンが記録されず、「ファイル」＞「復帰」＞「すべてのバージョンをブラウズ...」に履歴が出ない問題を修正しました。保存のたびにバージョンが残ります。
```

## App Store "What's New" (English)

```
Fixed
• The view scrolled down on its own while you typed Japanese, pushing the first line off the top (horizontal text). The position no longer shifts as you convert.
• With the ruler showing, a character typed on the line at the edge of the window stayed hidden under the ruler instead of scrolling into view (vertical text).
• Document versions were not being recorded, so "File > Revert To > Browse All Versions..." showed no history. Every save now leaves a version.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。日本語入力中に画面が勝手にスクロールする問題と、書類のバージョンが保存されず履歴をたどれない問題を修正しました。ルーラー表示中の追従スクロールも直っています。
```

日本語 代替 (入力まわり推し):

```
日本語入力まわりの表示を直しました。変換のたびに画面が勝手にスクロールすることがなくなり、ルーラーの下に入力中の文字が隠れることもなくなります。無料で使える、縦書きにも強い日本語テキストエディタ。
```

English (推奨):

```
A free, fast text editor for macOS. Fixed the view scrolling away while you type in Japanese, characters hiding under the ruler, and versions not being saved.
```

English 代替:

```
Free text editor for macOS. Typing in Japanese no longer scrolls the view on its own, and every save leaves a version you can browse and restore.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| 1aafb56 | 2026-09-10 | 日本語入力中に画面が勝手にスクロールする問題を修正 | 修正 |
| 20d802e | 2026-09-10 | ルーラー表示時に入力中の文字が隠れたままスクロールしない問題を修正 | 修正 |
| f9a9458 | 2026-09-10 | 書類のバージョンが保存されない問題を修正 | 修正 |
| 6a2c08a | 2026-09-13 | Pro 版がツールバー項目を追加できる拡張点を追加 | 内部 (動作の変更なし) |

対応する Jedit Pro のリリースは 1.06 (2609018.0)。

## 提出時のメモ

- スクロール修正は横書きのみ。縦書きの保存位置ずれ (座標系が推定値↔実測値で切り替わる)
  は未解決のまま持ち越し。
- バージョン保存の修正は writeSafely 内の一時ファイル掃除が原因だったもの。
  サンドボックス下での保存経路に手を入れているため、リッチ／プレーン両方で
  上書き保存・別名保存・バージョン復帰を確認してから提出すること。
- 6a2c08a は FeatureProviderRegistry の拡張点追加のみ。無料版では誰も登録しないため
  ツールバーの項目は増えない。審査向けの説明は不要。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
