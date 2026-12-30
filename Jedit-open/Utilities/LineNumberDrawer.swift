//
//  LineNumberDrawer.swift
//  Jedit-open
//
//  行番号描画の共通ユーティリティ
//  MultiplePageViewとPrintPageViewで共有される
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

/// 行フラグメントが見た目の新しい行の始まりかを判断する。
///
/// ふつうの行フラグメントは上から順に並ぶが、表 (NSTextTable) ではセルごとに行フラグメントがあり、
/// 同じ行のセルは同じ高さに並ぶ。行フラグメントごとに番号を描くと、同じ行のセルの番号が重なる。
/// それまでの行フラグメントの下端 (いちばん下) より上から始まるものは同じ行の別のセルなので、
/// 新しい行として数えない。縦書きでも行フラグメントの矩形はテキストコンテナの座標なので、同じに使える。
/// Jedit iOS の EditorLayoutManager も同じ考え方で数える。
struct VisualRowTracker {
    private(set) var bottom: CGFloat = 0

    /// 行フラグメントの矩形を順に渡す。見た目の新しい行の始まりなら true。
    mutating func startsNewRow(_ rect: NSRect) -> Bool {
        let isNew = rect.minY >= bottom - 0.5
        bottom = max(bottom, rect.maxY)
        return isNew
    }
}

/// 行番号描画の共通ユーティリティ
class LineNumberDrawer {

    // MARK: - Drawing Info

    /// 行番号描画に必要な情報
    struct DrawingInfo {
        let layoutManager: InvisibleCharacterLayoutManager
        let lineNumberMode: LineNumberMode
        let isVerticalLayout: Bool
        let lineNumberFont: NSFont
        let lineNumberColor: NSColor
        let lineNumberRightMargin: CGFloat
        /// テキストコンテナのlineFragmentPaddingに対応するオフセット（印刷時は5.0）
        var textContainerPadding: CGFloat = 0.0
    }

    // MARK: - Constants

    static let defaultFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    static let defaultRightMargin: CGFloat = 8.0

    // MARK: - Drawing

    /// 行番号を描画
    /// - Parameters:
    ///   - info: 描画情報
    ///   - pageNumber: ページ番号（0始まり）
    ///   - pageRect: ページ全体の矩形
    ///   - docRect: ドキュメント領域の矩形（マージン内）
    static func drawLineNumbers(info: DrawingInfo, forPageNumber pageNumber: Int, in pageRect: NSRect, docRect: NSRect) {
        let layoutManager = info.layoutManager
        guard pageNumber < layoutManager.textContainers.count else { return }

        // まだ組んでいないところがあれば、このページまで組む
        if layoutManager.firstUnlaidGlyphIndex() < layoutManager.numberOfGlyphs {
            layoutManager.ensureLayout(for: layoutManager.textContainers[pageNumber])
        }
        // 描くたびに先頭から数えると長い書類で画面が止まるので、ページごとに覚えてあるものを使う
        guard let page = layoutManager.pageLineIndex.page(at: pageNumber) else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: info.lineNumberFont,
            .foregroundColor: info.lineNumberColor
        ]

