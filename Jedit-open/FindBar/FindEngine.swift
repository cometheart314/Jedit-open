//
//  FindEngine.swift
//  Jedit-open
//
//  検索/置換エンジン。NSRegularExpression ベースで正規表現・通常検索を統一的に処理する。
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

// MARK: - Find Options

struct FindOptions {
    var caseSensitive: Bool = false
    var useRegex: Bool = false
    var wholeWord: Bool = false
    var wrapAround: Bool = true
}

// MARK: - Find Result

struct FindResult {
    var ranges: [NSRange]
    var currentIndex: Int

    var isEmpty: Bool { ranges.isEmpty }
    var count: Int { ranges.count }

    var currentRange: NSRange? {
        guard currentIndex >= 0, currentIndex < ranges.count else { return nil }
        return ranges[currentIndex]
    }

    static let empty = FindResult(ranges: [], currentIndex: -1)
}

// MARK: - Find Engine

class FindEngine {

    var searchText: String = ""
    var replaceText: String = ""
    var options: FindOptions = FindOptions()

    // MARK: - Find All Matches

    /// 全マッチ範囲を返す
    /// NSString を直接受け取る。呼び出し側で 1 度だけブリッジすることで、
    /// 大きな書類でのインクリメンタル検索時に String ↔ NSString の
    /// 往復が毎回発生するのを避ける。
    func findAllMatches(in text: NSString) -> [NSRange] {
        guard !searchText.isEmpty else { return [] }

        if options.useRegex || options.wholeWord {
            return findAllWithRegex(in: text)
        } else {
            return findAllWithString(in: text)
        }
    }

    // MARK: - Find Next / Previous

    /// from の位置から前方検索。wrapAround 対応。
    func findNext(in text: String, from location: Int) -> NSRange? {
        guard !searchText.isEmpty else { return nil }

        let nsText = text as NSString
        let textLength = nsText.length

        // location 以降で検索
        if let range = findFirst(in: nsText, searchRange: NSRange(location: location, length: textLength - location)) {
            // 長さ0のマッチが同じ位置で見つかった場合、1つ進めて再検索
            if range.length == 0 && range.location == location && location < textLength {
                if let nextRange = findFirst(in: nsText, searchRange: NSRange(location: location + 1, length: textLength - location - 1)) {
                    return nextRange
                }
                // ラップアラウンド
                if options.wrapAround {
                    return findFirst(in: nsText, searchRange: NSRange(location: 0, length: textLength))
                }
                return nil
            }
            return range
        }

        // ラップアラウンド: 先頭から location まで検索
        if options.wrapAround, location > 0 {
            return findFirst(in: nsText, searchRange: NSRange(location: 0, length: min(location + (searchText as NSString).length, textLength)))
        }

        return nil
    }

    /// from の位置から後方検索。wrapAround 対応。
    func findPrevious(in text: String, from location: Int) -> NSRange? {
        guard !searchText.isEmpty else { return nil }

        let nsText = text as NSString
        let textLength = nsText.length

        // location より前で最後のマッチを探す
        if location > 0 {
            if let range = findLast(in: nsText, searchRange: NSRange(location: 0, length: location)) {
                return range
            }
        }

        // ラップアラウンド: location 以降の最後のマッチ
        if options.wrapAround, location < textLength {
            return findLast(in: nsText, searchRange: NSRange(location: location, length: textLength - location))
        }

        return nil
    }

    // MARK: - Replace

    /// 指定範囲のマッチを置換し、置換後の範囲を返す。
    /// textView 経由で Undo 対応。
    func replaceMatch(in textView: NSTextView, at range: NSRange) -> NSRange? {
        let textStorage = textView.textStorage!
        let replacement = computeReplacement(for: range, in: textStorage.string)

        // 置換前のカーソル位置を保存
        let savedSelection = textView.selectedRange()

        // カーソル復元を先に登録（Undo 時は LIFO なので最後に実行される）
        textView.undoManager?.registerUndo(withTarget: textView) { tv in
            tv.setSelectedRange(savedSelection)
            tv.scrollRangeToVisible(savedSelection)
        }

        textView.insertText(replacement, replacementRange: range)

        return NSRange(location: range.location, length: (replacement as NSString).length)
    }

    /// 全マッチを置換し、置換数を返す。textView 経由で Undo 対応。
    func replaceAll(in textView: NSTextView) -> Int {
        let matches = findAllMatches(in: textView.string as NSString)
        return replaceRanges(matches, in: textView).count
    }

