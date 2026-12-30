//
//  InvisibleCharacterLayoutManager.swift
//  Jedit-open
//
//  Created by Claude on 2026/01/08.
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

/// 不可視文字の表示オプション
struct InvisibleCharacterOptions: OptionSet {
    let rawValue: Int

    static let returnCharacter = InvisibleCharacterOptions(rawValue: 1 << 0)
    static let tabCharacter = InvisibleCharacterOptions(rawValue: 1 << 1)
    static let spaceCharacter = InvisibleCharacterOptions(rawValue: 1 << 2)
    static let fullWidthSpaceCharacter = InvisibleCharacterOptions(rawValue: 1 << 3)
    static let lineSeparator = InvisibleCharacterOptions(rawValue: 1 << 4)
    static let nonBreakingSpace = InvisibleCharacterOptions(rawValue: 1 << 5)
    static let pageBreak = InvisibleCharacterOptions(rawValue: 1 << 6)
    static let verticalTab = InvisibleCharacterOptions(rawValue: 1 << 7)
    static let paragraphSeparator = InvisibleCharacterOptions(rawValue: 1 << 8)

    static let all: InvisibleCharacterOptions = [.returnCharacter, .tabCharacter, .spaceCharacter, .fullWidthSpaceCharacter, .lineSeparator, .nonBreakingSpace, .pageBreak, .verticalTab, .paragraphSeparator]
    static let none: InvisibleCharacterOptions = []
}

/// 不可視文字を描画するカスタムLayoutManager
class InvisibleCharacterLayoutManager: NSLayoutManager {

    // MARK: - Factory hook

    /// エディタが新規 LayoutManager を作るときに呼ばれるファクトリ。
    /// Pro ビルドが起動時 (registerProFeatures) に派生クラス (RubyLayoutManager) を
    /// 返すように差し替える。Open ビルドではこの既定値のまま使われる。
    /// 印刷用 (PrintPageView) ではこのフックは経由せず、直接インスタンス化する。
    static var editorFactory: () -> InvisibleCharacterLayoutManager = {
        InvisibleCharacterLayoutManager()
    }

    // MARK: - Properties

