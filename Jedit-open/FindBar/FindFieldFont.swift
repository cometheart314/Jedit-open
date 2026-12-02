//
//  FindFieldFont.swift
//  Jedit-open
//
//  検索欄・置換欄に使うフォントの設定。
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

/// 検索欄・置換欄のフォント設定 (設定 > 一般 > 詳細)。
///
/// 未設定のあいだは従来どおりの見た目 (検索欄はシステムフォント 14pt、
/// 置換欄は 12pt) を保つ。ユーザーがフォントを選ぶと、検索欄と置換欄の
/// 両方がそのフォント・サイズになる。
///
/// 設定の変更は専用の通知ではなく `UserDefaults.didChangeNotification` で拾う。
/// 設定の読み込み (Import All Settings) のように UserDefaults を直接書き換える
/// 経路でも取りこぼさないため。受け取る側は `signature` を見比べて、
/// 無関係な変更では何もしないこと。
enum FindFieldFont {

    /// 選べる文字サイズの範囲。検索バーは 1 行ぶんの高さしか持たないので、
    /// 極端なサイズは受け付けない。
    static let sizeRange: ClosedRange<CGFloat> = 9...36

    private static let defaultSearchSize: CGFloat = 14
    private static let defaultReplaceSize: CGFloat = 12

    /// ユーザーがフォントを指定しているか。
    static var isCustomized: Bool {
        customFont != nil
    }

    /// ユーザーが指定したフォント。未設定、またはそのフォントが
    /// もう入っていない (削除された・別の Mac の設定を読み込んだ) ときは nil。
    static var customFont: NSFont? {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: UserDefaults.Keys.findFieldFontName),
              !name.isEmpty else { return nil }
        let stored = CGFloat(defaults.double(forKey: UserDefaults.Keys.findFieldFontSize))
        let size = stored > 0 ? clampedSize(stored) : defaultSearchSize
        return NSFont(name: name, size: size)
    }

    /// 検索欄に使うフォント。
    static var searchFont: NSFont {
        customFont ?? NSFont.systemFont(ofSize: defaultSearchSize)
    }

    /// 置換欄に使うフォント。
    static var replaceFont: NSFont {
        customFont ?? NSFont.systemFont(ofSize: defaultReplaceSize)
    }

    /// 現在の設定を表す文字列。設定が変わったかどうかの比較に使う。
    static var signature: String {
        guard let font = customFont else { return "" }
        return "\(font.fontName)/\(font.pointSize)"
    }

    /// 設定画面に出す表示名 (例: "ヒラギノ角ゴシック W3 - 16 pt")。
    static var displayDescription: String {
        guard let font = customFont else {
            return "Default (System Font)".localized
        }
        let name = font.displayName ?? font.fontName
        let size = font.pointSize
        let sizeString = size == size.rounded()
            ? String(format: "%.0f", size)
            : String(format: "%.1f", size)
        return "\(name) - \(sizeString) pt"
    }

    /// フォントを保存する。
    static func setCustomFont(_ font: NSFont) {
        let defaults = UserDefaults.standard
        defaults.set(font.fontName, forKey: UserDefaults.Keys.findFieldFontName)
        defaults.set(Double(clampedSize(font.pointSize)), forKey: UserDefaults.Keys.findFieldFontSize)
    }

    /// 標準のフォントに戻す。
    static func reset() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: UserDefaults.Keys.findFieldFontName)
        defaults.removeObject(forKey: UserDefaults.Keys.findFieldFontSize)
    }

    private static func clampedSize(_ size: CGFloat) -> CGFloat {
        min(max(size, sizeRange.lowerBound), sizeRange.upperBound)
    }
}