    /// 選択範囲内に完全に収まるマッチだけを置換し、置換数を返す。
    /// 置換で範囲が伸縮しても「選択域」が保たれるよう、置換後に選択し直す。
    /// マッチ判定自体は書類全体に対して行うため、`^` `$` などのアンカーの
    /// 意味は「すべて」と同じになる（選択範囲の端を行頭/行末とは見なさない）。
    func replaceAll(in textView: NSTextView, within selection: NSRange) -> Int {
        let nsText = textView.string as NSString
        guard selection.length > 0,
              selection.location >= 0,
              NSMaxRange(selection) <= nsText.length else { return 0 }

        let matches = findAllMatches(in: nsText).filter {
            $0.location >= selection.location && NSMaxRange($0) <= NSMaxRange(selection)
        }

        let result = replaceRanges(matches, in: textView)
        guard result.count > 0 else { return 0 }

        let newSelection = NSRange(location: selection.location,
                                   length: max(0, selection.length + result.delta))
        if NSMaxRange(newSelection) <= (textView.string as NSString).length {
            textView.setSelectedRange(newSelection)
        }

        return result.count
    }

    /// 指定されたマッチ群をまとめて置換する。
    /// `delta` は置換による文字数の増減（置換後 − 置換前）。
    private func replaceRanges(_ matches: [NSRange], in textView: NSTextView) -> (count: Int, delta: Int) {
        guard !matches.isEmpty else { return (0, 0) }

        // 置換前のカーソル位置を保存
        let savedSelection = textView.selectedRange()

        // 全置換を一つの Undo グループにまとめる
        textView.undoManager?.beginUndoGrouping()

        // カーソル復元を最初に登録（Undo 時は LIFO なので最後に実行される）
        textView.undoManager?.registerUndo(withTarget: textView) { tv in
            tv.setSelectedRange(savedSelection)
            tv.scrollRangeToVisible(savedSelection)
        }

        // 置換文字列は置換前の本文から先にすべて求めておき、
        // 置換は 1 回の編集にまとめる (一致ごとに編集すると一致数だけ処理が走る)
        let text = textView.string
        let replacements = matches.map { computeReplacement(for: $0, in: text) }
        let replaced = textView.jeditReplaceAll(ranges: matches, with: replacements)

        textView.undoManager?.endUndoGrouping()

        guard replaced else { return (0, 0) }
        let delta = zip(matches, replacements).reduce(0) {
            $0 + ($1.1 as NSString).length - $1.0.length
        }
        return (matches.count, delta)
    }

    // MARK: - Regex Validation

    /// 現在の searchText が有効な正規表現かチェック
    func validateRegex() -> Bool {
        guard options.useRegex else { return true }
        let pattern = options.wholeWord ? "\\b\(searchText)\\b" : searchText
        do {
            _ = try NSRegularExpression(pattern: pattern, options: regexOptions())
            return true
        } catch {
            return false
        }
    }

    /// 正規表現エラーメッセージを返す（エラーがなければ nil）
    func regexError() -> String? {
        guard options.useRegex else { return nil }
        let pattern = options.wholeWord ? "\\b\(searchText)\\b" : searchText
        do {
            _ = try NSRegularExpression(pattern: pattern, options: regexOptions())
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Literal → Regex Conversion

    /// 文字列そのものに一致する正規表現を返す。メタ文字をエスケープし、
    /// 改行 (CRLF・CR は LF 1 つとして扱う) は `\n` と書く。
    nonisolated static func regexPattern(matchingLiteral text: String) -> String {
        return linesNormalizingNewlines(of: text)
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "\\n")
    }

    /// 正規表現モードの置換文字列として、文字列そのものを挿入するものを返す。
    /// 置換側で特別な意味を持つのは `\` と `$` だけなので、その 2 つをエスケープする。
    nonisolated static func regexReplacement(insertingLiteral text: String) -> String {
        return linesNormalizingNewlines(of: text)
            .map {
                $0.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "$", with: "\\$")
            }
            .joined(separator: "\\n")
    }

