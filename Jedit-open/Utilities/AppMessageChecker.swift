//
//  AppMessageChecker.swift
//  Jedit-open
//
//  Created by Claude on 2026/03/25.
//

//
//  This file is part of Jedit-open.
//  Copyright (C) 2025 Satoshi Matsumoto
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program. If not, see <https://www.gnu.org/licenses/>.
//

import Cocoa

/// サポートサイト (GitHub Pages) に置いた messages.json を起動時に読み、
/// 未読のお知らせを NSAlert で表示する。
///
/// 配信元は Jedit と Jedit Pro で共有する 1 ファイルで、各項目の "apps" で
/// 出し分ける (省略時は両方が対象)。取得するだけの一方向の通信で、
/// アプリから送る情報はない。
enum AppMessageChecker {

    // MARK: - Configuration

    /// 配信元。Jedit-open リポジトリの docs/messages.json が GitHub Pages で公開される。
    /// Pro も同じ URL を見る (出し分けは各項目の "apps")。
    private static let messagesURL = URL(string: "https://cometheart314.github.io/Jedit-open/messages.json")!

    /// このアプリを表す識別子。messages.json の "apps" と突き合わせる。
    private static var appID: String {
        #if JEDIT_PRO
        return "pro"
        #else
        return "jedit"
        #endif
    }

    // MARK: - JSON Model

    private struct MessagePayload: Decodable {
        let messages: [Message]
    }

    private struct Message: Decodable {
        let id: String
        let date: String?
        /// 対象アプリ ("jedit" / "pro")。省略・空・"all" を含む場合は両方が対象。
        let apps: [String]?
        let minVersion: String?
        let maxVersion: String?
        let title: String
        let title_en: String?
        let body: String
        let body_en: String?
        let url: String?
        let url_en: String?
        let priority: String?

        /// ユーザーの言語設定に応じたタイトルを返す。
        var localizedTitle: String {
            if !isJapanese, let en = title_en, !en.isEmpty { return en }
            return title
        }

        /// ユーザーの言語設定に応じた本文を返す。
        var localizedBody: String {
            if !isJapanese, let en = body_en, !en.isEmpty { return en }
            return body
        }

        /// ユーザーの言語設定に応じた URL を返す。
        var localizedURL: String {
            if !isJapanese, let en = url_en, !en.isEmpty { return en }
            return url ?? ""
        }

        private var isJapanese: Bool {
            Locale.preferredLanguages.first?.hasPrefix("ja") ?? false
        }
    }

    // MARK: - Public API

