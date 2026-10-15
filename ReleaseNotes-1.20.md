# Jedit 1.20 (260926.1) リリースノート

前バージョン: 1.19 (260922.0)

新機能 1 件 (入力中の自動保存をオフにできる設定) と、表示・スクロールまわりの不具合の修正 (3 件)。

対象コミット: f88c783 (2026-09-24) 〜 167ed39 (2026-09-26) の 4 件。

## App Store「このバージョンの新機能」(日本語)

```
【新機能】
・「設定 > 一般 > 詳細」に「入力中は自動保存しない」を追加しました。オンにすると、入力中にファイルへ書き込まれなくなります。書類を閉じるときとアプリを終了するときは、これまでどおり自動的に保存されます。

【不具合の修正】
・行番号を表示していると、「ウインドウ幅に合わせる」にしていても行がウインドウの右端で折り返されず、横にスクロールできてしまう問題を修正しました。本文の最後の行が下端のステータス表示の裏に隠れることもなくなります。
・箇条書きを含む大きなリッチテキストを保存すると、保存の直後に表示がカーソルから離れた前方の行へ飛ぶ問題を修正しました。
・読み上げ中に、読み上げている位置へ画面が追従しない問題を修正しました。画面外へスクロールした検索結果に「次を検索」で戻れない問題も修正しています。
```

## App Store "What's New" (English)

```
New
• Added "Don't autosave while typing" to Preferences > General > Advanced. When it's on, changes aren't written to disk while you type. Documents are still saved automatically when you close them or quit the app.

Fixed
• With line numbers showing, lines didn't wrap at the right edge of the window even with "Follows Window Width" selected, so the text could scroll sideways. The last line no longer hides behind the status bar at the bottom, either.
• Saving a large rich text document containing lists could make the view jump to a line far ahead of the cursor.
• While reading aloud, the view didn't follow the text being read. Also fixed: Find Next not bringing a match back into view after you scrolled it off screen.
```

## プロモーションテキスト (170 文字上限 / ビルド差し替えなしで更新可)

日本語 (推奨):

```
軽快に使える無料の日本語テキストエディタ。入力中の自動保存をオフにできる設定を追加しました。書類を閉じるときは今までどおり自動で保存されます。行番号表示での折り返しや、保存直後の表示位置のずれも直しています。
```

日本語 代替 (安定性推し):

```
表示とスクロールの細かな不具合をまとめて修正しました。行番号を表示していても行がウインドウ幅でぴたりと折り返され、保存しても表示位置が飛びません。無料で使える、縦書きにも強い日本語テキストエディタ。
```

English (推奨):

```
A free, fast text editor for macOS. Turn off autosave while typing; documents still save when you close them. Plus fixes for line numbers and saving.
```

English 代替:

```
Free text editor for macOS. Lines wrap cleanly with line numbers on, saving no longer moves the view, and reading aloud keeps the text in sight.
```

## コミット一覧

| コミット | 日付 | 内容 | 分類 |
|---|---|---|---|
| f88c783 | 2026-09-24 | 保存のたびに表示位置が書類の前方へ飛ぶ問題を修正 | 修正 |
| aa05c9a | 2026-09-24 | 入力中の自動保存をオフにできる設定を追加 | 新機能 |
| ca8fe12 | 2026-09-24 | スマートインデックス・読み上げ・検索ヒットのジャンプが効かない問題を修正 | 修正 |
| 167ed39 | 2026-09-26 | 行番号表示で本文がスクロールバーの下にはみ出し横スクロールバーが出る問題を修正 | 修正 |

対応する Jedit Pro のリリースは 1.08 (2609026.2)。

## 提出時のメモ

- バージョン・ビルド番号はユーザー設定済み (MARKETING_VERSION = 1.20 / CURRENT_PROJECT_VERSION = 260926.1)。
- ca8fe12 のうちスマートインデックスは Pro 専用機能なので、無料版の文面では読み上げと検索の修正として書いた。
- 「入力中は自動保存しない」は **手動保存モードではない**。閉じるとき・終了するときは黙って保存される。
  ストア文言・問い合わせ対応でここを取り違えないこと。初期値はオフで、オンにするときだけ確認アラートが出る。
  マニュアル (jp/en) に「4.2 自動保存とバージョン」を新設済み (旧 4.2〜4.5 は 4.3〜4.6 へ繰り下げ)。
- 行番号の修正 (ScalingScrollView.tile) は macOS 27 で報告されたが、macOS 26.6 でも同じずれを
  実測で確認している。macOS 27 の実機で解消を確認済み (Pro で確認。共通コード)。
- 保存時のジャンプ修正で、保存しても画面上のリストマーカーの属性が変わらなくなった
  (以前は保存のたびに見た目まで変わっていた)。出力される RTF は旧方式とバイト単位で一致。
- プライバシー申告は 1.16 から変更なし (「データを収集しません」)。