        switch info.lineNumberMode {
        case .none:
            return

        case .paragraph:
            drawParagraphNumbers(forGlyphRange: page.glyphs, layoutManager: layoutManager,
                                 startingNumber: page.paragraphsBefore + 1, isVerticalLayout: info.isVerticalLayout,
                                 pageRect: pageRect, docRect: docRect, attributes: attributes,
                                 lineNumberRightMargin: info.lineNumberRightMargin,
                                 textContainerPadding: info.textContainerPadding)

        case .row:
            drawRowNumbers(forGlyphRange: page.glyphs, layoutManager: layoutManager,
                          startingNumber: page.rowsBefore + 1, isVerticalLayout: info.isVerticalLayout,
                          pageRect: pageRect, docRect: docRect, attributes: attributes,
                          lineNumberRightMargin: info.lineNumberRightMargin,
                          textContainerPadding: info.textContainerPadding)
        }
    }

    // MARK: - Private Drawing Methods

    private static func drawParagraphNumbers(forGlyphRange glyphRange: NSRange, layoutManager: NSLayoutManager,
                                              startingNumber: Int, isVerticalLayout: Bool,
                                              pageRect: NSRect, docRect: NSRect,
                                              attributes: [NSAttributedString.Key: Any],
                                              lineNumberRightMargin: CGFloat,
                                              textContainerPadding: CGFloat) {
        guard let textStorage = layoutManager.textStorage else { return }

        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        guard charRange.length > 0 else { return }

        var currentParagraphNumber = startingNumber

        var drawnParagraphs = Set<Int>()
        // 表の同じ行の 2 つ目からのセルの段落には描かない (1 つ目のセルの番号と重なる)。
        var tracker = VisualRowTracker()
        let searchRange = NSRange(location: charRange.location, length: charRange.length)

        textStorage.mutableString.enumerateSubstrings(in: searchRange, options: [.byParagraphs, .substringNotRequired]) { (_, _, enclosingRange, _) in
            // enclosingRangeを使用（改行文字を含む）。substringRangeは空行の場合に
            // 長さ0になり、グリフが見つからずに行番号が描画されない問題を防ぐ。
            let paragraphGlyphRange = layoutManager.glyphRange(forCharacterRange: enclosingRange, actualCharacterRange: nil)

            // 最初の行フラグメントの位置を取得。下端を覚えるため、段落の行フラグメントはすべて見る。
            var firstLineRect = NSRect.zero
            var startsNewRow = false
            layoutManager.enumerateLineFragments(forGlyphRange: paragraphGlyphRange) { rect, _, _, _, _ in
                let isNew = tracker.startsNewRow(rect)
                if firstLineRect.isEmpty {
                    firstLineRect = rect
                    startsNewRow = isNew
                }
            }

            if !firstLineRect.isEmpty && startsNewRow && !drawnParagraphs.contains(currentParagraphNumber) {
                if isVerticalLayout {
                    drawVerticalNumber(currentParagraphNumber, rect: firstLineRect, pageRect: pageRect,
                                      docRect: docRect, attributes: attributes, lineNumberRightMargin: lineNumberRightMargin,
                                      textContainerPadding: textContainerPadding)
                } else {
                    let numberString = "\(currentParagraphNumber)" as NSString
                    let size = numberString.size(withAttributes: attributes)
                    let xPosition = docRect.minX - lineNumberRightMargin - size.width
                    let yPosition = docRect.minY - textContainerPadding + firstLineRect.minY
                    numberString.draw(at: NSPoint(x: xPosition, y: yPosition), withAttributes: attributes)
                }
                drawnParagraphs.insert(currentParagraphNumber)
            }

            currentParagraphNumber += 1
        }
    }

    private static func drawRowNumbers(forGlyphRange glyphRange: NSRange, layoutManager: NSLayoutManager,
                                        startingNumber: Int, isVerticalLayout: Bool,
                                        pageRect: NSRect, docRect: NSRect,
                                        attributes: [NSAttributedString.Key: Any],
                                        lineNumberRightMargin: CGFloat,
                                        textContainerPadding: CGFloat) {
        var rowNumber = startingNumber
        var tracker = VisualRowTracker()

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { (rect, usedRect, container, glyphRange, stop) in
            // 表の同じ行の 2 つ目からのセルには描かない。
            guard tracker.startsNewRow(rect) else { return }
            if isVerticalLayout {
                drawVerticalNumber(rowNumber, rect: rect, pageRect: pageRect,
                                  docRect: docRect, attributes: attributes, lineNumberRightMargin: lineNumberRightMargin,
                                  textContainerPadding: textContainerPadding)
            } else {
                let numberString = "\(rowNumber)" as NSString
                let size = numberString.size(withAttributes: attributes)
                let xPosition = docRect.minX - lineNumberRightMargin - size.width
                let yPosition = docRect.minY - textContainerPadding + rect.minY
                numberString.draw(at: NSPoint(x: xPosition, y: yPosition), withAttributes: attributes)
            }
            rowNumber += 1
        }
    }

    /// 縦書きの行番号を描画（上マージン内に90度回転）
    private static func drawVerticalNumber(_ number: Int, rect: NSRect, pageRect: NSRect, docRect: NSRect,
                                            attributes: [NSAttributedString.Key: Any],
                                            lineNumberRightMargin: CGFloat,
                                            textContainerPadding: CGFloat = 0.0) {
        let numberString = "\(number)" as NSString
        let font = attributes[.font] as? NSFont ?? defaultFont
        let charAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: attributes[.foregroundColor] ?? NSColor.secondaryLabelColor
        ]

        let stringSize = numberString.size(withAttributes: charAttributes)

        // 回転後：幅と高さが入れ替わる
        let rotatedWidth = stringSize.height
        let rotatedHeight = stringSize.width

        // 縦書き：列のX位置を計算
        // rect.origin.yはテキストコンテナ座標系での列位置
        // textContainerPaddingは印刷時のlineFragmentPaddingオフセット補正
        let containerWidth = docRect.width
        let columnX = docRect.minX + (containerWidth - (rect.origin.y - textContainerPadding) - rect.height)

        // 上マージン内に配置
        let yPosition = docRect.minY - lineNumberRightMargin - rotatedHeight

        // 列の中央にX位置を配置
        let xCenter = columnX + (rect.height - rotatedWidth) / 2

        // グラフィックスコンテキストを保存
        NSGraphicsContext.current?.saveGraphicsState()

        // 回転の中心点に移動して90度回転
        let transform = NSAffineTransform()
        transform.translateX(by: xCenter + rotatedWidth / 2, yBy: yPosition + rotatedHeight / 2)
        transform.rotate(byDegrees: 90)
        transform.translateX(by: -stringSize.width / 2, yBy: -stringSize.height / 2)
        transform.concat()

        // 文字列を描画
        numberString.draw(at: NSPoint.zero, withAttributes: charAttributes)

        // グラフィックスコンテキストを復元
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}
