//
//  FontFallbackRecoveryDelegate.swift
//  Jedit-open
//
//  Created by Claude on 2026/01/26.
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

/// フォントフォールバックからの自動復帰を処理するNSTextStorageDelegate
///
/// 欧文フォントで日本語を入力すると、macOSが自動的に日本語フォントにフォールバックする。
/// このDelegateは、欧文を入力した際に元の欧文フォントに自動的に復帰させる。
///
/// - プレーンテキスト: Basic Fontに復帰
/// - リッチテキスト: 直前の欧文フォントを探して復帰、見つからない場合のみBasic Fontにフォールバック
class FontFallbackRecoveryDelegate: NSObject, NSTextStorageDelegate {

    // MARK: - Properties

    /// ドキュメントへの弱参照
    weak var document: Document?

    /// フォント復帰処理中かどうか（再帰呼び出し防止用）
    private var isProcessingFontRecovery = false

    /// Smart Language Separation 処理
    private(set) var smartLanguageSeparation: SmartLanguageSeparation?

    // MARK: - Initialization

    init(document: Document) {
        self.document = document
        super.init()
        smartLanguageSeparation = SmartLanguageSeparation(document: document)
    }

    /// 段落スタイル変更処理中かどうか（再帰呼び出し防止用）
    private var isProcessingParagraphStyle = false

    // MARK: - NSTextStorageDelegate

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard let document = document else { return }

        // 実編集の発生を Document へ通知 (ロード後の spurious changeDone 吸収の解除用)。
        // 文字の増減を伴う編集のみを「実編集」とみなす。属性のみの編集
        // (editedAttributes) はレイアウト中の fixAttributes 等でも発生するため対象外。
        if editedMask.contains(.editedCharacters) {
            document.noteTextStorageEdited()
            scheduleWrappedLineIndent(for: editedRange, in: textStorage)
        }

        // --- プレーンテキストの段落スタイル統一処理 ---
        if document.documentType == .plain,
           editedMask.contains(.editedAttributes),
           !isProcessingParagraphStyle,
           textStorage.length > 0 {
            applyUnifiedParagraphStyle(textStorage: textStorage, editedRange: editedRange)
        }

