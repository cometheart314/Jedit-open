//
//  NewDocData.swift
//  Jedit-open
//
//  Created by Claude on 2025/01/15.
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

// MARK: - NewDocData

struct NewDocData: Codable, Equatable {
    var view: ViewData
    var format: FormatData
    var fontAndColors: FontAndColorsData
    var pageLayout: PageLayoutData
    var headerFooter: HeaderFooterData
    var properties: PropertiesData
    var printInfo: PrintInfoData?
    var printOptions: PrintOptionsData?
    var writingGoal: WritingGoalData?
    var bookmarks: [BookmarkData]?

    // MARK: - ViewData

    struct ViewData: Codable, Equatable {
        var windowWidth: CGFloat
        var windowHeight: CGFloat
        var windowX: CGFloat
        var windowY: CGFloat
        var scale: CGFloat
        var lineNumberType: LineNumberType
        var rulerType: RulerType
        var showInspectorBar: Bool
        var showToolBar: Bool
        var pageMode: Bool
        var docWidthType: DocWidthType
        var fixedDocWidth: Int  // Fixed Width の文字数
        var showInvisibles: ShowInvisibles
        // 選択範囲とスクロール位置（ウィンドウを閉じる時に保存、開く時に復元）
        var selectedRangeLocation: Int?
        var selectedRangeLength: Int?
        var scrollPositionX: CGFloat?
        var scrollPositionY: CGFloat?
        // ツールバー項目のカスタマイズ状態
        var toolbarItemIdentifiers: [String]?
        // ツールバー表示モード（0: iconAndLabel, 1: iconOnly, 2: labelOnly）
        var toolbarDisplayMode: Int?
        // 編集ロック状態
        var preventEditing: Bool?

        enum LineNumberType: Int, Codable {
            case none = 0
            case logical = 1
            case physical = 2
        }

        enum RulerType: Int, Codable {
            case none = 0
            case point = 1
            case centimeter = 2
            case inch = 3
            case character = 4
        }

        enum DocWidthType: Int, Codable {
            case paperWidth = 0       // Follows Paper Width
            case windowWidth = 1      // Follows Window Width
            case noWrap = 2           // Don't Wrap Line
            case fixedWidth = 3       // Fixed Width (xx chars.)
        }

        struct ShowInvisibles: Codable, Equatable {
            var space: Bool
            var nonBreakingSpace: Bool
            var kanjiSpace: Bool
            var tab: Bool
            var lineSeparator: Bool
            /// 改行 (LF/CR) の表示。名前は歴史的経緯で paragraphBreak のまま（UI は「改行」）
            var paragraphBreak: Bool
            /// 段落区切り (U+2029) の表示
            var paragraphSeparator: Bool
            var pageBreak: Bool
            var verticalTab: Bool

            /// メンバーワイズイニシャライザ
            nonisolated init(space: Bool, nonBreakingSpace: Bool, kanjiSpace: Bool, tab: Bool,
                 lineSeparator: Bool, paragraphBreak: Bool, paragraphSeparator: Bool,
                 pageBreak: Bool, verticalTab: Bool) {
                self.space = space
                self.nonBreakingSpace = nonBreakingSpace
                self.kanjiSpace = kanjiSpace
                self.tab = tab
                self.lineSeparator = lineSeparator
                self.paragraphBreak = paragraphBreak
                self.paragraphSeparator = paragraphSeparator
                self.pageBreak = pageBreak
                self.verticalTab = verticalTab
            }

            private enum CodingKeys: String, CodingKey {
                case space, nonBreakingSpace, kanjiSpace, tab, lineSeparator,
                     paragraphBreak, paragraphSeparator, pageBreak, verticalTab
            }

