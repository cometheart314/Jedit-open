//
//  SettingsFileOrigin.swift
//  Jedit-open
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

/// 設定ファイル (すべての設定を書き出す / 読み込む) の「書き出し元」の情報。
///
/// どのアプリのどのバージョンで、どの OS で、いつ書き出したかを設定ファイルに記録し、
/// 読み込むときに確かめて利用者に知らせる。
///
/// このファイルは Jedit-open・Jedit Pro・Jedit iOS で同じものを使う (Foundation だけに依存する)。
/// 変更したら 3 つとも同じにすること。Jedit iOS では `JeditIOS/Core/SettingsFileOrigin.swift`。
struct SettingsFileOrigin {

    // MARK: - 設定ファイルのキー

    /// 設定ファイルの形式の版数。Jedit が書き出したことの目印も兼ねる。
    static let formatKey = "JeditSettingsFileFormat"
    /// 書き出したアプリのバンドル ID。
    static let appKey = "JeditSettingsFileApp"
    /// 書き出したアプリの名前 (例: "Jedit Pro")。
    static let appNameKey = "JeditSettingsFileAppName"
    /// 書き出したアプリのバージョン (CFBundleShortVersionString)。
    static let appVersionKey = "JeditSettingsFileAppVersion"
    /// 書き出したアプリのビルド番号 (CFBundleVersion)。
    static let appBuildKey = "JeditSettingsFileAppBuild"
    /// 書き出した OS (例: "macOS 26.2")。
    static let platformKey = "JeditSettingsFilePlatform"
    /// 書き出した日時。
    static let dateKey = "JeditSettingsFileDate"

    /// 設定値ではない、書き出し元の情報のキー。読み込むときに「知らない項目」として扱わない。
    static let infoKeys: Set<String> = [formatKey, appKey, appNameKey, appVersionKey, appBuildKey, platformKey, dateKey]

    /// 今の形式の版数。1: 目印とバンドル ID だけ。2: アプリ名、バージョン、ビルド、OS、日時を足した。
    static let currentFormatVersion = 2

    // MARK: - 情報

    var formatVersion: Int?
    var bundleIdentifier: String?
    var appName: String?
    var appVersion: String?
    var appBuild: String?
    var platform: String?
    var date: Date?

    /// 設定ファイルの中身から読む。
    init(dictionary: [String: Any]) {
        formatVersion = (dictionary[Self.formatKey] as? NSNumber)?.intValue
        bundleIdentifier = Self.nonEmpty(dictionary[Self.appKey])
        appName = Self.nonEmpty(dictionary[Self.appNameKey])
        appVersion = Self.nonEmpty(dictionary[Self.appVersionKey])
        appBuild = Self.nonEmpty(dictionary[Self.appBuildKey])
        platform = Self.nonEmpty(dictionary[Self.platformKey])
        date = dictionary[Self.dateKey] as? Date
    }

    /// このアプリの情報。
    init(bundle: Bundle = .main, date: Date = Date()) {
        formatVersion = Self.currentFormatVersion
        bundleIdentifier = bundle.bundleIdentifier
        appName = Self.appName(of: bundle)
        appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        appBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        platform = Self.currentPlatform
        self.date = date
    }

    /// 書き出すときに設定ファイルへ入れる項目。
    var dictionary: [String: Any] {
        var result: [String: Any] = [:]
        result[Self.formatKey] = formatVersion ?? Self.currentFormatVersion
        result[Self.appKey] = bundleIdentifier ?? ""
        if let appName { result[Self.appNameKey] = appName }
        if let appVersion { result[Self.appVersionKey] = appVersion }
        if let appBuild { result[Self.appBuildKey] = appBuild }
        if let platform { result[Self.platformKey] = platform }
        if let date { result[Self.dateKey] = date }
        return result
    }

    // MARK: - 読み込むときの確認

    /// 読み込む前に利用者へ知らせること。
    enum Concern: Equatable {
        /// バージョンと日時の記録がない (古い Jedit で書き出したファイル)。
        case noOriginInfo
        /// 別のアプリで書き出した。
        case differentApp
        /// このアプリより新しいバージョンで書き出した。
        case newerVersion
        /// このアプリが知らない新しい形式。
        case newerFormat
    }

