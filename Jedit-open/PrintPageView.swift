//
//  PrintPageView.swift
//  Jedit-open
//
//  印刷用のカスタムビュー
//  Page表示と同様にヘッダー・フッター付きで各ページを描画する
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

/// 印刷用のカスタムビュー（ヘッダー・フッター付き）
class PrintPageView: NSView {

    // MARK: - Properties

    private let textStorage: NSTextStorage
    private let printInfo: NSPrintInfo
    private let isVerticalLayout: Bool

    /// 「選択部分」印刷用の選択範囲 (textStorage 上の範囲)。
    /// 選択が無い場合は nil で、印刷パネルにも「選択部分」は表示されない。
    private let selectionRange: NSRange?
    /// 再レイアウト時に必要になるレイアウト用パラメータ
    private let defaultFont: NSFont?
    private let defaultTextColor: NSColor?
    private let lineBreakingType: Int
    /// 現在のレイアウトが選択部分のみで組まれているか
    private var laidOutSelectionOnly: Bool = false

    // ページ設定
    private let pageWidth: CGFloat
    private let pageHeight: CGFloat
    /// ページ設定の「スケール」(100% = 1.0)。
    /// AppKit は knowsPageRange/rectForPage を自前実装したビューには
    /// NSPrintInfo.scalingFactor を適用しないため、Jedit 側で自前に適用する。
    /// 余白は用紙上の物理サイズのまま固定し、本文領域だけを 1/scale に広げて
    /// scale 倍で描画する (= AppKit 標準のページ分割と同じ意味づけ)。
    private let printScale: CGFloat
    private let topMargin: CGFloat
    private let bottomMargin: CGFloat
    private let leftMargin: CGFloat
    private let rightMargin: CGFloat

    // ヘッダー・フッター
    private let headerAttributedString: NSAttributedString?
    private let footerAttributedString: NSAttributedString?
    private let headerColor: NSColor?
    private let footerColor: NSColor?
    private let documentName: String
    private let filePath: String?
    private let dateModified: Date?
    private let documentProperties: NewDocData.PropertiesData?

    // テキストの背景色
    private let textBackgroundColor: NSColor
    private let isPlainText: Bool

    // 行番号
    private let lineNumberMode: LineNumberMode
    private let lineNumberColor: NSColor

    // 印刷パネルアクセサリ
    weak var accessoryController: PrintPanelAccessoryController?
    private let originalInvisibleOptions: InvisibleCharacterOptions

    // レイアウト
    private let layoutManager: NSLayoutManager
    private var printTextStorage: NSTextStorage?  // layoutManagerが参照するため保持が必要
    private var textContainers: [NSTextContainer] = []
    private var numberOfPages: Int = 0

    // MARK: - Initialization

    struct Configuration {
        let textStorage: NSTextStorage
        /// 「選択部分」を選んだときに印刷する範囲。nil なら選択部分印刷は無効
        var selectionRange: NSRange? = nil
        let printInfo: NSPrintInfo
        let isVerticalLayout: Bool
        let headerAttributedString: NSAttributedString?
        let footerAttributedString: NSAttributedString?
        let headerColor: NSColor?
        let footerColor: NSColor?
        let documentName: String
        let filePath: String?
        let dateModified: Date?
        let documentProperties: NewDocData.PropertiesData?
        let textBackgroundColor: NSColor
        let isPlainText: Bool
        let defaultFont: NSFont?
        let defaultTextColor: NSColor?
        let invisibleCharacterOptions: InvisibleCharacterOptions
        let invisibleCharacterColor: NSColor
        let lineBreakingType: Int  // 0: System Default, 1: Japanese (Burasagari), 2: No wordwrap
        let lineNumberMode: LineNumberMode
        let lineNumberColor: NSColor
    }

