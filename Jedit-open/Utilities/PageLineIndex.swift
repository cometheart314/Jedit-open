//
//  PageLineIndex.swift
//  Jedit-open
//
//  ページごとのグリフの範囲・行数・段落数
//  行番号の描画と書類情報の統計で使う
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
import Cocoa

/// ページ (テキストコンテナ) ごとのグリフの範囲と、そのページより前の行数・段落数。
///
/// ページを描くたびに先頭から数えると、何百ページもある書類ではスクロールや 1 文字の入力のたびに何秒も止まる。
/// とくに `glyphRange(for:)` は手前のコンテナを順にたどるので、ページごとに呼ぶとページ数の 2 乗の時間がかかる。
/// ここでは数えた結果をページごとに覚えておき、組み直したページだけを数え直す
/// (InvisibleCharacterLayoutManager が、行を置いたときと編集のときに知らせる)。
final class PageLineIndex {

    struct Page {
        let glyphs: NSRange
        /// 見た目の行数 (VisualRowTracker)。表の同じ行のセルは 1 行に数える。
        let rowsBefore: Int
        /// 行フラグメントの数。
        let fragmentsBefore: Int
        /// このページより前で終わった段落の数。ページの最初の段落の番号は、これに 1 を足したもの。
        let paragraphsBefore: Int
    }

    private struct Counts {
        let length: Int
        var rows = 0
        var fragments = 0
        var paragraphEnds = 0
    }

    private unowned let layoutManager: NSLayoutManager
    private var counts: [ObjectIdentifier: Counts] = [:]
    private var pages: [Page] = []
    private var total = Page(glyphs: NSRange(location: 0, length: 0), rowsBefore: 0, fragmentsBefore: 0, paragraphsBefore: 0)
    private var isStale = true
    private weak var lastChanged: NSTextContainer?

    init(layoutManager: NSLayoutManager) {
        self.layoutManager = layoutManager
    }

    // MARK: 変わったことの知らせ

    /// 編集や、ページの範囲が変わるかもしれない操作があった。
    func setStale() {
        isStale = true
        lastChanged = nil
    }

    /// このページに行を置いた。
    func didLayOutLine(in container: NSTextContainer?) {
        // 同じページに続けて行を置くことが多い
        guard let container else {
            counts.removeAll()
            return setStale()
        }
        guard container !== lastChanged else { return }
        counts[ObjectIdentifier(container)] = nil
        isStale = true
        lastChanged = container
    }

    func didRemove(_ container: NSTextContainer) {
        counts[ObjectIdentifier(container)] = nil
        setStale()
    }

    // MARK: 調べる

    /// ページの情報。文字のないページと、まだ組んでいないページは nil。
    func page(at index: Int) -> Page? {
        refresh()
        return pages.indices.contains(index) && pages[index].glyphs.length > 0 ? pages[index] : nil
    }

    /// 組み終わっている行フラグメントの数。
    var fragmentCount: Int {
        refresh()
        return total.fragmentsBefore
    }

    /// グリフのあるページ (0 から)。まだ組んでいなければ nil。
    func pageIndex(containing glyph: Int) -> Int? {
        refresh()
        var low = 0, high = pages.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(pages[middle].glyphs) <= glyph { low = middle + 1 } else { high = middle }
        }
        return low < pages.count && glyph >= pages[low].glyphs.location ? low : nil
    }

    /// グリフのある行フラグメントが、先頭から何番目か (0 から)。まだ組んでいなければ nil。
    func fragmentIndex(containing glyph: Int) -> Int? {
        guard let index = pageIndex(containing: glyph) else { return nil }
        let page = pages[index]
        var result = page.fragmentsBefore
        var start = page.glyphs.location
        while start < NSMaxRange(page.glyphs) {
            var line = NSRange(location: 0, length: 0)
            layoutManager.lineFragmentRect(forGlyphAt: start, effectiveRange: &line, withoutAdditionalLayout: true)
            guard line.length > 0 else { return nil }
            if NSMaxRange(line) > glyph { return result }
            result += 1
            start = NSMaxRange(line)
        }
        return nil
    }

    // MARK: 数える

    /// 組み終わっているところまでを、先頭から 1 回たどる。行を数えるのは、変わったページだけ。
    private func refresh() {
        guard isStale else { return }
        isStale = false
        lastChanged = nil
        pages.removeAll(keepingCapacity: true)
        let containers = layoutManager.textContainers
        let glyphCount = layoutManager.numberOfGlyphs
        var glyph = 0, rows = 0, fragments = 0, paragraphs = 0
        while glyph < glyphCount {
            var range = NSRange(location: NSNotFound, length: 0)
            guard let container = layoutManager.textContainer(forGlyphAt: glyph, effectiveRange: &range, withoutAdditionalLayout: true),
                  range.location != NSNotFound, NSMaxRange(range) > glyph else { break }
            // 文字の入らなかったページをとばす
            while pages.count < containers.count, containers[pages.count] !== container {
                pages.append(Page(glyphs: NSRange(location: glyph, length: 0), rowsBefore: rows,
                                  fragmentsBefore: fragments, paragraphsBefore: paragraphs))
            }
            guard pages.count < containers.count else { break }
            pages.append(Page(glyphs: range, rowsBefore: rows, fragmentsBefore: fragments, paragraphsBefore: paragraphs))
            let key = ObjectIdentifier(container)
            let count: Counts
            if let known = counts[key], known.length == range.length {
                count = known
            } else {
                count = self.count(range)
                counts[key] = count
            }
            rows += count.rows
            fragments += count.fragments
            paragraphs += count.paragraphEnds
            glyph = NSMaxRange(range)
        }
        total = Page(glyphs: NSRange(location: 0, length: glyph), rowsBefore: rows,
                     fragmentsBefore: fragments, paragraphsBefore: paragraphs)
    }

    private func count(_ glyphs: NSRange) -> Counts {
        var result = Counts(length: glyphs.length)
        // 表のセルは同じ高さに並ぶので、見た目の行で数える。座標はページごと。
        var tracker = VisualRowTracker()
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in
            result.fragments += 1
            if tracker.startsNewRow(rect) { result.rows += 1 }
        }
        guard let text = layoutManager.textStorage?.mutableString else { return result }
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard characters.length > 0, NSMaxRange(characters) <= text.length else { return result }
        text.enumerateSubstrings(in: characters, options: [.byParagraphs, .substringNotRequired]) { _, _, _, _ in
            result.paragraphEnds += 1
        }
        // 次のページへ続く段落は、ここでは終わっていない
        var end = 0, contentsEnd = 0
        text.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd,
                               for: NSRange(location: NSMaxRange(characters) - 1, length: 1))
        if end > NSMaxRange(characters) || contentsEnd == end { result.paragraphEnds -= 1 }
        return result
    }
}
