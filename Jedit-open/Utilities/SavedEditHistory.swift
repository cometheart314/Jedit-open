//
//  SavedEditHistory.swift
//
//  この端末で最近保存した編集が、ほかから届いた新しい内容に入っているかを見分ける。
//  Jedit-open (Utilities/)、Jedit Pro、Jedit iOS (Document/) で同じファイル。変えるときは 3 つとも同じにする。
//

import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// 自動保存は編集のたびに走るので、「保存していない変更があるか」だけでは、保存したばかりの編集を守れない
/// (iCloud で 2 つの端末が同時に編集すると、保存して 10 秒ほどで、相手の内容に黙って替わった)。
///
/// 最後に読んだ内容と、そのあとこの端末で保存した内容を覚えておき、そのあいだの編集が、届いた内容に残っているかを調べる。
/// 残っていれば、こちらの編集に続けて書かれたもの。残っていなければ、こちらの編集を知らずに書かれたもので、
/// そのまま替えると編集が失われる。
///
/// 比べるのは文字だけで、書式や画像だけの編集は見分けない。
struct SavedEditHistory: Sendable {

    private struct Entry: Sendable {
        var date: Date
        let data: Data
    }

    /// これより前に保存した編集は、もう届いているとみなす。
    /// ずっと覚えていると、ほかの端末でわざと消した文章まで「入っていない」とたずねてしまう。
    nonisolated private static let window: TimeInterval = 10 * 60
    nonisolated private static let maximumCount = 20
    /// 違いを調べる上限。
    nonisolated private static let maximumDistance = 1000

    /// 先頭は編集する前の内容、そのあとは保存した順。
    private var entries: [Entry] = []

    nonisolated init() {}

    /// 最近この端末で保存した編集があるか。
    nonisolated var hasRecentEdits: Bool {
        var history = self
        history.removeOldEntries()
        return history.entries.count > 1
    }

    /// 新しい内容を読んだか、どちらを残すかの答えが出た。ここから数え直す。
    nonisolated mutating func removeAll() {
        entries.removeAll()
    }

    /// 書類のファイルを上書きする前に呼ぶ。最初の上書きなら、今の内容を、編集する前のものとして覚える。
    nonisolated mutating func willOverwrite(_ url: URL) {
        guard entries.isEmpty, let data = Self.data(at: url) else { return }
        entries = [Entry(date: Date(), data: data)]
    }

    /// 書類のファイルに保存した。
    nonisolated mutating func didSave(_ url: URL) {
        guard !entries.isEmpty, let data = Self.data(at: url) else { return }
        if entries[entries.count - 1].data == data {
            if entries.count > 1 { entries[entries.count - 1].date = Date() }
            return
        }
        entries.append(Entry(date: Date(), data: data))
        removeOldEntries()
        if entries.count > Self.maximumCount { entries.remove(at: 1) }
    }

    /// 編集する前の内容として、期限より前に保存した中でいちばん新しいものだけを残す。
    nonisolated private mutating func removeOldEntries() {
        let limit = Date().addingTimeInterval(-Self.window)
        while entries.count > 1, entries[1].date < limit { entries.removeFirst() }
    }

    /// ファイルの新しい内容に、最近この端末で保存した編集が入っていないか。読めないときと、保存した編集がないときは false。
    nonisolated func isMissingSavedEdits(at url: URL) -> Bool {
        var history = self
        history.removeOldEntries()
        guard history.entries.count > 1, let data = Self.data(at: url), let mine = history.entries.last else { return false }
        let new = Self.text(of: data)
        let mineText = Self.text(of: mine.data)
        guard new != mineText else { return false }
        // 直前の保存を知らなければ、最後の編集が入っていない。編集が短いと偶然の一致で見落とすので、もっと前とも比べる。
        // 全部と比べると、長いリッチテキストで何秒もかかる。
        let last = history.entries.count - 2
        for index in Set([last, last / 2, 0]).sorted(by: >) {
            let old = Self.text(of: history.entries[index].data)
            if old != mineText, Self.isMissing(from: old, to: mineText, in: new) { return true }
        }
        return false
    }