    init(configuration: Configuration) {
        self.textStorage = configuration.textStorage
        self.selectionRange = configuration.selectionRange
        self.defaultFont = configuration.defaultFont
        self.defaultTextColor = configuration.defaultTextColor
        self.lineBreakingType = configuration.lineBreakingType
        self.printInfo = configuration.printInfo
        self.isVerticalLayout = configuration.isVerticalLayout
        self.headerAttributedString = configuration.headerAttributedString
        self.footerAttributedString = configuration.footerAttributedString
        self.headerColor = configuration.headerColor
        self.footerColor = configuration.footerColor
        self.documentName = configuration.documentName
        self.filePath = configuration.filePath
        self.dateModified = configuration.dateModified
        self.documentProperties = configuration.documentProperties
        self.textBackgroundColor = configuration.textBackgroundColor
        self.isPlainText = configuration.isPlainText
        self.lineNumberMode = configuration.lineNumberMode
        self.lineNumberColor = configuration.lineNumberColor
        self.originalInvisibleOptions = configuration.invisibleCharacterOptions

        // ページ設定のスケール（0 や異常値は 100% として扱う）
        let rawScale = configuration.printInfo.scalingFactor
        self.printScale = (rawScale.isFinite && rawScale > 0) ? min(max(rawScale, 0.05), 10.0) : 1.0

        // ページサイズ（printInfoから取得）
        self.pageWidth = configuration.printInfo.paperSize.width
        self.pageHeight = configuration.printInfo.paperSize.height
        self.topMargin = configuration.printInfo.topMargin
        self.bottomMargin = configuration.printInfo.bottomMargin
        self.leftMargin = configuration.printInfo.leftMargin
        self.rightMargin = configuration.printInfo.rightMargin

        // レイアウトマネージャーを作成（不可視文字対応）
        let lm = InvisibleCharacterLayoutManager()
        // 印刷用：背景レイアウトを無効化し、画面フォントを使わない
        lm.backgroundLayoutEnabled = false
        if #available(macOS 10.11, *) {
            // usesScreenFonts is deprecated; screen fonts are not used in modern macOS
        } else {
            lm.usesScreenFonts = false
        }
        // 不可視文字オプションは直接設定（invalidateDisplayを避けるため内部値を使用）
        lm.invisibleCharacterOptions = configuration.invisibleCharacterOptions
        // 印刷時はグレーで出力（画面表示色だとダークモード時に見えない場合がある）
        lm.invisibleCharacterColor = configuration.invisibleCharacterColor
        #if JEDIT_PRO
        // ルビ・傍点を含む段落の行間 (縦書きでは列間) をエディタと同様に拡張する。
        // これが無いと縦書き印刷で傍点・ルビが右隣の行に重なる。
        // 属性の無い書類では拡張量 0 でページ割り含め従来と同一。
        lm.delegate = configuration.isPlainText ? RubyPrintLayoutDelegate.plainText : RubyPrintLayoutDelegate.richText
        #endif
        self.layoutManager = lm

