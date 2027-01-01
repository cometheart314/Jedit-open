//
//  StyleManager.swift
//  Jedit-open
//
//  Created by Claude on 2026/02/26.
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

import Foundation

// MARK: - Notification Names

extension Notification.Name {
    /// スタイルが追加・削除・変更された時に送信される通知
    static let textStylesDidChange = Notification.Name("textStylesDidChange")
}

// MARK: - StyleManager

class StyleManager {
    static let shared = StyleManager()

    private(set) var styles: [TextStyle] = []

    private init() {
        loadStyles()
    }

    // MARK: - File Path

    /// ~/Library/Application Support/Jedit-open/Styles.json
    private var stylesFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = appSupport.appendingPathComponent("Jedit-open")

        // ディレクトリが存在しなければ作成
        if !FileManager.default.fileExists(atPath: appDir.path) {
            try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        }

        return appDir.appendingPathComponent("Styles.json")
    }

    // MARK: - Load / Save

    func loadStyles() {
        let url = stylesFileURL

        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let collection = Self.decodeStyleCollection(from: data) {
            styles = Self.mergingBuiltInStyles(into: collection.styles)
        } else {
            // 初回起動時はビルトインスタイルのみ
            styles = TextStyle.builtInStyles
        }
    }

    /// ビルトインスタイルを必ず先頭に置き (保存された値があればそれ)、ユーザー追加スタイルを続ける。
    private static func mergingBuiltInStyles(into saved: [TextStyle]) -> [TextStyle] {
        let builtIns = TextStyle.builtInStyles.map { builtIn in
            saved.first(where: { $0.id == builtIn.id }) ?? builtIn
        }
        return builtIns + saved.filter { !$0.isBuiltIn }
    }

    /// 保存済みスタイルコレクションをデコードする。
    /// styles 配列を一括デコードすると 1 件でも壊れていると全スタイルが失われるため、
    /// 失敗時は要素ごとにデコードして壊れた要素だけスキップする。
    private static func decodeStyleCollection(from data: Data) -> StyleCollection? {
        if let collection = try? JSONDecoder().decode(StyleCollection.self, from: data) {
            return collection
        }
        // styles を要素ごとにデコードする寛容版にフォールバック
        struct TolerantCollection: Decodable {
            var styles: [FailableDecodable<TextStyle>]
        }
        guard let tolerant = try? JSONDecoder().decode(TolerantCollection.self, from: data) else {
            return nil
        }
        return StyleCollection(styles: tolerant.styles.compactMap { $0.value })
    }

    func saveStyles() {
        guard let data = try? Self.encode(styles) else { return }
        try? data.write(to: stylesFileURL, options: .atomic)
    }

    private static func encode(_ styles: [TextStyle]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(StyleCollection(styles: styles))
    }

    // MARK: - Settings File (すべての設定を書き出す / 読み込む)

    /// 設定ファイルの中のスタイルのキー。スタイルは UserDefaults ではなく Styles.json にあるので、
    /// ほかの設定とは別に入れる。値は Styles.json と同じ JSON (Data)。Jedit iOS の Styles.json も同じ形。
    static let settingsFileKey = "textStyles"

    /// 設定ファイルに入れる値。
    var settingsFileValue: Data? { try? Self.encode(styles) }

    /// 設定ファイルの値からスタイルを読む。壊れたスタイルは除く。
    /// 1 つも読めなければ nil (今のスタイルを残す)。
    static func styles(fromSettingsFileValue value: Any?) -> [TextStyle]? {
        guard let data = value as? Data,
              let collection = decodeStyleCollection(from: data),
              !collection.styles.isEmpty else { return nil }
        return collection.styles
    }

    /// すべてのスタイルを、設定ファイルから読んだものに置き換える。書き込めなければ元のまま。
    func replaceStyles(with newStyles: [TextStyle]) throws {
        let merged = Self.mergingBuiltInStyles(into: newStyles)
        try Self.encode(merged).write(to: stylesFileURL, options: .atomic)
        styles = merged
        notifyStylesDidChange()
    }

    // MARK: - CRUD Operations

    func addStyle(name: String, basedOn style: TextStyle? = nil) -> TextStyle {
        var newStyle: TextStyle
        if let base = style {
            newStyle = base
            newStyle.id = UUID()
            newStyle.name = name
            newStyle.isBuiltIn = false
            newStyle.keyEquivalent = nil
        } else {
            newStyle = TextStyle(name: name)
        }
        styles.append(newStyle)
        saveStyles()
        notifyStylesDidChange()
        return newStyle
    }

    func updateStyle(_ style: TextStyle) {
        if let index = styles.firstIndex(where: { $0.id == style.id }) {
            styles[index] = style
            saveStyles()
            notifyStylesDidChange()
        }
    }

    func deleteStyle(at index: Int) {
        guard index >= 0 && index < styles.count else { return }
        let style = styles[index]

        // ビルトインスタイルは削除不可
        guard !style.isBuiltIn else { return }

        styles.remove(at: index)
        saveStyles()
        notifyStylesDidChange()
    }

    func deleteStyle(id: UUID) {
        if let index = styles.firstIndex(where: { $0.id == id }) {
            deleteStyle(at: index)
        }
    }

    func moveStyle(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex >= 0 && sourceIndex < styles.count,
              destinationIndex >= 0 && destinationIndex <= styles.count,
              sourceIndex != destinationIndex else { return }

        let style = styles.remove(at: sourceIndex)
        let adjustedDestination = destinationIndex > sourceIndex ? destinationIndex - 1 : destinationIndex
        styles.insert(style, at: adjustedDestination)
        saveStyles()
        notifyStylesDidChange()
    }

    func style(at index: Int) -> TextStyle? {
        guard index >= 0 && index < styles.count else { return nil }
        return styles[index]
    }

    func revertToDefault(at index: Int) {
        guard index >= 0 && index < styles.count else { return }
        let style = styles[index]

        // ビルトインスタイルのみリセット可能
        guard style.isBuiltIn else { return }

        if let builtIn = TextStyle.builtInStyles.first(where: { $0.id == style.id }) {
            styles[index] = builtIn
            saveStyles()
            notifyStylesDidChange()
        }
    }

    // MARK: - Notification

    private func notifyStylesDidChange() {
        NotificationCenter.default.post(name: .textStylesDidChange, object: self)
    }
}