            /// paragraphSeparator は後から追加した項目。それ以前に保存された設定・書類では
            /// 段落区切りを改行と同じ設定で表示していたので、paragraphBreak の値を引き継ぐ。
            nonisolated init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                space = try c.decode(Bool.self, forKey: .space)
                nonBreakingSpace = try c.decode(Bool.self, forKey: .nonBreakingSpace)
                kanjiSpace = try c.decode(Bool.self, forKey: .kanjiSpace)
                tab = try c.decode(Bool.self, forKey: .tab)
                lineSeparator = try c.decode(Bool.self, forKey: .lineSeparator)
                paragraphBreak = try c.decode(Bool.self, forKey: .paragraphBreak)
                paragraphSeparator = try c.decodeIfPresent(Bool.self, forKey: .paragraphSeparator) ?? paragraphBreak
                pageBreak = try c.decode(Bool.self, forKey: .pageBreak)
                verticalTab = try c.decode(Bool.self, forKey: .verticalTab)
            }

            nonisolated static var `default`: ShowInvisibles {
                ShowInvisibles(
                    space: false,
                    nonBreakingSpace: false,
                    kanjiSpace: false,
                    tab: false,
                    lineSeparator: false,
                    paragraphBreak: false,
                    paragraphSeparator: false,
                    pageBreak: false,
                    verticalTab: false
                )
            }

            /// 全ての不可視文字を表示する設定
            static var all: ShowInvisibles {
                ShowInvisibles(
                    space: true,
                    nonBreakingSpace: true,
                    kanjiSpace: true,
                    tab: true,
                    lineSeparator: true,
                    paragraphBreak: true,
                    paragraphSeparator: true,
                    pageBreak: true,
                    verticalTab: true
                )
            }

            /// 全ての不可視文字を非表示にする設定
            static var none: ShowInvisibles {
                ShowInvisibles(
                    space: false,
                    nonBreakingSpace: false,
                    kanjiSpace: false,
                    tab: false,
                    lineSeparator: false,
                    paragraphBreak: false,
                    paragraphSeparator: false,
                    pageBreak: false,
                    verticalTab: false
                )
            }

            /// InvisibleCharacterOptionsへの変換
            func toInvisibleCharacterOptions() -> InvisibleCharacterOptions {
                var options: InvisibleCharacterOptions = []
                if space { options.insert(.spaceCharacter) }
                if nonBreakingSpace { options.insert(.nonBreakingSpace) }
                if kanjiSpace { options.insert(.fullWidthSpaceCharacter) }
                if tab { options.insert(.tabCharacter) }
                if lineSeparator { options.insert(.lineSeparator) }
                if paragraphBreak { options.insert(.returnCharacter) }
                if paragraphSeparator { options.insert(.paragraphSeparator) }
                if pageBreak { options.insert(.pageBreak) }
                if verticalTab { options.insert(.verticalTab) }
                return options
            }

            /// InvisibleCharacterOptionsからの変換
            init(from options: InvisibleCharacterOptions) {
                self.space = options.contains(.spaceCharacter)
                self.nonBreakingSpace = options.contains(.nonBreakingSpace)
                self.kanjiSpace = options.contains(.fullWidthSpaceCharacter)
                self.tab = options.contains(.tabCharacter)
                self.lineSeparator = options.contains(.lineSeparator)
                self.paragraphBreak = options.contains(.returnCharacter)
                self.paragraphSeparator = options.contains(.paragraphSeparator)
                self.pageBreak = options.contains(.pageBreak)
                self.verticalTab = options.contains(.verticalTab)
            }
        }