    /// `old` を `mine` にした編集が、`new` に入っていないか。
    ///
    /// 入れた文字がすべて残っていて、消した文字が戻っていないときだけ false。相手がわざと直したのか、こちらの編集を
    /// 知らずに書いたのかは区別できないので、迷うときは true (余計にたずねるほうが、黙って消すよりよい)。
    nonisolated static func isMissing(from old: [UInt16], to mine: [UInt16], in new: [UInt16]) -> Bool {
        let (prefix, suffix) = commonEnds(old, mine)
        let edits = matches(from: old, to: mine, limit: maximumDistance)
        let kept = matches(from: mine, to: new, limit: maximumDistance)
        // 違いが多すぎて調べられなければ、変わった範囲をまとめて入れたとみなす。
        let added = edits.map { gaps(in: $0.map(\.new), count: mine.count) } ?? [prefix..<(mine.count - suffix)]
        for run in joined(added.filter { !$0.isEmpty }) where !isKept(run, added: added, of: mine, in: new, kept: kept) { return true }

        // 消したところ (入れたところの前後も含む) の、4 文字の並び。1 つでも戻っていればたずねる。
        var removed: Set<UInt64> = []
        forEachSequence(in: old, max(0, prefix - 3)..<min(old.count, old.count - suffix + 3)) { removed.insert($0) }
        forEachSequence(in: mine, mine.indices) { removed.remove($0) }
        if removed.isEmpty {
            // 同じ文字が続くところを消したときなどは、並びでは分からないので、違いの数で決める。
            guard let edits, gaps(in: edits.map(\.old), count: old.count).contains(where: { !$0.isEmpty }) else { return false }
            guard let kept, let direct = matches(from: old, to: new, limit: maximumDistance) else { return true }
            // 続けて書かれていれば差は 0、消したことを知らずに書かれていれば、消した数の 2 倍になる。
            let edit = distance(edits, old, mine)
            return edit + distance(kept, mine, new) - distance(direct, old, new) >= edit
        }
        var isBack = false
        forEachSequence(in: new, new.indices) { if removed.contains($0) { isBack = true } }
        return isBack
    }

    /// `mine` の `run` に入れた文字が、`new` に残っているか。
    nonisolated private static func isKept(_ run: Range<Int>, added: [Range<Int>], of mine: [UInt16], in new: [UInt16],
                                           kept: [Match]?) -> Bool {
        if run.count >= 4 {
            let text = mine[run]
            if occurrences(of: text, in: new) >= occurrences(of: text, in: mine) { return true }
        }
        guard let kept else { return false }
        // 1 文字ずつなら、相手が書いた長い文に偶然そろうことがあるので、離ればなれになっていないかも見る。
        var breaks = 0
        var lastKept = 0
        for range in added where run.contains(range.lowerBound) && !range.isEmpty {
            var end: Int?
            for match in kept where match.old.overlaps(range) {
                let part = match.old.clamped(to: range)
                let start = match.new.lowerBound + part.lowerBound - match.old.lowerBound
                if part.lowerBound != (end == nil ? range.lowerBound : lastKept) { return false }
                if let end, end != start { breaks += 1 }
                end = start + part.count
                lastKept = part.upperBound
            }
            if end == nil || lastKept != range.upperBound { return false }
        }
        return breaks * 4 <= run.count - 1
    }

    /// 間が 3 文字までの範囲をつなぐ。書き直した文は、前の文とたまたま同じ文字で細かく分かれる。
    nonisolated private static func joined(_ ranges: [Range<Int>]) -> [Range<Int>] {
        ranges.reduce(into: []) { result, range in
            if let last = result.last, range.lowerBound - last.upperBound <= 3 {
                result[result.count - 1] = last.lowerBound..<range.upperBound
            } else {
                result.append(range)
            }
        }
    }

    nonisolated private static func occurrences(of part: ArraySlice<UInt16>, in text: [UInt16]) -> Int {
        guard !part.isEmpty, part.count <= text.count else { return 0 }
        return part.withUnsafeBufferPointer { part in
            text.withUnsafeBufferPointer { text in
                var count = 0
                var index = 0
                while index <= text.count - part.count {
                    var length = 0
                    while length < part.count, text[index + length] == part[length] { length += 1 }
                    if length == part.count {
                        count += 1
                        index += length
                    } else {
                        index += 1
                    }
                }
                return count
            }
        }
    }

    nonisolated private static func forEachSequence(in text: [UInt16], _ range: Range<Int>, _ body: (UInt64) -> Void) {
        guard range.count >= 4 else { return }
        text.withUnsafeBufferPointer { text in
            var sequence: UInt64 = 0
            var index = range.lowerBound
            while index < range.upperBound {
                sequence = sequence << 16 | UInt64(text[index])
                index += 1
                if index - range.lowerBound >= 4 { body(sequence) }
            }
        }
    }