    nonisolated private static func linesNormalizingNewlines(of text: String) -> [String] {
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    // MARK: - Private: String Search

    private func findAllWithString(in text: NSString) -> [NSRange] {
        var results: [NSRange] = []
        var searchRange = NSRange(location: 0, length: text.length)

        let compareOptions = stringCompareOptions()

        while searchRange.location < text.length {
            let foundRange = text.range(of: searchText, options: compareOptions, range: searchRange)
            if foundRange.location == NSNotFound { break }

            results.append(foundRange)
            let nextStart = foundRange.location + max(foundRange.length, 1)
            if nextStart >= text.length { break }
            searchRange = NSRange(location: nextStart, length: text.length - nextStart)
        }

        return results
    }

    private func findFirst(in text: NSString, searchRange: NSRange) -> NSRange? {
        guard searchRange.location + searchRange.length <= text.length,
              searchRange.length >= 0 else { return nil }

        if options.useRegex || options.wholeWord {
            guard let regex = buildRegex() else { return nil }
            let match = regex.firstMatch(in: text as String, range: searchRange)
            return match?.range
        } else {
            let foundRange = text.range(of: searchText, options: stringCompareOptions(), range: searchRange)
            return foundRange.location == NSNotFound ? nil : foundRange
        }
    }

    private func findLast(in text: NSString, searchRange: NSRange) -> NSRange? {
        guard searchRange.location + searchRange.length <= text.length,
              searchRange.length >= 0 else { return nil }

        if options.useRegex || options.wholeWord {
            guard let regex = buildRegex() else { return nil }
            var lastMatch: NSRange?
            regex.enumerateMatches(in: text as String, range: searchRange) { result, _, _ in
                if let range = result?.range {
                    lastMatch = range
                }
            }
            return lastMatch
        } else {
            // .backwards オプションで末尾から検索
            let foundRange = text.range(of: searchText, options: stringCompareOptions().union(.backwards), range: searchRange)
            return foundRange.location == NSNotFound ? nil : foundRange
        }
    }

    // MARK: - Private: Regex Search

    private func findAllWithRegex(in text: NSString) -> [NSRange] {
        guard let regex = buildRegex() else { return [] }

        var results: [NSRange] = []
        let fullRange = NSRange(location: 0, length: text.length)

        regex.enumerateMatches(in: text as String, range: fullRange) { result, _, _ in
            if let range = result?.range {
                results.append(range)
            }
        }

        return results
    }

    // MARK: - Private: Replacement

    private func computeReplacement(for range: NSRange, in text: String) -> String {
        if options.useRegex {
            return computeRegexReplacement(for: range, in: text)
        } else {
            return replaceText
        }
    }

    private func computeRegexReplacement(for range: NSRange, in text: String) -> String {
        guard let regex = buildRegex() else { return replaceText }

        let nsText = text as NSString
        let matched = nsText.substring(with: range)
        let matchedRange = NSRange(location: 0, length: (matched as NSString).length)

        guard let match = regex.firstMatch(in: matched, range: matchedRange) else {
            return replaceText
        }

        // \t, \n, \r を一時プレースホルダーに置換してから replacementString に渡す。
        // replacementString は \n を後方参照として解釈するため、
        // 先にエスケープシーケンスを保護する必要がある。
        let protected = protectEscapeSequences(replaceText)
        let template = regex.replacementString(for: match, in: matched, offset: 0, template: protected)
        return restoreEscapeSequences(template)
    }

    // Unicode Private Use Area の文字をプレースホルダーとして使用
    private static let placeholderTab = "\u{F700}"
    private static let placeholderLF  = "\u{F701}"
    private static let placeholderCR  = "\u{F702}"
    private static let placeholderBackslash = "\u{F703}"

    /// \t, \n, \r, \\ をプレースホルダーに置換（replacementString に渡す前）。
    /// また \0..\9 はバックリファレンスとして $0..$9 に変換する
    /// （NSRegularExpression は $N しか認識しないため）。
    private func protectEscapeSequences(_ string: String) -> String {
        var result = ""
        var iterator = string.makeIterator()
        while let char = iterator.next() {
            if char == "\\" {
                if let next = iterator.next() {
                    switch next {
                    case "t": result.append(Self.placeholderTab)
                    case "n": result.append(Self.placeholderLF)
                    case "r": result.append(Self.placeholderCR)
                    case "\\": result.append(Self.placeholderBackslash)
                    case "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
                        // \N (数字) → $N（バックリファレンスとして扱う）
                        result.append("$")
                        result.append(next)
                    default:
                        result.append("\\")
                        result.append(next)
                    }
                } else {
                    result.append("\\")
                }
            } else {
                result.append(char)
            }
        }
        return result
    }

    /// プレースホルダーを実際の文字に復元（replacementString の処理後）
    private func restoreEscapeSequences(_ string: String) -> String {
        return string
            .replacingOccurrences(of: Self.placeholderTab, with: "\t")
            .replacingOccurrences(of: Self.placeholderLF, with: "\n")
            .replacingOccurrences(of: Self.placeholderCR, with: "\r")
            .replacingOccurrences(of: Self.placeholderBackslash, with: "\\")
    }

    // MARK: - Private: Helpers

    private func buildRegex() -> NSRegularExpression? {
        let pattern: String
        if options.wholeWord {
            if options.useRegex {
                pattern = "\\b(?:\(searchText))\\b"
            } else {
                pattern = "\\b\(NSRegularExpression.escapedPattern(for: searchText))\\b"
            }
        } else {
            if options.useRegex {
                pattern = searchText
            } else {
                pattern = NSRegularExpression.escapedPattern(for: searchText)
            }
        }

        return try? NSRegularExpression(pattern: pattern, options: regexOptions())
    }

    private func stringCompareOptions() -> NSString.CompareOptions {
        var opts: NSString.CompareOptions = []
        if !options.caseSensitive { opts.insert(.caseInsensitive) }
        return opts
    }

    private func regexOptions() -> NSRegularExpression.Options {
        var opts: NSRegularExpression.Options = [
            .anchorsMatchLines,
            .useUnixLineSeparators,
            .useUnicodeWordBoundaries
        ]
        if !options.caseSensitive { opts.insert(.caseInsensitive) }
        return opts
    }
}