        nonisolated static var `default`: ViewData {
            ViewData(
                windowWidth: 800,
                windowHeight: 600,
                windowX: 100,
                windowY: 100,
                scale: 1.0,
                lineNumberType: .logical,
                rulerType: .character,
                showInspectorBar: true,
                showToolBar: true,
                pageMode: false,
                docWidthType: .windowWidth,
                fixedDocWidth: 80,
                showInvisibles: .default,
                selectedRangeLocation: nil,
                selectedRangeLength: nil,
                scrollPositionX: nil,
                scrollPositionY: nil
            )
        }
    }

    // MARK: - FormatData

    struct FormatData: Codable, Equatable {
        var newDocNameType: NewDocNameType
        var richText: Bool
        var fileExtension: String  // ファイル拡張子（plain text: "txt", rich text: ""）
        var textEncoding: String.Encoding.RawValue
        var lineEndingType: LineEndingType
        var bom: Bool
        var editingDirection: EditingDirection
        var tabWidthPoints: CGFloat  // タブ幅（ポイント単位で内部保存）
        var tabWidthUnit: TabWidthUnit  // タブ幅の表示単位
        var lineHeightMultiple: CGFloat  // 行の高さの倍率（times）
        var lineHeightMinimum: CGFloat  // 最小行高（points）
        var lineHeightMaximum: CGFloat  // 最大行高（points）
        var interLineSpacing: CGFloat
        var paragraphSpacingBefore: CGFloat
        var paragraphSpacingAfter: CGFloat
        var autoIndent: Bool
        var indentWrappedLines: Bool  // Indent wrapped lines of Plain Text チェックボックス
        var wrappedLineIndent: CGFloat
        var wordWrappingType: WordWrappingType
        var targetSizeType: TargetSizeType  // Target Size の種類
        var minTargetSize: Int
        var maxTargetSize: Int

        enum NewDocNameType: Int, Codable {
            case untitled = 0             // Untitled #
            case dateTime = 1             // YYYY-MM-DD hhmmss
            case dateWithSerial = 2       // YYYY-MM-DD-###
            case systemShortDate = 3      // System Short Date #
            case systemLongDate = 4       // System Long Date #
            case preferencesDate = 5      // Preferences General Date #
        }

        enum LineEndingType: Int, Codable {
            case lf = 0      // Unix/macOS
            case cr = 1      // Classic Mac
            case crlf = 2    // Windows
        }

        enum EditingDirection: Int, Codable {
            case leftToRight = 0
            case rightToLeft = 1
        }

        enum WordWrappingType: Int, Codable {
            case systemDefault = 0
            case japaneseWordwrap = 1
            case dontWordwrap = 2
        }

        enum TabWidthUnit: Int, Codable {
            case points = 0
            case spaces = 1
        }

        enum TargetSizeType: Int, Codable {
            case none = 0
            case characters = 1
            case visibleChars = 2
            case words = 3
            case rows = 4
            case paragraphs = 5
        }

        // MARK: - Custom Decoder（後方互換性のため）

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let def = FormatData.default

            // 全フィールドを decodeIfPresent + デフォルト値フォールバックで読む。
            // 1 つのフィールドが欠落/型変更/enum 値追加で壊れても、そのフィールドだけ
            // デフォルトに落として残りのプリセット設定を保持する（将来のスキーマ変更で
            // 全ユーザープリセットが消えるのを防ぐ）。
            newDocNameType = (try? container.decodeIfPresent(NewDocNameType.self, forKey: .newDocNameType)) ?? def.newDocNameType
            richText = (try? container.decodeIfPresent(Bool.self, forKey: .richText)) ?? def.richText
            fileExtension = (try? container.decodeIfPresent(String.self, forKey: .fileExtension)) ?? def.fileExtension
            textEncoding = (try? container.decodeIfPresent(String.Encoding.RawValue.self, forKey: .textEncoding)) ?? def.textEncoding
            lineEndingType = (try? container.decodeIfPresent(LineEndingType.self, forKey: .lineEndingType)) ?? def.lineEndingType
            bom = (try? container.decodeIfPresent(Bool.self, forKey: .bom)) ?? def.bom
            editingDirection = (try? container.decodeIfPresent(EditingDirection.self, forKey: .editingDirection)) ?? def.editingDirection
            tabWidthPoints = (try? container.decodeIfPresent(CGFloat.self, forKey: .tabWidthPoints)) ?? def.tabWidthPoints
            tabWidthUnit = (try? container.decodeIfPresent(TabWidthUnit.self, forKey: .tabWidthUnit)) ?? def.tabWidthUnit
            lineHeightMultiple = (try? container.decodeIfPresent(CGFloat.self, forKey: .lineHeightMultiple)) ?? def.lineHeightMultiple
            lineHeightMinimum = (try? container.decodeIfPresent(CGFloat.self, forKey: .lineHeightMinimum)) ?? def.lineHeightMinimum
            lineHeightMaximum = (try? container.decodeIfPresent(CGFloat.self, forKey: .lineHeightMaximum)) ?? def.lineHeightMaximum
            interLineSpacing = (try? container.decodeIfPresent(CGFloat.self, forKey: .interLineSpacing)) ?? def.interLineSpacing
            paragraphSpacingBefore = (try? container.decodeIfPresent(CGFloat.self, forKey: .paragraphSpacingBefore)) ?? def.paragraphSpacingBefore
            paragraphSpacingAfter = (try? container.decodeIfPresent(CGFloat.self, forKey: .paragraphSpacingAfter)) ?? def.paragraphSpacingAfter
            autoIndent = (try? container.decodeIfPresent(Bool.self, forKey: .autoIndent)) ?? def.autoIndent
            indentWrappedLines = (try? container.decodeIfPresent(Bool.self, forKey: .indentWrappedLines)) ?? def.indentWrappedLines
            wrappedLineIndent = (try? container.decodeIfPresent(CGFloat.self, forKey: .wrappedLineIndent)) ?? def.wrappedLineIndent
            wordWrappingType = (try? container.decodeIfPresent(WordWrappingType.self, forKey: .wordWrappingType)) ?? def.wordWrappingType
            targetSizeType = (try? container.decodeIfPresent(TargetSizeType.self, forKey: .targetSizeType)) ?? def.targetSizeType
            minTargetSize = (try? container.decodeIfPresent(Int.self, forKey: .minTargetSize)) ?? def.minTargetSize
            maxTargetSize = (try? container.decodeIfPresent(Int.self, forKey: .maxTargetSize)) ?? def.maxTargetSize
        }

        private enum CodingKeys: String, CodingKey {
            case newDocNameType, richText, fileExtension, textEncoding, lineEndingType, bom
            case editingDirection, tabWidthPoints, tabWidthUnit
            case lineHeightMultiple, lineHeightMinimum, lineHeightMaximum
            case interLineSpacing, paragraphSpacingBefore, paragraphSpacingAfter
            case autoIndent, indentWrappedLines, wrappedLineIndent, wordWrappingType
            case targetSizeType, minTargetSize, maxTargetSize
        }

        // MARK: - Memberwise Initializer

        nonisolated init(
            newDocNameType: NewDocNameType,
            richText: Bool,
            fileExtension: String,
            textEncoding: String.Encoding.RawValue,
            lineEndingType: LineEndingType,
            bom: Bool,
            editingDirection: EditingDirection,
            tabWidthPoints: CGFloat,
            tabWidthUnit: TabWidthUnit,
            lineHeightMultiple: CGFloat,
            lineHeightMinimum: CGFloat,
            lineHeightMaximum: CGFloat,
            interLineSpacing: CGFloat,
            paragraphSpacingBefore: CGFloat,
            paragraphSpacingAfter: CGFloat,
            autoIndent: Bool,
            indentWrappedLines: Bool,
            wrappedLineIndent: CGFloat,
            wordWrappingType: WordWrappingType,
            targetSizeType: TargetSizeType,
            minTargetSize: Int,
            maxTargetSize: Int
        ) {
            self.newDocNameType = newDocNameType
            self.richText = richText
            self.fileExtension = fileExtension
            self.textEncoding = textEncoding
            self.lineEndingType = lineEndingType
            self.bom = bom
            self.editingDirection = editingDirection
            self.tabWidthPoints = tabWidthPoints
            self.tabWidthUnit = tabWidthUnit
            self.lineHeightMultiple = lineHeightMultiple
            self.lineHeightMinimum = lineHeightMinimum
            self.lineHeightMaximum = lineHeightMaximum
            self.interLineSpacing = interLineSpacing
            self.paragraphSpacingBefore = paragraphSpacingBefore
            self.paragraphSpacingAfter = paragraphSpacingAfter
            self.autoIndent = autoIndent
            self.indentWrappedLines = indentWrappedLines
            self.wrappedLineIndent = wrappedLineIndent
            self.wordWrappingType = wordWrappingType
            self.targetSizeType = targetSizeType
            self.minTargetSize = minTargetSize
            self.maxTargetSize = maxTargetSize
        }

        nonisolated static var `default`: FormatData {
            FormatData(
                newDocNameType: .untitled,
                richText: true,
                fileExtension: "",
                textEncoding: String.Encoding.utf8.rawValue,
                lineEndingType: .lf,
                bom: false,
                editingDirection: .leftToRight,
                tabWidthPoints: 32.0,  // 約4スペース分（8pt/スペース × 4）
                tabWidthUnit: .points,
                lineHeightMultiple: 1.0,
                lineHeightMinimum: 0,
                lineHeightMaximum: 0,
                interLineSpacing: 0,
                paragraphSpacingBefore: 0,
                paragraphSpacingAfter: 0,
                autoIndent: true,
                indentWrappedLines: false,
                wrappedLineIndent: 0,
                wordWrappingType: .systemDefault,
                targetSizeType: .none,
                minTargetSize: 0,
                maxTargetSize: 1000
            )
        }

        static var plainText: FormatData {
            var data = FormatData.default
            data.richText = false
            data.fileExtension = "txt"
            return data
        }
    }

    // MARK: - FontAndColorsData

    struct FontAndColorsData: Codable, Equatable {
        var baseFontSize: CGFloat
        var baseFontName: String
        var colors: Colors

        struct Colors: Codable, Equatable {
            var character: CodableColor
            var background: CodableColor
            var invisible: CodableColor
            var caret: CodableColor
            var highlight: CodableColor
            var lineNumber: CodableColor
            var lineNumberBackground: CodableColor
            var header: CodableColor
            var footer: CodableColor

            nonisolated static var `default`: Colors {
                Colors(
                    character: CodableColor(.textColor),
                    background: CodableColor(.textBackgroundColor),
                    invisible: CodableColor(.tertiaryLabelColor),
                    caret: CodableColor(.textColor),
                    highlight: CodableColor(.selectedTextBackgroundColor),
                    lineNumber: CodableColor(.secondaryLabelColor),
                    lineNumberBackground: CodableColor(.controlBackgroundColor),
                    header: CodableColor(.textColor),
                    footer: CodableColor(.textColor)
                )
            }
        }

        nonisolated static var `default`: FontAndColorsData {
            FontAndColorsData(
                baseFontSize: 14.0,
                baseFontName: NSFont.systemFont(ofSize: 14).fontName,
                colors: .default
            )
        }
    }

    // MARK: - PageLayoutData

    struct PageLayoutData: Codable, Equatable {
        /// 上マージン（ポイント単位で保持）
        var topMarginPoints: CGFloat
        /// 左マージン（ポイント単位で保持）
        var leftMarginPoints: CGFloat
        /// 右マージン（ポイント単位で保持）
        var rightMarginPoints: CGFloat
        /// 下マージン（ポイント単位で保持）
        var bottomMarginPoints: CGFloat
        /// 印刷スケール（100% = 1.0）
        var printScale: CGFloat

        /// 表示用のマージン単位（保存されない、UI表示用のみ）
        enum MarginUnit: Int {
            case centimeter = 0
            case inch = 1
            case point = 2

            /// ポイントから指定単位に変換
            func fromPoints(_ points: CGFloat) -> CGFloat {
                switch self {
                case .centimeter:
                    return points / 28.3465  // 1cm = 28.3465pt
                case .inch:
                    return points / 72.0     // 1inch = 72pt
                case .point:
                    return points
                }
            }

            /// 指定単位からポイントに変換
            func toPoints(_ value: CGFloat) -> CGFloat {
                switch self {
                case .centimeter:
                    return value * 28.3465
                case .inch:
                    return value * 72.0
                case .point:
                    return value
                }
            }
        }

        nonisolated static var `default`: PageLayoutData {
            PageLayoutData(
                topMarginPoints: 90.0,      // 上下マージン 90pt
                leftMarginPoints: 72.0,     // 左右マージン 72pt
                rightMarginPoints: 72.0,
                bottomMarginPoints: 90.0,
                printScale: 1.0             // 100%
            )
        }
    }

    // MARK: - HeaderFooterData

    struct HeaderFooterData: Codable, Equatable {
        /// ヘッダーのRTFデータ（attributedStringを保存）
        var headerRTFData: Data?
        /// フッターのRTFデータ（attributedStringを保存）
        var footerRTFData: Data?

        nonisolated static var `default`: HeaderFooterData {
            HeaderFooterData(
                headerRTFData: defaultHeaderRTFData(),
                footerRTFData: defaultFooterRTFData()
            )
        }

        /// デフォルトのヘッダー: "%name" 左寄せ
        private nonisolated static func defaultHeaderRTFData() -> Data? {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .left
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .paragraphStyle: paragraphStyle
            ]
            let attrString = NSAttributedString(string: "%name", attributes: attributes)
            return rtfData(from: attrString)
        }

        /// デフォルトのフッター: "%page/%total" 中央寄せ
        private nonisolated static func defaultFooterRTFData() -> Data? {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .paragraphStyle: paragraphStyle
            ]
            let attrString = NSAttributedString(string: "%page/%total", attributes: attributes)
            return rtfData(from: attrString)
        }

        /// NSAttributedStringからRTFDataを作成
        nonisolated static func rtfData(from attributedString: NSAttributedString) -> Data? {
            let range = NSRange(location: 0, length: attributedString.length)
            return try? attributedString.data(
                from: range,
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
        }

        /// RTFDataからNSAttributedStringを作成
        static func attributedString(from rtfData: Data?) -> NSAttributedString {
            guard let data = rtfData else {
                return NSAttributedString()
            }
            return (try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            )) ?? NSAttributedString()
        }
    }

    // MARK: - PropertiesData

    struct PropertiesData: Codable, Equatable {
        var author: String
        var company: String
        var copyright: String
        var title: String
        var subject: String
        var keywords: String
        var comment: String

        nonisolated static var `default`: PropertiesData {
            PropertiesData(
                author: "",
                company: "",
                copyright: "",
                title: "",
                subject: "",
                keywords: "",
                comment: ""
            )
        }
    }

    // MARK: - PrintInfoData

    /// NSPrintInfo の設定を保存するためのデータ構造
    struct PrintInfoData: Codable, Equatable {
        /// 用紙サイズの幅（ポイント）
        var paperWidth: CGFloat
        /// 用紙サイズの高さ（ポイント）
        var paperHeight: CGFloat
        /// 用紙の向き（0: portrait, 1: landscape）
        var orientation: Int
        /// 上マージン（ポイント）
        var topMargin: CGFloat
        /// 左マージン（ポイント）
        var leftMargin: CGFloat
        /// 右マージン（ポイント）
        var rightMargin: CGFloat
        /// 下マージン（ポイント）
        var bottomMargin: CGFloat
        /// スケーリング係数（1.0 = 100%）
        var scalingFactor: CGFloat
        /// 水平方向のセンタリング
        var horizontallyCentered: Bool
        /// 垂直方向のセンタリング
        var verticallyCentered: Bool
        /// 用紙名（例: "A4", "Letter"）
        var paperName: String?
        /// プリンター名
        var printerName: String?

        /// NSPrintInfo から PrintInfoData を作成
        nonisolated init(from printInfo: NSPrintInfo) {
            self.paperWidth = printInfo.paperSize.width
            self.paperHeight = printInfo.paperSize.height
            self.orientation = printInfo.orientation.rawValue
            self.topMargin = printInfo.topMargin
            self.leftMargin = printInfo.leftMargin
            self.rightMargin = printInfo.rightMargin
            self.bottomMargin = printInfo.bottomMargin
            self.scalingFactor = printInfo.scalingFactor
            self.horizontallyCentered = printInfo.isHorizontallyCentered
            self.verticallyCentered = printInfo.isVerticallyCentered
            self.paperName = printInfo.paperName?.rawValue
            self.printerName = printInfo.printer.name
        }

        /// メンバーワイズイニシャライザ
        init(
            paperWidth: CGFloat,
            paperHeight: CGFloat,
            orientation: Int,
            topMargin: CGFloat,
            leftMargin: CGFloat,
            rightMargin: CGFloat,
            bottomMargin: CGFloat,
            scalingFactor: CGFloat,
            horizontallyCentered: Bool,
            verticallyCentered: Bool,
            paperName: String?,
            printerName: String?
        ) {
            self.paperWidth = paperWidth
            self.paperHeight = paperHeight
            self.orientation = orientation
            self.topMargin = topMargin
            self.leftMargin = leftMargin
            self.rightMargin = rightMargin
            self.bottomMargin = bottomMargin
            self.scalingFactor = scalingFactor
            self.horizontallyCentered = horizontallyCentered
            self.verticallyCentered = verticallyCentered
            self.paperName = paperName
            self.printerName = printerName
        }

        /// PrintInfoData を NSPrintInfo に適用
        func apply(to printInfo: NSPrintInfo) {
            // 先に orientation を設定する。
            // NSPrintInfo.orientation の setter は paperSize を向きに合わせて swap するため、
            // paperSize を先にセットしてから orientation を設定すると、保存時の向きと
            // 違う orientation がたまたま stale として残っていた場合に paperSize が
            // 逆向きに swap されてしまう（保存→再オープンで landscape が portrait に戻る）。
            if let orientation = NSPrintInfo.PaperOrientation(rawValue: orientation) {
                printInfo.orientation = orientation
            }
            printInfo.paperSize = NSSize(width: paperWidth, height: paperHeight)
            printInfo.topMargin = topMargin
            printInfo.leftMargin = leftMargin
            printInfo.rightMargin = rightMargin
            printInfo.bottomMargin = bottomMargin
            printInfo.scalingFactor = scalingFactor
            printInfo.isHorizontallyCentered = horizontallyCentered
            printInfo.isVerticallyCentered = verticallyCentered
            if let paperName = paperName {
                printInfo.paperName = NSPrinter.PaperName(rawValue: paperName)
            }
            // プリンターの設定はセキュリティ上の理由と可用性のため、復元しない
            // （プリンターが存在しない場合にエラーになる可能性がある）
        }

        nonisolated static var `default`: PrintInfoData {
            // システムのデフォルト PrintInfo から作成
            PrintInfoData(from: NSPrintInfo.shared)
        }
    }

    // MARK: - PrintOptionsData

    /// 印刷パネルのアクセサリオプションを保存するためのデータ構造
    struct PrintOptionsData: Codable, Equatable {
        /// 行番号オプション（0: Same as Editing Window, 1: Print Line Numbers, 2: Don't Print Line Numbers）
        var lineNumberOption: Int
        /// カラーオプション（0: Same as Editing Window, 1: Don't Print Background Color, 2: Black Chars and White Back）
        var colorOption: Int
        /// ヘッダーを印刷する
        var printHeader: Bool
        /// フッターを印刷する
        var printFooter: Bool
        /// 不可視文字を印刷する
        var printInvisibles: Bool

        nonisolated static var `default`: PrintOptionsData {
            PrintOptionsData(
                lineNumberOption: 0,
                colorOption: 0,
                printHeader: true,
                printFooter: true,
                printInvisibles: false
            )
        }
    }

    // MARK: - WritingGoalData

    /// 執筆目標を保存するためのデータ構造
    struct WritingGoalData: Codable, Equatable {
        /// 目標数（0 = 無効）
        var targetCount: Int
        /// カウント方法（0: Unicode文字数, 1: 原稿用紙換算（400字詰め））
        var countMethod: Int

        nonisolated static var `default`: WritingGoalData {
            WritingGoalData(targetCount: 0, countMethod: 0)
        }
    }

    // MARK: - Default Instances

    nonisolated static var `default`: NewDocData {
        NewDocData(
            view: .default,
            format: .default,
            fontAndColors: .default,
            pageLayout: .default,
            headerFooter: .default,
            properties: .default,
            printInfo: nil,  // 新規ドキュメントはシステムのデフォルトを使用
            printOptions: nil,  // デフォルトの印刷オプションを使用
            writingGoal: nil,  // 執筆目標なし
            bookmarks: nil  // ブックマークなし
        )
    }

    static var plainText: NewDocData {
        var data = NewDocData.default
        data.format = .plainText
        data.view.showToolBar = false
        data.view.showInspectorBar = false
        data.view.docWidthType = .windowWidth
        return data
    }

    static var richText: NewDocData {
        NewDocData.default
    }
}

