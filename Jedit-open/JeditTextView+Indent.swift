//
//  JeditTextView+Indent.swift
//  Jedit-open
//
//  Created by 松本慧 on 2025/12/26.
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

extension JeditTextView {

    // MARK: - Tab Handling / Indent

    /// インデントに使う文字列を返す（スペースモードならスペース、それ以外はタブ）
    func indentString(for presetData: NewDocData) -> String {
        if presetData.format.tabWidthUnit == .spaces {
            let spaceCount = Int(presetData.format.tabWidthPoints)
            return String(repeating: " ", count: max(1, spaceCount))
        } else {
            return "\t"
        }
    }

    /// 選択範囲が複数行にまたがるかを判定
    func selectionSpansMultipleLines() -> Bool {
        guard let textStorage = textStorage else { return false }
        let range = selectedRange()
        guard range.length > 0 else { return false }
        let text = textStorage.string as NSString
        // 選択範囲内に改行が含まれていれば複数行
        // (行の一部だけの選択は 1 行扱い。タブで選択範囲を置き換える)
        let selectedText = text.substring(with: range)
        return selectedText.contains("\n") || selectedText.contains("\r")
            || selectedText.contains("\u{2028}") || selectedText.contains("\u{2029}")
    }

    /// タブキーが押されたときの処理
    /// 複数行選択中はインデント、それ以外はタブ/スペース挿入
    override func insertTab(_ sender: Any?) {
        // リッチテキストの表内では NSTextView 標準のセル移動に委ねる
        // (リテラルなタブを insertText で挿入すると typingAttributes が適用され、
        //  セルの NSTextTableBlock を持つ段落スタイルが失われて表の枠が壊れる)
        if isInRichTextTableAtCaret() {
            super.insertTab(sender)
            return
        }

        // 複数行選択中の場合はインデント動作
        if selectionSpansMultipleLines() {
            shiftRight(sender)
            return
        }

        // リッチテキストのリスト内では NSTextView 標準のリスト階層昇格に委ねる
        // (リテラルなタブを挿入してしまうとマーカー文字列を壊し、Return 時に
        //  マーカーが二重に挿入される等の不具合になる)
        if isInRichTextListAtCaret() {
            super.insertTab(sender)
            return
        }

        guard let windowController = window?.windowController as? EditorWindowController,
              let presetData = windowController.textDocument?.presetData else {
            super.insertTab(sender)
            return
        }

        let indent = indentString(for: presetData)
        insertText(indent, replacementRange: selectedRange())
    }

    /// Shift+Tab が押されたときの処理
    /// 複数行選択中はアンインデント
    override func insertBacktab(_ sender: Any?) {
        // リッチテキストの表内では NSTextView 標準のセル移動 (前のセルへ) に委ねる
        if isInRichTextTableAtCaret() {
            super.insertBacktab(sender)
            return
        }

        // リッチテキストのリスト内では NSTextView 標準のリスト階層降格に委ねる
        if isInRichTextListAtCaret() {
            super.insertBacktab(sender)
            return
        }
        shiftLeft(sender)
    }

    /// カーソル位置がリッチテキストの NSTextList を持つ段落内にあるか判定
    /// カーソル位置がリッチテキストの表 (NSTextTable) のセル内にあるか判定
    func isInRichTextTableAtCaret() -> Bool {
        guard !isPlainText, let textStorage = textStorage, textStorage.length > 0 else {
            return false
        }
        let loc = selectedRange().location
        let checkIndex = min(max(loc, 0), textStorage.length - 1)
        if let style = textStorage.attribute(.paragraphStyle, at: checkIndex, effectiveRange: nil) as? NSParagraphStyle {
            return style.textBlocks.contains { $0 is NSTextTableBlock }
        }
        return false
    }

    private func isInRichTextListAtCaret() -> Bool {
        guard !isPlainText, let textStorage = textStorage, textStorage.length > 0 else {
            return false
        }
        let loc = selectedRange().location
        let checkIndex = min(max(loc, 0), textStorage.length - 1)
        if let style = textStorage.attribute(.paragraphStyle, at: checkIndex, effectiveRange: nil) as? NSParagraphStyle,
           !style.textLists.isEmpty {
            return true
        }
        return false
    }

