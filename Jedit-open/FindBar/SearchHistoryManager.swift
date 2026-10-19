//
//  SearchHistoryManager.swift
//  Jedit-open
//
//  検索履歴とよく使うパターンの永続化管理。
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

// MARK: - Recent Search Entry (find/replace pair)

struct RecentSearchEntry: Codable, Equatable {
    var searchText: String
    var replaceText: String
    // 検索オプション。記録した側が持つものだけ入れる（nil = 未記録）。
    // 検索バーとマルチ検索（Pro）で同じ履歴を共有するため、両者のオプションを持つ。
    var caseSensitive: Bool? = nil
    var useRegex: Bool? = nil
    var wholeWord: Bool? = nil
    var diacriticInsensitive: Bool? = nil
    var characterWidthInsensitive: Bool? = nil
}

// MARK: - Saved Pattern

struct SavedPattern: Codable, Equatable {
    var name: String
    var searchText: String
    var replaceText: String
    var caseSensitive: Bool
    var useRegex: Bool
    var wholeWord: Bool
}

// MARK: - Search History Manager

class SearchHistoryManager {

    static let shared = SearchHistoryManager()
    static let maxHistoryItems = 20

    // MARK: - Notifications

    static let historyDidChangeNotification = Notification.Name("SearchHistoryDidChange")
    static let savedPatternsDidChangeNotification = Notification.Name("SavedPatternsDidChange")

    private init() {}

    // MARK: - Search History

    var recentSearches: [String] {
        get { UserDefaults.standard.stringArray(forKey: UserDefaults.Keys.findSearchHistory) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: UserDefaults.Keys.findSearchHistory) }
    }

    func addSearchTerm(_ term: String) {
        guard !term.isEmpty else { return }
        var history = recentSearches
        // 重複を削除して先頭に追加
        history.removeAll { $0 == term }
        history.insert(term, at: 0)
        // 最大数を超えたら切り捨て
        if history.count > Self.maxHistoryItems {
            history = Array(history.prefix(Self.maxHistoryItems))
        }
        recentSearches = history
        NotificationCenter.default.post(name: Self.historyDidChangeNotification, object: self)
    }

    func clearSearchHistory() {
        recentSearches = []
        NotificationCenter.default.post(name: Self.historyDidChangeNotification, object: self)
    }

    // MARK: - Replace History

    var recentReplacements: [String] {
        get { UserDefaults.standard.stringArray(forKey: UserDefaults.Keys.findReplaceHistory) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: UserDefaults.Keys.findReplaceHistory) }
    }

    func addReplaceTerm(_ term: String) {
        guard !term.isEmpty else { return }
        var history = recentReplacements
        history.removeAll { $0 == term }
        history.insert(term, at: 0)
        if history.count > Self.maxHistoryItems {
            history = Array(history.prefix(Self.maxHistoryItems))
        }
        recentReplacements = history
    }

    func clearReplaceHistory() {
        recentReplacements = []
    }

    // MARK: - Recent Search Entries (find/replace pairs)

    var recentSearchEntries: [RecentSearchEntry] {
        get {
            guard let data = UserDefaults.standard.data(forKey: UserDefaults.Keys.findRecentSearchEntries) else {
                return []
            }
            return (try? JSONDecoder().decode([RecentSearchEntry].self, from: data)) ?? []
        }
        set {
            let data = try? JSONEncoder().encode(newValue)
            UserDefaults.standard.set(data, forKey: UserDefaults.Keys.findRecentSearchEntries)
            NotificationCenter.default.post(name: Self.historyDidChangeNotification, object: self)
        }
    }

    func addSearchEntry(searchText: String, replaceText: String) {
        addSearchEntry(RecentSearchEntry(searchText: searchText, replaceText: replaceText))
    }

    func addSearchEntry(_ entry: RecentSearchEntry) {
        guard !entry.searchText.isEmpty else { return }
        var entries = recentSearchEntries
        // 同じ検索文字列のエントリを削除して先頭に追加
        entries.removeAll { $0.searchText == entry.searchText }
        entries.insert(entry, at: 0)
        if entries.count > Self.maxHistoryItems {
            entries = Array(entries.prefix(Self.maxHistoryItems))
        }
        recentSearchEntries = entries
    }

    func removeSearchEntry(searchText: String) {
        var entries = recentSearchEntries
        entries.removeAll { $0.searchText == searchText }
        recentSearchEntries = entries
    }

    func clearSearchEntries() {
        recentSearchEntries = []
    }

    // MARK: - Recent Replace Entries (find/replace pairs)

    /// 置換を実行した検索・置換ペアの履歴。recentSearchEntries と違い、
    /// 同じ検索文字列でも置換文字列が違えば別項目として残す。
    var recentReplaceEntries: [RecentSearchEntry] {
        get {
            guard let data = UserDefaults.standard.data(forKey: UserDefaults.Keys.findRecentReplaceEntries) else {
                return []
            }
            return (try? JSONDecoder().decode([RecentSearchEntry].self, from: data)) ?? []
        }
        set {
            let data = try? JSONEncoder().encode(newValue)
            UserDefaults.standard.set(data, forKey: UserDefaults.Keys.findRecentReplaceEntries)
            NotificationCenter.default.post(name: Self.historyDidChangeNotification, object: self)
        }
    }

    func addReplaceEntry(_ entry: RecentSearchEntry) {
        if entry.searchText.isEmpty && entry.replaceText.isEmpty { return }
        var entries = recentReplaceEntries
        // 検索・置換文字列が同じ既存項目を先頭に再配置
        entries.removeAll {
            $0.searchText == entry.searchText && $0.replaceText == entry.replaceText
        }
        entries.insert(entry, at: 0)
        if entries.count > Self.maxHistoryItems {
            entries = Array(entries.prefix(Self.maxHistoryItems))
        }
        recentReplaceEntries = entries
    }

    func clearReplaceEntries() {
        recentReplaceEntries = []
    }

    // MARK: - Saved Patterns

    var savedPatterns: [SavedPattern] {
        get {
            guard let data = UserDefaults.standard.data(forKey: UserDefaults.Keys.findSavedPatterns) else {
                return []
            }
            return (try? JSONDecoder().decode([SavedPattern].self, from: data)) ?? []
        }
        set {
            let data = try? JSONEncoder().encode(newValue)
            UserDefaults.standard.set(data, forKey: UserDefaults.Keys.findSavedPatterns)
            NotificationCenter.default.post(name: Self.savedPatternsDidChangeNotification, object: self)
        }
    }

    func savePattern(_ pattern: SavedPattern) {
        var patterns = savedPatterns
        // 同名のパターンがあれば上書き
        if let index = patterns.firstIndex(where: { $0.name == pattern.name }) {
            patterns[index] = pattern
        } else {
            patterns.append(pattern)
        }
        savedPatterns = patterns
    }

    func deletePattern(at index: Int) {
        var patterns = savedPatterns
        guard index >= 0, index < patterns.count else { return }
        patterns.remove(at: index)
        savedPatterns = patterns
    }

    func deletePattern(named name: String) {
        var patterns = savedPatterns
        patterns.removeAll { $0.name == name }
        savedPatterns = patterns
    }
}
