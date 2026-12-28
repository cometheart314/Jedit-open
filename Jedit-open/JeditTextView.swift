//
//  JeditTextView.swift
//  Jedit-open
//
//  Custom NSTextView subclass that detects clicks on image attachments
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
import UniformTypeIdentifiers
import os.log

// MARK: - JeditTextView

class JeditTextView: NSTextView {

    // MARK: - Properties

    /// Controller for handling image resize operations
    var imageResizeController: ImageResizeController?

    /// Character index of the image attachment for context menu action
    private var contextMenuImageCharIndex: Int?

    /// カラーパネルのモード（前景色か背景色か）
    enum ColorPanelMode {
        case none
        case foreground
        case background
    }
    var colorPanelMode: ColorPanelMode = .none

    /// updateRuler()の再入防止フラグ
    private var isUpdatingRuler: Bool = false

    /// レイアウトの確定だけを目的とする処理の間、ルーラー更新を止めるためのフラグ。
    ///
    /// AppKit はレイアウトの穴を埋めるたびに NSTextView をリサイズし、そのたびに
    /// updateRuler → updateInspectorBar が走る。updateInspectorBar は選択範囲全域の
    /// 属性を走査してフォントを引き当てるため、全選択した大きな書類では
    /// 「行数 × 全文走査」で O(n^2) になる（9 万字の書類の Cmd+A で 15 秒のビーチボール）。
    /// 統計計算のようにレイアウト結果を読むだけの処理は、この間ルーラーを更新する
    /// 必要がないので、まとめて止めて最後に 1 回だけ更新する。
    static var isRulerUpdateSuppressed: Bool = false

    /// これ以上の長さを選択したときは、ルーラー・フォントパネルの更新を選択の表示後に回す。
    /// AppKit は選択変更 1 回の中で updateFontPanel / updateRuler を計 4 回呼び、そのたびに
    /// updateInspectorBar が選択範囲全域の属性を走査する。7 万行のリッチテキストを
    /// 全選択すると 1 回約 50ms × 4 で、選択の表示が目に見えて遅れていた。
    static let deferredSelectionUpdateThreshold = 50_000

    /// スプリットの相手ペインの選択範囲を写している最中。ユーザー操作でも
    /// 不審なジャンプでもないので、位置ジャンプの診断ログから除外する。
    var isMirroringSelection = false

    /// 大きな選択の変更中 (super.setSelectedRanges の中) は更新を保留する
    private var isDeferringSelectionUpdates = false
    private var pendingRulerUpdate = false
    private var pendingFontPanelUpdate = false
    private var isSelectionUpdateScheduled = false

    /// 保留したルーラー更新を実行中 (updateRuler の保留判定を通り抜けさせる)
    private var isPerformingDeferredRulerUpdate = false

    /// 大きな選択で最後にルーラーを更新したときの状態。同じなら走査をやり直さない。
    private struct RulerUpdateKey: Equatable {
        let selectedRanges: [NSRange]
        let textChangeCount: UInt
        let isRulerVisible: Bool
        let usesInspectorBar: Bool
    }
    private var lastLargeSelectionRulerUpdate: RulerUpdateKey?

    /// 選択範囲の長さの合計
    private var totalSelectedLength: Int {
        selectedRanges.reduce(0) { $0 + $1.rangeValue.length }
    }

    /// 直前に描画したラインカーソル矩形 (再描画時の dirty rect 計算に使う)。
    /// JeditTextView+LineCursor.swift から参照する。
    var lineCursorLastDrawnRect: NSRect?

    /// ドラッグ開始時のソース選択範囲（ドロップ時に selectedRange() が変わっている場合の保護）
    var dragSourceRange: NSRange?

    /// ドラッグ開始時のソース選択範囲（全レンジ）。矩形（カラム）選択は複数レンジを
    /// 持つため、selectedRange() の1レンジでは取りこぼす。矩形ドロップ判定・処理に使う。
    var dragSourceRanges: [NSRange]?

    /// 同一書類内ドラッグを自前で処理したかどうか（super のソース削除を防ぐフラグ）
    var handledSameDocumentDrag = false

    /// ドラッグ操作用の一時ファイルURL（遅延クリーンアップ）
    var dragTempFileURLs: [URL] = []

    /// RTFD昇格済みフラグ（performDragOperationでアラート表示後にreadSelectionで再チェックしない）
    var rtfdUpgradeHandled: Bool = false

    /// テキストファイルドロップ処理中フラグ（readSelectionでのパス名挿入を抑制）
    var handlingTextFileDrop: Bool = false

    /// Returns whether this document is plain text
    var isPlainText: Bool {
        guard let windowController = window?.windowController as? EditorWindowController else {
            return false
        }
        return windowController.textDocument?.documentType == .plain
    }

    /// Returns whether substitutions should only apply to rich text
    private var richTextSubstitutionsOnly: Bool {
        return UserDefaults.standard.bool(forKey: UserDefaults.Keys.richTextSubstitutionsEnabled)
    }

    /// 英語と日本語の間にスペースを自動挿入するかどうか
    var isSmartSeparationEnglishJapaneseEnabled: Bool = false

    /// mouseDown 中の不要な scrollRangeToVisible を抑制するフラグ
    private var suppressScrollRangeToVisible = false
    /// scrollRangeToVisible の再入防止フラグ（レイアウト中の再帰呼び出しを防止）
    private var isInsideScrollRangeToVisible = false

    /// SmartLanguageSeparation インスタンスへのアクセス
    var smartLanguageSeparation: SmartLanguageSeparation? {
        return (textStorage?.delegate as? FontFallbackRecoveryDelegate)?.smartLanguageSeparation
    }