    /// 選択行をインデント（Shift Right / Cmd+]）
    @IBAction func shiftRight(_ sender: Any?) {
        guard let textStorage = textStorage else { return }
        let windowController = window?.windowController as? EditorWindowController
        let presetData = windowController?.textDocument?.presetData

        let indent: String
        if let presetData = presetData {
            indent = indentString(for: presetData)
        } else {
            indent = "\t"
        }

        let text = textStorage.string as NSString
        let range = selectedRange()
        let lineRange = text.lineRange(for: range)

        // 対象行の行頭位置を収集する。
        // 行全体を文字列として組み立て直して一括置換すると、置換範囲の属性が
        // 先頭文字の属性で均一化され、リッチテキストの書式・画像添付・ルビ等が
        // 失われるため、行頭への挿入だけを最小範囲の編集として行う。
        var lineStarts: [Int] = []
        text.enumerateSubstrings(in: lineRange, options: [.byLines, .substringNotRequired]) { _, _, enclosingRange, _ in
            lineStarts.append(enclosingRange.location)
        }
        guard !lineStarts.isEmpty else { return }

        // Undo 対応で各行頭にインデント文字列を挿入（後ろの行から処理して位置ずれを防ぐ）。
        // 複数レンジ編集はタイピング合体 (undo coalescing) と正しく統合されないため、
        // 前後で合体を切って各シフト操作を独立した Undo ステップにする。
        breakUndoCoalescing()
        let insertionRanges = lineStarts.map { NSValue(range: NSRange(location: $0, length: 0)) }
        let insertionStrings = Array(repeating: indent, count: lineStarts.count)
        if shouldChangeText(inRanges: insertionRanges, replacementStrings: insertionStrings) {
            textStorage.beginEditing()
            for lineStart in lineStarts.reversed() {
                textStorage.replaceCharacters(in: NSRange(location: lineStart, length: 0), with: indent)
            }
            textStorage.endEditing()
            didChangeText()
            breakUndoCoalescing()
            undoManager?.setActionName("Shift Right".localized)

            // 選択範囲を更新（インデントされた範囲全体を選択）
            let indentLen = (indent as NSString).length
            let newStart = range.location + indentLen
            let newLength = range.length + indentLen * (lineStarts.count - 1)
            setSelectedRange(NSRange(location: newStart, length: max(0, newLength)))
        }
    }

    /// 選択行をアンインデント（Shift Left / Cmd+[）
    @IBAction func shiftLeft(_ sender: Any?) {
        guard let textStorage = textStorage else { return }
        let windowController = window?.windowController as? EditorWindowController
        let presetData = windowController?.textDocument?.presetData

        let indent: String
        if let presetData = presetData {
            indent = indentString(for: presetData)
        } else {
            indent = "\t"
        }

        let text = textStorage.string as NSString
        let range = selectedRange()
        let lineRange = text.lineRange(for: range)

        // 各行頭から除去する範囲（インデント1レベル分）を収集する。
        // shiftRight 同様、行全体の組み立て直しはリッチテキストの属性を壊すため、
        // 行頭の空白の削除だけを最小範囲の編集として行う。
        var removalRanges: [NSRange] = []
        var removedFromFirstLine = 0
        var isFirstLine = true

        text.enumerateSubstrings(in: lineRange, options: [.byLines, .substringNotRequired]) { _, substringRange, _, _ in
            var removeLength = 0
            if indent == "\t" {
                // タブモード: 先頭のタブを1つ除去
                if substringRange.length > 0 && text.character(at: substringRange.location) == 0x09 {
                    removeLength = 1
                }
            } else {
                // スペースモード: 先頭のスペースをインデント幅分除去
                let maxRemove = (indent as NSString).length
                while removeLength < substringRange.length && removeLength < maxRemove
                        && text.character(at: substringRange.location + removeLength) == 0x20 {
                    removeLength += 1
                }
            }
            if removeLength > 0 {
                removalRanges.append(NSRange(location: substringRange.location, length: removeLength))
                if isFirstLine { removedFromFirstLine = removeLength }
            }
            isFirstLine = false
        }

        let totalRemoved = removalRanges.reduce(0) { $0 + $1.length }
        if totalRemoved == 0 { return }

        // Undo 対応で除去（後ろの行から処理して位置ずれを防ぐ）。
        // shiftRight 同様、前後で合体を切って各シフト操作を独立した Undo ステップにする。
        breakUndoCoalescing()
        let rangeValues = removalRanges.map { NSValue(range: $0) }
        let replacementStrings = Array(repeating: "", count: removalRanges.count)
        if shouldChangeText(inRanges: rangeValues, replacementStrings: replacementStrings) {
            textStorage.beginEditing()
            for removalRange in removalRanges.reversed() {
                textStorage.deleteCharacters(in: removalRange)
            }
            textStorage.endEditing()
            didChangeText()
            breakUndoCoalescing()
            undoManager?.setActionName("Shift Left".localized)

            // 選択範囲を更新
            let newStart = max(lineRange.location, range.location - removedFromFirstLine)
            let newLength = max(0, range.length - (totalRemoved - removedFromFirstLine))
            setSelectedRange(NSRange(location: newStart, length: newLength))
        }
    }

