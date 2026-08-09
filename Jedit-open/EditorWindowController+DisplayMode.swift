//
//  EditorWindowController+DisplayMode.swift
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

extension EditorWindowController {

    // MARK: - Display Mode Actions

    @IBAction func toggleDisplayMode(_ sender: Any?) {
        // 現在の選択範囲を保存
        let savedRange = getCurrentSelectedRange()

        // モードを切り替え
        switch displayMode {
        case .continuous:
            // ページモードへの切り替え時は警告チェック
            switchToPageModeWithWarning(savedRange: savedRange)
            return
        case .page:
            displayMode = .continuous
        }

        // TextViewsを再設定
        if let textDocument = self.textDocument {
            setupTextViews(with: textDocument.textStorage)
            // Document Colorsを再適用
            if let colors = textDocument.presetData?.fontAndColors.colors {
                applyColorsToTextViews(colors)
            }
        }
        // ルーラー表示状態を引き継ぐ（レイアウト完了後に実行）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.updateRulerVisibility()
        }

        // 選択範囲を復元してスクロール
        if let range = savedRange {
            restoreSelectionAndScrollToVisible(range, delay: 0.2)
        }

        // presetData に反映
        textDocument?.presetData?.view.pageMode = (displayMode == .page)
        markDocumentAsEdited()
    }

    @IBAction func switchToContinuousMode(_ sender: Any?) {
        // 現在の選択範囲を保存
        let savedRange = getCurrentSelectedRange()

        displayMode = .continuous
        if let textDocument = self.textDocument {
            setupTextViews(with: textDocument.textStorage)
            // Document Colorsを再適用
            if let colors = textDocument.presetData?.fontAndColors.colors {
                applyColorsToTextViews(colors)
            }
        }
        // ルーラー表示状態を引き継ぐ（レイアウト完了後に実行）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self = self else { return }
            self.updateRulerVisibility()
        }

        // 選択範囲を復元してスクロール
        if let range = savedRange {
            restoreSelectionAndScrollToVisible(range, delay: 0.2)
        }

        // presetData に反映
        textDocument?.presetData?.view.pageMode = false
        markDocumentAsEdited()
    }

    @IBAction func switchToPageMode(_ sender: Any?) {
        switchToPageModeWithWarning(savedRange: getCurrentSelectedRange())
    }

    internal func switchToPageModeWithWarning(savedRange: NSRange? = nil) {
        guard let textDocument = self.textDocument else { return }
        displayMode = .page
        setupTextViews(with: textDocument.textStorage)
        // Document Colorsを再適用
        if let colors = textDocument.presetData?.fontAndColors.colors {
            applyColorsToTextViews(colors)
        }
        // ルーラー表示状態を引き継ぐ（レイアウト完了後に実行）
        // レイアウト処理が完了するまで待つ必要があるため、遅延を長めに設定
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.updateRulerVisibility()
        }

        // 選択範囲を復元してスクロール
        if let range = savedRange {
            restoreSelectionAndScrollToVisible(range, delay: 0.3)
        }

        // presetData に反映
        textDocument.presetData?.view.pageMode = true
        markDocumentAsEdited()
    }

    // MARK: - Line Wrap Mode Actions (for Continuous mode)

    @IBAction func setLineWrapPaperWidth(_ sender: Any?) {
        lineWrapMode = .paperWidth
        applyLineWrapMode()
    }

    @IBAction func setLineWrapWindowWidth(_ sender: Any?) {
        lineWrapMode = .windowWidth
        applyLineWrapMode()
    }

    @IBAction func setLineWrapNoWrap(_ sender: Any?) {
        lineWrapMode = .noWrap
        applyLineWrapMode()
    }

    @IBAction func setLineWrapFixedWidth(_ sender: Any?) {
        // 固定幅を文字数で入力するダイアログを表示
        let alert = NSAlert()
        alert.messageText = "Fixed Width".localized
        alert.informativeText = "Enter the document width in characters:".localized
        alert.addButton(withTitle: "OK".localized)
        alert.addButton(withTitle: "Cancel".localized)

        // アクセサリビュー（テキストフィールド + ラベル）
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 24))
        textField.integerValue = fixedWrapWidthInChars
        textField.alignment = .right
        // NumberFormatterを設定
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimum = 10
        formatter.maximum = 9999
        formatter.allowsFloats = false
        textField.formatter = formatter
        containerView.addSubview(textField)

        let label = NSTextField(labelWithString: "chars.".localized)
        label.frame = NSRect(x: 85, y: 4, width: 50, height: 17)
        containerView.addSubview(label)

        alert.accessoryView = containerView

        guard let window = self.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn {
                let chars = textField.integerValue
                if chars >= 10 && chars <= 9999 {
                    self?.fixedWrapWidthInChars = chars
                    self?.lineWrapMode = .fixedWidth
                    self?.applyLineWrapMode()
                }
            }
        }
    }

    // MARK: - Word Wrapping Actions

    @IBAction func setWordWrappingSystemDefault(_ sender: Any?) {
        setWordWrappingType(.systemDefault)
    }

    @IBAction func setWordWrappingJapanese(_ sender: Any?) {
        setWordWrappingType(.japaneseWordwrap)
    }

    @IBAction func setWordWrappingNone(_ sender: Any?) {
        setWordWrappingType(.dontWordwrap)
    }

    internal func setWordWrappingType(_ type: NewDocData.FormatData.WordWrappingType) {
        guard textDocument?.presetData != nil else { return }
        textDocument?.presetData?.format.wordWrappingType = type
        textDocument?.presetDataEdited = true

        // JOTextStorageに反映
        if let textStorage = textDocument?.textStorage {
            textStorage.setLineBreakingType(type.rawValue)

            // 禁則処理の変更は lineBreakBeforeIndex の結果に影響するため、
            // 全レイアウトを無効化する。
            //
            // ただし invalidate の後にページ表示モードで addPage を呼ぶと、
            // addPage 内の `textView.isSelectable = true` 等が setNeedsDisplayInRect
            // 経由で `_glyphRangeForBoundingRect(... okToFillHoles:YES)` を走らせ、
            // 無効化された範囲の穴埋めを試みてデリゲート addPage を無限に要求するため
            // フリーズする。
            //
            // そこで順序を: ①事前に余分なページを追加（レイアウトがまだ有効なので穴埋め不要）
            // → ②その後で invalidate → ③再描画時は既に十分なコンテナがあるので
            // デリゲートが addPage を追加せずに済む、とする。

            // ① 事前にページを多めに確保（この時点ではレイアウトは有効なので再入ループ無し）
            if displayMode == .page {
                let extraPages = 20
                if let lm1 = layoutManager1, let sv1 = scrollView1 {
                    for _ in 0..<extraPages {
                        addPage(to: lm1, in: sv1, for: .scrollView1)
                    }
                }
                if let lm2 = layoutManager2, let sv2 = scrollView2, !(sv2.isHidden) {
                    for _ in 0..<extraPages {
                        addPage(to: lm2, in: sv2, for: .scrollView2)
                    }
                }
            }

            // ② レイアウトを無効化
            let fullRange = NSRange(location: 0, length: textStorage.length)
            for layoutManager in textStorage.layoutManagers {
                layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            }
            lastAddPageLayoutedChar = -1

            // ③ ページフレームを更新（余剰ページは後続の checkForLayoutIssues で除去される）
            if displayMode == .page {
                updateAllTextViewFrames(for: .scrollView1)
                if let sv2 = scrollView2, !sv2.isHidden {
                    updateAllTextViewFrames(for: .scrollView2)
                }
            }
        }

        // 文書幅を再計算してレイアウトを更新
        applyLineWrapMode(updatePresetData: false)
    }

    /// 固定幅をポイント値で取得（文字数 × 基本文字幅）
    internal func getFixedWrapWidthInPoints() -> CGFloat {
        let charWidth: CGFloat
        if let presetData = textDocument?.presetData {
            let fontData = presetData.fontAndColors
            if let basicFont = NSFont(name: fontData.baseFontName, size: fontData.baseFontSize) {
                charWidth = basicCharWidth(from: basicFont)
            } else {
                charWidth = 8.0  // フォントが見つからない場合のデフォルト
            }
        } else {
            // presetDataがない場合はシステムフォントを使用
            let systemFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            charWidth = basicCharWidth(from: systemFont)
        }

        // 日本語禁則処理（japaneseWordwrap = 1）の場合、ぶら下げ用に+1文字分の幅を追加
        let extraChar: Int
        if let presetData = textDocument?.presetData,
           presetData.format.wordWrappingType == .japaneseWordwrap {
            extraChar = 1
        } else {
            extraChar = 0
        }

        return CGFloat(fixedWrapWidthInChars + extraChar) * charWidth
    }

    internal func applyLineWrapMode(updatePresetData: Bool = true) {
        // presetData に反映（メニューからの変更時のみ更新、初期化時は更新しない）
        if updatePresetData {
            updatePresetDataDocWidth()
        }

        guard displayMode == .continuous else { return }

        // ScalingScrollViewのautoAdjustsContainerSizeOnFrameChangeを設定
        // 横書きのwindowWidthモードのみScalingScrollViewにコンテナサイズ調整を任せる
        // 縦書きでは常にfalse（textViewの幅が縮小されるのを防ぐため）
        let autoAdjust = !isVerticalLayout && (lineWrapMode == .windowWidth)
        scrollView1?.autoAdjustsContainerSizeOnFrameChange = autoAdjust
        scrollView2?.autoAdjustsContainerSizeOnFrameChange = autoAdjust

        if let scrollView = scrollView1 {
            updateTextViewSize(for: scrollView)
        }
        if let scrollView = scrollView2, !scrollView.isHidden {
            updateTextViewSize(for: scrollView)
        }

        // モード切り替え直後は NSScrollView のスクロールバー/contentView の再配置が
        // まだ確定しておらず、縦書き + .noWrap → .windowWidth の切り替え時に
        // 古い contentView.frame で計算されて行長がウィンドウを超える現象が起きる。
        // 次のランループでもう一度計算し直して最終的なレイアウトに追従する。
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let scrollView = self.scrollView1 {
                self.updateTextViewSize(for: scrollView)
            }
            if let scrollView = self.scrollView2, !scrollView.isHidden {
                self.updateTextViewSize(for: scrollView)
            }
        }
    }

    /// presetData の Document Width 設定を更新
    internal func updatePresetDataDocWidth() {
        syncDocWidthToPresetData()
        markDocumentAsEdited()
    }

    /// 現在の Document Width 設定を presetData に同期
    internal func syncDocWidthToPresetData() {
        switch lineWrapMode {
        case .paperWidth:
            textDocument?.presetData?.view.docWidthType = .paperWidth
        case .windowWidth:
            textDocument?.presetData?.view.docWidthType = .windowWidth
        case .noWrap:
            textDocument?.presetData?.view.docWidthType = .noWrap
        case .fixedWidth:
            textDocument?.presetData?.view.docWidthType = .fixedWidth
            textDocument?.presetData?.view.fixedDocWidth = fixedWrapWidthInChars
        }
    }

    /// presetData の変更をマーク（保存時に拡張属性が更新される）
    /// ウィンドウタイトルに「Edited」は表示されない
    internal func markDocumentAsEdited() {
        textDocument?.presetDataEdited = true
    }

    // MARK: - Pagination Methods

    internal enum ScrollViewTarget {
        case scrollView1
        case scrollView2
    }

    /// 渡された layoutManager が、その target の「現在の」layoutManager かどうか。
    ///
    /// ページ関連の処理 (addPage / checkForLayoutIssues) はレイアウトパスの外に出すため
    /// layoutManager を捕まえた状態で非同期にスケジュールされる。その間に
    /// setupTextViews() がビューを作り直す (リッチ⇄プレーン切替、表示モード変更など) と、
    /// 遅れて発火したブロックが古い layoutManager に対して働き、新しい
    /// textContainers1/2 の中に「別の layoutManager 所属のコンテナ」を混ぜ込んでしまう。
    /// その状態で glyphRange(for:) を呼ぶと NSInvalidArgumentException
    /// (given container does not appear in the list of containers…) でアプリが落ちる。
    internal func isCurrentLayoutManager(_ layoutManager: NSLayoutManager, for target: ScrollViewTarget) -> Bool {
        switch target {
        case .scrollView1: return layoutManager === layoutManager1
        case .scrollView2: return layoutManager === layoutManager2
        }
    }

    internal func addPage(to layoutManager: NSLayoutManager, in scrollView: NSScrollView, for target: ScrollViewTarget) {
        // 古い layoutManager 向けの遅延ブロックは破棄する（上記コメント参照）
        guard isCurrentLayoutManager(layoutManager, for: target) else { return }

        // 再入防止
        guard !isAddingPage else { return }
        isAddingPage = true
        defer { isAddingPage = false }

        var textContainers: [NSTextContainer]
        var textViews: [NSTextView]
        var pagesView: MultiplePageView?

        switch target {
        case .scrollView1:
            textContainers = textContainers1
            textViews = textViews1
            pagesView = pagesView1
        case .scrollView2:
            textContainers = textContainers2
            textViews = textViews2
            pagesView = pagesView2
        }

        guard let pagesView = pagesView else { return }

        let textContainerSize = pagesView.documentSizeInPage

        // 新しいTextContainerを作成
        let textContainer = NSTextContainer(containerSize: textContainerSize)
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false

        // LayoutManagerにTextContainerを追加
        layoutManager.addTextContainer(textContainer)

        // textContainers 配列を「TextView を作る前」に更新する。
        //
        // 理由: 直後の textView 構築 + isSelectable/isEditable などのプロパティ設定は
        // setNeedsDisplayInRect → fill-holes 経由で同期的に layoutManager デリゲート
        // (didCompleteLayoutFor:atEnd:) を発火させ得る。そこから layoutFinishedFlag=true
        // 経路に入ると `setNumberOfPages(currentContainers.count)` が走る。配列更新が
        // 関数末尾だと、ここで参照される `textContainers1.count` がまだ古い値のため
        // 「実際は N+1 ページなのに setNumberOfPages(N) で確定」となり、最後のページが
        // 認識されない (ランドスケープで顕在化していた "2/2" バグ)。
        textContainers.append(textContainer)
        switch target {
        case .scrollView1:
            textContainers1 = textContainers
        case .scrollView2:
            textContainers2 = textContainers
        }

        // 一時的なフレームでTextViewを作成（後でupdateAllTextViewFramesで更新される、画像クリック対応）
        let tempFrame = NSRect(x: 0, y: 0, width: textContainerSize.width, height: textContainerSize.height)
        let textView = JeditTextView(frame: tempFrame, textContainer: textContainer)
        textView.isEditable = !(textDocument?.presetData?.view.preventEditing ?? false)
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.autoresizingMask = []
        textView.textContainerInset = NSSize(width: 0, height: 0)
        // リッチテキスト書類の場合はisRichTextとimportsGraphicsを設定
        let isPlainTextNewPage = textDocument?.documentType == .plain
        textView.isRichText = !isPlainTextNewPage
        textView.importsGraphics = !isPlainTextNewPage
        // ダークモード対応（プレーンテキストのみ）
        // リッチテキストは白背景固定（文字色はユーザー設定を保持）
        if isPlainTextNewPage {
            textView.backgroundColor = .textBackgroundColor
            textView.textColor = .textColor
        } else {
            textView.backgroundColor = .white
        }
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.usesInspectorBar = isInspectorBarVisible
        textView.usesRuler = true
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = true
        // ImageResizeControllerを設定
        textView.imageResizeController = imageResizeController

        // レイアウト方向の設定は addPage 内では行わない。
        // NSTextView.setLayoutOrientation は対象コンテナのレイアウトを無効化するため、
        // 縦書きでページ表示の際、addPage が NSLayoutManager の fill-holes パス中に
        // 呼ばれると「新コンテナに流し込み→orientation 変更で再無効化→もう一度流し込み」
        // を外側ループが無限に繰り返してフリーズする（横書きや連続モードでは発生しない）。
        //
        // ここでは設定せず、addPage 完了後の updateAllTextViewFrames で
        // レイアウトパスの外側で一括設定する。

        // 一時的に非表示（フレームはupdateAllTextViewFramesで更新される）
        textView.isHidden = true

        // textViews を append (textContainers は上で前倒し済み)
        textViews.append(textView)

        // pagesViewにTextViewを追加（まだ表示位置は未設定）
        pagesView.addSubview(textView)

        // textViews1/2 を更新 (textContainers1/2 は上で更新済み)
        switch target {
        case .scrollView1:
            textViews1 = textViews
        case .scrollView2:
            textViews2 = textViews
        }

    }

    internal func removeExcessPages(from layoutManager: NSLayoutManager, in scrollView: NSScrollView, for target: ScrollViewTarget) {
        guard isCurrentLayoutManager(layoutManager, for: target) else { return }

        var textContainers: [NSTextContainer]
        var textViews: [NSTextView]

        switch target {
        case .scrollView1:
            textContainers = textContainers1
            textViews = textViews1
            guard pagesView1 != nil else { return }
        case .scrollView2:
            textContainers = textContainers2
            textViews = textViews2
            guard pagesView2 != nil else { return }
        }

        // テキストストレージの長さを取得
        guard let textStorage = layoutManager.textStorage else { return }
        let textLength = textStorage.length

        // 「途中の一時的な空コンテナで break する」と、書類末尾の有効ページまで巻き込んで
        // 削除されるバグがあったため、全コンテナを走査して「最後の有効コンテナのインデックス」
        // と「書類末尾 (textLength) を含むコンテナのインデックス」を求め、それより後だけを
        // 削除対象とする。書類末尾を含むコンテナは絶対に削除しない。
        let totalGlyphs = layoutManager.numberOfGlyphs
        let validContainers = Set(layoutManager.textContainers)

        var lastUsefulIndex: Int = -1
        var tailContainerIndex: Int = -1

        for index in 0..<textContainers.count {
            let container = textContainers[index]
            guard validContainers.contains(container) else { continue }
            let glyphRange = layoutManager.glyphRange(for: container)
            guard glyphRange.length > 0 else { continue }

            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

            // 不正データ (古いレイアウト残骸) はスキップ
            if NSMaxRange(charRange) > textLength { continue }
            if glyphRange.location >= totalGlyphs { continue }

            lastUsefulIndex = index
            // 書類末尾 (最終文字位置) を含むなら、ここが「末尾コンテナ」
            if NSMaxRange(charRange) >= textLength {
                tailContainerIndex = index
            }
        }

        // 削除を始めるインデックス: 「末尾コンテナのインデックス + 1」と
        // 「最後の有効コンテナのインデックス + 1」のうち大きい方。
        // 書類末尾を含むコンテナを巻き込まないこと、最低 1 ページは残すことを保証する。
        let firstRemoveIndex = max(1, max(tailContainerIndex, lastUsefulIndex) + 1)

        var indicesToRemove: [Int] = []
        for index in firstRemoveIndex..<textContainers.count {
            indicesToRemove.append(index)
        }

        // 逆順で削除（インデックスのずれを防ぐ）
        for index in indicesToRemove.reversed() {
            let container = textContainers[index]
            let textView = textViews[index]

            // TextViewをpagesViewから削除
            textView.removeFromSuperview()

            // layoutManagerから削除（layoutManager内のインデックスを見つける）
            if let layoutManagerIndex = layoutManager.textContainers.firstIndex(of: container) {
                layoutManager.removeTextContainer(at: layoutManagerIndex)
            }

            // 配列から削除
            textContainers.remove(at: index)
            textViews.remove(at: index)
        }

        // 配列をプロパティに戻す
        switch target {
        case .scrollView1:
            textContainers1 = textContainers
            textViews1 = textViews
        case .scrollView2:
            textContainers2 = textContainers
            textViews2 = textViews
        }
    }

    /// レイアウト完了後の遅延チェック：問題があれば修正
    internal func checkForLayoutIssues(layoutManager: NSLayoutManager, scrollView: NSScrollView, target: ScrollViewTarget, retryCount: Int = 0) {
        // ビュー再構築後に遅れて届いた古い layoutManager 向けのチェックは破棄する
        guard isCurrentLayoutManager(layoutManager, for: target) else { return }

        // 更新中なら少し待ってから再試行（最大5回）
        if isUpdatingPages {
            if retryCount < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.checkForLayoutIssues(layoutManager: layoutManager, scrollView: scrollView, target: target, retryCount: retryCount + 1)
                }
            } else {
                isUpdatingPages = false
                // 再帰呼び出しせず、直接実行
            }
            if retryCount < 5 { return }
        }

        let currentContainers = target == .scrollView1 ? textContainers1 : textContainers2
        guard let textStorage = layoutManager.textStorage else { return }
        let textLength = textStorage.length

        // レイアウトマネージャに実際に存在するコンテナのセットを取得
        let validContainers = Set(layoutManager.textContainers)

        // 注: 以前ここで各 container に ensureLayout(for:) を流していたが、
        // 末尾編集後の checkForLayoutIssues 経路で c[N-1] の再フローを誘発し、
        // 「ページ境目をまたぐ行が次ページに 1 行押し出される」現象の原因になって
        // いたため撤去した (260508)。removeExcessPages 側の保護
        // (書類末尾を含むコンテナは絶対削除しない) で十分にカバーできる。

        // 全コンテナの文字範囲を確認
        var totalLayoutedChars = 0
        var emptyContainerCount = 0
        for container in currentContainers {
            // コンテナがレイアウトマネージャに存在するか確認
            guard validContainers.contains(container) else { continue }

            let glyphRange = layoutManager.glyphRange(for: container)
            if glyphRange.length > 0 {
                let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                totalLayoutedChars += charRange.length
            } else {
                emptyContainerCount += 1
            }
        }

        // 問題があれば対処
        if totalLayoutedChars > textLength {
            // 古いデータがある場合は再構築
            isUpdatingPages = true
            defer { isUpdatingPages = false }
            rebuildAllPages(for: layoutManager, in: scrollView, target: target)
        } else if emptyContainerCount > 0 {
            // 空のコンテナがある場合は削除
            isUpdatingPages = true
            defer { isUpdatingPages = false }
            removeExcessPages(from: layoutManager, in: scrollView, for: target)

            // ページ数を更新
            let newCount = target == .scrollView1 ? textContainers1.count : textContainers2.count
            if let pagesView = (target == .scrollView1 ? pagesView1 : pagesView2) {
                pagesView.setNumberOfPages(newCount)
                // 強制的に再描画
                pagesView.needsDisplay = true
                pagesView.needsLayout = true
            }
            updateAllTextViewFrames(for: target)

            // すべてのテキストビューを再描画
            let textViews = target == .scrollView1 ? textViews1 : textViews2
            for textView in textViews {
                textView.needsDisplay = true
            }
        }
    }

    /// テキスト長が減少した場合に全ページを再構築
    internal func rebuildAllPages(for layoutManager: NSLayoutManager, in scrollView: NSScrollView, target: ScrollViewTarget) {
        guard isCurrentLayoutManager(layoutManager, for: target) else { return }

        var textContainers: [NSTextContainer]
        var textViews: [NSTextView]
        var pagesView: MultiplePageView?

        switch target {
        case .scrollView1:
            textContainers = textContainers1
            textViews = textViews1
            pagesView = pagesView1
        case .scrollView2:
            textContainers = textContainers2
            textViews = textViews2
            pagesView = pagesView2
        }

        guard let pagesView = pagesView else { return }

        // 全てのテキストビューを削除
        for textView in textViews {
            textView.removeFromSuperview()
        }

        // 全てのテキストコンテナをレイアウトマネージャーから削除
        while layoutManager.textContainers.count > 0 {
            layoutManager.removeTextContainer(at: 0)
        }

        // 配列をクリア
        textContainers.removeAll()
        textViews.removeAll()

        // 配列をプロパティに戻す
        switch target {
        case .scrollView1:
            textContainers1 = textContainers
            textViews1 = textViews
        case .scrollView2:
            textContainers2 = textContainers
            textViews2 = textViews
        }

        // 必要なページ数を推定（1ページあたりの文字数を概算）
        guard let textStorage = layoutManager.textStorage else { return }
        let charsPerPage = 1000
        let estimatedPages = max(1, (textStorage.length + charsPerPage - 1) / charsPerPage)

        // ページを再作成
        createAllPages(count: estimatedPages, for: layoutManager, in: scrollView, target: target)

        // ページ数を設定
        let newPageCount = target == .scrollView1 ? textContainers1.count : textContainers2.count
        pagesView.setNumberOfPages(newPageCount)

        // フレームを更新
        updateAllTextViewFrames(for: target)

        // ビューの再描画を強制
        pagesView.needsDisplay = true
        pagesView.needsLayout = true
    }
}