    // MARK: - Initialization

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        updateWritingToolsBehaviorForDocumentSize()
        // 既定値を setter に通して、選択中の文字色の上書きを外す
        selectedTextAttributes = selectedTextAttributes
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        updateWritingToolsBehaviorForDocumentSize()
        // 既定値を setter に通して、選択中の文字色の上書きを外す
        selectedTextAttributes = selectedTextAttributes
    }

    /// この文字数を超える書類では Writing Tools を無効化する。
    /// macOS の Writing Tools は選択が変わるたびにアフォーダンス (浮動ボタン) の表示
    /// 位置を求めて firstRectForCharacterRange → usedRectForTextContainer を呼び、
    /// 書類全体のレイアウトを同期的に強制する。大きな書類で「すべてを選択」や
    /// ツールメニューの全文適用 (ソート・半角/全角変換など) を行うとメインスレッドが
    /// 張り付き、ビーチボールでフリーズするため、大きな書類でのみ無効化する。
    /// (.limited ではアフォーダンス計算は止まらないため .none にする必要がある。)
    static let writingToolsDisableThreshold = 50_000

    /// 選択範囲の属性。文字色の上書きは常に外す。
    ///
    /// AppKit の既定値には背景色のほかに文字色 (selectedTextColor) が入っている。
    /// プレーンテキストのビューではこれが実際に使われ、選択した部分だけ
    /// 書類の文字色や構文カラーリングが消えて既定の色になる。背景色だけを残して、
    /// 選択中も文字の色がそのまま見えるようにする (リッチテキストと同じ見え方)。
    override var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get { super.selectedTextAttributes }
        set {
            var attributes = newValue
            attributes.removeValue(forKey: .foregroundColor)
            super.selectedTextAttributes = attributes
        }
    }

    /// 書類サイズに応じて writingToolsBehavior を更新する。閾値超で .none、
    /// 通常サイズでは .complete (システム標準のインライン体験をそのまま使う)。
    /// init と、選択変更のたび (setSelectedRanges) に呼ぶことで、編集で文字数が
    /// 閾値をまたいでも追従する。
    ///
    /// 通常サイズで .limited にすると、本文中でシステムが直接処理するインライン機能
    /// (数式のあとに「=」を入力すると答えが入る、等) がまとめて無効になる。
    /// フリーズ対策は上記のとおり閾値超の .none が担っており、.limited にしても
    /// アフォーダンス計算は止まらないので、通常サイズを絞る意味はない。
    func updateWritingToolsBehaviorForDocumentSize() {
        if #available(macOS 15.0, *) {
            let isLarge = (textStorage?.length ?? 0) > Self.writingToolsDisableThreshold
            let desired: NSWritingToolsBehavior = isLarge ? .none : .complete
            if writingToolsBehavior != desired {
                writingToolsBehavior = desired
            }
        }
    }

    // MARK: - 文末の余白

    /// 書類の末尾より先までスクロールできるようにする余白 (表示領域に対する割合)。
    /// 一般設定 > 表示 の「文末の余白」で 0 / 0.25 / 0.5 を選ぶ。
    private var documentEndMarginRatio: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: UserDefaults.Keys.marginForDocumentEnd))
    }

    /// 文末の余白は連続 (ウィンドウ) 表示のときだけ効かせる。
    /// ページ表示は用紙サイズが frame を決めるため対象外。
    private var isDocumentEndMarginAvailable: Bool {
        documentEndMarginRatio > 0
            && (window?.windowController as? EditorWindowController)?.displayMode == .continuous
    }

    /// `refreshDocumentEndMargin()` が計算済みのサイズを渡している間だけ true。
    /// setFrameSize 側で二重に余白を足さないための目印。
    private var isApplyingDocumentEndMargin = false

    /// テキストビューの大きさに文末の余白を上乗せする。
    ///
    /// NSTextView は本文の量に合わせて自分の frame を決めるため、末尾の行は必ず
    /// ビューの下端 (縦書きでは左端) に張り付く。最終行を画面中ほどで編集したい、
    /// という要求に応えるために、本文より先の空白ぶんだけ frame を大きく見せる。
    ///
    /// - 本文が表示領域に収まっているときは余白を足さない (収まっているのに
    ///   スクロールできるのは不自然なため)。
    /// - 寸法が変わらない呼び出しでは何もしない。EditorWindowController の
    ///   updateTextViewSize は現在の frame をそのまま渡してくるので、この判定が
    ///   ないと呼ばれるたびに余白が積み重なる。
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize

        if !isApplyingDocumentEndMargin,
           isDocumentEndMarginAvailable,
           let contentSize = enclosingScrollView?.contentView.frame.size {
            let ratio = documentEndMarginRatio
            if layoutOrientation == .vertical {
                // 縦書きは行が右から左へ伸びるので、余白は幅方向に足す。
                if newSize.width != frame.width, newSize.width > contentSize.width {
                    size.width = newSize.width + contentSize.width * ratio
                }
            } else {
                if newSize.height != frame.height, newSize.height > contentSize.height {
                    size.height = newSize.height + contentSize.height * ratio
                }
            }
        }

        keepingScrollPositionOnHeightChange(to: size) {
            super.setFrameSize(size)
        }
    }

    /// 高さだけが変わるとき、AppKit がスクロール位置を画素に丸め直して生じるずれを戻す。
    ///
    /// 横書きは非連続レイアウトなので、日本語入力の変換中は 1 打鍵ごとに高さが推定値と
    /// 実測値の間を行き来する (実測: 1152 → 1405 → 1152)。NSClipView は documentView の
    /// frame が変わるたびに位置を画素へ丸め、位置が半画素にあると毎回同じ向きに 1 画素
    /// 動くため、入力行が少しずつ下がっていた。この経路は scroll(_:) / scrollToVisible(_:) /
    /// scrollRangeToVisible(_:) を通らないので、そちらのガードでは止められない。
    ///
    /// 戻すのは丸めとみなせる 1 画素程度の動きだけ。本文が短くなって位置が押し戻された
    /// ときのような大きな動きは AppKit に任せる。
    private func keepingScrollPositionOnHeightChange(to newSize: NSSize, _ resize: () -> Void) {
        guard !isVerticalTextLayout,
              newSize.width == frame.width, newSize.height != frame.height,
              let clipView = enclosingScrollView?.contentView,
              clipView.documentView === self else {
            resize()
            return
        }
        let savedOrigin = clipView.bounds.origin
        resize()

        let pixelsPerPoint = clipView.convertToBacking(NSSize(width: 1, height: 1)).height
        guard pixelsPerPoint > 0 else { return }
        let shift = abs(clipView.bounds.origin.y - savedOrigin.y)
        guard shift > 0, shift <= 1.01 / pixelsPerPoint else { return }
        // 書類の末尾を越える位置には戻さない
        let maxY = frame.maxY + clipView.contentInsets.bottom - clipView.bounds.height
        guard savedOrigin.y <= maxY else { return }
        clipView.setBoundsOrigin(NSPoint(x: clipView.bounds.origin.x, y: savedOrigin.y))
    }

    /// 設定変更時に、いまの「文末の余白」の設定で frame を計算し直す。
    ///
    /// setFrameSize 側は「渡された寸法が現在の frame と違うとき」にだけ余白を足す。
    /// 設定を切り替えた直後は本文の実寸と frame が一致していることがあり、その場合は
    /// 通常経路では何も起きない (「なし → 1/2」の 2 回目が効かなかった原因)。
    /// ここでは本文の実寸を測り直して目的の寸法を直接与える。レイアウトを強制するので、
    /// ユーザー操作 (設定変更) からのみ呼ぶこと。
    func refreshDocumentEndMargin() {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer,
              let contentSize = enclosingScrollView?.contentView.frame.size else { return }

        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let inset = textContainerInset
        let ratio = isDocumentEndMarginAvailable ? documentEndMarginRatio : 0

        // usedRect は縦書きでも回転しない座標系で返るため、テキストが伸びる向きの
        // 長さは横書き・縦書きとも used.height にあたる (実測)。縦書きではそれが
        // frame の幅、横書きでは frame の高さに対応する。
        let contentExtent = ceil(used.height)
        let target: NSSize
        if layoutOrientation == .vertical {
            let contentWidth = contentExtent + inset.width * 2
            let margin = contentWidth > contentSize.width ? contentSize.width * ratio : 0
            // 表示領域より小さくはしない (縮めるとスクロールできる範囲が本文より短くなる)。
            target = NSSize(width: max(contentWidth, contentSize.width) + margin, height: frame.height)
        } else {
            let contentHeight = contentExtent + inset.height * 2
            let margin = contentHeight > contentSize.height ? contentSize.height * ratio : 0
            target = NSSize(width: frame.width, height: max(contentHeight, contentSize.height) + margin)
        }

        guard target != frame.size else { return }

        isApplyingDocumentEndMargin = true
        setFrameSize(target)
        isApplyingDocumentEndMargin = false
    }

    // MARK: - Drawing

    /// 標準の背景描画に加えてラインカーソル (現在行ハイライト) を描く。
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawLineCursorHighlight(in: rect)
    }

    // MARK: - First Responder (line cursor 切替)

    /// First responder 化したらラインカーソル更新 (前 firstResponder のクリア + 自分の描画)。
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            // サイドバー等にフォーカスが移った後もカーソルのあったペインを辿れるよう記録する
            (window?.windowController as? EditorWindowController)?.lastFocusedTextView = self
            invalidateLineCursorAcrossWindow()
        }
        return result
    }

    /// First responder を抜けたら、自分が持っていたハイライトをクリアする。
    /// 同ウィンドウ内で次の firstResponder がまだ確定していない瞬間でも自分の旧矩形だけは
    /// 確実に消すように invalidateLineCursorRegion を呼ぶ (中で activeCursorRange は
    /// firstResponder ベースなので nil 化されて旧矩形だけ dirty になる)。
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            invalidateLineCursorAcrossWindow()
            // スペースを押したままフォーカスが移ると keyUp が届かないので、ここで再開する。
            resumeSpeechPausedBySpaceKey()
        }
        return result
    }

    /// 同期的にdocumentTypeをRTFDに昇格させる（アラートなし）
    /// readSelection(from:type:)のような同期メソッドから呼ばれる
    /// ドラッグ＆ドロップ時は既にRTFDであるはずだが、念のため昇格を確認する
    func performUpgradeToRTFD() {
        guard let windowController = window?.windowController as? EditorWindowController,
              let document = windowController.textDocument else {
            return
        }

        // すでにRTFDなら何もしない
        if document.documentType == .rtfd {
            return
        }

        // RTFの場合はサイレントに昇格（ファイル自体を .rtf → .rtfd に置き換える）
        if document.documentType == .rtf {
            document.convertToRTFD()
        }
    }

    /// 画像挿入時にdocumentTypeをRTFDに昇格させる（必要に応じてアラートを表示）
    /// - Parameter completion: 昇格が完了（または不要）した場合にtrueを渡して呼び出される。キャンセルの場合はfalse。
    func upgradeToRTFDIfNeeded(completion: @escaping (Bool) -> Void) {
        guard let windowController = window?.windowController as? EditorWindowController,
              let document = windowController.textDocument else {
            completion(false)
            return
        }

        // すでにRTFDなら何もしない
        if document.documentType == .rtfd {
            completion(true)
            return
        }

        // RTFの場合はアラートを表示
        guard document.documentType == .rtf else {
            completion(false)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Convert this document to RTFD format?".localized
        alert.informativeText = "This document contains graphics or attachments and will be saved in RTFD format (RTF with graphics). RTFD documents may not be compatible with some applications. Do you want to convert?".localized
        alert.addButton(withTitle: "Convert".localized)
        alert.addButton(withTitle: "Duplicate".localized)
        alert.addButton(withTitle: "Cancel".localized)

        guard let parentWindow = window else {
            completion(false)
            return
        }

        alert.beginSheetModal(for: parentWindow) { response in
            switch response {
            case .alertFirstButtonReturn:
                // 変換: この書類のファイル自体を .rtf → .rtfd に置き換える（新規書類は作らない）
                document.convertToRTFD { converted in
                    completion(converted)
                }

            case .alertSecondButtonReturn:
                // 複製: 新しいRTFD書類を作成してコンテンツをコピー
                do {
                    guard let newDocument = try NSDocumentController.shared.makeUntitledDocument(ofType: "com.apple.rtfd") as? Document else {
                        completion(false)
                        return
                    }
                    newDocument.applyPresetData(NewDocData.richText)
                    newDocument.documentType = .rtfd
                    newDocument.updateFileTypeFromDocumentType()
                    NSDocumentController.shared.addDocument(newDocument)
                    newDocument.makeWindowControllers()
                    newDocument.showWindows()

                    // 元の書類のコンテンツをコピー
                    newDocument.textStorage.setAttributedString(document.textStorage)

                    completion(true)
                } catch {
                    completion(false)
                }

            default:
                // キャンセル
                completion(false)
            }
        }
    }

    /// 段落スタイル変更前の状態を保持（リスト検出用）
    var previousTextLists: [NSTextList]?

    /// 段落スタイル変更前の状態を保持
    var previousParagraphStyle: NSParagraphStyle?

    // MARK: - Text Replacement with Undo Support

    /// テキストまたは属性付きテキストを指定範囲に置換（Undo/Redo対応）
    /// すべてのテキスト変更はこのメソッドを経由することで、自動的にUndo/Redoがサポートされる
    /// - Parameters:
    ///   - range: 置換する範囲
    ///   - string: 置換するテキスト（String または NSAttributedString）
    func replaceString(in range: NSRange, with string: Any) {
        if let plainString = string as? String {
            if shouldChangeText(in: range, replacementString: plainString) {
                replaceCharacters(in: range, with: plainString)
                didChangeText()
            }
        } else if let attributedString = string as? NSAttributedString {
            if shouldChangeText(in: range, replacementString: attributedString.string) {
                textStorage?.beginEditing()
                textStorage?.replaceCharacters(in: range, with: attributedString)
                textStorage?.endEditing()
                didChangeText()
            }
        }
    }

    /// 指定範囲の属性を変更（Undo/Redo対応）
    /// 属性のみの変更なので、文字置換ではなく shouldChangeText(in:replacementString: nil)
    /// の標準パターンで textStorage を直接変更する。文字置換で行うと
    /// 「文字が編集された」として通知され、IME・一時属性・変更通知系に
    /// 副作用が出るうえ、対象範囲の属性付きコピーも無駄になるため。
    /// - Parameters:
    ///   - range: 変更する範囲
    ///   - attributes: 適用する属性の辞書
    func applyAttributes(_ attributes: [NSAttributedString.Key: Any], to range: NSRange) {
        guard let textStorage = textStorage,
              range.length > 0,
              range.location + range.length <= textStorage.length else { return }
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        // 全文など広い範囲でも O(ラン数²) にならないよう一括版を使う
        textStorage.jeditAddAttributes(attributes, range: range)
        didChangeText()
    }

    /// 指定範囲から属性を削除（Undo/Redo対応）
    /// applyAttributes と同じく属性のみの変更の標準パターンで行う。
    /// - Parameters:
    ///   - attributeKey: 削除する属性のキー
    ///   - range: 変更する範囲
    func removeAttribute(_ attributeKey: NSAttributedString.Key, from range: NSRange) {
        guard let textStorage = textStorage,
              range.length > 0,
              range.location + range.length <= textStorage.length else { return }
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        textStorage.jeditRemoveAttribute(attributeKey, range: range)
        didChangeText()
    }

    // MARK: - Drag Source / Destination Operation — See JeditTextView+DragDrop.swift

    // MARK: - Text/RTF File Drop Handling — See JeditTextView+DragDrop.swift

    // MARK: - Attach Files — See JeditTextView+DragDrop.swift

    // MARK: - Continuity Camera — See JeditTextView+DragDrop.swift

    // MARK: - Selection Change

    /// カーソル移動時に typingAttributes をカーソル位置のテキスト属性にリセットする。
    /// applyTextStyle 等でカスタム typingAttributes を設定した後、別の位置に
    /// カーソルを移動してもカスタム属性が持ち越されてしまう問題を防止する。
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        // 大きな書類では Writing Tools を無効化してから super を呼ぶ。super の中で
        // Writing Tools が選択変更を受けてアフォーダンス位置を計算し、書類全体の
        // レイアウトを強制してフリーズするのを防ぐ。文字数が閾値をまたいだ場合にも
        // 追従する (通常サイズでは Writing Tools はそのまま)。
        updateWritingToolsBehaviorForDocumentSize()

        // 診断: プログラム的な大ジャンプの発火経路特定用
        // (「開いただけでカーソルが前回の比較位置へ飛び、閉じる時に保存されて蘇る」
        //  問題の調査。TestFlight ユーザーログで機構は確定済みだが発火元が未特定。
        //  ユーザーのクリック/キー操作由来は currentEvent で除外する。確定後に削除予定)
        if !stillSelecting, !isMirroringSelection,
           let newLoc = ranges.first?.rangeValue.location,
           abs(newLoc - selectedRange().location) > 500 {
            let ev = NSApp.currentEvent
            let isUserInput = ev != nil && [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .keyDown].contains(ev!.type) && ev!.window === self.window
            if !isUserInput {
                let logger = Logger(subsystem: "jp.co.artman21.Jedit", category: "position")
                logger.error("programmatic caret jump \(self.selectedRange().location) -> \(newLoc) doc=\((self.window?.windowController?.document as? NSDocument)?.fileURL?.lastPathComponent ?? "?", privacy: .public)")
                for (i, frame) in Thread.callStackSymbols.dropFirst(1).prefix(10).enumerated() {
                    logger.error("  #\(i) \(frame, privacy: .public)")
                }
            }
        }

        // 文末の空行には文字がなく、ルーラーで設定した段落スタイルは typingAttributes
        // にしか残らない。カーソルが動かない再設定で失われないよう控えておく。
        let keptParagraphStyle = isCaretStayingInEmptyLastLine(ranges)
            ? typingAttributes[.paragraphStyle] : nil

        let selectedLength = ranges.reduce(0) { $0 + $1.rangeValue.length }
        let defersUpdates = !stillSelecting && selectedLength >= Self.deferredSelectionUpdateThreshold
        if defersUpdates { isDeferringSelectionUpdates = true }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if defersUpdates {
            isDeferringSelectionUpdates = false
            scheduleDeferredSelectionUpdates()
        }

        // ラインカーソル (現在行ハイライト) の再描画。stillSelecting 中も矩形変化の
        // 可能性があるので毎回呼ぶ。中で UserDefaults を見てオフ時は何もしない。
        // ページ表示モードで複数 textView が同じ layoutManager を共有するため、
        // 自分だけでなく同ウィンドウの全 textView を invalidate する (旧位置クリア + 新位置描画)。
        invalidateLineCursorAcrossWindow()

        // ドラッグ中（stillSelecting）は更新しない
        guard !stillSelecting else { return }

        // リッチテキストのみ対象
        guard isRichText, let textStorage = textStorage, textStorage.length > 0 else { return }

        // 挿入ポイント（選択範囲なし）の場合のみリセット
        guard let firstRange = ranges.first?.rangeValue,
              firstRange.length == 0 else { return }

        // カーソル位置のテキスト属性を取得して typingAttributes に反映
        // カーソルが文末にある場合は直前の文字の属性を使用
        let attrIndex = firstRange.location > 0
            ? firstRange.location - 1
            : firstRange.location
        if attrIndex < textStorage.length {
            var attrs = textStorage.attributes(at: attrIndex, effectiveRange: nil)
            // リンク属性は持ち越さない（リンク文字列の直後でリンクが継続するのを防ぐ）
            attrs.removeValue(forKey: .link)
            // 段落の先頭では「直前の文字」が前の段落の改行になる。その段落スタイルを
            // 持ち越すと、入力した文字のスタイルが段落全体に及び、空行にルーラーで
            // 設定したタブが消えたり、表のセルの枠が壊れたりする。段落スタイルは
            // 常にカーソルのある段落のものを使う。
            if firstRange.location < textStorage.length {
                attrs[.paragraphStyle] = textStorage.attribute(
                    .paragraphStyle, at: firstRange.location, effectiveRange: nil)
            } else if let keptParagraphStyle {
                attrs[.paragraphStyle] = keptParagraphStyle
            }
            typingAttributes = attrs
        }
    }

    /// 文末の空行 (改行の後ろで、文字がない行) にあるカーソルが、同じ位置に設定し直されるかどうか
    private func isCaretStayingInEmptyLastLine(_ ranges: [NSValue]) -> Bool {
        guard ranges.count == 1, let range = ranges.first?.rangeValue,
              range.length == 0, range == selectedRange(),
              let text = textStorage?.string as NSString?,
              range.location > 0, range.location == text.length else { return false }
        return text.paragraphRange(for: range).length == 0
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        // JEDITANCHOR: リンクのクリック → アンカー位置にジャンプ（Cmd 不要）
        if event.clickCount == 1,
           let anchorID = anchorLinkAtPoint(point) {
            if let document = window?.windowController?.document as? Document {
                document.selectAnchor(identifier: anchorID, registerUndo: true)
            }
            return
        }

        // Cmd+クリックで URL/ファイルパスを開く（Cmd+ドラッグ選択と共存）
        // super.mouseDown() に渡すと不連続選択として消費されるため、
        // リンク位置では自前でマウスをトラッキングしてクリックかドラッグかを判定する。
        if event.modifierFlags.contains(.command),
           event.clickCount == 1,
           urlAtPoint(point) != nil || filePathAtPoint(point) != nil,
           let eventWindow = event.window {

            var didDrag = false
            while let nextEvent = eventWindow.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
                if nextEvent.type == .leftMouseUp { break }
                let dragPoint = convert(nextEvent.locationInWindow, from: nil)
                let dx = dragPoint.x - point.x
                let dy = dragPoint.y - point.y
                if dx * dx + dy * dy >= 9.0 {
                    didDrag = true
                    break
                }
            }

            if didDrag {
                // ドラッグ → super に渡して通常の選択処理
                suppressScrollRangeToVisible = true
                super.mouseDown(with: event)
                suppressScrollRangeToVisible = false
            } else {
                // クリック → URL/ファイルパスを開く
                // URLを先にチェック（filePathAtPoint が URL の一部を誤検出する場合があるため）
                if let url = urlAtPoint(point) {
                    NSWorkspace.shared.open(url)
                } else if let filePath = filePathAtPoint(point) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: filePath)])
                }
            }
            return
        }

        // Check for double-click on an attachment
        if event.clickCount == 2 {
            // アタッチメントがファイルアタッチメント（非画像）の場合は対応アプリで開く
            if let attachment = attachmentAtPoint(point),
               isFileAttachment(attachment) {
                openFileAttachment(attachment)
                return
            }

            // 画像アタッチメントの場合はリサイズパネルを表示
            if let controller = imageResizeController,
               controller.handleClick(in: self, at: point) {
                return
            }
        }

        // Not an attachment double-click, proceed with normal behavior
        // mouseDown 中の不要な自動スクロールを抑制して画面揺れを防止
        suppressScrollRangeToVisible = true
        super.mouseDown(with: event)
        suppressScrollRangeToVisible = false
    }

    /// 指定位置 (キャレット位置) が visibleRect 内に見えているかを判定する。
    /// `scrollRangeToVisible` の length=0 ガード、および `scrollToVisible(_:)` の
    /// IME / ルーラー自動補正抑制で共有する。
    ///
    /// - 縦書きでは `boundingRect(forGlyphRange: length=0)` が `width=0, height=行高さ` の細い rect を返すため、
    ///   `NSRect.isEmpty` (片軸 0 で true) ではガードが効かない。width/height 両方が 0 のときだけ無効とみなす。
    /// - origin 1 点でなく rect 全体と visibleRect の軸別重なりで判定する。
    ///   `NSRect.intersects` は片軸 0 の rect で false を返すため使わない。
    /// キャレットが可視領域に「完全に収まっている」か。
    ///
    /// 以前は軸ごとの重なりで判定していたが、それだと画面の端で半分だけ覗いている
    /// 文字まで「見えている」と扱われる。自動スクロールをそれで抑制すると、入力中の
    /// 文字が端に隠れたままスクロールが止まる (横書きなら最下行の右端、縦書きなら
    /// 左端の行で再現)。そのため内包判定に変えた。端にかかっている間はスクロールが
    /// 通り、完全に見える位置まで動いた時点で以降は抑制されるので、暴走はしない。
    ///
    /// `NSRect.contains(_:)` は幅または高さが 0 の矩形を常に「含まれない」と判定する。
    /// 挿入点の矩形は幅 0 (縦書きでは高さ 0) になるため使えない。軸ごとに内包を見る。
    private func isLocationAlreadyVisible(_ location: Int) -> Bool {
        guard let cursorRect = caretRect(at: location) else { return false }
        // ズーム時のサブピクセル座標精度問題に対応するため、少しマージンを持たせる。
        // ルーラーに隠れる帯は除いた領域で判定する (visibleContentRect 参照)。
        let marginedVisibleRect = visibleContentRect.insetBy(dx: -2, dy: -2)

        // 縦書き・横書きとも内包で判定する。重なりだと画面の端で半分だけ覗いている
        // 文字まで「見えている」と扱われ、入力中の文字が端に隠れたままスクロールが
        // 止まってしまう (横書きなら最下行の右端、縦書きなら左端の行で再現)。
        let containsX = cursorRect.minX >= marginedVisibleRect.minX
            && cursorRect.maxX <= marginedVisibleRect.maxX
        let containsY = cursorRect.minY >= marginedVisibleRect.minY
            && cursorRect.maxY <= marginedVisibleRect.maxY
        return containsX && containsY
    }

    /// この textView が縦書きかどうか。
    ///
    /// `layoutOrientation` だけに頼らない。Jedit は書字方向を EditorWindowController 側の
    /// `isVerticalLayout` でも保持しており、textView を作り直す経路 (ページモード等) では
    /// `setLayoutOrientation` の適用タイミング次第で `layoutOrientation` がまだ
    /// `.horizontal` のことがある。取りこぼすと横書き用のスクロール抑制が縦書きにかかり、
    /// カーソル追従が止まるため、どちらか一方でも縦書きなら縦書きとして扱う。
    private var isVerticalTextLayout: Bool {
        if layoutOrientation == .vertical { return true }
        if let controller = window?.windowController as? EditorWindowController,
           controller.isVerticalLayout {
            return true
        }
        return false
    }

    /// ルーラーに隠れる帯を除いた、実際に本文が見えている領域。
    ///
    /// AppKit はルーラーの厚みを clip view の frame ではなく bounds 原点で吸収する
    /// (EditorWindowController+ViewConfig.swift の documentScrollOffset 参照)。
    /// そのため `visibleRect` にはルーラーの下に隠れている帯が含まれてしまい、
    /// そこにキャレットがあっても「見えている」と判定されてしまう。縦書きでは縦ルーラーが
    /// 左端に出るため、左端の行に入力した文字がルーラーの下に隠れているのに追従スクロール
    /// しない、という症状になっていた (実測: 可視範囲が言う端まで 14pt の余裕があるのに
    /// 実際には隠れている = ルーラーの厚みぶん)。
    ///
    /// 横書きはルーラーが上端に出るので、上端 (flipped 座標の minY 側) だけを縮める。
    /// AppKit 自身もこの帯を除いて見せる (実測: visibleRect 2016..2533 / ルーラー 29pt で
    /// AppKit の見せる矩形が y=2045.5 から始まる)。以前は横書きも四辺を縮めていたため、
    /// 行頭のキャレット (x=5) が常に「見えていない」と判定され、勝手スクロールの
    /// ガードがほとんど効いていなかった。
    ///
    /// 縦書きは厚みがどの辺に効くかが書字方向と AppKit の内部事情で変わるため、方向を
    /// 決め打ちせず四辺すべてを縮める。判定が厳しくなる方向なので、取りこぼして隠れたまま
    /// になるより安全。
    var visibleContentRect: NSRect {
        let rect = visibleRect
        guard let scrollView = enclosingScrollView, scrollView.rulersVisible else { return rect }
        let ruler = isVerticalTextLayout ? scrollView.verticalRulerView : scrollView.horizontalRulerView
        guard let thickness = ruler?.requiredThickness, thickness > 0 else { return rect }
        if isVerticalTextLayout {
            return rect.insetBy(dx: thickness, dy: thickness)
        }
        var content = rect
        content.origin.y += thickness
        content.size.height = max(0, content.height - thickness)
        return content
    }

    /// キャレットより前のレイアウトが確定しているか。
    ///
    /// 横書きは非連続レイアウトで、未レイアウトの部分の高さを推定値で埋めている。
    /// AppKit がテキストビューの寸法を測り直している最中は、キャレットより前が
    /// 推定値に戻っていることがあり、そのときのキャレット位置は当てにならない
    /// (実測: 本当は y=2349 のキャレットが y=475 と出る)。これを信じて
    /// 「キャレットが見えていない」とスクロールを通すと、画面が一瞬ずれる。
    private func isCaretPositionReliable(_ location: Int) -> Bool {
        guard let layoutManager = layoutManager else { return false }
        guard layoutManager.allowsNonContiguousLayout else { return true }
        return layoutManager.firstUnlaidCharacterIndex() >= location
    }

    /// 入力中のキャレットが可視領域の端から 1 行ぶんだけはみ出したとき、はみ出したぶんだけ
    /// スクロールする。スクロールしたら true。
    ///
    /// AppKit の scrollRangeToVisible は、キャレットが少しでも見えなくなるとキャレットを
    /// 画面の中央に置く (素の NSTextView でも同じ。最下行で改行すると半ページ飛ぶ)。
    /// 下端に数ポイント隠れただけでも半ページ飛ぶため、入力中は勝手にスクロールして
    /// 入力位置を見失ったように見えていた。入力による追従は 1 行ずつで足りるので、端に
    /// 接しているときだけ最小限のスクロールにする。離れた場所へのジャンプ (検索・
    /// ブックマーク等) や横方向のはみ出しは、従来どおり AppKit に任せる。
    private func scrollCaretMinimallyIfNearEdge(_ location: Int) -> Bool {
        guard !isVerticalTextLayout,
              let caret = caretRect(at: location),
              let scrollView = enclosingScrollView else { return false }
        let content = visibleContentRect
        guard caret.minX >= content.minX - 2, caret.maxX <= content.maxX + 2 else { return false }

        let slack = max(caret.height, 1)
        let dy: CGFloat
        if caret.maxY > content.maxY, caret.minY <= content.maxY + slack {
            dy = caret.maxY - content.maxY
        } else if caret.minY < content.minY, caret.maxY >= content.minY - slack {
            dy = caret.minY - content.minY
        } else {
            return false
        }

        scrollClipView(of: scrollView, byY: dy)
        return true
    }

    /// 縦に dy だけスクロールする。行き先は画素に揃え、端数は動かす向きへ切り上げる
    /// (見せたい行が端で欠けないように)。
    ///
    /// 半画素の位置に止めると、そのあと高さが変わるたびに AppKit の丸めで表示がずれる
    /// (keepingScrollPositionOnHeightChange 参照)。
    private func scrollClipView(of scrollView: NSScrollView, byY dy: CGFloat) {
        let clipView = scrollView.contentView
        var bounds = clipView.bounds
        bounds.origin.y += dy
        let pixelsPerPoint = clipView.convertToBacking(NSSize(width: 1, height: 1)).height
        if pixelsPerPoint > 0 {
            // 計算誤差で 1 画素余分に動かないよう、わずかな端数は無視する
            let pixels = bounds.origin.y * pixelsPerPoint
            let aligned = dy > 0 ? (pixels - 0.01).rounded(.up) : (pixels + 0.01).rounded(.down)
            bounds.origin.y = aligned / pixelsPerPoint
        }
        clipView.scroll(to: clipView.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    // MARK: - 入力時のスクロール位置

    /// 入力の処理中か。true の間は AppKit の自動スクロールを止め、処理のあとで
    /// `keepingScrollPositionForInput` がまとめて位置を決める。
    private var isDeferringScrollForInput = false

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        keepingScrollPositionForInput {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        keepingScrollPositionForInput {
            super.insertText(string, replacementRange: replacementRange)
        }
    }

    override func deleteBackward(_ sender: Any?) {
        keepingScrollPositionForInput { super.deleteBackward(sender) }
    }

    /// 1 回の入力の前後で表示位置を保ち、キャレットがはみ出したぶんだけスクロールする。
    ///
    /// 横書きは非連続レイアウトなので、1 回の入力の途中で本文の高さが一時的に縮む。
    /// 書類の末尾では、そのとき AppKit が位置を押し戻し、そのあとの追従で戻すため、
    /// 変換中に画面が跳ねていた。また、長い変換文字列が一度に 2 行以上折り返したり、
    /// 仮の位置にあった段落が入力で組み直されたりして、キャレットが 1 行より多く
    /// はみ出すと、AppKit がキャレットを画面の中央へ寄せて大きく飛んでいた。
    /// 途中の動きは無視し、処理が済んでから、入力前の位置を基準に 1 回だけ決める。
    ///
    /// 入力前にキャレットが画面外にあるときと、画面の半分より大きく離れたとき
    /// (長い文章の貼り付けなど) は、従来どおり AppKit に任せる。
    private func keepingScrollPositionForInput(_ edit: () -> Void) {
        guard !isDeferringScrollForInput, !isInsideScrollRangeToVisible, !suppressScrollRangeToVisible,
              !isVerticalTextLayout,
              let scrollView = enclosingScrollView, scrollView.documentView === self,
              let before = caretRect(at: selectedRange().location),
              before.maxY > visibleContentRect.minY, before.minY < visibleContentRect.maxY + 2 else {
            edit()
            return
        }
        let clipView = scrollView.contentView
        let savedOrigin = clipView.bounds.origin

        isDeferringScrollForInput = true
        edit()
        isDeferringScrollForInput = false

        // 本文が短くなって末尾を越えるときは、AppKit と同じく末尾までに収める
        var bounds = clipView.bounds
        bounds.origin.y = savedOrigin.y
        let constrained = clipView.constrainBoundsRect(bounds).origin.y
        // 収まっているのに画素へ丸められただけの差では動かさない
        let baseY = abs(constrained - savedOrigin.y) < 1 ? savedOrigin.y : constrained

        let location = selectedRange().location
        guard let caret = caretRect(at: location) else { return }
        let content = visibleContentRect.offsetBy(dx: 0, dy: baseY - clipView.bounds.origin.y)
        var dy: CGFloat = 0
        if caret.maxY > content.maxY {
            dy = caret.maxY - content.maxY
        } else if caret.minY < content.minY {
            dy = caret.minY - content.minY
        }
        if clipView.bounds.origin.y != baseY {
            clipView.setBoundsOrigin(NSPoint(x: clipView.bounds.origin.x, y: baseY))
            scrollView.reflectScrolledClipView(clipView)
        }
        // 「折り返さない」の長い行では、端から 1pt でも出るとキャレットが見えなくなる。
        // isLocationAlreadyVisible は 2pt まで見えている扱いにするので、その判定を通さない。
        let isOutsideHorizontally = caret.minX < content.minX || caret.maxX + 1 > content.maxX
        if abs(dy) > content.height / 2 || isOutsideHorizontally {
            let wasRevealing = isPerformingExplicitReveal
            isPerformingExplicitReveal = isOutsideHorizontally || wasRevealing
            scrollRangeToVisible(selectedRange())
            isPerformingExplicitReveal = wasRevealing
        } else if abs(dy) > 0.01 {
            scrollClipView(of: scrollView, byY: dy)
        }
    }

    /// 指定位置のキャレット矩形 (テキストビュー座標系)。面積を持たないときは nil。
    ///
    /// 縦書きでは `boundingRect(forGlyphRange: length=0)` が `width=0, height=行高さ` の
    /// 細い rect を返すため、`NSRect.isEmpty` (片軸 0 で true) では誤判定する。
    /// width/height の両方が 0 のときだけ無効とみなす。
    private func caretRect(at location: Int) -> NSRect? {
        guard let layoutManager = layoutManager, let textContainer = textContainer else {
            return nil
        }
        let glyphCount = layoutManager.numberOfGlyphs
        let clamped = min(location, glyphCount)
        let endRect: NSRect
        if clamped < glyphCount {
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: NSRange(location: clamped, length: 0),
                actualCharacterRange: nil
            )
            endRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        } else if isVerticalTextLayout || glyphCount == 0
                    || layoutManager.extraLineFragmentRect.height > 0 {
            endRect = layoutManager.extraLineFragmentRect
        } else {
            // 改行で終わらない書類の末尾。最後の文字の右端がキャレットの位置になる
            let last = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphCount - 1, length: 1), in: textContainer)
            endRect = NSRect(x: last.maxX, y: last.minY, width: 0, height: last.height)
        }
        guard endRect.width > 0 || endRect.height > 0 else { return nil }
        return endRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// このスクロール要求が「既に見えているものを見せ直すだけ」かどうか。
    ///
    /// length == 0 は insertText 等が呼ぶ単独キャレット位置の可視化要求で、
    /// キャレットが見えていれば何もしなくてよい。
    ///
    /// length > 0 の要求には、性質のまったく違う 2 種類が混ざっている。
    ///
    /// 1. 呼び出し側が意図した「まだ見えていない場所を見せる」要求。ペースト範囲・
    ///    検索ヒット・ブックマーク・AppleScript のいずれも、例外なく setSelectedRange
    ///    してから呼ぶので、範囲は選択範囲と一致する。
    ///
    /// 2. AppKit がテキストビューのリサイズに付随して投げてくる自動補正。
    ///    `_resizeTextViewForTextContainer:` が「レイアウト済み範囲」を渡してくるだけで、
    ///    選択範囲とは無関係 (実測で sel={8,0} に対し range={18,724})。
    ///
    /// 選択範囲と一致しない length > 0 の要求は 2 とみなして捨てる。一致する場合も、
    /// その位置が既に見えているなら見せ直す必要はない。
    private func isRedundantVisibilityRequest(_ range: NSRange) -> Bool {
        guard range.location != NSNotFound else { return false }
        // アプリ側が revealRange(_:) で明示的に頼んだ可視化は常に通す。
        // 下の「選択範囲と一致しない length > 0 は捨てる」判定は AppKit の自動補正を
        // 見分けるためのもので、選択を動かさずに表示だけ動かしたい呼び出しには効かない。
        if isPerformingExplicitReveal { return false }
        if range.length == 0 {
            return isLocationAlreadyVisible(range.location)
        }
        // 縦書きは従来どおり length > 0 を常に super へ渡す。以下の判定は横書きの
        // 勝手スクロール対策として足したもので、縦書きでは可視判定が座標系の都合で
        // 当てにならず (isLocationAlreadyVisible のコメント参照)、追従スクロールまで
        // 止めてしまう。縦書きの勝手スクロールは scrollToVisible 側の既存ガードが担う。
        guard !isVerticalTextLayout else { return false }
        guard range == selectedRange() else { return true }
        return isLocationAlreadyVisible(range.location)
    }

    /// AppKit の自動スクロールは `scrollRangeToVisible` / `scrollToVisible` だけでなく、
    /// `scrollPoint:` (Swift では `scroll(_:)`) からも来る。
    ///
    /// `_resizeTextViewForTextContainer:` は、テキストビューの寸法を測り直したあと
    /// 分岐によって `scrollRangeToVisible` を呼ぶ経路と `scrollPoint:` を呼ぶ経路の
    /// 両方を持つ (実測でオフセット +2768 と +2844)。日本語入力中は setMarkedText →
    /// textStorage の endEditing → このリサイズ、という流れが 1 打鍵ごとに走るため、
    /// 後者の経路から勝手なスクロールが漏れ、書類の先頭付近を編集していると 1 行目が
    /// 画面外へ押し出されていた。scrollPoint: は他の 2 つとは別のメソッドなので、
    /// あちらのガードでは止められない。
    ///
    /// Jedit 自身はこのメソッドを呼んでいないが、AppKit の `scrollPageDown:` /
    /// `scrollLineDown:` 等 (Page Down キーなど) もこの経路を使う (実測)。これらは
    /// isPerformingScrollCommand で素通しにし、それ以外の AppKit の自動補正だけを抑制する。
    /// キャレットが画面外にあるときは通すので、カーソル追従は保たれる。
    override func scroll(_ point: NSPoint) {
        if isDeferringScrollForInput { return }
        // 縦書きは対象外。座標系の都合で可視判定が当てにならず、カーソル追従まで
        // 止めてしまう (isLocationAlreadyVisible のコメント参照)。
        // 他のどの判定よりも先に返して、縦書きでは完全に素通しにする。
        if isVerticalTextLayout {
            super.scroll(point)
            return
        }
        // 正当な scrollRangeToVisible の内部処理由来と、ユーザーのスクロール操作は通す。
        if isInsideScrollRangeToVisible || isPerformingScrollCommand {
            super.scroll(point)
            return
        }
        if suppressScrollRangeToVisible { return }
        let location = selectedRange().location
        if isLocationAlreadyVisible(location) { return }
        // 寸法の測り直し中はキャレット位置が推定値に戻っていることがあり、
        // 「見えていない」という判定そのものが当てにならない (isCaretPositionReliable 参照)。
        if !isCaretPositionReliable(location) { return }
        super.scroll(point)
    }

    /// `scrollPageDown:` 等のユーザーのスクロール操作を実行中か。
    private var isPerformingScrollCommand = false

    /// ユーザーが明示的に頼んだスクロールを、自動スクロール抑止のガード
    /// (`scroll(_:)` / `scrollToVisible(_:)`) を素通しにして実行する。
    /// 選択が既に見えていても表示位置を動かすコマンド (選択を中央へ / 上部へ 等) は
    /// 必ずこれで包むこと。包まないと「選択が見えているから不要」と捨てられる。
    func performScrollCommand(_ body: () -> Void) {
        isPerformingScrollCommand = true
        defer { isPerformingScrollCommand = false }
        body()
    }

    /// 「選択を表示領域の中央へ」。選択が既に見えているときこそ使うコマンドなので、
    /// 「見えているなら動かさない」ガードの対象外にする。
    override func centerSelectionInVisibleArea(_ sender: Any?) {
        performScrollCommand { super.centerSelectionInVisibleArea(sender) }
    }

    override func scrollPageDown(_ sender: Any?) {
        performScrollCommand { super.scrollPageDown(sender) }
    }

    override func scrollPageUp(_ sender: Any?) {
        performScrollCommand { super.scrollPageUp(sender) }
    }

    override func scrollLineDown(_ sender: Any?) {
        performScrollCommand { super.scrollLineDown(sender) }
    }

    override func scrollLineUp(_ sender: Any?) {
        performScrollCommand { super.scrollLineUp(sender) }
    }

    /// 指定範囲が可視領域からはみ出したぶんだけスクロールする。
    /// スクロールした / もともと見えていた場合は true、扱えない場合は false。
    ///
    /// AppKit の `scrollRangeToVisible` は対象が少しでも隠れると画面中央へ寄せるため、
    /// 読み上げのように少しずつ進む追従では 1 行ぶんはみ出しただけで半ページ飛び、
    /// 読み上げ位置を見失う。ここでは足りないぶんだけ動かす。
    ///
    /// 範囲が表示領域より高いときは先頭を上端に合わせる (末尾に合わせると読み始めが
    /// 画面外になる)。縦書きは座標系の都合で扱えないので false を返し、従来どおり
    /// AppKit に任せる。
    private func scrollRangeMinimally(_ range: NSRange) -> Bool {
        guard !isVerticalTextLayout,
              let layoutManager = layoutManager,
              let textContainer = textContainer,
              let scrollView = enclosingScrollView else { return false }

        let glyphRange = layoutManager.glyphRange(forCharacterRange: range,
                                                  actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        guard rect.height > 0 else { return false }
        rect = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)

        let content = visibleContentRect
        let dy: CGFloat
        if rect.height >= content.height {
            dy = rect.minY - content.minY
        } else if rect.maxY > content.maxY {
            dy = rect.maxY - content.maxY
        } else if rect.minY < content.minY {
            dy = rect.minY - content.minY
        } else {
            return true  // 既に全体が見えている
        }
        guard abs(dy) > 0.5 else { return true }

        scrollClipView(of: scrollView, byY: dy)
        return true
    }

    /// アプリ側が意図して出した可視化要求を処理中か。
    private var isPerformingExplicitReveal = false

    /// 「この範囲を見せたい」とアプリ側から明示的に頼むときの入口。
    ///
    /// `scrollRangeToVisible` は AppKit もテキストビューのリサイズに付随して呼んでくる
    /// ため、選択範囲と一致しない length > 0 の要求は自動補正とみなして捨てている
    /// (isRedundantVisibilityRequest 参照)。したがって **選択を動かさずに表示だけ
    /// 動かしたい呼び出しは、そのままでは無視される**。
    ///
    /// スマートインデックスのジャンプ、読み上げ位置の追従、検索ヒットの表示復帰の
    /// ように、選択を変えずに (あるいは選択より広い範囲を) 見せたいときは必ず
    /// こちらを使うこと。
    /// - Parameter minimally: true のとき、はみ出したぶんだけスクロールする
    ///   (AppKit の「中央へ寄せる」動作を使わない)。読み上げの追従のように、
    ///   少しずつ進む可視化で位置を見失わせたくない場合に使う。
    func revealRange(_ range: NSRange, minimally: Bool = false) {
        if minimally, scrollRangeMinimally(range) { return }
        isPerformingExplicitReveal = true
        defer { isPerformingExplicitReveal = false }
        scrollRangeToVisible(range)
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        if isDeferringScrollForInput { return }
        if suppressScrollRangeToVisible { return }
        // レイアウト中の再帰呼び出しを防止（テーブル挿入後のペースト等で
        // calculateStatistics → layout → scrollRangeToVisible → layout の
        // 無限ループが発生する問題を回避）
        if isInsideScrollRangeToVisible { return }

        if isRedundantVisibilityRequest(range) {
            return
        }

        // 入力中のキャレットが端から少しはみ出しただけなら、AppKit に中央へ
        // 寄せさせず、はみ出したぶんだけスクロールする
        if range.length == 0, range == selectedRange(),
           scrollCaretMinimallyIfNearEdge(range.location) {
            return
        }

        isInsideScrollRangeToVisible = true
        super.scrollRangeToVisible(range)
        isInsideScrollRangeToVisible = false
    }

    /// ルーラー描画 → `textContainerOrigin` → `usedRectForTextContainer` →
    /// `_resizeTextViewForTextContainer:` のパスで AppKit が自動的にこのメソッドを呼び、
    /// 入力毎に画面が勝手にスクロールする (特に日本語 IME 入力中、縦書きで顕著)。
    /// キャレットが既に画面内なら不要な自動補正とみなして抑制する。
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        if isDeferringScrollForInput { return false }
        // scrollRangeToVisible(length>0) の内部処理由来 (super.scrollRangeToVisible の
        // 中から呼ばれる) は通す。これがペースト範囲を見せる本来のスクロールを担う。
        // ユーザーが明示的に頼んだスクロール (選択を中央へ 等) も通す。
        if isInsideScrollRangeToVisible || isPerformingScrollCommand {
            return super.scrollToVisible(rect)
        }
        let selection = selectedRange()
        if selection.length == 0, isLocationAlreadyVisible(selection.location) {
            return false
        }
        // IME 変換中は文節の選択で selection.length > 0 になり、上のキャレット判定が
        // 働かなくなる。変換地点が見えているなら、これも見せ直す必要のない自動補正
        // とみなして抑制する。
        if !isVerticalTextLayout,
           hasMarkedText(), isLocationAlreadyVisible(selection.location) {
            return false
        }
        return super.scrollToVisible(rect)
    }

    /// 指定座標にあるNSTextAttachmentを取得
    private func attachmentAtPoint(_ point: NSPoint) -> NSTextAttachment? {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer,
              let textStorage = textStorage,
              textStorage.length > 0 else {
            return nil
        }

        let textContainerOrigin = textContainerOrigin
        let locationInContainer = NSPoint(
            x: point.x - textContainerOrigin.x,
            y: point.y - textContainerOrigin.y
        )

        let glyphIndex = layoutManager.glyphIndex(for: locationInContainer, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length else { return nil }

        let attributes = textStorage.attributes(at: charIndex, effectiveRange: nil)
        return attributes[.attachment] as? NSTextAttachment
    }

    /// 指定座標にある JEDITANCHOR: リンクの UUID を取得する。
    /// ブックマークアンカーへのリンクは通常の URL ではないため、別メソッドで処理する。
    private func anchorLinkAtPoint(_ point: NSPoint) -> String? {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer,
              let textStorage = textStorage,
              textStorage.length > 0 else {
            return nil
        }

        let locationInContainer = NSPoint(
            x: point.x - textContainerOrigin.x,
            y: point.y - textContainerOrigin.y
        )

        let glyphIndex = layoutManager.glyphIndex(for: locationInContainer, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length else { return nil }

        let attributes = textStorage.attributes(at: charIndex, effectiveRange: nil)
        if let link = attributes[.link] {
            // link 属性値は String / URL / NSURL のいずれかになりうる
            let linkString: String?
            if let str = link as? String {
                linkString = str
            } else if let url = link as? URL {
                linkString = url.absoluteString
            } else if let url = link as? NSURL {
                linkString = url.absoluteString
            } else {
                linkString = nil
            }
            // 書類内リンク (JEDITLINK:) とアンカー由来 (JEDITANCHOR:) の両方を受け付け、
            // ジャンプ先のアンカー ID に正規化して返す
            if let str = linkString,
               let anchorID = BookmarkLinkScheme.anchorID(fromLinkValue: str) {
                return anchorID
            }
        }
        return nil
    }

    /// 指定座標にあるURLを取得（.link属性またはベアURL検出）
    private func urlAtPoint(_ point: NSPoint) -> URL? {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer,
              let textStorage = textStorage,
              textStorage.length > 0 else {
            return nil
        }

        let textContainerOrigin = textContainerOrigin
        let locationInContainer = NSPoint(
            x: point.x - textContainerOrigin.x,
            y: point.y - textContainerOrigin.y
        )

        let glyphIndex = layoutManager.glyphIndex(for: locationInContainer, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length else { return nil }

        // 1. .link属性があればそれを使う（Markdownリンクなど）
        let attributes = textStorage.attributes(at: charIndex, effectiveRange: nil)
        if let link = attributes[.link] {
            if let url = link as? URL {
                return url
            } else if let urlString = link as? String, let url = URL(string: urlString) {
                return url
            }
        }

        // 2. テキストからベアURLを検出
        let string = textStorage.string as NSString
        // クリック位置を含む行の範囲を取得
        let lineRange = string.lineRange(for: NSRange(location: charIndex, length: 0))
        let lineString = string.substring(with: lineRange)

        // URLパターンで検索
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let matches = detector.matches(in: lineString, range: NSRange(location: 0, length: lineString.utf16.count))

        // クリック位置がURL範囲内にあるかチェック
        let charOffsetInLine = charIndex - lineRange.location
        for match in matches {
            if match.range.contains(charOffsetInLine), let url = match.url {
                return url
            }
        }

        return nil
    }

    /// 指定座標にあるファイルパスを取得（絶対パスまたは~/パス）
    private func filePathAtPoint(_ point: NSPoint) -> String? {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer,
              let textStorage = textStorage,
              textStorage.length > 0 else {
            return nil
        }

        let locationInContainer = NSPoint(
            x: point.x - textContainerOrigin.x,
            y: point.y - textContainerOrigin.y
        )

        let glyphIndex = layoutManager.glyphIndex(for: locationInContainer, in: textContainer)
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length else { return nil }

        let nsString = textStorage.string as NSString
        let lineRange = nsString.lineRange(for: NSRange(location: charIndex, length: 0))
        let lineString = nsString.substring(with: lineRange)
        let charOffsetInLine = charIndex - lineRange.location

        // パスの正規表現: ~/... または /... で始まり、引用符・制御文字などで終わる
        // スペースを含む macOS パスに対応するため、空白は区切りに含めない
        // U+FFFC（Object Replacement Character: 画像アタッチメント）も除外
        let pattern = "(?:~/|/)[^\"'<>|;\\t\\n\\r\u{FFFC}]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let matches = regex.matches(in: lineString, range: NSRange(location: 0, length: lineString.utf16.count))

        for match in matches {
            guard match.range.contains(charOffsetInLine) else { continue }

            var pathString = (lineString as NSString).substring(with: match.range)

            // 末尾の空白・句読点を除去
            while let last = pathString.last, ".,;:!?)]} \t".contains(last) {
                pathString = String(pathString.dropLast())
            }

            // クリック位置がトリム後のパス範囲内かチェック
            let pathStartInLine = match.range.location
            let pathLengthUtf16 = (pathString as NSString).length
            guard charOffsetInLine >= pathStartInLine,
                  charOffsetInLine < pathStartInLine + pathLengthUtf16 else {
                continue
            }

            // チルダ展開（サンドボックスアプリでは expandingTildeInPath がコンテナパスに
            // 展開されるため、実際のホームディレクトリを使う）
            let expanded = expandTilde(in: pathString)

            // ファイルの存在を確認できればそのパスを返す
            if let resolved = resolveExistingPath(expanded) {
                return resolved
            }

            // スペースを含むパスが誤って長くマッチした場合 → 末尾をスペース単位で削る
            var candidate = pathString
            var found = false
            while let spaceRange = candidate.range(of: " ", options: .backwards) {
                candidate = String(candidate[..<spaceRange.lowerBound])
                let candidateLengthUtf16 = (candidate as NSString).length
                // クリック位置が候補パスの範囲外になったら終了
                guard charOffsetInLine < pathStartInLine + candidateLengthUtf16 else { break }

                let expandedCandidate = expandTilde(in: candidate)
                if let resolved = resolveExistingPath(expandedCandidate) {
                    found = true
                    return resolved
                }
            }

            // サンドボックスで fileExists が制限される場合があるため、
            // 存在確認できなくてもパスパターンに合致すれば返す
            // （Finder 側でファイルの有無を処理する）
            if !found {
                return expanded
            }
        }

        return nil
    }

    /// チルダをサンドボックスの影響を受けない実際のホームディレクトリに展開する。
    /// expandingTildeInPath はサンドボックスコンテナに展開されてしまうため使用しない。
    private func expandTilde(in path: String) -> String {
        guard path.hasPrefix("~/") else { return path }
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return String(cString: dir) + String(path.dropFirst(1))
        }
        return (path as NSString).expandingTildeInPath
    }

    /// パスの存在を確認する。Unicode 正規化（NFC/NFD）の違いも考慮し、
    /// ファイルが見つからない場合は親ディレクトリの存在もチェックする。
    private func resolveExistingPath(_ path: String) -> String? {
        let fm = FileManager.default

        // そのままのパスで確認
        if fm.fileExists(atPath: path) {
            return path
        }
        // Unicode NFC（合成済み）で再試行
        let nfc = path.precomposedStringWithCanonicalMapping
        if nfc != path, fm.fileExists(atPath: nfc) {
            return nfc
        }
        // Unicode NFD（分解済み）で再試行
        let nfd = path.decomposedStringWithCanonicalMapping
        if nfd != path, nfd != nfc, fm.fileExists(atPath: nfd) {
            return nfd
        }
        // ファイルが見つからないが祖先ディレクトリが存在する場合はパスを返す
        // （サンドボックスにより fileExists が false を返す場合への対策）
        var ancestor = (path as NSString).deletingLastPathComponent
        while !ancestor.isEmpty, ancestor != "/" {
            if fm.fileExists(atPath: ancestor) {
                return path
            }
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }

        return nil
    }

    /// アタッチメントがファイルアタッチメント（非画像）かどうかを判定
    /// 画像拡張子を持つファイルは画像アタッチメントとして扱う
    private func isFileAttachment(_ attachment: NSTextAttachment) -> Bool {
        guard let fileWrapper = attachment.fileWrapper,
              let filename = fileWrapper.preferredFilename ?? fileWrapper.filename else {
            return false
        }

        // 画像拡張子の場合は画像アタッチメント（リサイズ対象）
        let ext = (filename as NSString).pathExtension.lowercased()
        let imageExtensions: Set<String> = [
            "png", "jpg", "jpeg", "gif", "tiff", "tif", "bmp", "ico", "heic", "heif", "webp", "svg"
        ]
        if imageExtensions.contains(ext) {
            return false  // 画像アタッチメント
        }

        // ファイルラッパーがディレクトリの場合もファイルアタッチメント
        // 拡張子が画像でない場合はファイルアタッチメント
        return true
    }

    /// ファイルアタッチメントを対応アプリで開く
    private func openFileAttachment(_ attachment: NSTextAttachment) {
        guard let fileWrapper = attachment.fileWrapper else { return }

        // 一時ディレクトリにファイルを書き出してから開く
        let tempDir = FileManager.default.temporaryDirectory
        let filename = fileWrapper.preferredFilename ?? fileWrapper.filename ?? "attachment"
        let tempURL = tempDir.appendingPathComponent(filename)

        do {
            // 既存ファイルがあれば削除
            if FileManager.default.fileExists(atPath: tempURL.path) {
                try FileManager.default.removeItem(at: tempURL)
            }
            try fileWrapper.write(to: tempURL, options: .atomic, originalContentsURL: nil)
            NSWorkspace.shared.open(tempURL)
        } catch {
            NSSound.beep()
        }
    }

    // MARK: - Link Panel

    /// カスタムリンクパネルを表示する（Format > Link… メニューから呼び出される）
    @objc func showLinkPanel(_ sender: Any?) {
        LinkPanelController.shared.showPanel()
    }

    // MARK: - Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let defaults = UserDefaults.standard
        let showDefaultMenu = !defaults.bool(forKey: UserDefaults.Keys.dontShowContextMenuDefaultItems)
        let hiddenActions = Set(defaults.stringArray(forKey: UserDefaults.Keys.hiddenContextMenuActions) ?? [])

        // デフォルトメニューまたは空メニュー
        let menu: NSMenu
        if showDefaultMenu {
            guard let defaultMenu = super.menu(for: event) else { return nil }
            menu = defaultMenu
        } else {
            menu = NSMenu()
        }

        // Jedit カスタム項目: Change Image Size（動画は自動伸縮するため対象外）
        if !hiddenActions.contains("changeImageSize:"),
           let layoutManager = layoutManager,
           let textContainer = textContainer,
           let textStorage = textStorage,
           textStorage.length > 0 {
            let point = convert(event.locationInWindow, from: nil)
            let textContainerOrigin = textContainerOrigin
            let locationInContainer = NSPoint(
                x: point.x - textContainerOrigin.x,
                y: point.y - textContainerOrigin.y
            )
            var fraction: CGFloat = 0
            let glyphIndex = layoutManager.glyphIndex(for: locationInContainer, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)

            if charIndex < textStorage.length,
               let controller = imageResizeController,
               let attachmentInfo = controller.getImageAttachment(in: self, at: charIndex),
               !controller.isVideo(attachment: attachmentInfo.attachment) {
                contextMenuImageCharIndex = charIndex
                let changeImageSizeItem = NSMenuItem(
                    title: "Change Image Size...".localized,
                    action: #selector(changeImageSize(_:)),
                    keyEquivalent: ""
                )
                changeImageSizeItem.target = self
                menu.insertItem(changeImageSizeItem, at: 0)
                if menu.items.count > 1 {
                    menu.insertItem(NSMenuItem.separator(), at: 1)
                }
            }
        }

        // Jedit カスタム項目: Markdown サブメニュー (Markdown のソース編集中のみ)
        if !hiddenActions.contains("submenu:markdown") && isEditingMarkdownSource {
            if menu.items.count > 0 {
                menu.insertItem(.separator(), at: 0)
            }
            menu.insertItem(createMarkdownContextMenuItem(), at: 0)
        }

        // Jedit カスタム項目: Styles サブメニュー
        if !isPlainText && !hiddenActions.contains("submenu:styles") {
            if menu.items.count > 0 {
                menu.addItem(.separator())
            }
            let stylesItem = StyleMenuManager.shared.createContextStylesMenuItem()
            menu.addItem(stylesItem)
        }

        // Jedit カスタム項目: スタイルとルーラーをコピー / ペースト
        if !isPlainText && !hiddenActions.contains("copyStyleAndRuler:") {
            if menu.items.count > 0 {
                menu.addItem(.separator())
            }
            let copyItem = NSMenuItem(
                title: "Copy Style and Ruler".localized,
                action: #selector(copyStyleAndRuler(_:)),
                keyEquivalent: ""
            )
            copyItem.target = nil  // responder chain
            menu.addItem(copyItem)

            if !hiddenActions.contains("pasteStyleAndRuler:") {
                let pasteItem = NSMenuItem(
                    title: "Paste Style and Ruler".localized,
                    action: #selector(pasteStyleAndRuler(_:)),
                    keyEquivalent: ""
                )
                pasteItem.target = nil  // responder chain
                menu.addItem(pasteItem)
            }
        } else if !isPlainText && !hiddenActions.contains("pasteStyleAndRuler:") {
            if menu.items.count > 0 {
                menu.addItem(.separator())
            }
            let pasteItem = NSMenuItem(
                title: "Paste Style and Ruler".localized,
                action: #selector(pasteStyleAndRuler(_:)),
                keyEquivalent: ""
            )
            pasteItem.target = nil  // responder chain
            menu.addItem(pasteItem)
        }

        // デフォルトメニュー項目の個別フィルタリング
        if showDefaultMenu {
            filterContextMenu(menu, hiddenActions: hiddenActions)
        }

        cleanupSeparators(in: menu)
        return menu
    }

    /// デフォルトメニュー項目を個別にフィルタリング
    private func filterContextMenu(_ menu: NSMenu, hiddenActions: Set<String>) {
        guard !hiddenActions.isEmpty else { return }

        let itemsToRemove = menu.items.filter { item in
            guard !item.isSeparatorItem else { return false }
            let identifier = ContextMenuPreferencesViewController.identifierForMenuItem(item)
            return hiddenActions.contains(identifier)
        }
        for item in itemsToRemove {
            menu.removeItem(item)
        }
    }

    /// メニュー内の余分なセパレータを除去
    private func cleanupSeparators(in menu: NSMenu) {
        // 先頭のセパレータを除去
        while let first = menu.items.first, first.isSeparatorItem {
            menu.removeItem(first)
        }
        // 末尾のセパレータを除去
        while let last = menu.items.last, last.isSeparatorItem {
            menu.removeItem(last)
        }
        // 連続するセパレータを除去
        var i = 0
        while i < menu.items.count - 1 {
            if menu.items[i].isSeparatorItem && menu.items[i + 1].isSeparatorItem {
                menu.removeItem(at: i + 1)
            } else {
                i += 1
            }
        }
    }

    /// Action for "Copy Style and Ruler" context menu item
    @objc func copyStyleAndRuler(_ sender: Any?) {
        copyFont(sender)
        copyRuler(sender)
    }

    /// Action for "Paste Style and Ruler" context menu item
    @objc func pasteStyleAndRuler(_ sender: Any?) {
        pasteFont(sender)
        pasteRuler(sender)
    }

    /// Action for "Change Image Size..." context menu item
    @objc private func changeImageSize(_ sender: Any?) {
        guard let charIndex = contextMenuImageCharIndex,
              let controller = imageResizeController else {
            return
        }

        controller.showResizePanelForAttachment(in: self, at: charIndex)
        contextMenuImageCharIndex = nil
    }

    // MARK: - Spelling and Grammar Menu Actions

    @IBAction override func toggleContinuousSpellChecking(_ sender: Any?) {
        super.toggleContinuousSpellChecking(sender)
        UserDefaults.standard.set(isContinuousSpellCheckingEnabled, forKey: UserDefaults.Keys.checkSpellingAsYouType)
    }

    @IBAction override func toggleGrammarChecking(_ sender: Any?) {
        super.toggleGrammarChecking(sender)
        UserDefaults.standard.set(isGrammarCheckingEnabled, forKey: UserDefaults.Keys.checkGrammarWithSpelling)
    }

    @IBAction override func toggleAutomaticSpellingCorrection(_ sender: Any?) {
        super.toggleAutomaticSpellingCorrection(sender)
        UserDefaults.standard.set(isAutomaticSpellingCorrectionEnabled, forKey: UserDefaults.Keys.correctSpellingAutomatically)
    }

    // MARK: - Substitutions Menu Actions

    @IBAction override func toggleSmartInsertDelete(_ sender: Any?) {
        super.toggleSmartInsertDelete(sender)
        UserDefaults.standard.set(smartInsertDeleteEnabled, forKey: UserDefaults.Keys.smartCopyPaste)
    }

    @IBAction override func toggleAutomaticQuoteSubstitution(_ sender: Any?) {
        super.toggleAutomaticQuoteSubstitution(sender)
        UserDefaults.standard.set(isAutomaticQuoteSubstitutionEnabled, forKey: UserDefaults.Keys.smartQuotes)
    }

    @IBAction override func toggleAutomaticDashSubstitution(_ sender: Any?) {
        super.toggleAutomaticDashSubstitution(sender)
        UserDefaults.standard.set(isAutomaticDashSubstitutionEnabled, forKey: UserDefaults.Keys.smartDashes)
    }

    @IBAction override func toggleAutomaticLinkDetection(_ sender: Any?) {
        super.toggleAutomaticLinkDetection(sender)
        UserDefaults.standard.set(isAutomaticLinkDetectionEnabled, forKey: UserDefaults.Keys.smartLinks)
    }

    @IBAction override func toggleAutomaticDataDetection(_ sender: Any?) {
        super.toggleAutomaticDataDetection(sender)
        UserDefaults.standard.set(isAutomaticDataDetectionEnabled, forKey: UserDefaults.Keys.dataDetectors)
    }

    @IBAction override func toggleAutomaticTextReplacement(_ sender: Any?) {
        super.toggleAutomaticTextReplacement(sender)
        UserDefaults.standard.set(isAutomaticTextReplacementEnabled, forKey: UserDefaults.Keys.textReplacements)
    }

    @IBAction func toggleSmartSeparationEnglishJapanese(_ sender: Any?) {
        isSmartSeparationEnglishJapaneseEnabled.toggle()
        UserDefaults.standard.set(isSmartSeparationEnglishJapaneseEnabled, forKey: UserDefaults.Keys.smartSeparationEnglishJapanese)
    }

    // MARK: - Stamp Date/Time Actions

    @IBAction func stampDate(_ sender: Any?) {
        let dateFormatType = UserDefaults.standard.integer(forKey: UserDefaults.Keys.dateFormatType)
        guard let formatType = CalendarDateHelper.DateFormatType(rawValue: dateFormatType) else { return }
        let dateString = formatType.formattedDate()
        insertText(dateString, replacementRange: selectedRange())
    }

    @IBAction func stampTime(_ sender: Any?) {
        let timeFormatType = UserDefaults.standard.integer(forKey: UserDefaults.Keys.timeFormatType)
        guard let formatType = CalendarDateHelper.TimeFormatType(rawValue: timeFormatType) else { return }
        let timeString = formatType.formattedTime()
        insertText(timeString, replacementRange: selectedRange())
    }

    // MARK: - Font Panel Support — See JeditTextView+Styling.swift

    // MARK: - Kern Support — See JeditTextView+Styling.swift

    // MARK: - Ligature Support — See JeditTextView+Styling.swift

    // MARK: - Text Alignment Support — See JeditTextView+Styling.swift

    // MARK: - Paragraph Style Support (Inspector Bar) — See JeditTextView+Styling.swift

    // MARK: - Character Color Support — See JeditTextView+Styling.swift

    // MARK: - Plain Text Attribute Change Support — See JeditTextView+Styling.swift

    // MARK: - Tab Handling / Indent — See JeditTextView+Indent.swift

    // MARK: - Auto Indent — See JeditTextView+Indent.swift

    // MARK: - Ruler Update Safety

    /// ルーラー更新をオーバーライドして空のtextStorageでのクラッシュを防ぐ
    /// プレーンテキストの場合はアクセサリビュー（段落スタイルコントロール）を非表示にする
    override func updateFontPanel() {
        // 大きな選択の変更中は、選択の表示後に 1 回だけ更新する (updateRuler と同じ理由)
        if isDeferringSelectionUpdates {
            pendingFontPanelUpdate = true
            return
        }
        super.updateFontPanel()
    }

    /// 保留したルーラー・フォントパネルの更新を、選択を描画したあと (次の
    /// ランループ) に 1 回ずつ行う。main キューの非同期ブロックだと同じランループの
    /// 描画より先に走ってしまうため、遅延 0 のタイマー (perform afterDelay) を使う。
    private func scheduleDeferredSelectionUpdates() {
        guard pendingRulerUpdate || pendingFontPanelUpdate, !isSelectionUpdateScheduled else { return }
        isSelectionUpdateScheduled = true
        perform(#selector(performDeferredSelectionUpdates), with: nil, afterDelay: 0)
    }

    @objc private func performDeferredSelectionUpdates() {
        isSelectionUpdateScheduled = false
        let updatesRuler = pendingRulerUpdate
        let updatesFontPanel = pendingFontPanelUpdate
        pendingRulerUpdate = false
        pendingFontPanelUpdate = false
        guard window != nil else { return }
        if updatesRuler { performDeferredRulerUpdate() }
        if updatesFontPanel { updateFontPanel() }
    }

    /// 保留したルーラー更新を行う。選択・本文・ルーラーの表示状態が前回と同じなら
    /// 結果も同じなので、選択全域の走査 (updateInspectorBar) を省く。
    private func performDeferredRulerUpdate() {
        let key = RulerUpdateKey(
            selectedRanges: selectedRanges.map { $0.rangeValue },
            textChangeCount: (textStorage as? JOTextStorage)?.changeCount ?? 0,
            isRulerVisible: isRulerVisible,
            usesInspectorBar: usesInspectorBar)
        // JOTextStorage でなければ本文の変更を見分けられないので毎回更新する
        if textStorage is JOTextStorage, key == lastLargeSelectionRulerUpdate { return }
        isPerformingDeferredRulerUpdate = true
        updateRuler()
        isPerformingDeferredRulerUpdate = false
        lastLargeSelectionRulerUpdate = key
    }

    override func updateRuler() {
        // 再入防止
        guard !isUpdatingRuler else { return }
        isUpdatingRuler = true
        defer { isUpdatingRuler = false }

        // ウィンドウが閉じようとしている場合はスキップ
        guard let window = window else { return }

        // textStorageが空または無効な場合はルーラー更新をスキップ
        guard let textStorage = textStorage,
              textStorage.length > 0 else {
            return
        }

        // レイアウト確定中は更新しない（呼び出し側が終了後に 1 回だけ更新する）
        guard !JeditTextView.isRulerUpdateSuppressed else { return }

        // 大きな選択では、選択の表示後 (次のランループ) に 1 回だけ更新する。
        // 選択変更の中だけでなく、スクロールでレイアウトの穴を埋めるたびにも
        // AppKit は updateRuler を呼ぶ (テキストビューのリサイズ経由)。全選択のまま
        // スクロールバーをドラッグすると「穴埋め × 選択全域の走査」で固まっていた
        // (7 万行のリッチテキストで 90 秒中 24 秒)。
        if !isPerformingDeferredRulerUpdate,
           isDeferringSelectionUpdates || totalSelectedLength >= Self.deferredSelectionUpdateThreshold {
            pendingRulerUpdate = true
            scheduleDeferredSelectionUpdates()
            return
        }
        if !isPerformingDeferredRulerUpdate {
            // 小さな選択で更新した → 大きな選択に戻ったときは走査し直す
            lastLargeSelectionRulerUpdate = nil
        }

        // ルーラーもインスペクタバーも出ていないときは更新する対象がない。
        // super.updateRuler() は内部で updateInspectorBar を呼び、選択範囲全域の
        // 属性を走査してフォントを引き当てる。全選択した大きな書類では、この 1 回が
        // 数十 ms 単位になり、レイアウト中に何度も呼ばれると致命的に効いてくる。
        guard isRulerVisible || usesInspectorBar else { return }

        // プレーンテキストの場合はルーラーのアクセサリビューを取り付けさせない。
        // super が付けてから外すと、そのたびにスクロールビューが tile し直して
        // レイアウトが捨てられることがある (LabeledRulerView.suppressesAccessoryView 参照)。
        let isPlainDocument = (window.windowController as? EditorWindowController)?
            .textDocument?.documentType == .plain
        if let scrollView = enclosingScrollView {
            for ruler in [scrollView.horizontalRulerView, scrollView.verticalRulerView] {
                (ruler as? LabeledRulerView)?.suppressesAccessoryView = isPlainDocument
            }
        }

        super.updateRuler()

        // LabeledRulerView 以外のルーラーが付いている場合の保険として、
        // プレーンテキストならアクセサリビューを外す
        // ウィンドウが表示中かつウィンドウコントローラーにアクセス可能な場合のみ
        if window.isVisible, isPlainDocument {
            if let scrollView = enclosingScrollView {
                if let horizontalRuler = scrollView.horizontalRulerView,
                   horizontalRuler.accessoryView != nil {
                    horizontalRuler.accessoryView = nil
                    horizontalRuler.reservedThicknessForAccessoryView = 0
                }
                if let verticalRuler = scrollView.verticalRulerView,
                   verticalRuler.accessoryView != nil {
                    verticalRuler.accessoryView = nil
                    verticalRuler.reservedThicknessForAccessoryView = 0
                }
            }
        }
    }

    // MARK: - Paste and Drop Text Conversion — See JeditTextView+DragDrop.swift

    // MARK: - Menu Validation

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let action = menuItem.action

        // 読み上げ: 自前 AVSpeechSynthesizer の状態でバリデート。
        // NSTextView 既定の stopSpeaking: は内部 NSSpeechSynthesizer を見るため、
        // ここで明示的に上書きしないと「停止」メニューが常に disabled になる。
        if action == #selector(stopSpeaking(_:)) {
            return isSpeechActive
        }
        if action == #selector(startSpeaking(_:)) {
            return (textStorage?.length ?? 0) > 0
        }

        // スタイルメニュー項目のバリデーション
        if action == #selector(applyTextStyle(_:)) {
            return !isPlainText
        }

        // Set paperclip image for Attach Files menu item
        if action == #selector(attachFile(_:)), menuItem.image == nil {
            if let image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Attach Files") {
                image.size = NSSize(width: 16, height: 16)
                menuItem.image = image
            }
        }

        // Baseline submenu actions and Attach Files are disabled for plain text
        // (These attributes are not meaningful in plain text documents)
        // Character fore/back colors stay enabled: the actions support plain text
        // (confirmation alert, then apply to the entire document)
        if isPlainText {
            // Note: subscript is a Swift keyword, so we use NSSelectorFromString
            let subscriptSelector = NSSelectorFromString("subscript:")
            switch action {
            case #selector(raiseBaseline(_:)),
                 #selector(lowerBaseline(_:)),
                 #selector(superscript(_:)),
                 #selector(unscript(_:)),
                 subscriptSelector,
                 #selector(attachFile(_:)):
                return false
            default:
                break
            }
        }

        // Substitution actions that respect "Rich Text Only" setting
        // When "Following Substitutions Enabled Only in Rich Text" is ON and this is plain text,
        // show these items as unchecked and disabled.
        // 選べるままにしておくと、プレーンテキストでは何も起きないのに保存される設定値だけが
        // 反転し、リッチテキスト書類の設定を意図せず変えてしまう。効かない項目は選べなくする。
        if richTextSubstitutionsOnly && isPlainText {
            switch action {
            case #selector(toggleAutomaticQuoteSubstitution(_:)),
                 #selector(toggleAutomaticDashSubstitution(_:)),
                 #selector(toggleAutomaticTextReplacement(_:)),
                 #selector(toggleAutomaticSpellingCorrection(_:)):
                menuItem.state = .off
                return false
            default:
                break
            }
        }

        // Smart Separation のチェックマーク制御
        if action == #selector(toggleSmartSeparationEnglishJapanese(_:)) {
            menuItem.state = isSmartSeparationEnglishJapaneseEnabled ? .on : .off
            return true
        }

        // リッチテキスト書類でクリップボードに画像がある場合、Pasteを有効化
        if action == #selector(paste(_:)) {
            if !isPlainText {
                let pasteboard = NSPasteboard.general
                if pasteboard.availableType(from: [.tiff, .png]) != nil {
                    return true
                }
            }
        }

        return super.validateMenuItem(menuItem)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        // 読み上げ: 自前 AVSpeechSynthesizer の状態でバリデート (validateMenuItem と同じ理由)。
        if item.action == #selector(stopSpeaking(_:)) {
            return isSpeechActive
        }
        if item.action == #selector(startSpeaking(_:)) {
            return (textStorage?.length ?? 0) > 0
        }

        // リッチテキスト書類でクリップボードに画像がある場合、Pasteを有効化
        if item.action == #selector(paste(_:)) {
            if !isPlainText {
                let pasteboard = NSPasteboard.general
                if pasteboard.availableType(from: [.tiff, .png]) != nil {
                    return true
                }
            }
        }

        return super.validateUserInterfaceItem(item)
    }

    // MARK: - Style Menu Actions — See JeditTextView+Styling.swift

    // MARK: - Tag Jump (検索結果ファイルからのジャンプ)

    /// 検索結果保存ファイルのリンクをクリックした時、URL の fragment に
    /// 埋め込まれた `loc=N&len=N&b=BASE64` を読み取り、bookmark を resolve
    /// して security scope を獲得し、ファイルを開いてその位置へジャンプする。
    /// fragment が無いリンクは super に委譲する。
    override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = resolveLinkURL(link),
           url.isFileURL,
           let parsed = parseTagJumpFragment(in: url) {
            let cleanURL = stripFragment(from: url)
            performTagJump(to: cleanURL,
                           selecting: parsed.range,
                           expectedText: parsed.expectedText,
                           bookmark: parsed.bookmark)
            return
        }
        super.clicked(onLink: link, at: charIndex)
    }

    /// .link の値（URL or String）から URL を取り出す。
    private func resolveLinkURL(_ link: Any) -> URL? {
        if let url = link as? URL { return url }
        if let s = link as? String { return URL(string: s) }
        return nil
    }

    /// URL の fragment から `loc=N&len=N&t=BASE64&b=BASE64` を抽出する。
    /// expectedText（マッチ文字列）と bookmark は任意（旧フォーマットとの互換のため）。
    private func parseTagJumpFragment(in url: URL)
    -> (range: NSRange, expectedText: String?, bookmark: Data?)? {
        guard let frag = url.fragment, !frag.isEmpty else { return nil }
        var loc: Int?
        var len: Int?
        var expectedText: String?
        var bookmark: Data?
        for kv in frag.split(separator: "&") {
            let parts = kv.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "loc": loc = Int(parts[1])
            case "len": len = Int(parts[1])
            case "t":
                if let data = Data(urlSafeBase64Encoded: parts[1]) {
                    expectedText = String(data: data, encoding: .utf8)
                }
            case "b": bookmark = Data(urlSafeBase64Encoded: parts[1])
            default: break
            }
        }
        guard let l = loc, let n = len, l >= 0, n >= 0 else { return nil }
        return (NSRange(location: l, length: n), expectedText, bookmark)
    }

    /// fragment を取り除いた URL を返す。
    private func stripFragment(from url: URL) -> URL {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.fragment = nil
        return comps?.url ?? url
    }

    /// ファイルを開いて指定範囲を選択・スクロールする。
    /// bookmark が付いている場合はサンドボックス対応として
    /// `.withSecurityScope` で resolve し、access scope を獲得してから開く。
    /// 初回オープン時は textStorage のロード完了を待ってから選択を反映する。
    /// `expectedText`（リンク作成時のマッチ文字列）が渡された場合、loc/len の
    /// 位置のテキストが一致しなければ最も近い出現位置へ補正する。リンクの
    /// loc/len はファイル上の生テキスト座標なので、ルビ・傍点記法の除去で
    /// エディタ上の位置がずれている書類でも正しい場所に着地させるため。
    private func performTagJump(to url: URL,
                                selecting range: NSRange,
                                expectedText: String?,
                                bookmark: Data?) {
        // ブックマーク（親フォルダまたはファイル自身）の security scope を獲得する。
        // 実際に開くのは常に url（対象ファイル）。親フォルダのスコープ下では配下の
        // ファイルにアクセスできるため、子ファイル個別のブックマークが無くても開ける。
        let openURL = url
        var scopedURL: URL?
        if let bd = bookmark {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bd,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), resolved.startAccessingSecurityScopedResource() {
                scopedURL = resolved
            }
        }

        NSDocumentController.shared.openDocument(
            withContentsOf: openURL, display: true
        ) { document, _, error in
            guard error == nil, let document = document else {
                if let scopedURL = scopedURL { scopedURL.stopAccessingSecurityScopedResource() }
                NSSound.beep()
                return
            }
            // スコープは書類に預け、閉じるまで保持する。ここで解放すると書類は
            // 書き込み権を失い、以後の保存がアクセス権エラーになる。
            if let scopedURL = scopedURL {
                if let doc = document as? Document {
                    doc.retainBorrowedSecurityScope(scopedURL)
                } else {
                    scopedURL.stopAccessingSecurityScopedResource()
                }
            }
            guard let editor = document.windowControllers.first(
                where: { $0 is EditorWindowController }
            ) as? EditorWindowController else { return }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak editor, weak document] in
                guard let editor = editor else { return }
                let resolved = Self.resolveTagJumpRange(
                    in: (document as? Document)?.textStorage,
                    raw: range,
                    expectedText: expectedText)
                editor.restoreSelectionAndScrollToVisible(resolved, delay: 0)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// タグジャンプの選択範囲を解決する。
    /// 1) raw の位置で expectedText が前方一致すればそのまま使う
    ///    （expectedText はリンク作成時に先頭 512 文字へ切り詰められている
    ///    可能性があるため、完全一致ではなく前方一致で照合する）
    /// 2) 不一致なら全文から expectedText を検索し、raw.location に最も近い
    ///    出現位置を開始点として raw.length ぶん選択する
    /// 3) expectedText が無い（旧フォーマット）/見つからない場合は raw を
    ///    範囲内に丸めて返す
    private static func resolveTagJumpRange(in storage: NSTextStorage?,
                                            raw: NSRange,
                                            expectedText: String?) -> NSRange {
        guard let storage = storage else { return raw }
        let ns = storage.string as NSString
        let total = ns.length

        let clampedLoc = min(max(0, raw.location), total)
        let clamped = NSRange(location: clampedLoc,
                              length: min(raw.length, total - clampedLoc))

        guard let expected = expectedText, !expected.isEmpty else { return clamped }
        let expectedLen = (expected as NSString).length

        // 1) raw の位置で前方一致するか確認
        if raw.location >= 0, raw.location + expectedLen <= total,
           ns.substring(with: NSRange(location: raw.location, length: expectedLen)) == expected {
            return clamped
        }

        // 2) 全文から検索して raw.location に最も近い出現位置を選ぶ
        var best: NSRange?
        var bestDist = Int.max
        var searchRange = NSRange(location: 0, length: total)
        while searchRange.length > 0 {
            let r = ns.range(of: expected, options: [.literal], range: searchRange)
            if r.location == NSNotFound { break }
            let dist = abs(r.location - raw.location)
            if dist < bestDist {
                bestDist = dist
                best = r
            }
            let next = r.location + max(r.length, 1)
            if next >= total { break }
            searchRange = NSRange(location: next, length: total - next)
        }
        if let b = best {
            // 開始位置だけ補正し、選択長は元のマッチ全長 (raw.length) を使う
            // （expectedText が切り詰められていても全長を選択できるように）
            return NSRange(location: b.location,
                           length: min(raw.length, total - b.location))
        }

        // 3) 見つからなければ範囲内に丸めた raw へフォールバック
        return clamped
    }
}