    // MARK: - Auto Indent

    /// 改行が挿入されたときの処理
    /// Shift+Return の場合は行セパレーター（U+2028）を挿入する。
    /// Auto Indent が有効な場合、現在の行の先頭の空白文字を新しい行にコピー
    /// プレーンテキストで Wrapped Line Indent が有効な場合、パラグラフスタイルも設定
    override func insertNewline(_ sender: Any?) {
        // Shift+Return の場合は行セパレーター（U+2028 Line Separator）を挿入
        if let event = NSApp.currentEvent, event.type == .keyDown,
           event.modifierFlags.contains(.shift) {
            insertLineBreak(sender)
            return
        }

        guard let windowController = window?.windowController as? EditorWindowController,
              let presetData = windowController.textDocument?.presetData,
              presetData.format.autoIndent else {
            // Auto Indent が無効な場合は通常の改行
            super.insertNewline(sender)
            return
        }

        // リッチテキストの表内では super に委譲する
        // （insertText() で改行を挿入すると typingAttributes が適用され、セルの
        //  NSTextTableBlock を持つ段落スタイルが失われて表の枠が壊れるため）
        if isInRichTextTableAtCaret() {
            super.insertNewline(sender)
            return
        }

        // リッチテキストでリスト内にいる場合は super に委譲する
        // （NSTextView のデフォルト動作がリストマーカーの継続を処理する。
        //  insertText() を使うと typingAttributes が適用され NSTextList が失われるため）
        if !isPlainText, let textStorage = textStorage {
            let loc = selectedRange().location
            if loc > 0 && loc <= textStorage.length {
                let checkIndex = min(loc, textStorage.length - 1)
                if let style = textStorage.attribute(.paragraphStyle, at: checkIndex, effectiveRange: nil) as? NSParagraphStyle,
                   !style.textLists.isEmpty {
                    super.insertNewline(sender)
                    return
                }
            }
        }

        // 現在のカーソル位置を取得
        let currentRange = selectedRange()

        // 現在の行の先頭のインデント文字列を取得
        let indentString = getLeadingIndent(at: currentRange.location)

        // 改行 + インデント文字列を挿入
        let newlineWithIndent = "\n" + indentString
        insertText(newlineWithIndent, replacementRange: currentRange)

        // プレーンテキストの場合のみ Wrapped Line Indent のパラグラフスタイルを適用
        if isPlainText {
            applyWrappedLineIndentStyle(
                indentString: indentString,
                presetData: presetData
            )
        }
    }