    /// 前と後ろの、同じ文字の数。
    nonisolated private static func commonEnds(_ a: [UInt16], _ b: [UInt16]) -> (prefix: Int, suffix: Int) {
        let shorter = min(a.count, b.count)
        return a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var prefix = 0
                while prefix < shorter, a[prefix] == b[prefix] { prefix += 1 }
                var suffix = 0
                while suffix < shorter - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
                return (prefix, suffix)
            }
        }
    }

    // MARK: - 読み方

    /// RTFD は本文の RTF だけを読む。
    nonisolated private static func data(at url: URL) -> Data? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        return try? Data(contentsOf: isDirectory.boolValue ? url.appendingPathComponent("TXT.rtf") : url)
    }

    nonisolated private static func text(of data: Data) -> [UInt16] {
        if data.starts(with: Data("{\\rtf".utf8)),
           let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil) {
            return Array(text.string.utf16)
        }
        // UTF-8 でなければ、バイトのまま比べる (同じ文字コードどうしなら、近さは変わらない)。
        if let text = String(data: data, encoding: .utf8) { return Array(text.utf16) }
        return data.map(UInt16.init)
    }

    // MARK: - 違い

    /// 両方にある、続いた文字の範囲。
    struct Match {
        var old: Range<Int>
        var new: Range<Int>
    }

    /// 一致しない範囲。一致する範囲と範囲の間ごとに 1 つ (空もある)。
    nonisolated private static func gaps(in matched: [Range<Int>], count: Int) -> [Range<Int>] {
        var start = 0
        var result: [Range<Int>] = []
        for range in matched {
            result.append(start..<range.lowerBound)
            start = range.upperBound
        }
        result.append(start..<count)
        return result
    }

    /// 消す文字と入れる文字の数。
    nonisolated private static func distance(_ matches: [Match], _ old: [UInt16], _ new: [UInt16]) -> Int {
        old.count + new.count - 2 * matches.reduce(0) { $0 + $1.old.count }
    }

    /// いちばん少ない違いで片方からもう片方にするときに、残る範囲 (Myers の方法)。違いが `limit` を超えたら nil。
    /// 1 か所に入れただけ、消しただけなら、長くても調べられる。
    nonisolated static func matches(from old: [UInt16], to new: [UInt16], limit: Int) -> [Match]? {
        let (prefix, suffix) = commonEnds(old, new)
        let a = old[prefix..<(old.count - suffix)]
        let b = new[prefix..<(new.count - suffix)]
        let head = Match(old: 0..<prefix, new: 0..<prefix)
        let tail = Match(old: (old.count - suffix)..<old.count, new: (new.count - suffix)..<new.count)
        let n = a.count
        let m = b.count
        if n == 0 || m == 0 { return [head, tail] }
        guard abs(n - m) <= limit else { return nil }
        let maximum = min(limit, n + m)
        let offset = maximum + 1
        var furthest = [Int32](repeating: 0, count: 2 * maximum + 3)
        // 違いの数ごとの `furthest` (-d...d の分)。あとで道をたどる。
        var history: [[Int32]] = []
        let found: Int? = a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                furthest.withUnsafeMutableBufferPointer { v in
                    for d in 0...maximum {
                        for k in stride(from: -d, through: d, by: 2) {
                            let goesDown = k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1])
                            var x = Int(goesDown ? v[offset + k + 1] : v[offset + k - 1] + 1)
                            var y = x - k
                            while x < n, y < m, a[x] == b[y] {
                                x += 1
                                y += 1
                            }
                            v[offset + k] = Int32(x)
                            if x >= n, y >= m { return d }
                        }
                        history.append(Array(v[(offset - d)...(offset + d)]))
                    }
                    return nil
                }
            }
        }
        guard let found else { return nil }

        var middle: [Match] = []
        var x = n
        var y = m
        for d in stride(from: found, to: 0, by: -1) {
            let v = history[d - 1]
            let k = x - y
            // history[d - 1] の添字 0 は -(d - 1)。範囲の外は、まだ届いていない。
            func reached(_ k: Int) -> Int { abs(k) <= d - 1 ? Int(v[k + d - 1]) : -1 }
            let goesDown = k == -d || (k != d && reached(k - 1) < reached(k + 1))
            let startX = goesDown ? reached(k + 1) : reached(k - 1) + 1
            if x > startX {
                middle.append(Match(old: (prefix + startX)..<(prefix + x), new: (prefix + startX - k)..<(prefix + y)))
            }
            x = goesDown ? startX : startX - 1
            y = goesDown ? startX - k - 1 : startX - k
        }
        if x > 0 { middle.append(Match(old: prefix..<(prefix + x), new: prefix..<(prefix + y))) }
        middle.reverse()
        return [head] + middle + [tail]
    }
}