// MARK: - URL-safe Base64 (RFC 4648 §5)

extension Data {
    /// URL-safe Base64 文字列。`+` `/` `=` を `-` `_` 削除に置き換える。
    /// URL の fragment 等にそのまま埋め込める。
    var urlSafeBase64EncodedString: String {
        return base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// URL-safe Base64 文字列から Data を復元する。
    init?(urlSafeBase64Encoded string: String) {
        var s = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let pad = (4 - s.count % 4) % 4
        s += String(repeating: "=", count: pad)
        self.init(base64Encoded: s)
    }
}

// MARK: - NSTextStorage Convenience

extension NSTextStorage {
    /// この textStorage に接続されている最初の NSTextView を返す。
    /// `layoutManagers.first?.firstTextView` は分割ビュー等で先頭の
    /// layoutManager に textView が無いケースを取りこぼすため、
    /// 見つかるまで全 layoutManager を走査する。
    var firstAttachedTextView: NSTextView? {
        for layoutManager in layoutManagers {
            if let textView = layoutManager.firstTextView {
                return textView
            }
        }
        return nil
    }
}

// MARK: - 明示的な可視化 (NSTextView 型の呼び出し側向け)

extension NSTextView {
    /// JeditTextView なら `revealRange(_:)`、それ以外は従来どおり
    /// `scrollRangeToVisible(_:)` を呼ぶ。
    ///
    /// 呼び出し側の変数型が NSTextView のときに使う。意図と注意点は
    /// `JeditTextView.revealRange(_:)` のコメントを参照。
    func jeditRevealRange(_ range: NSRange) {
        if let jedit = self as? JeditTextView {
            jedit.revealRange(range)
        } else {
            scrollRangeToVisible(range)
        }
    }
}
