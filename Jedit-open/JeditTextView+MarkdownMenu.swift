//
//  JeditTextView+MarkdownMenu.swift
//  Jedit-open
//
//  Markdown のソースを編集しているときに、コンテキストメニューから
//  主要な Markdown 記法 (見出し・強調・リスト・リンク等) を入れる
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

    // MARK: - 判定

    /// Markdown のソースを編集中か
    /// (拡張子または UTI が Markdown の書類を、プレーンテキスト表示で編集している)
    var isEditingMarkdownSource: Bool {
        guard isEditable,
              let windowController = window?.windowController as? EditorWindowController,
              let document = windowController.textDocument else { return false }
        return document.isMarkdownSource
    }

    // MARK: - メニュー

    /// 記法の種類 (メニュー項目の tag に入れる)
    private enum MarkdownTag: Int {
        case heading1 = 1, heading2, heading3, heading4, heading5, heading6
        case bold = 20, italic, strikethrough, inlineCode
        case bulletList = 40, numberedList, taskList, blockquote
        case codeBlock = 60, horizontalRule, table
        case link = 80, image
    }

    /// コンテキストメニュー用の「Markdown」サブメニュー項目を作る
    func createMarkdownContextMenuItem() -> NSMenuItem {
        let submenu = NSMenu(title: "Markdown")

        func add(_ title: String, _ tag: MarkdownTag) {
            let item = NSMenuItem(title: title.localized,
                                  action: #selector(applyMarkdownSyntax(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = tag.rawValue
            submenu.addItem(item)
        }

        add("Heading 1", .heading1)
        add("Heading 2", .heading2)
        add("Heading 3", .heading3)
        add("Heading 4", .heading4)
        add("Heading 5", .heading5)
        add("Heading 6", .heading6)
        submenu.addItem(.separator())
        add("Bold", .bold)
        add("Italic", .italic)
        add("Strikethrough", .strikethrough)
        add("Inline Code", .inlineCode)
        submenu.addItem(.separator())
        add("Bulleted List", .bulletList)
        add("Numbered List", .numberedList)
        add("Task List", .taskList)
        add("Blockquote", .blockquote)
        submenu.addItem(.separator())
        add("Code Block", .codeBlock)
        add("Horizontal Rule", .horizontalRule)
        add("Table", .table)
        submenu.addItem(.separator())
        add("Link", .link)
        add("Image", .image)

        let item = NSMenuItem(title: "Markdown", action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    // MARK: - アクション

    @objc func applyMarkdownSyntax(_ sender: NSMenuItem) {
        guard let tag = MarkdownTag(rawValue: sender.tag) else { return }
        switch tag {
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
            applyMarkdownHeading(level: tag.rawValue, actionName: sender.title)
        case .bold:
            toggleMarkdownInline(marker: "**", actionName: sender.title)
        case .italic:
            toggleMarkdownInline(marker: "*", actionName: sender.title)
        case .strikethrough:
            toggleMarkdownInline(marker: "~~", actionName: sender.title)
        case .inlineCode:
            toggleMarkdownInline(marker: "`", actionName: sender.title)
        case .bulletList:
            toggleMarkdownLinePrefix(pattern: "^[-*+] (?!\\[[ xX]\\] )", make: { _ in "- " }, actionName: sender.title)
        case .numberedList:
            toggleMarkdownLinePrefix(pattern: "^\\d+\\. ", make: { "\($0 + 1). " }, actionName: sender.title)
        case .taskList:
            toggleMarkdownLinePrefix(pattern: "^[-*+] \\[[ xX]\\] ", make: { _ in "- [ ] " }, actionName: sender.title)
        case .blockquote:
            toggleMarkdownLinePrefix(pattern: "^> ?", make: { _ in "> " }, actionName: sender.title)
        case .codeBlock:
            wrapMarkdownCodeBlock(actionName: sender.title)
        case .horizontalRule:
            insertMarkdownBlock("---", selectRange: nil, actionName: sender.title)
        case .table:
            let header = "Header".localized
            let cell = "Cell".localized
            let table = "| \(header) | \(header) |\n| --- | --- |\n| \(cell) | \(cell) |"
            // 最初の見出しを選択状態にしてすぐ書き換えられるようにする
            insertMarkdownBlock(table, selectRange: NSRange(location: 2, length: (header as NSString).length),
                                actionName: sender.title)
        case .link:
            insertMarkdownLink(isImage: false, actionName: sender.title)
        case .image:
            insertMarkdownLink(isImage: true, actionName: sender.title)
        }
    }

    // MARK: - 置換の共通処理

    /// range を string で置き換え、置換後の文字列内の selection (相対位置) を選択する。Undo 可能
    private func replaceMarkdown(_ range: NSRange, with string: String,
                                 selecting selection: NSRange, actionName: String) -> Bool {
        guard let textStorage = textStorage,
              shouldChangeText(in: range, replacementString: string) else { return false }
        textStorage.beginEditing()
        textStorage.replaceCharacters(in: range, with: string)
        textStorage.endEditing()
        didChangeText()
        undoManager?.setActionName(actionName)
        setSelectedRange(NSRange(location: range.location + selection.location, length: selection.length))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// 選択範囲がかかっている段落全体の範囲 (末尾の改行は含めない)
    private func markdownParagraphRange() -> NSRange {
        let nsString = string as NSString
        var range = nsString.paragraphRange(for: selectedRange())
        // 末尾の改行を除く
        while range.length > 0 {
            let last = nsString.character(at: NSMaxRange(range) - 1)
            if last == 0x0A || last == 0x0D || last == 0x2028 || last == 0x2029 {
                range.length -= 1
            } else {
                break
            }
        }
        return range
    }

    /// 段落テキストを行に分ける (改行コードは保持して戻す)
    private func splitMarkdownLines(_ text: String) -> (lines: [String], separator: String) {
        let separator = text.contains("\r\n") ? "\r\n" : (text.contains("\r") ? "\r" : "\n")
        return (text.components(separatedBy: separator), separator)
    }

    // MARK: - 見出し

    /// 見出し: 既存の見出し記号を置き換える。同じレベルなら外す
    private func applyMarkdownHeading(level: Int, actionName: String) {
        let range = markdownParagraphRange()
        let text = (string as NSString).substring(with: range)
        let (lines, separator) = splitMarkdownLines(text)
        let headingRegex = try! NSRegularExpression(pattern: "^#{1,6}[ \\t]+")
        let prefix = String(repeating: "#", count: level) + " "

        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allSameLevel = !nonEmpty.isEmpty && nonEmpty.allSatisfy { $0.hasPrefix(prefix) }

        let newLines = lines.map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).isEmpty && lines.count > 1 { return line }
            let ns = line as NSString
            let stripped = headingRegex.stringByReplacingMatches(
                in: line, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            return allSameLevel ? stripped : prefix + stripped
        }
        let result = newLines.joined(separator: separator)
        let length = (result as NSString).length
        let selection = lines.count == 1 ? NSRange(location: length, length: 0)
                                         : NSRange(location: 0, length: length)
        _ = replaceMarkdown(range, with: result, selecting: selection, actionName: actionName)
    }

    // MARK: - 行頭記号 (リスト・引用)

    /// 各行の行頭に記号を付ける。すべての行に付いていれば外す
    /// - Parameters:
    ///   - pattern: すでに付いている記号を見つける正規表現 (^ 始まり、行頭のインデントは除いて照合)
    ///   - make: 付ける記号 (引数は空行を除いた何行目か、0 始まり)
    private func toggleMarkdownLinePrefix(pattern: String, make: (Int) -> String, actionName: String) {
        let range = markdownParagraphRange()
        let text = (string as NSString).substring(with: range)
        let (lines, separator) = splitMarkdownLines(text)
        let regex = try! NSRegularExpression(pattern: pattern)
        // リストの種類を切り替えるときに外す、他の行頭記号
        let otherListRegex = try! NSRegularExpression(pattern: "^(?:[-*+] \\[[ xX]\\] |[-*+] |\\d+\\. )")

        func split(_ line: String) -> (indent: String, body: String) {
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            return (indent, String(line.dropFirst(indent.count)))
        }
        func matches(_ regex: NSRegularExpression, _ s: String) -> NSTextCheckingResult? {
            regex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length))
        }

        let contentLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allHave = !contentLines.isEmpty && contentLines.allSatisfy { matches(regex, split($0).body) != nil }
        let isListPrefix = !pattern.hasPrefix("^>")

        var counter = 0
        let newLines = lines.map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).isEmpty && lines.count > 1 { return line }
            let (indent, body) = split(line)
            if allHave {
                guard let m = matches(regex, body) else { return line }
                return indent + (body as NSString).substring(from: m.range.length)
            }
            var stripped = body
            if let m = matches(regex, body) {
                stripped = (body as NSString).substring(from: m.range.length)
            } else if isListPrefix, let m = matches(otherListRegex, body) {
                stripped = (body as NSString).substring(from: m.range.length)
            }
            defer { counter += 1 }
            return indent + make(counter) + stripped
        }
        let result = newLines.joined(separator: separator)
        let length = (result as NSString).length
        let selection = lines.count == 1 ? NSRange(location: length, length: 0)
                                         : NSRange(location: 0, length: length)
        _ = replaceMarkdown(range, with: result, selecting: selection, actionName: actionName)
    }

    // MARK: - 強調・インラインコード

    /// 選択範囲を記号で囲む。すでに囲まれていれば外す。選択が無ければ記号の間にカーソルを置く
    private func toggleMarkdownInline(marker: String, actionName: String) {
        let nsString = string as NSString
        let selected = selectedRange()
        let markerLength = (marker as NSString).length
        let selectedText = nsString.substring(with: selected)

        // 選択範囲の内側が記号で囲まれている: 外す
        if selected.length >= markerLength * 2,
           selectedText.hasPrefix(marker), selectedText.hasSuffix(marker) {
            let inner = (selectedText as NSString).substring(
                with: NSRange(location: markerLength, length: selected.length - markerLength * 2))
            _ = replaceMarkdown(selected, with: inner,
                                selecting: NSRange(location: 0, length: (inner as NSString).length),
                                actionName: actionName)
            return
        }

        // 選択範囲の外側が記号で囲まれている: 外す
        if selected.length > 0,
           selected.location >= markerLength,
           NSMaxRange(selected) + markerLength <= nsString.length,
           nsString.substring(with: NSRange(location: selected.location - markerLength, length: markerLength)) == marker,
           nsString.substring(with: NSRange(location: NSMaxRange(selected), length: markerLength)) == marker,
           !isPartOfLongerMarker(marker, before: selected.location - markerLength, after: NSMaxRange(selected) + markerLength) {
            let outer = NSRange(location: selected.location - markerLength, length: selected.length + markerLength * 2)
            _ = replaceMarkdown(outer, with: selectedText,
                                selecting: NSRange(location: 0, length: selected.length),
                                actionName: actionName)
            return
        }

        // 囲む
        let wrapped = marker + selectedText + marker
        _ = replaceMarkdown(selected, with: wrapped,
                            selecting: NSRange(location: markerLength, length: selected.length),
                            actionName: actionName)
    }

    /// * の外側にさらに * がある (例: **太字** の内側で * を外そうとした) かどうか
    private func isPartOfLongerMarker(_ marker: String, before: Int, after: Int) -> Bool {
        guard marker == "*" || marker == "`" else { return false }
        let nsString = string as NSString
        let markerChar = (marker as NSString).character(at: 0)
        let hasBefore = before > 0 && nsString.character(at: before - 1) == markerChar
        let hasAfter = after < nsString.length && nsString.character(at: after) == markerChar
        return hasBefore && hasAfter
    }

    // MARK: - ブロック

    /// 選択範囲の段落をコードブロック (```) で囲む
    private func wrapMarkdownCodeBlock(actionName: String) {
        let selected = selectedRange()
        if selected.length == 0 && markdownParagraphRange().length == 0 {
            // 空行: 空のコードブロックを入れて中にカーソルを置く
            insertMarkdownBlock("```\n\n```", selectRange: NSRange(location: 4, length: 0), actionName: actionName)
            return
        }
        let range = markdownParagraphRange()
        let text = (string as NSString).substring(with: range)
        let separator = splitMarkdownLines(text).separator
        let result = "```" + separator + text + separator + "```"
        // 言語名を書けるよう、開始の ``` の直後にカーソルを置く
        _ = replaceMarkdown(range, with: result, selecting: NSRange(location: 3, length: 0), actionName: actionName)
    }

    /// 独立した行としてブロックを入れる (前後に空行が無ければ足す)
    /// - Parameter selectRange: block 内で選択する範囲。nil ならブロックの後ろにカーソル
    private func insertMarkdownBlock(_ block: String, selectRange: NSRange?, actionName: String) {
        let nsString = string as NSString
        let selected = selectedRange()
        let newline = currentMarkdownLineSeparator()

        func isNewline(_ c: unichar) -> Bool { c == 0x0A || c == 0x0D }

        var prefix = ""
        if selected.location > 0 {
            let prev = nsString.character(at: selected.location - 1)
            if !isNewline(prev) {
                prefix = newline + newline
            } else if selected.location > 1 && !isNewline(nsString.character(at: selected.location - 2)) {
                prefix = newline
            }
        }
        var suffix = newline
        let end = NSMaxRange(selected)
        if end < nsString.length {
            suffix = isNewline(nsString.character(at: end)) ? newline : newline + newline
        }

        let blockText = block.replacingOccurrences(of: "\n", with: newline)
        let result = prefix + blockText + suffix
        let prefixLength = (prefix as NSString).length
        let selection: NSRange
        if let selectRange = selectRange {
            selection = NSRange(location: prefixLength + selectRange.location, length: selectRange.length)
        } else {
            selection = NSRange(location: (result as NSString).length, length: 0)
        }
        _ = replaceMarkdown(selected, with: result, selecting: selection, actionName: actionName)
    }

    /// 書類で使っている改行コード
    private func currentMarkdownLineSeparator() -> String {
        if string.contains("\r\n") { return "\r\n" }
        if string.contains("\r") { return "\r" }
        return "\n"
    }

    // MARK: - リンク・画像

    /// [テキスト](URL) / ![代替テキスト](パス) を入れる
    /// 選択が URL ならそれを URL に、それ以外は表示テキストにして、空いている方を選択する
    private func insertMarkdownLink(isImage: Bool, actionName: String) {
        let selected = selectedRange()
        let selectedText = (string as NSString).substring(with: selected)
        let opener = isImage ? "![" : "["
        let openerLength = (opener as NSString).length

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeURL = !trimmed.isEmpty && !trimmed.contains(" ") &&
            (trimmed.contains("://") || trimmed.hasPrefix("mailto:") ||
             (isImage && (trimmed.hasSuffix(".png") || trimmed.hasSuffix(".jpg") ||
                          trimmed.hasSuffix(".jpeg") || trimmed.hasSuffix(".gif") ||
                          trimmed.hasSuffix(".svg") || trimmed.hasSuffix(".webp"))))

        if looksLikeURL {
            // [](URL): 表示テキスト側にカーソル
            let result = opener + "](" + trimmed + ")"
            _ = replaceMarkdown(selected, with: result,
                                selecting: NSRange(location: openerLength, length: 0),
                                actionName: actionName)
        } else {
            // [テキスト](URL): URL のプレースホルダを選択
            let placeholder = isImage ? "image.png" : "https://"
            let result = opener + selectedText + "](" + placeholder + ")"
            let urlLocation = openerLength + (selectedText as NSString).length + 2
            let selection = selectedText.isEmpty
                ? NSRange(location: openerLength, length: 0)
                : NSRange(location: urlLocation, length: (placeholder as NSString).length)
            _ = replaceMarkdown(selected, with: result, selecting: selection, actionName: actionName)
        }
    }
}
