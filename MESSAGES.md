# アプリ内メッセージ (messages.json)

Jedit / Jedit Pro は起動時に

    https://cometheart314.github.io/Jedit-open/messages.json

を読み、未読のお知らせをアラートで表示する (`Jedit-open/Utilities/AppMessageChecker.swift`)。
実体はこのリポジトリの `docs/messages.json` で、GitHub Pages が配信する。
サーバー側の処理は無く、アプリから送る情報も無い (起動回数やユーザー数の集計はしない)。

## 連絡の手順

1. `docs/messages.json` に項目を足す
2. push する (GitHub Pages への反映は数分)
3. 次回起動時、対象アプリ・対象バージョンのユーザーに 1 回だけ表示される

既読は Mac ごとに `readMessageIDs` (UserDefaults) に `id` を貯めて判定する。
同じお知らせを出し直したいときは `id` を変えること。

## 項目の書き方

全フィールドを使った見本が `docs/messages_sample.json` にある (アプリは読まない見本用ファイル)。
そこから項目をコピーして `docs/messages.json` に貼るのが手早い。説明用に付けた
`_readme` / `_例` のような未知のキーはアプリ側で無視されるので、残ったままでも害はない。

`apps` で対象アプリを指定する。Jedit だけ・Jedit Pro だけ・両方を 1 ファイルの中で
使い分けられる (下の 3 例をそのまま真似ればよい)。

```json
{
  "messages": [
    {
      "id": "2026-09-05-jedit-116",
      "date": "2026-09-05",
      "apps": ["jedit"],
      "title": "Jedit 1.16 を公開しました",
      "title_en": "Jedit 1.16 is available",
      "body": "大きな書類の全選択が速くなりました。App Store から更新してください。",
      "body_en": "Select All is much faster in large documents. Update from the App Store.",
      "url": "https://cometheart314.github.io/Jedit-open/ja/",
      "url_en": "https://cometheart314.github.io/Jedit-open/en/",
      "priority": "info"
    },
    {
      "id": "2026-09-05-pro-104",
      "date": "2026-09-05",
      "apps": ["pro"],
      "title": "Jedit Pro 1.04 を公開しました",
      "title_en": "Jedit Pro 1.04 is available",
      "body": "スマートインデックスをメニューバーからも使えるようになりました。",
      "body_en": "Smart Index is now available from the menu bar.",
      "url": "https://cometheart314.github.io/Jedit-Pro-docs/ja/",
      "url_en": "https://cometheart314.github.io/Jedit-Pro-docs/en/",
      "priority": "info"
    },
    {
      "id": "2026-09-10-maintenance",
      "date": "2026-09-10",
      "apps": ["jedit", "pro"],
      "title": "サポートサイト メンテナンスのお知らせ",
      "body": "9 月 12 日 10:00〜12:00 の間、サポートサイトを停止します。",
      "priority": "warning"
    }
  ]
}
```

- `"apps": ["jedit"]` … 無料版の Jedit にだけ表示する
- `"apps": ["pro"]` … Jedit Pro にだけ表示する
- `"apps": ["jedit", "pro"]` または `apps` を書かない … 両方に表示する

`id` はアプリをまたいで既読管理に使うので、同じ内容を両アプリに別項目で出すときも
`id` は別にすること。

| キー | 必須 | 意味 |
|---|---|---|
| `id` | ○ | 既読管理の鍵。重複しない文字列 (日付 + 用途が分かりやすい) |
| `date` | | 記録用。表示には使わない |
| `apps` | | 対象アプリ。`"jedit"` (無料版) / `"pro"` (Jedit Pro) / `"all"`。省略・空なら両方 |
| `minVersion` / `maxVersion` | | 対象ビルド番号 (CFBundleVersion) の範囲。空なら制限なし |
| `title` / `body` / `url` | `title`・`body` は ○ | 日本語。`url` があるとアラートに「詳細を見る」ボタンが付く |
| `title_en` / `body_en` / `url_en` | | 英語環境で使う。無ければ日本語をそのまま表示 |
| `priority` | | `info` (既定) / `warning` / `critical`。アラートのスタイルが変わる |

**ビルド番号の桁がアプリで違う** (Jedit は `260827.0`、Jedit Pro は `2608027.0`) ので、
`minVersion` / `maxVersion` を使うときは必ず `apps` で 1 アプリに絞ること。

## 表示のタイミング

- 取得は起動のたび。ローカルキャッシュは使わないので、push 後の起動から反映される
- ログイン時の自動起動 (バックグラウンド起動) では、アプリが前面に出るまで表示を待つ
- 複数の未読があるときは 0.5 秒間隔で順に表示する
- 取得失敗・JSON の誤りは NSLog に残すだけで、ユーザーには何も出さない

## 手元での確認

```bash
# JSON の妥当性
python3 -m json.tool docs/messages.json

# 既読をリセットして出し直す (Jedit の場合)
defaults delete jp.co.artman21.Jedit-open readMessageIDs
```

Jedit Pro のバンドル ID は `jp.co.artman21.Jedit-Pro`（無料版は `jp.co.artman21.Jedit-open`）。