// MARK: - CodableColor

struct CodableColor: Codable, Equatable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat
    var alpha: CGFloat
    /// システムカラー名（動的カラー対応用）
    var systemColorName: String?

    /// サポートするシステムカラーのマッピング
    private nonisolated static let systemColors: [String: NSColor] = [
        "textColor": .textColor,
        "textBackgroundColor": .textBackgroundColor,
        "labelColor": .labelColor,
        "secondaryLabelColor": .secondaryLabelColor,
        "tertiaryLabelColor": .tertiaryLabelColor,
        "quaternaryLabelColor": .quaternaryLabelColor,
        "controlBackgroundColor": .controlBackgroundColor,
        "selectedTextBackgroundColor": .selectedTextBackgroundColor,
        "windowBackgroundColor": .windowBackgroundColor
    ]

    nonisolated init(_ color: NSColor) {
        // システムカラーかどうかチェック
        self.systemColorName = Self.systemColors.first { $0.value == color }?.key

        let converted = color.usingColorSpace(.sRGB) ?? color
        self.red = converted.redComponent
        self.green = converted.greenComponent
        self.blue = converted.blueComponent
        self.alpha = converted.alphaComponent
    }

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        self.systemColorName = nil
    }

    var nsColor: NSColor {
        // システムカラー名が保存されていれば動的カラーを返す
        if let name = systemColorName, let systemColor = Self.systemColors[name] {
            return systemColor
        }
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// 動的カラーかどうか
    var isDynamic: Bool {
        systemColorName != nil
    }
}