        super.init(frame: NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight))

        // テキストのレイアウトを実行
        // (印刷パネルで「選択部分」が選ばれた場合は knowsPageRange で組み直す)
        laidOutSelectionOnly = isSelectionOnlyRequested
        setupLayout(selectionOnly: laidOutSelectionOnly)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout Setup

    private func setupLayout(selectionOnly: Bool) {
        cachedPageGlyphRanges = nil
        // 印刷用テキストストレージを作成（禁則処理対応のJOTextStorageを使用）
        // Note: layoutManagerはtextStorageを弱参照で保持するため、インスタンス変数で保持する
        // 本文のコピーからフォント・色の適用までを 1 回の編集にまとめる。
        // プレーンテキストの本文はフォント代替で細かいランに分かれている
        // (5MB の TSV で数十万ラン) ため、まとめずに全文へフォントを当てると
        // ランごとに処理が走り O(ラン数²) で印刷パネルが開かなくなる。
        let storage = JOTextStorage()
        storage.beginEditing()
        storage.append(NSAttributedString(attributedString: sourceAttributedString(selectionOnly: selectionOnly)))
        storage.setLineBreakingType(lineBreakingType)
        storage.setKinsokuParamsFromDefaults()
        self.printTextStorage = storage
        let printTextStorage = storage

        // プレーンテキストの場合、フォントと色を適用
        if isPlainText {
            let fullRange = NSRange(location: 0, length: printTextStorage.length)
            // 印刷時は常に黒文字を使用
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.black]
            if let font = defaultFont {
                attrs[.font] = font
            }
            printTextStorage.jeditAddAttributes(attrs, range: fullRange)
        }
        storage.endEditing()

        // LayoutManagerをTextStorageに追加
        printTextStorage.addLayoutManager(layoutManager)

        // テキストコンテナのサイズを計算
        let padding: CGFloat = 5.0  // NSTextContainer.lineFragmentPadding のデフォルト値
        // スケールが 100% 未満なら 1 ページに収まる本文が増えるよう、
        // 本文領域を 1/scale に広げてレイアウトする（描画時に scale 倍で縮小する）。
        let contentAcross = (pageWidth - leftMargin - rightMargin) / printScale   // ページ横方向
        let contentDown = (pageHeight - topMargin - bottomMargin) / printScale    // ページ縦方向
        let containerWidth: CGFloat
        let containerHeight: CGFloat
        if isVerticalLayout {
            containerWidth = contentDown + (padding * 2)
            containerHeight = contentAcross + (padding * 2)
        } else {
            containerWidth = contentAcross + (padding * 2)
            containerHeight = contentDown + (padding * 2)
        }

        // テキストが空の場合は1ページのみ
        guard printTextStorage.length > 0 else {
            addTextContainer(width: containerWidth, height: containerHeight)
            numberOfPages = 1
            frame = NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            return
        }

        // 最初のテキストコンテナを作成
        addTextContainer(width: containerWidth, height: containerHeight)

        // テキスト全体のレイアウトが完了するまでページを追加
        // NSLayoutManagerは各コンテナが満杯になると次のコンテナにテキストを流す
        //
        // 後ろにコンテナのないページでは、下の余白 (行間やルビの余白) が入らない行も詰めて置かれ、
        // あとからコンテナを足しても組み直されない。ページ表示と改ページがずれるので、足したら
        // それまで最後だったページから組み直す。最後のページも同じ条件で組むよう、本文の後ろに
        // 空のページが 1 つ以上ある状態で終わる (空のページは trimEmptyContainers で除く)。
        let maxPages = 10000  // 安全上限
        while true {
            // 全レイアウトを実行
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: printTextStorage.length))

            // 最後のコンテナのグリフ範囲を確認 (空なら、本文はその前のページまでに収まっている)
            let glyphRange = layoutManager.glyphRange(for: textContainers.last!)
            let totalGlyphs = layoutManager.numberOfGlyphs
            if totalGlyphs == 0 || glyphRange.length == 0 || textContainers.count >= maxPages {
                break
            }

            // まだテキストが残っていれば、残りに必要なページ数を見積もってまとめて追加する。
            // 1 ページずつ追加すると、そのたびに glyphRange(for:) が先頭からコンテナを
            // たどるため O(ページ数²) になり、数千ページの書類で印刷パネルが開かなくなる。
            // 見積もりが足りなければ次の周回で追加し、余った分は trimEmptyContainers で除く。
            let laidOutGlyphs = NSMaxRange(glyphRange)
            let glyphsPerPage = max(1, laidOutGlyphs / textContainers.count)
            let remainingGlyphs = max(0, totalGlyphs - laidOutGlyphs)
            let estimatedPages = (remainingGlyphs + glyphsPerPage - 1) / glyphsPerPage
            let pagesToAdd = min(estimatedPages + 1, maxPages - textContainers.count)
            let firstStaleCharacter = layoutManager.characterIndexForGlyph(at: glyphRange.location)
            for _ in 0..<pagesToAdd {
                addTextContainer(width: containerWidth, height: containerHeight)
            }
            layoutManager.invalidateLayout(
                forCharacterRange: NSRange(location: firstStaleCharacter,
                                           length: printTextStorage.length - firstStaleCharacter),
                actualCharacterRange: nil)
        }

        // 不要なコンテナを削除（空のコンテナ）
        trimEmptyContainers()

        numberOfPages = textContainers.count

        // フレームサイズを更新
        if isVerticalLayout {
            frame = NSRect(x: 0, y: 0, width: pageWidth * CGFloat(numberOfPages), height: pageHeight)
        } else {
            frame = NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight * CGFloat(numberOfPages))
        }
    }

    /// ページ (コンテナ) ごとのグリフ範囲のキャッシュ。
    /// glyphRange(for:) は呼ぶたびに先頭からコンテナをたどるため、全ページ分を
    /// ページごとに求めると O(ページ数²) になる (1,100 ページで 11 秒)。
    /// 行フラグメントを 1 回なめて全ページ分をまとめて求める。
    private var cachedPageGlyphRanges: [NSRange]?

    private func pageGlyphRange(at pageIndex: Int) -> NSRange {
        if cachedPageGlyphRanges?.count != textContainers.count {
            var ranges = [NSRange](repeating: NSRange(location: 0, length: 0),
                                   count: textContainers.count)
            var indexOfContainer: [ObjectIdentifier: Int] = [:]
            for (index, container) in textContainers.enumerated() {
                indexOfContainer[ObjectIdentifier(container)] = index
            }
            let allGlyphs = NSRange(location: 0, length: layoutManager.numberOfGlyphs)
            layoutManager.enumerateLineFragments(forGlyphRange: allGlyphs) { _, _, container, lineGlyphRange, _ in
                guard let index = indexOfContainer[ObjectIdentifier(container)] else { return }
                if ranges[index].length == 0 {
                    ranges[index] = lineGlyphRange
                } else {
                    ranges[index].length = NSMaxRange(lineGlyphRange) - ranges[index].location
                }
            }
            cachedPageGlyphRanges = ranges
        }
        guard let ranges = cachedPageGlyphRanges, pageIndex < ranges.count else {
            return NSRange(location: 0, length: 0)
        }
        return ranges[pageIndex]
    }

    /// 一時的なNSTextViewの参照を保持（縦書き設定のレイアウト方向を維持するため）
    private var tempTextViews: [NSTextView] = []

    private func addTextContainer(width: CGFloat, height: CGFloat) {
        let textContainer = NSTextContainer(containerSize: NSSize(width: width, height: height))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 5.0

        // 縦書きの場合、NSTextViewを使ってレイアウト方向を設定
        // NSTextContainer.layoutOrientationは読み取り専用のため、
        // NSTextView.setLayoutOrientation経由で内部フラグを設定する必要がある
        // Note: NSTextViewを解放するとレイアウト方向がリセットされるため保持する
        if isVerticalLayout {
            let tv = NSTextView(frame: .zero, textContainer: textContainer)
            tv.setLayoutOrientation(.vertical)
            // setLayoutOrientationがコンテナサイズを変更するので元に戻す
            textContainer.containerSize = NSSize(width: width, height: height)
            tempTextViews.append(tv)
        }

        // layoutManager には用意が済んでから追加する。追加したあとで上の設定をすると、
        // そのたびに描き直す範囲を全ページから探すので、ページ数の 2 乗の時間がかかる。
        layoutManager.addTextContainer(textContainer)

        textContainers.append(textContainer)
    }

    private func trimEmptyContainers() {
        // 最後のグリフが載ったコンテナより後ろを一度に除く
        // (後ろから 1 つずつ glyphRange(for:) で調べると、そのたびに先頭からたどる)
        let totalGlyphs = layoutManager.numberOfGlyphs
        if totalGlyphs > 0,
           let lastUsed = layoutManager.textContainer(forGlyphAt: totalGlyphs - 1, effectiveRange: nil),
           let lastUsedIndex = textContainers.firstIndex(where: { $0 === lastUsed }) {
            for index in stride(from: textContainers.count - 1, to: lastUsedIndex, by: -1) {
                layoutManager.removeTextContainer(at: index)
                textContainers.removeLast()
            }
        }
        while textContainers.count > 1 {
            let lastContainer = textContainers.last!
            let glyphRange = layoutManager.glyphRange(for: lastContainer)
            if glyphRange.length == 0 {
                layoutManager.removeTextContainer(at: textContainers.count - 1)
                textContainers.removeLast()
            } else {
                break
            }
        }
    }

    // MARK: - NSView Overrides

    override var isFlipped: Bool {
        return true
    }

    // MARK: - Printing Support

    override func beginDocument() {
        // "Black Chars and White Back" の場合、実際の印刷時にテキスト色を黒に強制
        if let ctrl = accessoryController, ctrl.colorOption == 2 {
            forceBlackText()
        }
        super.beginDocument()
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        // 印刷パネルで「選択部分」が切り替えられた場合はここで組み直す。
        // 印刷パネルはビューの生成後に表示されるため、init 時点の
        // レイアウトでは切り替えを反映できない。
        let selectionOnly = isSelectionOnlyRequested
        if selectionOnly != laidOutSelectionOnly {
            rebuildLayout(selectionOnly: selectionOnly)
        }
        range.pointee = NSRange(location: 1, length: numberOfPages)
        return true
    }

    // MARK: - Selection Printing

    private static let selectionOnlyKey = NSPrintInfo.AttributeKey.selectionOnly.rawValue

    /// 印刷パネルで「選択部分」が選ばれているか
    private var isSelectionOnlyRequested: Bool {
        guard selectionRange != nil else { return false }
        // NSPrintOperation がパネルの選択を書き戻す printInfo を優先して見る
        let info = NSPrintOperation.current?.printInfo ?? printInfo
        let value = info.dictionary()[PrintPageView.selectionOnlyKey]
        return (value as? NSNumber)?.boolValue ?? false
    }

    /// レイアウト対象の文字列 (全文 or 選択部分)
    private func sourceAttributedString(selectionOnly: Bool) -> NSAttributedString {
        guard selectionOnly,
              let range = selectionRange,
              range.length > 0,
              NSMaxRange(range) <= textStorage.length else {
            return textStorage
        }
        return textStorage.attributedSubstring(from: range)
    }

    /// 印刷対象範囲が変わったときにページを組み直す
    private func rebuildLayout(selectionOnly: Bool) {
        // 既存のコンテナを layoutManager から外す
        while !textContainers.isEmpty {
            layoutManager.removeTextContainer(at: textContainers.count - 1)
            textContainers.removeLast()
        }
        // Note: tempTextViews は解放しない。縦書き用の NSTextView は
        // 外したコンテナを保持しており、印刷中に解放するとレイアウト方向の
        // 内部状態が壊れるため、印刷操作が終わるまで保持したままにする。
        printTextStorage?.removeLayoutManager(layoutManager)
        printTextStorage = nil

        setupLayout(selectionOnly: selectionOnly)
        laidOutSelectionOnly = selectionOnly

        // 色オプションが「黒文字・白背景」なら新しいストレージにも適用し直す
        if let ctrl = accessoryController, ctrl.colorOption == 2 {
            forceBlackText()
        }
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let pageIndex = page - 1  // 1始まりを0始まりに変換
        guard pageIndex >= 0, pageIndex < numberOfPages else {
            return .zero
        }

        if isVerticalLayout {
            // 縦書き：ページを横に並べる
            return NSRect(x: pageWidth * CGFloat(pageIndex), y: 0, width: pageWidth, height: pageHeight)
        } else {
            // 横書き：ページを縦に並べる
            return NSRect(x: 0, y: pageHeight * CGFloat(pageIndex), width: pageWidth, height: pageHeight)
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Note: 印刷プレビュー時にmacOSの内部フレームワークが
        // CGContextClipToRect: invalid context 0x0 をログすることがあるが、
        // これはAppleの既知の問題で無害（描画はno-opとしてスキップされる）
        for pageIndex in 0..<numberOfPages {
            let pageRect = rectForPage(pageIndex + 1)
            guard pageRect.intersects(dirtyRect) else { continue }

            drawPage(at: pageIndex, in: pageRect)
        }
    }

    private func drawPage(at pageIndex: Int, in pageRect: NSRect) {
        guard pageIndex < textContainers.count else { return }

        // ページ背景色を決定（アクセサリコントローラの設定に基づく）
        let bgColor: NSColor
        if let ctrl = accessoryController {
            switch ctrl.colorOption {
            case 1, 2:
                // "Don't Print Background Color" or "Black Chars and White Back" → 白背景
                bgColor = .white
            default:
                // "Same as Editing Window" → エディタの背景色を使用
                bgColor = textBackgroundColor
            }
        } else {
            bgColor = .white
        }
        bgColor.setFill()
        pageRect.fill()

        // ドキュメント領域（マージン内、用紙上の物理座標）
        let docRect = NSRect(
            x: pageRect.minX + leftMargin,
            y: pageRect.minY + topMargin,
            width: pageWidth - leftMargin - rightMargin,
            height: pageHeight - topMargin - bottomMargin
        )

        // ここから本文・行番号はスケール適用後の座標系で描画する。
        // 物理座標 = pageRect.origin + printScale * 論理座標 になるよう CTM を組む。
        // scale が 1.0 のときは単なる平行移動なので従来と完全に同じ出力になる。
        let scaledPageRect = NSRect(x: 0, y: 0,
                                    width: pageWidth / printScale,
                                    height: pageHeight / printScale)
        let scaledDocRect = NSRect(x: leftMargin / printScale,
                                   y: topMargin / printScale,
                                   width: (pageWidth - leftMargin - rightMargin) / printScale,
                                   height: (pageHeight - topMargin - bottomMargin) / printScale)

        NSGraphicsContext.current?.saveGraphicsState()
        let pageTransform = NSAffineTransform()
        pageTransform.translateX(by: pageRect.minX, yBy: pageRect.minY)
        pageTransform.scale(by: printScale)
        pageTransform.concat()

        // テキストを描画
        let textContainer = textContainers[pageIndex]
        let glyphRange = pageGlyphRange(at: pageIndex)

        if glyphRange.length > 0 {
            let padding: CGFloat = 5.0

            if isVerticalLayout {
                // 縦書き：グラフィックスコンテキストを回転して描画
                // NSLayoutManagerは縦書きテキストコンテナのグリフ位置を
                // 回転した座標系で返す：
                //   コンテナX軸 → 画面の上→下（行の進行方向）
                //   コンテナY軸 → 画面の右→左（列の進行方向）
                //
                // 変換：translate(docRect.maxX, docRect.minY) + rotate(+90°)
                // → コンテナ(x,y) → 画面(docRect.maxX - y, docRect.minY + x)

                // 1. 添付画像を一時的に隠してテキストのみ回転描画
                let hiddenAttachments = hideAttachments(in: glyphRange)

                NSGraphicsContext.current?.saveGraphicsState()

                let transform = NSAffineTransform()
                transform.translateX(by: scaledDocRect.maxX, yBy: scaledDocRect.minY)
                transform.rotate(byDegrees: 90)
                transform.concat()

                let textOrigin = NSPoint(x: -padding, y: -padding)
                layoutManager.drawBackground(forGlyphRange: glyphRange, at: textOrigin)
                layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: textOrigin)

                #if JEDIT_PRO
                // ルビ・傍点を親文字の右に重ね描き (縦書き)。
                // 属性が無い書類では enumerateAttribute が空ループになるだけで、
                // 印刷出力は従来と同一。
                RubyPrintRenderer.drawRubyAnnotations(
                    in: glyphRange,
                    layoutManager: layoutManager,
                    textOrigin: textOrigin,
                    isVertical: true)
                BoutenRenderer.drawBoutenAnnotations(
                    in: glyphRange,
                    layoutManager: layoutManager,
                    textOrigin: textOrigin,
                    isVertical: true)
                #endif

                NSGraphicsContext.current?.restoreGraphicsState()

                // 2. 添付画像を復元
                restoreAttachments(hiddenAttachments)

                // 3. 添付画像を回転なしで正しい向きに描画
                drawAttachmentsForVerticalLayout(glyphRange: glyphRange, padding: padding, docRect: scaledDocRect)
            } else {
                // 横書き：通常の描画
                let textOrigin = NSPoint(x: scaledDocRect.minX - padding, y: scaledDocRect.minY - padding)
                layoutManager.drawBackground(forGlyphRange: glyphRange, at: textOrigin)
                layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: textOrigin)

                #if JEDIT_PRO
                // ルビ・傍点を親文字の上に重ね描き (横書き)。
                // 属性が無い書類では enumerateAttribute が空ループになるだけで、
                // 印刷出力は従来と同一。
                RubyPrintRenderer.drawRubyAnnotations(
                    in: glyphRange,
                    layoutManager: layoutManager,
                    textOrigin: textOrigin,
                    isVertical: false)
                BoutenRenderer.drawBoutenAnnotations(
                    in: glyphRange,
                    layoutManager: layoutManager,
                    textOrigin: textOrigin,
                    isVertical: false)
                #endif
            }
        }

        // 行番号の描画を決定（アクセサリコントローラの設定に基づく）
        let effectiveLineNumberMode: LineNumberMode
        if let ctrl = accessoryController {
            switch ctrl.lineNumberOption {
            case 1:
                // "Print Line Numbers" → ウィンドウに行番号がない場合は .paragraph をデフォルトに
                effectiveLineNumberMode = (lineNumberMode != .none) ? lineNumberMode : .paragraph
            case 2:
                // "Don't Print Line Numbers"
                effectiveLineNumberMode = .none
            default:
                // "Same as Editing Window"
                effectiveLineNumberMode = lineNumberMode
            }
        } else {
            effectiveLineNumberMode = lineNumberMode
        }

        if effectiveLineNumberMode != .none {
            let lineNumberInfo = LineNumberDrawer.DrawingInfo(
                layoutManager: layoutManager,
                lineNumberMode: effectiveLineNumberMode,
                isVerticalLayout: isVerticalLayout,
                lineNumberFont: LineNumberDrawer.defaultFont,
                lineNumberColor: lineNumberColor,
                lineNumberRightMargin: LineNumberDrawer.defaultRightMargin,
                textContainerPadding: 5.0  // NSTextContainer.lineFragmentPadding
            )
            LineNumberDrawer.drawLineNumbers(info: lineNumberInfo, forPageNumber: pageIndex, in: scaledPageRect, docRect: scaledDocRect)
        }

        // スケール適用後の座標系はここまで。
        // ヘッダー・フッターは用紙上の物理サイズのまま描画する（余白と同じ扱い）。
        NSGraphicsContext.current?.restoreGraphicsState()

        // ヘッダーの描画（アクセサリコントローラの設定に基づく）
        let shouldDrawHeader = accessoryController?.printHeader ?? true
        if shouldDrawHeader {
            drawHeader(forPageNumber: pageIndex, in: pageRect, docRect: docRect)
        }

        // フッターの描画（アクセサリコントローラの設定に基づく）
        let shouldDrawFooter = accessoryController?.printFooter ?? true
        if shouldDrawFooter {
            drawFooter(forPageNumber: pageIndex, in: pageRect, docRect: docRect)
        }
    }

    // MARK: - Print Options Support

    /// テキスト全体を黒色に強制（"Black Chars and White Back" 用）
    private func forceBlackText() {
        guard let storage = printTextStorage else { return }
        let fullRange = NSRange(location: 0, length: storage.length)
        storage.jeditAddAttributes([.foregroundColor: NSColor.black], range: fullRange)
    }

    /// 不可視文字の表示を更新（アクセサリコントローラから呼ばれる）
    func updateInvisibleCharacterDisplay() {
        guard let lm = layoutManager as? InvisibleCharacterLayoutManager else { return }
        if let ctrl = accessoryController, !ctrl.printInvisibles {
            lm.invisibleCharacterOptions = .none
        } else {
            lm.invisibleCharacterOptions = originalInvisibleOptions
        }
    }

    // MARK: - Header/Footer Drawing

    private static let printDefaultFont = NSFont.systemFont(ofSize: 10)

    /// ヘッダー・フッター描画情報を作成
    private func headerFooterDrawingInfo() -> HeaderFooterParser.DrawingInfo {
        return HeaderFooterParser.DrawingInfo(
            headerAttributedString: headerAttributedString,
            footerAttributedString: footerAttributedString,
            headerColor: headerColor,
            footerColor: footerColor,
            defaultColor: .darkGray,
            defaultFont: PrintPageView.printDefaultFont,
            documentName: documentName,
            filePath: filePath,
            dateModified: dateModified,
            documentProperties: documentProperties,
            totalPages: numberOfPages
        )
    }

    private func drawHeader(forPageNumber pageNumber: Int, in pageRect: NSRect, docRect: NSRect) {
        HeaderFooterParser.drawHeader(info: headerFooterDrawingInfo(), forPageNumber: pageNumber, in: pageRect, docRect: docRect)
    }

    private func drawFooter(forPageNumber pageNumber: Int, in pageRect: NSRect, docRect: NSRect) {
        HeaderFooterParser.drawFooter(info: headerFooterDrawingInfo(), forPageNumber: pageNumber, in: pageRect, docRect: docRect)
    }

    // MARK: - Vertical Attachment Drawing

    /// 添付画像情報の保存用
    private struct HiddenAttachment {
        let charIndex: Int
        let attachment: NSTextAttachment
        let image: NSImage
    }

    /// 添付画像を一時的に隠す（drawGlyphsで描画されないようにする）
    private func hideAttachments(in glyphRange: NSRange) -> [HiddenAttachment] {
        guard let textStorage = layoutManager.textStorage else { return [] }
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard charRange.length > 0 else { return [] }

        var hidden: [HiddenAttachment] = []

        textStorage.enumerateAttribute(.attachment, in: charRange, options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }

            // イメージを取得して保存
            let image: NSImage?
            if let cell = attachment.attachmentCell as? NSCell {
                image = cell.image
            } else {
                image = attachment.image
            }
            guard let attachmentImage = image else { return }

            hidden.append(HiddenAttachment(charIndex: range.location, attachment: attachment, image: attachmentImage))

            // 透明1x1画像に置き換えて非表示にする
            let emptyImage = NSImage(size: attachmentImage.size)
            if let cell = attachment.attachmentCell as? NSCell {
                cell.image = emptyImage
            } else {
                attachment.image = emptyImage
            }
        }

        return hidden
    }

    /// 隠した添付画像を復元する
    private func restoreAttachments(_ hidden: [HiddenAttachment]) {
        for item in hidden {
            if let cell = item.attachment.attachmentCell as? NSCell {
                cell.image = item.image
            } else {
                item.attachment.image = item.image
            }
        }
    }

    /// 縦書き印刷時に添付画像を回転なしで正しい向きに描画する
    /// drawGlyphsの回転コンテキスト外で呼び出される（通常の画面座標系）
    private func drawAttachmentsForVerticalLayout(glyphRange: NSRange, padding: CGFloat, docRect: NSRect) {
        guard let textStorage = layoutManager.textStorage else { return }
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }

        textStorage.enumerateAttribute(.attachment, in: charRange, options: []) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }

            let image: NSImage?
            if let cell = attachment.attachmentCell as? NSCell {
                image = cell.image
            } else {
                image = attachment.image
            }
            guard let attachmentImage = image else { return }

            // テキストコンテナ座標系でのグリフ位置を取得
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: range.location)
            let lineFragmentRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let locationInLine = layoutManager.location(forGlyphAt: glyphIndex)
            let attachmentSize = layoutManager.attachmentSize(forGlyphAt: glyphIndex)

            // テキストコンテナ座標系での画像の配置を計算
            // locationInLine.x = 行方向（コンテナX軸）の先頭位置
            // locationInLine.y = 列方向（コンテナY軸）のベースライン位置（画像の下端）
            // 画像のコンテナY座標上端 = locationInLine.y - attachmentSize.height
            let containerX = lineFragmentRect.minX + locationInLine.x
            let containerY = lineFragmentRect.minY + (locationInLine.y - attachmentSize.height)

            // コンテナ座標から画面座標への変換
            // 回転変換: translate(docRect.maxX, docRect.minY) + rotate(+90°)
            // textOrigin = (-padding, -padding) → コンテナ原点が(-padding,-padding)にオフセット
            //
            // コンテナ座標(x,y) → 描画座標(x-padding, y-padding) → 回転後の画面座標:
            //   画面X = docRect.maxX - (y - padding)   [コンテナY → 画面Xは右から左]
            //   画面Y = docRect.minY + (x - padding)   [コンテナX → 画面Yは上から下]
            let screenX = docRect.maxX - (containerY + attachmentSize.height - padding)
            let screenY = docRect.minY + (containerX - padding)
            // 画面でのサイズ: コンテナのheight→画面のwidth, コンテナのwidth→画面のheight
            let screenWidth = attachmentSize.height
            let screenHeight = attachmentSize.width

            let drawRect = NSRect(
                x: screenX,
                y: screenY,
                width: screenWidth,
                height: screenHeight
            )

            attachmentImage.draw(in: drawRect,
                                 from: NSRect(origin: .zero, size: attachmentImage.size),
                                 operation: .sourceOver,
                                 fraction: 1.0,
                                 respectFlipped: true,
                                 hints: [.interpolation: NSImageInterpolation.high])
        }
    }
}
