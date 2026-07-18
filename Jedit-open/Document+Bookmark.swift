//
//  Document+Bookmark.swift
//  Jedit-open
//
//  Document にブックマーク機能を追加する拡張。
//  カスタムアンカー属性の定義、ブックマーク選択、アンカー管理を含む。
//  JeditΩ の JODocument+bookmark を Swift で再実装。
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
import ObjectiveC
import os.log

// MARK: - Custom Anchor Attribute Key

extension NSAttributedString.Key {
    /// ブックマークアンカーのカスタム属性キー。
    /// 値は UUID 文字列（フォーマット: "JEDITANCHOR:<UUID>"）。
    /// プレーンテキスト・リッチテキストの両方で使用可能。
    static let anchor = NSAttributedString.Key("jp.co.artman21.Jedit-open.anchor")
}

// MARK: - Anchor / In-Document Link Prefixes

/// ブックマークの「アンカー（飛び先）」と「書類内リンク（参照）」を表す文字列プレフィックス。
///
/// 両者は別物として区別しなければならない:
/// - アンカー: ブックマークの位置そのもの。メモリ上は `.anchor` 属性。RTF はカスタム属性を
///   落とすため、保存時のみ一時的に `.link` (`JEDITANCHOR:`) へ変換して書き出す
///   (convertAnchorsToLinksForSave)。読み込み後は presetData から `.anchor` を復元し、
///   残った `JEDITANCHOR:` リンクは removeAllAnchorLinkAttributes で除去する。
/// - 書類内リンク: ブックマークパネルから本文へドロップした参照。ユーザーが意図して
///   埋め込んだ本物の `.link` であり、保存・読み込みを通じて保持されなければならない。
///
/// かつては両者とも `JEDITANCHOR:` を使っていたため、読み込み時の一括除去が書類内リンクまで
/// 巻き込んで消してしまっていた。リンク側に専用プレフィックスを与えて区別する。
enum BookmarkLinkScheme {
    /// アンカー（飛び先）を表すプレフィックス。
    static let anchorPrefix = "JEDITANCHOR:"
    /// 書類内リンク（アンカーへの参照）を表すプレフィックス。
    static let linkPrefix = "JEDITLINK:"

    /// アンカー ID (`JEDITANCHOR:<UUID>`) を書類内リンクの値 (`JEDITLINK:<UUID>`) に変換する。
    static func linkValue(forAnchorID anchorID: String) -> String {
        guard anchorID.hasPrefix(anchorPrefix) else { return anchorID }
        return linkPrefix + anchorID.dropFirst(anchorPrefix.count)
    }

    /// リンク属性値からジャンプ先のアンカー ID (`JEDITANCHOR:<UUID>`) を取り出す。
    /// 新形式 (`JEDITLINK:`) と、旧形式・アンカー由来 (`JEDITANCHOR:`) の両方を受け付ける。
    /// ブックマーク関連のリンクでない場合は nil。
    static func anchorID(fromLinkValue value: String) -> String? {
        if value.hasPrefix(linkPrefix) {
            return anchorPrefix + value.dropFirst(linkPrefix.count)
        }
        if value.hasPrefix(anchorPrefix) {
            return value
        }
        return nil
    }

    /// ブックマーク由来のリンク値（アンカー／書類内リンクのどちらか）かどうか。
    static func isBookmarkLink(_ value: String) -> Bool {
        return value.hasPrefix(anchorPrefix) || value.hasPrefix(linkPrefix)
    }
}

// MARK: - Document + Bookmark

extension Document {

    // MARK: - Associated Object Keys

    private struct AssociatedKeys {
        nonisolated(unsafe) static var rootBookmark: UInt8 = 0
    }

    // MARK: - Root Bookmark