    /// メッセージをチェックして未読があれば表示する。
    /// バックグラウンドで JSON を取得し、メインスレッドでアラートを表示する。
    static func checkMessages() {
        // GitHub Pages はキャッシュ可能な応答を返すので、公開直後のお知らせを
        // 取りこぼさないようローカルキャッシュは使わない。
        var request = URLRequest(url: messagesURL,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        request.httpMethod = "GET"

        URLSession.shared.dataTask(with: request) { data, response, error in
            guard let data = data, error == nil else {
                NSLog("[AppMessageChecker] Failed to fetch messages: %@", error?.localizedDescription ?? "unknown error")
                return
            }

            // HTTP ステータスコードを確認
            if let httpResponse = response as? HTTPURLResponse,
               httpResponse.statusCode != 200 {
                NSLog("[AppMessageChecker] HTTP status %d", httpResponse.statusCode)
                return
            }

            do {
                let payload = try JSONDecoder().decode(MessagePayload.self, from: data)
                let unread = filterUnreadMessages(payload.messages)
                if !unread.isEmpty {
                    DispatchQueue.main.async {
                        whenAppIsActive {
                            showMessages(unread)
                        }
                    }
                }
            } catch {
                NSLog("[AppMessageChecker] JSON decode error: %@", error.localizedDescription)
            }
        }.resume()
    }

    // MARK: - Filtering

    /// 未読かつこのアプリ・このバージョンが対象のメッセージだけを返す。
    private static func filterUnreadMessages(_ messages: [Message]) -> [Message] {
        let readIDs = Set(UserDefaults.standard.stringArray(forKey: UserDefaults.Keys.readMessageIDs) ?? [])
        let appVersion = appVersionNumber()
        let thisApp = appID

        return messages.filter { message in
            // 既読チェック
            if readIDs.contains(message.id) { return false }

            // 対象アプリチェック（省略時は全アプリ対象）
            if let apps = message.apps, !apps.isEmpty {
                let normalized = apps.map { $0.lowercased() }
                if !normalized.contains(thisApp) && !normalized.contains("all") { return false }
            }

            // minVersion チェック（省略・空文字列は制限なし）
            if let minVersion = message.minVersion, !minVersion.isEmpty,
               let minVer = Double(minVersion),
               appVersion < minVer {
                return false
            }

            // maxVersion チェック（省略・空文字列は制限なし）
            if let maxVersion = message.maxVersion, !maxVersion.isEmpty,
               let maxVer = Double(maxVersion),
               appVersion > maxVer {
                return false
            }

            return true
        }
    }

    /// アプリのビルドバージョン番号（CURRENT_PROJECT_VERSION）を Double で返す。
    /// Jedit と Jedit Pro でビルド番号の桁が違うため、minVersion / maxVersion は
    /// "apps" と組み合わせて使うこと。
    private static func appVersionNumber() -> Double {
        guard let versionString = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let version = Double(versionString) else {
            return 0
        }
        return version
    }

    // MARK: - Display

    /// アプリが前面にあるときに実行する。
    /// ログイン時の自動起動ではアプリはバックグラウンドで立ち上がるため、
    /// そのまま表示すると気付かれないままモーダルが待ち続ける。
    /// 前面になるまで待ってから表示する。
    private static func whenAppIsActive(_ body: @escaping () -> Void) {
        if NSApp.isActive {
            body()
            return
        }
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            if let observer = observer {
                NotificationCenter.default.removeObserver(observer)
            }
            body()
        }
    }

    /// メッセージを順番に NSAlert で表示し、表示済みを既読として記録する。
    private static func showMessages(_ messages: [Message]) {
        guard let message = messages.first else { return }

        let alert = NSAlert()
        alert.messageText = message.localizedTitle
        alert.informativeText = message.localizedBody

        // priority に応じたアラートスタイル
        switch message.priority {
        case "critical":
            alert.alertStyle = .critical
        case "warning":
            alert.alertStyle = .warning
        default:
            alert.alertStyle = .informational
        }

        alert.addButton(withTitle: "OK")

        // URL がある場合は「詳細を見る」ボタンを追加
        let hasURL = !message.localizedURL.isEmpty && URL(string: message.localizedURL) != nil
        if hasURL {
            alert.addButton(withTitle: "More Info".localized)
        }

        let response = alert.runModal()

        // 「詳細を見る」がクリックされた場合
        if hasURL, response == .alertSecondButtonReturn,
           let url = URL(string: message.localizedURL) {
            NSWorkspace.shared.open(url)
        }

        // 既読として記録
        markAsRead(message.id)

        // 残りのメッセージを表示
        if messages.count > 1 {
            let remaining = Array(messages.dropFirst())
            // 次のメッセージは少し遅延して表示
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                showMessages(remaining)
            }
        }
    }

    /// メッセージ ID を既読リストに追加する。
    private static func markAsRead(_ messageID: String) {
        var readIDs = UserDefaults.standard.stringArray(forKey: UserDefaults.Keys.readMessageIDs) ?? []
        if !readIDs.contains(messageID) {
            readIDs.append(messageID)
            UserDefaults.standard.set(readIDs, forKey: UserDefaults.Keys.readMessageIDs)
        }
    }
}