    /// 表示する不可視文字のオプション
    var invisibleCharacterOptions: InvisibleCharacterOptions = .none {
        didSet {
            if oldValue != invisibleCharacterOptions {
                invalidateDisplay(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0))
            }
        }
    }

    /// 不可視文字の色
    var invisibleCharacterColor: NSColor = NSColor.tertiaryLabelColor

    // MARK: - ページごとの行数・段落数

    private var pageLineIndexIfUsed: PageLineIndex?

    /// ページ表示と印刷で使う、ページごとの行数・段落数。初めて使ったときから、変わったページを覚え始める。
    var pageLineIndex: PageLineIndex {
        if let index = pageLineIndexIfUsed { return index }
        let index = PageLineIndex(layoutManager: self)
        pageLineIndexIfUsed = index
        return index
    }

    override func setLineFragmentRect(_ fragmentRect: NSRect, forGlyphRange glyphRange: NSRange, usedRect: NSRect) {
        super.setLineFragmentRect(fragmentRect, forGlyphRange: glyphRange, usedRect: usedRect)
        guard let index = pageLineIndexIfUsed else { return }
        index.didLayOutLine(in: textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil, withoutAdditionalLayout: true))
    }

    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions,
                                 range newCharRange: NSRange, changeInLength delta: Int,
                                 invalidatedRange invalidatedCharRange: NSRange) {
        pageLineIndexIfUsed?.setStale()
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange,
                             changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    override func invalidateLayout(forCharacterRange charRange: NSRange, actualCharacterRange actualCharRange: NSRangePointer?) {
        pageLineIndexIfUsed?.setStale()
        super.invalidateLayout(forCharacterRange: charRange, actualCharacterRange: actualCharRange)
    }

    override func textContainerChangedGeometry(_ container: NSTextContainer) {
        pageLineIndexIfUsed?.setStale()
        super.textContainerChangedGeometry(container)
    }

    override func insertTextContainer(_ container: NSTextContainer, at index: Int) {
        pageLineIndexIfUsed?.setStale()
        super.insertTextContainer(container, at: index)
    }

    override func removeTextContainer(at index: Int) {
        if let pageIndex = pageLineIndexIfUsed { pageIndex.didRemove(textContainers[index]) }
        super.removeTextContainer(at: index)
    }

    // MARK: - 不可視文字のシンボル

    private let returnSymbol = "↩"           // U+21A9 改行
    private let tabSymbol = "▸"              // U+25B8 右向き三角（タブ）
    private let spaceSymbol = "·"            // U+00B7 中点（半角スペース）
    private let fullWidthSpaceSymbol = "◯"   // U+25EF 大きな丸（全角スペース）
    private let paragraphSeparatorSymbol = "¶" // U+00B6 段落記号（段落区切り U+2029）
    private let lineSeparatorSymbol = "↓"    // U+2193 下矢印（行セパレーター）
    private let nonBreakingSpaceSymbol = "°" // U+00B0 度記号（非改行スペース）
    private let pageBreakSymbol = "╍"        // U+254D 破線（改ページ）
    private let verticalTabSymbol = "⇣"      // U+21E3 下矢印（垂直タブ）

    // MARK: - Drawing

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)

        // インラインコード背景をテキスト高さに合わせて描画
        guard let textStorage = textStorage else { return }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.location != NSNotFound else { return }

        textStorage.enumerateAttribute(MarkdownParser.inlineCodeBackgroundKey, in: charRange, options: []) { value, range, _ in
            guard let color = value as? NSColor else { return }
            let glyphRange = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)

            // フォントメトリクスからテキスト高さを取得
            let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
                ?? NSFont.systemFont(ofSize: 12)
            let textHeight = font.ascender - font.descender
            let padding: CGFloat = 2.0

            // 各行フラグメントごとに描画
            self.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, effectiveGlyphRange, _ in
                let intersect = NSIntersectionRange(glyphRange, effectiveGlyphRange)
                guard intersect.length > 0 else { return }

                // 水平位置: グリフの bounding rect から取得
                guard let container = self.textContainer(forGlyphAt: intersect.location, effectiveRange: nil) else { return }
                let glyphBounds = self.boundingRect(forGlyphRange: intersect, in: container)

                // ベースラインからテキスト高さを計算
                let glyphLocation = self.location(forGlyphAt: intersect.location)
                let baselineY = origin.y + lineRect.origin.y + glyphLocation.y
                let bgRect = NSRect(
                    x: origin.x + glyphBounds.origin.x - padding,
                    y: baselineY - font.ascender - padding,
                    width: glyphBounds.width + padding * 2,
                    height: textHeight + padding * 2
                )

                let path = NSBezierPath(roundedRect: bgRect, xRadius: 3, yRadius: 3)
                color.setFill()
                path.fill()
            }
        }
    }

    // MARK: - 表のセルの文字色

    /// 表のセルの背景に合わせて描く、外観に追従する文字色 (textColor / labelColor) の色。nil なら替えない。
    private var cellTextColor: NSColor?

    /// 背景色のある表のセルの部分と、それ以外の部分に分けて描く。
    ///
    /// 文字色の textColor はダークモードでは白になり、明るい背景のセルでは読めない
    /// (ライトモードの暗い背景のセルでは黒になって読めない)。セルの背景の明るさに合った外観の
    /// textColor の色で描く (showCGGlyphs)。書類の色は変えない。色を指定した文字はそのまま。
    /// Jedit iOS の EditorLayoutManager と同じ。
    private func drawGlyphsInCells(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let textStorage, glyphsToShow.length > 0 else {
            super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
            return
        }
        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var cursor = glyphsToShow.location
        let end = NSMaxRange(glyphsToShow)
        textStorage.enumerateAttribute(.paragraphStyle, in: charRange, options: []) { value, range, _ in
            guard let color = Self.textColor(forCellOf: value as? NSParagraphStyle, isDark: isDark) else { return }
            let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphsToShow)
            guard glyphs.length > 0, glyphs.location >= cursor else { return }
            if glyphs.location > cursor {
                super.drawGlyphs(forGlyphRange: NSRange(location: cursor, length: glyphs.location - cursor), at: origin)
            }
            cellTextColor = color
            super.drawGlyphs(forGlyphRange: glyphs, at: origin)
            cellTextColor = nil
            cursor = NSMaxRange(glyphs)
        }
        if cursor < end {
            super.drawGlyphs(forGlyphRange: NSRange(location: cursor, length: end - cursor), at: origin)
        }
    }

    /// 段落がいちばん内側から見て最初に背景色を持つ表のセルにあり、その背景の明るさが画面の外観と合わないとき、
    /// 背景に合った外観の textColor の色を返す。
    private static func textColor(forCellOf style: NSParagraphStyle?, isDark: Bool) -> NSColor? {
        guard let blocks = style?.textBlocks, !blocks.isEmpty,
              let background = blocks.reversed().lazy.compactMap({ $0.backgroundColor }).first,
              let rgb = background.usingColorSpace(.sRGB), rgb.alphaComponent >= 0.5 else { return nil }
        let isLight = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent > 0.5
        guard isLight == isDark, let appearance = NSAppearance(named: isLight ? .aqua : .darkAqua) else { return nil }
        var color: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            color = NSColor.textColor.usingColorSpace(.sRGB)
        }
        return color
    }

    /// 外観に追従する文字色 (Mac 版 Jedit の既定の textColor と labelColor) か。
    private static func isDynamicTextColor(_ color: NSColor?) -> Bool {
        guard let color, color.type == .catalog else { return false }
        return color.catalogNameComponent == "System"
            && (color.colorNameComponent == "textColor" || color.colorNameComponent == "labelColor")
    }

    override func showCGGlyphs(_ glyphs: UnsafePointer<CGGlyph>, positions: UnsafePointer<CGPoint>, count: Int,
                               font: NSFont, textMatrix: CGAffineTransform,
                               attributes: [NSAttributedString.Key: Any] = [:], in context: CGContext) {
        if let cellTextColor, Self.isDynamicTextColor(attributes[.foregroundColor] as? NSColor) {
            context.setFillColor(cellTextColor.cgColor)
        }
        super.showCGGlyphs(glyphs, positions: positions, count: count, font: font, textMatrix: textMatrix,
                           attributes: attributes, in: context)
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        // グラフィックスコンテキストがない場合は描画をスキップ
        guard NSGraphicsContext.current != nil else { return }

        // まず通常の描画を行う (背景色のある表のセルは、セルに合った文字色で)
        drawGlyphsInCells(forGlyphRange: glyphsToShow, at: origin)

        // 不可視文字の描画が無効なら終了
        guard invisibleCharacterOptions != .none,
              let textStorage = textStorage,
              textStorage.length > 0 else { return }

        let string = textStorage.string as NSString

        // 文字列が空の場合は終了
        guard string.length > 0 else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        // 範囲チェック
        guard charRange.location != NSNotFound,
              charRange.location + charRange.length <= string.length else { return }

        // 文字範囲をスキャン
        for charIndex in charRange.location..<(charRange.location + charRange.length) {
            guard charIndex < string.length else { break }

            let char = string.character(at: charIndex)
            var symbol: String? = nil

            // 文字種に応じたシンボルを選択
            switch char {
            case 0x0A, 0x0D: // 改行 (LF, CR)
                if invisibleCharacterOptions.contains(.returnCharacter) {
                    symbol = returnSymbol
                }
            case 0x09: // タブ
                if invisibleCharacterOptions.contains(.tabCharacter) {
                    symbol = tabSymbol
                }
            case 0x20: // 半角スペース
                if invisibleCharacterOptions.contains(.spaceCharacter) {
                    symbol = spaceSymbol
                }
            case 0x3000: // 全角スペース
                if invisibleCharacterOptions.contains(.fullWidthSpaceCharacter) {
                    symbol = fullWidthSpaceSymbol
                }
            case 0x2029: // Paragraph Separator
                if invisibleCharacterOptions.contains(.paragraphSeparator) {
                    symbol = paragraphSeparatorSymbol
                }
            case 0x2028: // Line Separator
                if invisibleCharacterOptions.contains(.lineSeparator) {
                    symbol = lineSeparatorSymbol
                }
            case 0x00A0: // Non-breaking Space
                if invisibleCharacterOptions.contains(.nonBreakingSpace) {
                    symbol = nonBreakingSpaceSymbol
                }
            case 0x0C: // Form Feed / Page Break
                if invisibleCharacterOptions.contains(.pageBreak) {
                    symbol = pageBreakSymbol
                }
            case 0x0B: // Vertical Tab
                if invisibleCharacterOptions.contains(.verticalTab) {
                    symbol = verticalTabSymbol
                }
            default:
                break
            }

            // シンボルを描画
            if let symbol = symbol {
                let glyphIndex = glyphIndexForCharacter(at: charIndex)

                // グリフの位置を取得
                let location = self.location(forGlyphAt: glyphIndex)
                let lineRect = lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)

                // この位置のフォントサイズを取得
                var fontSize: CGFloat = 12.0
                if charIndex < textStorage.length {
                    if let font = textStorage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont {
                        fontSize = font.pointSize
                    }
                }

                // 不可視文字用のフォントと属性
                let invisibleFont = NSFont.systemFont(ofSize: fontSize * 0.7)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: invisibleFont,
                    .foregroundColor: invisibleCharacterColor
                ]

                // シンボルのサイズを取得
                let symbolSize = (symbol as NSString).size(withAttributes: attributes)

                // 描画位置を計算（行の中央に配置）
                var baseX = origin.x + lineRect.origin.x + location.x
                let baseY = origin.y + lineRect.origin.y

                // 全角スペースの場合は中央に配置するため右にオフセット
                if char == 0x3000 {
                    // 全角スペースの幅を取得して中央に配置
                    let fullWidthSpaceWidth = fontSize * 1.0  // 全角スペースは約1em幅
                    baseX += (fullWidthSpaceWidth - symbolSize.width) / 2
                }

                // 垂直位置を計算
                let verticalOffset: CGFloat
                if textContainers.first?.layoutOrientation == .vertical {
                    // 縦書き: location.y が文字の列の中心 (行間で列が広がっても文字の位置)。
                    // 行の矩形を基準にすると、行間の分だけ列の中心からずれる。
                    // 空行だけは location.y が行の矩形の端になるので、別に求める。
                    let center = verticalEmptyLineCenter(glyphIndex: glyphIndex, lineRect: lineRect)
                        ?? location.y
                    verticalOffset = center - symbolSize.height / 2
                } else if char == 0x0A || char == 0x0D || char == 0x2029 {
                    // 改行マークはベースライン付近に配置（下寄り）
                    verticalOffset = lineRect.height - symbolSize.height - (fontSize * 0.1)
                } else {
                    // その他は行の高さの中央にシンボルを配置
                    verticalOffset = (lineRect.height - symbolSize.height) / 2
                }

                let point = NSPoint(
                    x: baseX,
                    y: baseY + verticalOffset
                )

                // シンボルを描画
                (symbol as NSString).draw(at: point, withAttributes: attributes)
            }
        }
    }

    // MARK: - 縦書きの空行の列の中心

    /// 縦書きの空行 (改行文字だけの行) で、列の中心を行の矩形の原点からのオフセットで返す。
    /// 空行でなければ nil。
    ///
    /// 縦書きの空行は、文字のある行より矩形が広く (広がり方はフォント次第)、改行グリフの
    /// location.y は矩形の端 (画面の左端) になる。同じ書式で 1 文字組んだ行の矩形の幅 h と
    /// 文字の中心 t を測り、前後の文字の行の中心のちょうど中間を空行の列の中心とする:
    /// 中心 = 空行の矩形の幅 − (h + 空行の矩形の幅) / 2 + t
    private func verticalEmptyLineCenter(glyphIndex: Int, lineRect: NSRect) -> CGFloat? {
        guard let textStorage else { return nil }
        var lineGlyphRange = NSRange()
        _ = lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineGlyphRange)
        let lineCharRange = characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
        let string = textStorage.string as NSString
        for i in lineCharRange.location..<NSMaxRange(lineCharRange) {
            switch string.character(at: i) {
            case 0x0A, 0x0D, 0x2028, 0x2029: continue
            default: return nil
            }
        }
        let charIndex = characterIndexForGlyph(at: glyphIndex)
        let font = textStorage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont
            ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let style = textStorage.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle
        let (h, t) = verticalTextLineMetrics(font: font, paragraphStyle: style)
        return lineRect.height - (h + lineRect.height) / 2 + t
    }

    private struct VerticalMetricsKey: Hashable {
        let font: NSFont
        let paragraphStyle: NSParagraphStyle?
    }

    private var verticalMetricsCache: [VerticalMetricsKey: (height: CGFloat, center: CGFloat)] = [:]

    /// 同じ書式で 1 文字だけ縦書きで組んだ行の、矩形の幅と文字の中心 (location.y)。
    private func verticalTextLineMetrics(font: NSFont, paragraphStyle: NSParagraphStyle?) -> (height: CGFloat, center: CGFloat) {
        let key = VerticalMetricsKey(font: font, paragraphStyle: paragraphStyle)
        if let cached = verticalMetricsCache[key] { return cached }

        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let paragraphStyle { attrs[.paragraphStyle] = paragraphStyle }
        let storage = NSTextStorage(string: "あ", attributes: attrs)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let container = NSTextContainer(containerSize: NSSize(width: 10000, height: 10000))
        lm.addTextContainer(container)
        // layoutOrientation は読み取り専用なので NSTextView 経由で縦書きにする (描き終えるまで保持)
        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.setLayoutOrientation(.vertical)
        lm.ensureLayout(for: container)
        let result = (height: lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height,
                      center: lm.location(forGlyphAt: 0).y)
        withExtendedLifetime(textView) {}

        if verticalMetricsCache.count > 64 { verticalMetricsCache.removeAll() }
        verticalMetricsCache[key] = result
        return result
    }
}