    /// ブックマークツリーのルートノード（不可視、ツリーの根として機能）。
    /// 初回アクセス時に遅延生成される。
    var rootBookmark: Bookmark {
        if let existing = objc_getAssociatedObject(self, &AssociatedKeys.rootBookmark) as? Bookmark {
            return existing
        }
        let root = Bookmark(uuid: "ROOT", displayName: "Root", range: NSRange(location: 0, length: 0))
        objc_setAssociatedObject(self, &AssociatedKeys.rootBookmark, root, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return root
    }

    // MARK: - Bookmark Selection

    /// 現在の選択範囲からブックマークを作成する。
    /// メニューの "Bookmark Selection" またはブックマークパネルの (+) ボタンから呼び出される。
    @objc func bookmarkSelection(_ sender: Any?) {
        guard let textView = currentTextView else { return }

        guard let bookmark = createBookmarkFromRange(textView.selectedRange()) else {
            NSSound.beep()
            return
        }

        // パネルで選択中のブックマークの後に挿入、なければ root の末尾に追加
        let panelController = BookmarkPanelController.shared
        if panelController.isPanelVisible,
           let selectedInPanel = panelController.selectedBookmark(),
           let parent = selectedInPanel.parentBookmark {
            parent.insertChild(bookmark, after: selectedInPanel)
        } else {
            rootBookmark.addChild(bookmark)
        }

        // ブックマークパネルを表示してアウトラインビューを更新、追加したブックマークを選択
        if !panelController.isPanelVisible {
            panelController.showPanel()
        } else {
            panelController.reloadOutlineView()
        }
        panelController.selectBookmarkInOutlineView(bookmark)
    }

    // MARK: - Bookmark Creation

    /// 指定した選択範囲からブックマークを作成して返す。
    /// 行全体に拡張し、アンカー属性を設定する。ツリーへの追加は呼び出し側が行う。
    /// - Parameter selectedRange: ブックマークを作成する選択範囲。
    /// - Returns: 作成された Bookmark オブジェクト。空行のみの場合や、キャンセル時は nil。
    func createBookmarkFromRange(_ selectedRange: NSRange) -> Bookmark? {
        guard textStorage.length > 0 else { return nil }

        var range = selectedRange

        // 選択が空（挿入ポイント）の場合、少なくとも1文字に拡張
        if range.length == 0 {
            range.length = 1
            if range.location == textStorage.length {
                range.location -= 1
            }
        }

        // 選択範囲を行全体に拡張
        let string = textStorage.string as NSString
        let lineRange = string.lineRange(for: range)

        // 表示名を取得（空行でない最初の行テキスト、最大50文字）
        let lineText = string.substring(with: lineRange)
        let lines = lineText.components(separatedBy: .newlines)

        // 空行でない最初の行を探す
        guard let firstNonEmptyLine = lines.first(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else {
            return nil
        }

        let trimmed = firstNonEmptyLine.trimmingCharacters(in: .whitespaces)
        let displayName: String
        let maxLength = 50
        if trimmed.count > maxLength {
            displayName = String(trimmed.prefix(maxLength)) + "…"
        } else {
            displayName = trimmed
        }

        // アンカーを作成
        guard let uuid = createAnchor(for: lineRange, ask: true) else { return nil }

        return Bookmark(uuid: uuid, displayName: displayName, range: lineRange)
    }

    // MARK: - Bookmark Range Update

    /// ブックマークツリーの全 range を textStorage のアンカー属性から更新する。
    /// 書類編集後に range が古くなるため、sortByLocation など range を使う操作の前に呼ぶ。
    func refreshBookmarkRanges() {
        // textStorage から UUID → NSRange のマップを構築
        var rangeMap: [String: NSRange] = [:]
        let fullRange = NSRange(location: 0, length: textStorage.length)
        textStorage.enumerateAttribute(.anchor, in: fullRange, options: []) { value, attrRange, _ in
            if let uuid = value as? String {
                rangeMap[uuid] = attrRange
            }
        }

        // ブックマークツリーを再帰的に更新
        refreshRangesRecursively(rootBookmark, rangeMap: rangeMap)
    }

    /// ブックマークとその子孫の range を再帰的に更新する。
    private func refreshRangesRecursively(_ bookmark: Bookmark, rangeMap: [String: NSRange]) {
        if let newRange = rangeMap[bookmark.uuid] {
            bookmark.range = newRange
        }
        for child in bookmark.childBookmarks {
            refreshRangesRecursively(child, rangeMap: rangeMap)
        }
    }

    // MARK: - Anchor Management

    /// 指定範囲にアンカー属性を作成する。
    /// - Parameters:
    ///   - range: アンカーを設定する範囲。
    ///   - ask: true の場合、既存アンカーがあればアラートを表示する。
    /// - Returns: 作成されたアンカーの UUID 文字列。キャンセル時は nil。
    func createAnchor(for range: NSRange, ask: Bool) -> String? {
        // 範囲内に既存のアンカーがあるかチェック
        if ask {
            var existingAnchorCount = 0
            textStorage.enumerateAttribute(.anchor, in: range, options: []) { value, _, _ in
                if value != nil {
                    existingAnchorCount += 1
                }
            }

            if existingAnchorCount > 0 {
                let alert = NSAlert()
                alert.messageText = "Another bookmark already exists in the range.".localized
                alert.informativeText = "If you make new bookmark, The range of old bookmark may be broken.".localized
                alert.alertStyle = .informational
                alert.addButton(withTitle: "OK".localized)
                alert.addButton(withTitle: "Cancel".localized)

                let response = alert.runModal()
                if response != .alertFirstButtonReturn {
                    return nil
                }
            }
        }

        // UUID を生成
        let uuid = "JEDITANCHOR:\(UUID().uuidString)"

        // textStorage にアンカー属性をセット
        textStorage.addAttribute(.anchor, value: uuid, range: range)

        // ドキュメントを変更済みとしてマーク
        updateChangeCount(.changeDone)

        return uuid
    }

    /// 指定した識別子のアンカーを検索し、選択してスクロールする。
    /// - Parameter identifier: アンカーの UUID 文字列。
    /// - Parameter registerUndo: true の場合、ジャンプ前の位置を Undo スタックに登録する。
    /// - Returns: アンカーが見つかった場合は true。
    @discardableResult
    func selectAnchor(identifier: String, registerUndo: Bool = false) -> Bool {
        guard let textView = currentTextView else { return false }

        // 診断: プログラム的なカーソルジャンプの発火経路特定用
        // (「開いただけで前回のブックマーク位置が蘇る」問題の調査。確定後に削除予定)
        let jumpLogger = Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
        jumpLogger.error("selectAnchor doc=\(self.fileURL?.lastPathComponent ?? "?", privacy: .public) id=\(identifier.suffix(8), privacy: .public)")
        for (i, frame) in Thread.callStackSymbols.dropFirst(1).prefix(8).enumerated() {
            jumpLogger.error("  #\(i) \(frame, privacy: .public)")
        }

        let fullRange = NSRange(location: 0, length: textStorage.length)
        var foundRange: NSRange?

        textStorage.enumerateAttribute(.anchor, in: fullRange, options: []) { value, attrRange, stop in
            if let anchorValue = value as? String, anchorValue == identifier {
                foundRange = attrRange
                stop.pointee = true
            }
        }

        if let range = foundRange {
            if registerUndo {
                let savedSelection = textView.selectedRange()
                let savedVisibleRect = textView.visibleRect

                textView.undoManager?.registerUndo(withTarget: self) { [identifier] doc in
                    guard let tv = doc.currentTextView else { return }
                    tv.setSelectedRange(savedSelection)
                    tv.scrollToVisible(savedVisibleRect)
                    // Redo: もう一度アンカーにジャンプ
                    tv.undoManager?.registerUndo(withTarget: doc) { doc2 in
                        doc2.selectAnchor(identifier: identifier, registerUndo: true)
                    }
                    tv.undoManager?.setActionName(
                        NSLocalizedString("Anchor Jump", comment: "Undo action name"))
                }
                textView.undoManager?.setActionName(
                    NSLocalizedString("Anchor Jump", comment: "Undo action name"))
            }

            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            textView.showFindIndicator(for: range)
            return true
        }
        return false
    }

    /// 指定した識別子のアンカー属性を textStorage から削除する。
    /// - Parameter identifier: 削除するアンカーの UUID 文字列。
    /// - Returns: アンカーが見つかって削除された場合は true。
    @discardableResult
    func removeAnchor(identifier: String) -> Bool {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var rangesToRemove: [NSRange] = []

        textStorage.enumerateAttribute(.anchor, in: fullRange, options: []) { value, attrRange, _ in
            if let anchorValue = value as? String, anchorValue == identifier {
                rangesToRemove.append(attrRange)
            }
        }

        guard !rangesToRemove.isEmpty else { return false }

        textStorage.beginEditing()
        for range in rangesToRemove {
            textStorage.removeAttribute(.anchor, range: range)
        }
        textStorage.endEditing()

        updateChangeCount(.changeDone)
        return true
    }

    // MARK: - Bookmark Serialization (Save)

    /// ブックマークツリーを BookmarkData 配列にシリアライズして presetData に保存する。
    /// updatePresetDataFromCurrentState() から呼ばれる。
    func serializeBookmarksToPresetData() {
        // range を最新に更新
        refreshBookmarkRanges()

        let children = rootBookmark.childBookmarks
        if children.isEmpty {
            presetData?.bookmarks = nil
        } else {
            presetData?.bookmarks = children.map { BookmarkData(from: $0) }
        }
    }

    /// RTF 保存前にアンカー属性をリンク属性に変換する。
    /// 保存後は restoreAnchorsAfterSave(_:) で元に戻す。
    /// - Returns: 復元用のデータ。
    func convertAnchorsToLinksForSave() -> [(range: NSRange, uuid: String, originalLink: Any?)] {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var anchorData: [(range: NSRange, uuid: String, originalLink: Any?)] = []

        textStorage.enumerateAttribute(.anchor, in: fullRange, options: []) { value, attrRange, _ in
            if let uuid = value as? String {
                let originalLink = textStorage.attribute(.link, at: attrRange.location, effectiveRange: nil)
                anchorData.append((attrRange, uuid, originalLink))
            }
        }

        guard !anchorData.isEmpty else { return [] }

        textStorage.beginEditing()
        for (range, uuid, _) in anchorData {
            textStorage.removeAttribute(.anchor, range: range)
            textStorage.addAttribute(.link, value: uuid, range: range)
        }
        textStorage.endEditing()

        return anchorData
    }

    /// RTF 保存後にリンク属性をアンカー属性に復元する。
    /// - Parameter savedData: convertAnchorsToLinksForSave() で返されたデータ。
    func restoreAnchorsAfterSave(_ savedData: [(range: NSRange, uuid: String, originalLink: Any?)]) {
        guard !savedData.isEmpty else { return }

        textStorage.beginEditing()
        for (range, uuid, originalLink) in savedData {
            textStorage.removeAttribute(.link, range: range)
            textStorage.addAttribute(.anchor, value: uuid, range: range)
            if let originalLink = originalLink {
                textStorage.addAttribute(.link, value: originalLink, range: range)
            }
        }
        textStorage.endEditing()
    }

    // MARK: - Bookmark Restoration (Load)

    /// presetData のブックマークデータからブックマークツリーを復元し、
    /// textStorage にアンカー属性を付加する。
    /// RTF の場合、保存時に anchor→link に変換された JEDITANCHOR: リンク属性を
    /// 全て削除してからアンカー属性を設定する。
    /// - Returns: ブックマークが復元された場合は true。
    @discardableResult
    func restoreBookmarksFromPresetData() -> Bool {
        guard let bookmarkDataArray = presetData?.bookmarks, !bookmarkDataArray.isEmpty else {
            return false
        }

        let root = rootBookmark
        root.childBookmarks.removeAll()

        for data in bookmarkDataArray {
            root.addChild(data.toBookmark())
        }

        // textStorage にアンカー属性を設定
        // まず RTF 読み込み後に残っている全ての JEDITANCHOR: リンク属性を一括削除
        // （applyAnchorAttributesFromBookmarks の個別チェックでは range のずれで
        //   削除漏れが発生する可能性があるため、先に一括削除する）
        removeAllAnchorLinkAttributes()
        // ブックマーク位置に .anchor 属性を設定
        applyAnchorAttributesFromBookmarks(root)

        return true
    }

    /// リンク属性値から文字列を取得するヘルパー。
    /// RTF ラウンドトリップ後、リンク属性値が String / URL / NSURL のいずれかになりうるため、
    /// 全てのケースを処理する。
    private func linkValueAsString(_ value: Any?) -> String? {
        if let str = value as? String {
            return str
        } else if let url = value as? URL {
            return url.absoluteString
        } else if let url = value as? NSURL {
            return url.absoluteString
        } else if let value = value {
            // その他の型の場合、文字列表現を試す
            let str = "\(value)"
            if BookmarkLinkScheme.isBookmarkLink(str) {
                return str
            }
        }
        return nil
    }

    /// textStorage 内の全ての JEDITANCHOR: リンク属性を削除する。
    ///
    /// 対象はアンカー（飛び先）の残骸のみ。保存時に `.anchor` → `.link` (`JEDITANCHOR:`) へ
    /// 変換したものが RTF 読み込み後に残るため、`.anchor` を復元したうえでリンク表示
    /// （青下線）を消す目的で除去する。
    ///
    /// 書類内リンク (`JEDITLINK:`) はユーザーが意図して埋め込んだ参照なので削除しない。
    /// かつて両者が同じ `JEDITANCHOR:` を使っていた頃は、ここで書類内リンクまで巻き込んで
    /// 削除してしまい「リンクを埋め込んで閉じて開くと消える」不具合になっていた。
    private func removeAllAnchorLinkAttributes() {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var rangesToRemove: [NSRange] = []

        textStorage.enumerateAttribute(.link, in: fullRange, options: []) { value, attrRange, _ in
            if let linkString = self.linkValueAsString(value),
               linkString.hasPrefix(BookmarkLinkScheme.anchorPrefix) {
                rangesToRemove.append(attrRange)
            }
        }

        guard !rangesToRemove.isEmpty else { return }

        textStorage.beginEditing()
        for range in rangesToRemove {
            textStorage.removeAttribute(.link, range: range)
        }
        textStorage.endEditing()
    }

    /// リッチテキストのリンク属性からブックマークを復元する。
    /// "JEDITANCHOR:" で始まるリンク属性をアンカー属性に変換し、
    /// ブックマークツリーを構築する。
    /// - Returns: ブックマークが復元された場合は true。
    @discardableResult
    func restoreBookmarksFromLinkAttributes() -> Bool {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var anchorLinks: [(range: NSRange, uuid: String)] = []

        textStorage.enumerateAttribute(.link, in: fullRange, options: []) { value, attrRange, _ in
            if let linkString = self.linkValueAsString(value),
               linkString.hasPrefix("JEDITANCHOR:") {
                anchorLinks.append((attrRange, linkString))
            }
        }

        guard !anchorLinks.isEmpty else { return false }

        // リンク属性をアンカー属性に変換
        textStorage.beginEditing()
        for (range, uuid) in anchorLinks {
            textStorage.removeAttribute(.link, range: range)
            textStorage.addAttribute(.anchor, value: uuid, range: range)
        }
        textStorage.endEditing()

        // ブックマークツリーを構築
        let root = rootBookmark
        root.childBookmarks.removeAll()

        for (range, uuid) in anchorLinks {
            let text = (textStorage.string as NSString).substring(with: range)
            let lines = text.components(separatedBy: .newlines)
            let displayName = lines.first(where: {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            })?.trimmingCharacters(in: .whitespaces) ?? "Bookmark"
            let maxLength = 50
            let trimmedName = displayName.count > maxLength
                ? String(displayName.prefix(maxLength)) + "…" : displayName

            let bookmark = Bookmark(uuid: uuid, displayName: trimmedName, range: range)
            root.addChild(bookmark)
        }

        return true
    }

    /// ブックマークツリーの全ブックマークのアンカー属性を textStorage に設定する。
    /// ブックマーク位置に残っている JEDITANCHOR: リンク属性（保存時に変換されたもの）は
    /// 削除してから .anchor 属性を設定する。
    /// クロスリファレンス（ドロップされたリンク）は影響しない。
    private func applyAnchorAttributesFromBookmarks(_ bookmark: Bookmark) {
        for child in bookmark.childBookmarks {
            let range = child.range
            // 範囲が textStorage 内に収まることを確認
            if range.location + range.length <= textStorage.length {
                // RTF 読み込み後に残っている JEDITANCHOR: リンク属性を削除
                if let linkValue = textStorage.attribute(.link, at: range.location, effectiveRange: nil),
                   let linkString = linkValueAsString(linkValue),
                   linkString.hasPrefix("JEDITANCHOR:") {
                    textStorage.removeAttribute(.link, range: range)
                }
                textStorage.addAttribute(.anchor, value: child.uuid, range: range)
            }
            // 子孫を再帰的に処理
            applyAnchorAttributesFromBookmarks(child)
        }
    }

    /// ブックマークのアンカー属性を、現在の textStorage に対して貼り直す。
    ///
    /// ブックマークの range は「編集中 textStorage」の座標系、つまりリストマーカー
    /// (`\t•\t`) を含む状態で保存されている。しかし RTF/RTFD の読み込み直後は
    /// マーカー文字がまだ存在せず (fixTextListRenderingIfNeeded のラウンドトリップで
    /// 初めて挿入される)、read() の中で復元したアンカーはリスト段落 1 つにつき
    /// マーカー長ぶん右へずれる (＝リストの後ろほど大きくずれる)。
    ///
    /// そのためマーカー挿入が終わった時点でもう一度貼り直す。
    func reapplyAnchorAttributesAfterListFix() {
        guard !rootBookmark.childBookmarks.isEmpty else { return }

        textStorage.beginEditing()
        textStorage.removeAttribute(.anchor, range: NSRange(location: 0, length: textStorage.length))
        applyAnchorAttributesFromBookmarks(rootBookmark)
        textStorage.endEditing()
    }

    // MARK: - Show Bookmark Panel

    /// ブックマークパネルを表示する（メニューアクションから呼び出される）。
    @objc func showBookmarkPanel(_ sender: Any?) {
        BookmarkPanelController.shared.showPanel()
    }
}