        // --- Smart Language Separation ---
        if editedMask.contains(.editedCharacters), delta >= 0 {
            // テキストビューを取得してフラグをチェック
            if let textView = textStorage.firstAttachedTextView as? JeditTextView,
               textView.isSmartSeparationEnglishJapaneseEnabled,
               !textView.hasMarkedText(),
               !(textView.undoManager?.isRedoing ?? false) {

                if let separation = smartLanguageSeparation {
                    if separation.isPasting {
                        // ペースト中は範囲を記録し、完了後にまとめて分離処理
                        separation.recordPastedRange(editedRange)
                    } else if Self.isUserTypingEvent(in: textView) {
                        // キー入力由来の編集のみ発火させる (和欧間隔はタイピング時の機能)。
                        // 書類の読み込み・保存後の RTFD 再読込・ロック解除後の再構築等の
                        // プログラム的な全文置換でも editedCharacters が届くため、無条件に
                        // 通すと開いた/保存しただけで全文にスペースが実挿入される
                        // (TestFlight 2607017.0 のユーザーログで確定)。
                        separation.requestSeparation(for: editedRange)
                    }
                }
            }
        }
    }

    // MARK: - Wrapped Line Indent

    /// 折り返し行のインデントを付け直す範囲 (編集で変わった範囲)。
    private var pendingWrappedIndentRange: NSRange?
    private var isWrappedIndentScheduled = false

    /// 編集で変わった段落の折り返し行のインデントを、編集の処理が終わってから付け直す (プレーンテキスト専用)。
    /// 入力・ペースト・置換・取り消しなど、どの経路の編集でも付け直す (Jedit Ω と同じ)。
    private func scheduleWrappedLineIndent(for editedRange: NSRange, in textStorage: NSTextStorage) {
        guard let document, document.documentType == .plain,
              document.presetData?.format.indentWrappedLines == true else { return }
        // 前の段落とつながることもあるので、前の 1 文字から。
        let start = max(editedRange.location - 1, 0)
        let range = NSRange(location: start, length: NSMaxRange(editedRange) - start)
        pendingWrappedIndentRange = pendingWrappedIndentRange.map { NSUnionRange($0, range) } ?? range
        guard !isWrappedIndentScheduled else { return }
        isWrappedIndentScheduled = true
        DispatchQueue.main.async { [weak self, weak textStorage] in
            guard let self, let textStorage else { return }
            self.isWrappedIndentScheduled = false
            // かな漢字変換の途中は、変換が崩れないよう、次の編集まで待つ。
            if let textView = textStorage.firstAttachedTextView, textView.hasMarkedText() { return }
            guard let range = self.pendingWrappedIndentRange else { return }
            self.pendingWrappedIndentRange = nil
            let windowController = textStorage.firstAttachedTextView?.window?.windowController as? EditorWindowController
            windowController?.reapplyWrappedLineIndentIfNeeded(range: range)
        }
    }

    /// 現在処理中のイベントが「テキストビューへのユーザーのキー入力」かどうか。
    /// 和欧間隔の発火をタイピング由来の編集に限定するための判定。
    /// - keyDown であること (プログラム的な編集は mouse イベント中や nil で届く)
    /// - Command 修飾なし (Cmd+Z 等のショートカット由来の編集を除外。
    ///   Cmd+V ペーストは isPasting 経路で別途処理される)
    /// - イベントのウィンドウがテキストビューのウィンドウであること
    /// - ファーストレスポンダがテキストビュー自身であること
    ///   (検索バーの Return キーによる置換等を除外)
    private static func isUserTypingEvent(in textView: NSTextView) -> Bool {
        guard let event = NSApp.currentEvent,
              event.type == .keyDown,
              !event.modifierFlags.contains(.command),
              let window = textView.window,
              event.window === window,
              window.firstResponder === textView else {
            return false
        }
        return true
    }

    /// プレーンテキストで属性が変更された場合、段落スタイルを全文に適用
    private func applyUnifiedParagraphStyle(textStorage: NSTextStorage, editedRange: NSRange) {
        // 変更された範囲の段落スタイルを取得
        let safeLocation = min(editedRange.location, textStorage.length - 1)
        guard let changedStyle = textStorage.attribute(.paragraphStyle, at: safeLocation, effectiveRange: nil) as? NSParagraphStyle else {
            return
        }

        // 全文に同じ段落スタイルが適用されているか確認
        let fullRange = NSRange(location: 0, length: textStorage.length)
        var needsUpdate = false

        textStorage.enumerateAttribute(.paragraphStyle, in: fullRange, options: []) { value, range, stop in
            if let style = value as? NSParagraphStyle {
                // 行間隔、段落間隔などが異なる場合は更新が必要
                // 折り返し行のインデント (headIndent) は段落ごとに違うので比べない
                if style.lineSpacing != changedStyle.lineSpacing ||
                   style.paragraphSpacing != changedStyle.paragraphSpacing ||
                   style.paragraphSpacingBefore != changedStyle.paragraphSpacingBefore ||
                   style.lineHeightMultiple != changedStyle.lineHeightMultiple ||
                   style.minimumLineHeight != changedStyle.minimumLineHeight ||
                   style.maximumLineHeight != changedStyle.maximumLineHeight {
                    needsUpdate = true
                    stop.pointee = true
                }
            }
        }

        if needsUpdate {
            // Undo 登録を無効化して、NSTextView の自動 Undo グルーピングを壊さないようにする
            let undoManager = textStorage.firstAttachedTextView?.undoManager
            undoManager?.disableUndoRegistration()
            isProcessingParagraphStyle = true
            // 段落ごとの折り返し行のインデント (headIndent) は残す
            WrappedLineIndent.setParagraphStyleKeepingIndent(changedStyle, in: textStorage, range: fullRange)
            isProcessingParagraphStyle = false
            undoManager?.enableUndoRegistration()
        }
    }

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        // 文字が追加された場合のみ処理（削除や属性変更のみの場合は無視）
        guard editedMask.contains(.editedCharacters), delta > 0 else { return }

        // 再帰呼び出し防止
        guard !isProcessingFontRecovery else { return }

        // 挿入された文字列を取得
        let insertedString = textStorage.attributedSubstring(from: editedRange).string

        // すべてLatin文字かどうかをチェック
        guard isAllLatinCharacters(insertedString) else { return }

        // 現在のフォントを取得
        guard editedRange.location < textStorage.length else { return }
        let currentAttributes = textStorage.attributes(at: editedRange.location, effectiveRange: nil)
        guard let currentFont = currentAttributes[.font] as? NSFont else { return }

        // 現在のフォントがLatin文字をネイティブサポートしているかチェック
        // サポートしていればフォールバックは発生していないので何もしない
        if fontSupportsLatin(currentFont) {
            return
        }

        // フォールバックが発生している（現在のフォントがLatinをサポートしていない）
        // 復帰先のフォントを決定
        guard let recoveryFont = determineRecoveryFont(for: textStorage, at: editedRange.location) else {
            return
        }

        // 復帰先フォントが現在のフォントと同じ場合は何もしない
        if currentFont.fontName == recoveryFont.fontName && currentFont.pointSize == recoveryFont.pointSize {
            return
        }

        // フォント復帰処理
        // Undo 登録を無効化して、NSTextView の自動 Undo グルーピングを壊さないようにする。
        // willProcessEditing 内での属性変更が個別の Undo アクションとして記録されると、
        // 連続したキー入力が1文字ずつ Undo される問題が発生する。
        let undoManager = textStorage.firstAttachedTextView?.undoManager
        undoManager?.disableUndoRegistration()
        isProcessingFontRecovery = true
        textStorage.addAttribute(.font, value: recoveryFont, range: editedRange)
        isProcessingFontRecovery = false
        undoManager?.enableUndoRegistration()
    }

    // MARK: - Font Recovery Logic

    /// 復帰先のフォントを決定する
    /// - Parameters:
    ///   - textStorage: テキストストレージ
    ///   - location: 挿入位置
    /// - Returns: 復帰先のフォント、または決定できない場合はnil
    private func determineRecoveryFont(for textStorage: NSTextStorage, at location: Int) -> NSFont? {
        guard let document = document else { return nil }

        // プレーンテキストの場合はBasic Fontに復帰
        if document.documentType == .plain {
            return getBasicFont()
        }

        // リッチテキストの場合：直前から欧文をサポートするフォントを探す
        if let latinFont = findLatinSupportingFont(in: textStorage, before: location) {
            return latinFont
        }

        // 見つからない場合はBasic Fontにフォールバック
        return getBasicFont()
    }

    /// Basic Fontを取得
    private func getBasicFont() -> NSFont? {
        guard let presetData = document?.presetData else { return nil }
        let fontData = presetData.fontAndColors
        return NSFont(name: fontData.baseFontName, size: fontData.baseFontSize)
    }

    /// 指定位置より前からLatin文字をサポートするフォントを探す
    /// - Parameters:
    ///   - textStorage: テキストストレージ
    ///   - location: 検索開始位置（この位置より前を検索）
    /// - Returns: 見つかったLatinサポートフォント、または見つからない場合はnil
    private func findLatinSupportingFont(in textStorage: NSTextStorage, before location: Int) -> NSFont? {
        guard location > 0 else { return nil }

        // 直前の位置から遡って検索
        var searchLocation = location - 1
        let maxSearchDistance = min(location, 1000) // 最大1000文字まで遡る

        while searchLocation >= 0 && (location - searchLocation) <= maxSearchDistance {
            let attributes = textStorage.attributes(at: searchLocation, effectiveRange: nil)

            if let font = attributes[.font] as? NSFont {
                // このフォントがLatin文字をサポートしているかチェック
                if fontSupportsLatin(font) {
                    return font
                }
            }

            searchLocation -= 1
        }

        return nil
    }
}