    /// `current` (このアプリ) と比べて、知らせることを返す。
    func concerns(comparedTo current: SettingsFileOrigin) -> [Concern] {
        var result: [Concern] = []
        if let formatVersion, formatVersion > Self.currentFormatVersion {
            result.append(.newerFormat)
        }
        // 形式 1 のファイルはバンドル ID だけを持つ。別のアプリかどうかはそれで分かる。
        if appVersion == nil {
            result.append(.noOriginInfo)
        }
        guard let bundleIdentifier else { return result }
        if Self.appFamily(bundleIdentifier) != Self.appFamily(current.bundleIdentifier ?? "") {
            result.append(.differentApp)
        } else if isNewer(than: current) {
            result.append(.newerVersion)
        }
        return result
    }

    /// 読み込みの確認に出す説明。書き出し元と、知らせることを段落ごとに返す。
    /// 呼ぶ側は、最後に上書きの確認 (アプリごとに文言が違う) を足して出す。
    func confirmationParagraphs(comparedTo current: SettingsFileOrigin) -> [String] {
        var paragraphs: [String] = []
        if appVersion != nil {
            paragraphs.append(originDescription)
        }
        for concern in concerns(comparedTo: current) {
            switch concern {
            case .noOriginInfo:
                paragraphs.append(NSLocalizedString(
                    "This settings file does not record the app version or the export date. It may have been exported by an older version of Jedit.",
                    comment: "設定ファイルの読み込み: 書き出し元の記録がない"))
            case .differentApp:
                paragraphs.append(String(format: NSLocalizedString(
                    "This settings file was exported by a different app (%@). Settings that %@ does not use are kept as they are.",
                    comment: "設定ファイルの読み込み: 別のアプリで書き出した。1つめは書き出したアプリ、2つめはこのアプリの名前"),
                    appName ?? bundleIdentifier ?? "?", current.appName ?? "Jedit"))
            case .newerVersion:
                paragraphs.append(String(format: NSLocalizedString(
                    "This settings file was exported by a newer version than this app (%@). Some settings may not be imported correctly.",
                    comment: "設定ファイルの読み込み: 新しいバージョンで書き出した。%@ はこのアプリのバージョン"),
                    current.versionDescription))
            case .newerFormat:
                paragraphs.append(NSLocalizedString(
                    "This settings file uses a newer format than this app supports. Some settings may not be imported correctly.",
                    comment: "設定ファイルの読み込み: 新しい形式"))
            }
        }
        return paragraphs
    }

    /// 「Jedit Pro 1.16 (45)、macOS 26.2、2026/12/12 15:04 に書き出し」の形の説明。
    var originDescription: String {
        let dateText = date.map { DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short) } ?? "?"
        return String(format: NSLocalizedString(
            "Exported by %@ %@ on %@ at %@.",
            comment: "設定ファイルの書き出し元。アプリ名、バージョン、OS、日時の順"),
            appName ?? bundleIdentifier ?? "?", versionDescription, platform ?? "?", dateText)
    }

    /// 「1.16 (45)」の形。ビルド番号がバージョンと同じか、ないときは省く。
    var versionDescription: String {
        let version = appVersion ?? "?"
        guard let appBuild, !appBuild.isEmpty, appBuild != version else { return version }
        return "\(version) (\(appBuild))"
    }

    // MARK: - Private

    /// バージョンを数として比べ、同じならビルド番号で比べる。
    /// Mac 版と iOS 版はバージョンの付け方が別なので、違う OS で書き出したものとは比べない。
    private func isNewer(than current: SettingsFileOrigin) -> Bool {
        guard Self.platformName(platform) == Self.platformName(current.platform) else { return false }
        guard let mine = appVersion, let theirs = current.appVersion else { return false }
        switch mine.compare(theirs, options: .numeric) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame:
            guard let myBuild = appBuild, let theirBuild = current.appBuild else { return false }
            return myBuild.compare(theirBuild, options: .numeric) == .orderedDescending
        }
    }

    /// 同じアプリかどうかを見るための ID。開発版の ".dev" は除く (Jedit iOS の Debug ビルド)。
    private static func appFamily(_ bundleIdentifier: String) -> String {
        bundleIdentifier.hasSuffix(".dev") ? String(bundleIdentifier.dropLast(4)) : bundleIdentifier
    }

    /// 「macOS 26.2」の「macOS」。
    private static func platformName(_ platform: String?) -> Substring? {
        platform?.split(separator: " ").first
    }

    private static func appName(of bundle: Bundle) -> String? {
        (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
    }

    private static var currentPlatform: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS"
        #elseif os(iOS)
        let name = "iOS"
        #else
        let name = "?"
        #endif
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "\(name) \(version.majorVersion).\(version.minorVersion)\(patch)"
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }
}