// MARK: - Default Paragraph Style

extension NewDocData.FormatData {
    /// 段落スタイルに使うタブ幅。スペースモードではタブ幅はデフォルト値を使用する。
    var effectiveTabWidthPoints: CGFloat {
        tabWidthUnit == .points ? tabWidthPoints : 28.0
    }

    /// 書類の基本の段落スタイル (タブ幅・行間・段落間隔)。
    /// プレーンテキストでは読み込み時 (Document) と表示時 (EditorWindowController) の
    /// 両方で当てる。同じ値になるので、表示時は本文に触らずに済む。
    var defaultParagraphStyle: NSMutableParagraphStyle {
        NSMutableParagraphStyle.jeditDefault(
            tabWidthPoints: effectiveTabWidthPoints,
            interLineSpacing: interLineSpacing,
            paragraphSpacingBefore: paragraphSpacingBefore,
            paragraphSpacingAfter: paragraphSpacingAfter,
            lineHeightMultiple: lineHeightMultiple,
            lineHeightMinimum: lineHeightMinimum,
            lineHeightMaximum: lineHeightMaximum)
    }
}

extension NSMutableParagraphStyle {
    /// 書類の基本の段落スタイルを作る
    static func jeditDefault(
        tabWidthPoints: CGFloat,
        interLineSpacing: CGFloat,
        paragraphSpacingBefore: CGFloat,
        paragraphSpacingAfter: CGFloat,
        lineHeightMultiple: CGFloat,
        lineHeightMinimum: CGFloat,
        lineHeightMaximum: CGFloat
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.defaultTabInterval = tabWidthPoints
        // タブストップをクリア（defaultTabIntervalを使用するため）
        style.tabStops = []
        // 行の高さの倍率
        style.lineHeightMultiple = lineHeightMultiple
        // 最小・最大行高
        style.minimumLineHeight = lineHeightMinimum
        style.maximumLineHeight = lineHeightMaximum
        // 行間（行の高さの倍率ではなく、追加の間隔）
        style.lineSpacing = interLineSpacing
        // 段落前後の間隔
        style.paragraphSpacingBefore = paragraphSpacingBefore
        style.paragraphSpacing = paragraphSpacingAfter
        return style
    }
}