    /// Wrapped Line Indent のパラグラフスタイルを新しい行に適用（プレーンテキスト専用）
    /// - Parameters:
    ///   - indentString: Auto Indent でコピーされた空白文字列
    ///   - presetData: ドキュメントのプリセットデータ
    func applyWrappedLineIndentStyle(indentString: String, presetData: NewDocData) {
        guard let textStorage = textStorage else { return }

        // 現在のカーソル位置（改行 + インデント挿入後）
        let cursorLocation = selectedRange().location

        // 新しい行の開始位置を計算（カーソル位置 - インデント文字列の長さ）
        let newLineStart = cursorLocation - indentString.count

        // 範囲チェック：空のテキストや範囲外の場合は何もしない
        guard newLineStart >= 0, textStorage.length > 0, newLineStart < textStorage.length else { return }

        // 新しい行のパラグラフ範囲を取得
        let paragraphRange = (textStorage.string as NSString).paragraphRange(for: NSRange(location: newLineStart, length: 0))

        // インデント文字列の幅をポイントで計算
        let indentWidth = calculateIndentWidth(indentString: indentString, presetData: presetData)

        // 現在のパラグラフスタイルを取得または新規作成
        let existingStyle = textStorage.attribute(.paragraphStyle, at: newLineStart, effectiveRange: nil) as? NSParagraphStyle
        let newStyle = (existingStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()

        if presetData.format.indentWrappedLines {
            // Wrapped Line Indent がオンの場合
            // firstLineHeadIndent = 0
            // headIndent = インデント幅 + wrappedLineIndent
            newStyle.firstLineHeadIndent = 0
            newStyle.headIndent = indentWidth + presetData.format.wrappedLineIndent
        } else {
            // Wrapped Line Indent がオフの場合
            // firstLineHeadIndent = 0
            // headIndent = 0
            newStyle.firstLineHeadIndent = 0
            newStyle.headIndent = 0
        }

        // パラグラフスタイルを適用
        textStorage.addAttribute(.paragraphStyle, value: newStyle, range: paragraphRange)
    }

    /// インデント文字列の幅をポイントで計算
    /// - Parameters:
    ///   - indentString: 空白文字列（タブ、半角スペース、全角スペース）
    ///   - presetData: ドキュメントのプリセットデータ
    /// - Returns: インデント幅（ポイント）
    func calculateIndentWidth(indentString: String, presetData: NewDocData) -> CGFloat {
        var totalWidth: CGFloat = 0

        // フォントを取得
        let font = NSFont(name: presetData.fontAndColors.baseFontName, size: presetData.fontAndColors.baseFontSize)
            ?? NSFont.systemFont(ofSize: presetData.fontAndColors.baseFontSize)

        // タブ幅を取得
        let tabWidth: CGFloat
        if presetData.format.tabWidthUnit == .spaces {
            // スペースモードの場合、スペースの幅 × スペース数
            let spaceWidth = " ".size(withAttributes: [.font: font]).width
            tabWidth = spaceWidth * presetData.format.tabWidthPoints
        } else {
            // ポイントモードの場合、直接ポイント数を使用
            tabWidth = presetData.format.tabWidthPoints
        }

        // 各文字の幅を計算
        for char in indentString {
            switch char {
            case "\t":
                // タブ文字
                totalWidth += tabWidth
            case " ":
                // 半角スペース
                let spaceWidth = " ".size(withAttributes: [.font: font]).width
                totalWidth += spaceWidth
            case "\u{3000}":
                // 全角スペース
                let fullWidthSpaceWidth = "　".size(withAttributes: [.font: font]).width
                totalWidth += fullWidthSpaceWidth
            default:
                break
            }
        }

        return totalWidth
    }

    /// 指定位置の行の先頭にある空白文字（タブ、半角スペース、全角スペース）を取得
    /// - Parameter location: テキスト内の位置
    /// - Returns: 行の先頭の空白文字列
    func getLeadingIndent(at location: Int) -> String {
        guard let textStorage = textStorage else { return "" }
        let text = textStorage.string as NSString

        // 現在位置から行の先頭を探す
        var lineStart = location
        while lineStart > 0 {
            let prevChar = text.character(at: lineStart - 1)
            // 改行文字（\n, \r）を見つけたらそこで止める
            if prevChar == 0x0A || prevChar == 0x0D {
                break
            }
            lineStart -= 1
        }

        // 行の先頭から空白文字を収集
        var indentString = ""
        var pos = lineStart
        while pos < text.length && pos < location {
            let char = text.character(at: pos)
            // タブ (0x09), 半角スペース (0x20), 全角スペース (0x3000)
            if char == 0x09 || char == 0x20 || char == 0x3000 {
                indentString.append(Character(UnicodeScalar(char)!))
                pos += 1
            } else {
                // 空白以外の文字が出現したら終了
                break
            }
        }

        return indentString
    }
}
