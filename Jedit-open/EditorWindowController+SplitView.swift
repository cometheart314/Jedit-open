//
//  EditorWindowController+SplitView.swift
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

    // MARK: - Split View Actions

    @IBAction func toggleSplitView(_ sender: Any?) {
        // 現在のモードに応じてトグル
        if splitMode == .none {
            setSplitMode(.vertical)
        } else {
            setSplitMode(.none)
        }
    }

    @IBAction func setNoSplit(_ sender: Any?) {
        setSplitMode(.none)
    }

    @IBAction func setHorizontalSplit(_ sender: Any?) {
        setSplitMode(.horizontal)
    }

    @IBAction func setVerticalSplit(_ sender: Any?) {
        setSplitMode(.vertical)
    }

    /// スプリットボタンから呼び出す: 単一ビューに戻す
    @objc func collapseViews(_ sender: Any?) {
        setSplitMode(.none)
    }

    /// スプリットボタンから呼び出す: 水平分割
    @objc func splitHorizontally(_ sender: Any?) {
        setSplitMode(.horizontal)
    }

    /// スプリットボタンから呼び出す: 垂直分割
    @objc func splitVertically(_ sender: Any?) {
        setSplitMode(.vertical)
    }

    internal func setSplitMode(_ mode: SplitMode) {
        guard let splitView = splitView, !isSettingUpSplit else { return }
        isSettingUpSplit = true
        defer { isSettingUpSplit = false }

        // 折りたたみ状態から分割する場合、および分割方向を変える場合は
        // 分割線を置き直す（非表示ペインは XIB 由来のフレームを保持しており、
        // adjustSubviews() だけでは意図した位置にならないため）
        let wasCollapsed = (splitMode == .none)
        let wasVertical = splitView.isVertical

        // 現在の分割比率を記憶しておき、再分割時に復元する
        if !wasCollapsed {
            captureSplitRatio()
        }

        // テキストビューを作り直す前に、カーソルのあるペインの表示位置と選択範囲を控える。
        // 作り直したビューは文頭・選択なしから始まるので、控えないと分割のたびに
        // 見ていた場所を見失う。
        let anchor = captureSplitAnchor()
        splitAnchorGeneration += 1
        let anchorGeneration = splitAnchorGeneration
        if anchor != nil, displayMode == .page, isVerticalLayout {
            skipNextScrollToFirstPageForVerticalLayout()
        }

        splitMode = mode

        switch mode {
        case .none:
            // 2つ目のペインを折りたたむ
            if splitView.subviews.count > 1 {
                splitView.subviews[1].isHidden = true
            }
        case .horizontal:
            // 水平スプリット（上下に分割）
            splitView.isVertical = false
            if splitView.subviews.count > 1 {
                splitView.subviews[1].isHidden = false
            }
        case .vertical:
            // 垂直スプリット（左右に分割）
            splitView.isVertical = true
            if splitView.subviews.count > 1 {
                splitView.subviews[1].isHidden = false
            }
        }

        splitView.adjustSubviews()

        let needsRepositioning = (mode != .none)
            && (wasCollapsed || splitView.isVertical != wasVertical)
        if needsRepositioning {
            applyInitialSplitPosition()
        }

        // splitViewの状態に合わせてtextViewsを再設定
        if let textDocument = self.textDocument {
            setupTextViews(with: textDocument.textStorage)
        }

        // 分割時、新しいビューの倍率を元のビューに合わせる
        if mode != .none,
           let sv1 = scrollView1,
           let sv2 = scrollView2 {
            sv2.setZoomLevel(sv1.magnification)
        }

        // ルーラーの表示状態を更新（updateContinuousModeRuler内でtile()とupdateTextViewSizeが呼ばれる）
        updateRulerVisibility()

        // 控えておいた表示位置と選択範囲を、作り直したペインへ引き継ぐ。
        // 文頭が一瞬見えるのを避けるためここで 1 回適用し、分割線の位置が確定する
        // 次のランループでもう一度適用する。
        let anchorState = SplitAnchorState()
        if let anchor {
            applySplitAnchor(anchor, state: anchorState, generation: anchorGeneration, repeats: false)
        }

        // スプリット直後はcontentViewのフレームがまだ更新されていない場合があるため、
        // 次のランループでもう一度ルーラーとテキストビューサイズを更新
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if needsRepositioning {
                self.applyInitialSplitPosition()
            }
            self.updateRulerVisibility()
            if let anchor, anchorGeneration == self.splitAnchorGeneration {
                self.restoreSplitFocus(anchor)
                anchorState.forgetAppliedPositions()
                self.applySplitAnchor(anchor, state: anchorState, generation: anchorGeneration, repeats: true)
            }
        }
    }

    // MARK: - 分割時の表示位置の引き継ぎ

    /// 分割操作の前に控える、カーソルのあるペインの表示位置と選択範囲。
    ///
    /// 分割するとペインの幅が変わって行の折り返しが変わるので、ピクセル位置は
    /// 引き継げない。表示領域の先頭にある行の文字位置を基準にする。
    struct SplitAnchor {
        /// 表示領域の先頭 (横書きは上端、縦書きは右端) にあった行の先頭文字
        let characterIndex: Int
        /// その行の端から表示領域の端までのずれ。行の途中までスクロールしていた場合や、
        /// 文頭で上の余白が見えていた場合に、見え方をそのまま再現するために使う。
        let edgeOffset: CGFloat
        let selectedRanges: [NSValue]
        let selectionAffinity: NSSelectionAffinity
        /// カーソルのあったペイン (0 または 1)。本文にフォーカスが無かった場合は nil
        let focusedPane: Int?
    }

    /// 表示位置の復元の途中経過 (ペインごと)。
    final class SplitAnchorState {
        /// 選択範囲を復元済みのペイン
        var selectionRestoredPanes: Set<Int> = []
        /// 利用者が自分でスクロールしたので、以降は触らないペイン
        var releasedPanes: Set<Int> = []
        /// 最後に適用したスクロール位置と、そのときの書類ビューの大きさ
        var appliedOrigins: [Int: NSPoint] = [:]
        var appliedDocumentSizes: [Int: NSSize] = [:]

        func forgetAppliedPositions() {
            appliedOrigins.removeAll()
            appliedDocumentSizes.removeAll()
        }
    }

    /// ペイン (0 / 1) のスクロールビュー・テキストビュー・レイアウトマネージャ。
    private func splitPaneContents(_ pane: Int) -> (scrollView: NSScrollView, textViews: [NSTextView], layoutManager: NSLayoutManager)? {
        guard let scrollView: NSScrollView = (pane == 0 ? scrollView1 : scrollView2),
              !scrollView.isHiddenOrHasHiddenAncestor else { return nil }
        let textViews: [NSTextView]
        let layoutManager: NSLayoutManager?
        switch displayMode {
        case .continuous:
            guard let textView = scrollView.documentView as? NSTextView else { return nil }
            textViews = [textView]
            layoutManager = textView.layoutManager
        case .page:
            textViews = (pane == 0 ? textViews1 : textViews2)
            layoutManager = (pane == 0 ? layoutManager1 : layoutManager2)
        }
        guard let layoutManager, !textViews.isEmpty else { return nil }
        return (scrollView, textViews, layoutManager)
    }

    /// 行の矩形 (クリップビュー座標) と、表示領域の先頭側の端とのずれを返す。
    /// 横書きは上端、縦書きは右端が「先頭側」。ルーラーの厚みは AppKit がクリップビューの
    /// bounds 原点で吸収しているので、横書きでは上端から差し引く。
    private func splitAnchorEdgeOffset(of lineRect: NSRect, in scrollView: NSScrollView) -> CGFloat {
        let bounds = scrollView.contentView.bounds
        if isVerticalLayout {
            return bounds.maxX - lineRect.maxX
        }
        return (bounds.minY + visibleRulerThickness(of: scrollView)) - lineRect.minY
    }

    /// カーソルのあるペインの表示位置と選択範囲を控える。
    private func captureSplitAnchor() -> SplitAnchor? {
        guard let source = focusedOrLastFocusedTextView(),
              let storage = textDocument?.textStorage,
              source.textStorage === storage else { return nil }

        let sourcePane = (source.enclosingScrollView === scrollView2) ? 1 : 0
        let wasFocused = (window?.firstResponder === source)
        let noPosition = SplitAnchor(characterIndex: 0,
                                     edgeOffset: 0,
                                     selectedRanges: source.selectedRanges,
                                     selectionAffinity: source.selectionAffinity,
                                     focusedPane: wasFocused ? sourcePane : nil)
        guard storage.length > 0,
              let contents = splitPaneContents(sourcePane) else { return noPosition }

        let clipView = contents.scrollView.contentView
        var visible = clipView.bounds
        if !isVerticalLayout {
            let thickness = visibleRulerThickness(of: contents.scrollView)
            visible.origin.y += thickness
            visible.size.height = max(0, visible.height - thickness)
        }

        // 表示領域にかかっている最初のテキストビュー (ページ表示では最初に見えているページ)
        for textView in contents.textViews {
            guard let container = textView.textContainer,
                  textView.layoutManager === contents.layoutManager else { continue }
            let frameInClip = clipView.convert(textView.bounds, from: textView)
            let shown = frameInClip.intersection(visible)
            guard !shown.isNull, shown.width > 0, shown.height > 0 else { continue }

            // 見えている部分の先頭側の角にある行を探す
            let corner = NSPoint(x: isVerticalLayout ? shown.maxX - 1 : shown.minX + 1,
                                 y: shown.minY + 1)
            var point = textView.convert(corner, from: clipView)
            point.x -= textView.textContainerOrigin.x
            point.y -= textView.textContainerOrigin.y

            let glyphIndex = contents.layoutManager.glyphIndex(for: point, in: container)
            var lineGlyphRange = NSRange(location: 0, length: 0)
            let lineRect = contents.layoutManager.lineFragmentRect(forGlyphAt: glyphIndex,
                                                                   effectiveRange: &lineGlyphRange)
            let lineInView = lineRect.offsetBy(dx: textView.textContainerOrigin.x,
                                               dy: textView.textContainerOrigin.y)
            let lineInClip = clipView.convert(lineInView, from: textView)
            let characterIndex = contents.layoutManager.characterIndexForGlyph(at: lineGlyphRange.location)
            return SplitAnchor(characterIndex: min(characterIndex, storage.length - 1),
                               edgeOffset: splitAnchorEdgeOffset(of: lineInClip, in: contents.scrollView),
                               selectedRanges: noPosition.selectedRanges,
                               selectionAffinity: noPosition.selectionAffinity,
                               focusedPane: noPosition.focusedPane)
        }
        return noPosition
    }

    /// 控えておいた表示位置と選択範囲を、表示中のすべてのペインへ適用する。
    ///
    /// 作り直した直後はレイアウトが済んでいない。ページ表示はページが順に作られ、
    /// 連続表示も手前の行の高さが推定値のうちは位置がずれる。`repeats` が true のときは、
    /// 全文のレイアウトが済むまで 0.1 秒おきに見直し、ずれていれば合わせ直す。
    /// 利用者が自分でスクロールしたり選択を変えたりしたら、そこで手を引く。
    private func applySplitAnchor(_ anchor: SplitAnchor,
                                  state: SplitAnchorState,
                                  generation: Int,
                                  repeats: Bool,
                                  attempt: Int = 0) {
        guard generation == splitAnchorGeneration,
              let storage = textDocument?.textStorage else { return }

        var needsAnotherPass = false
        for pane in 0...1 {
            guard !state.releasedPanes.contains(pane),
                  let contents = splitPaneContents(pane) else { continue }
            let layoutManager = contents.layoutManager
            // ページ表示では、レイアウトマネージャが少し遅れて本文につながる
            guard layoutManager.textStorage === storage else {
                needsAnotherPass = true
                continue
            }

            // 選択範囲 (ペインごとに 1 回)
            if !state.selectionRestoredPanes.contains(pane), let first = contents.textViews.first {
                state.selectionRestoredPanes.insert(pane)
                let length = storage.length
                let ranges = anchor.selectedRanges.filter { NSMaxRange($0.rangeValue) <= length }
                if !ranges.isEmpty, first.selectedRanges != ranges {
                    let jeditTextView = first as? JeditTextView
                    jeditTextView?.isMirroringSelection = true
                    first.setSelectedRanges(ranges, affinity: anchor.selectionAffinity, stillSelecting: false)
                    jeditTextView?.isMirroringSelection = false
                }
            } else if let first = contents.textViews.first,
                      attempt > 0,
                      first.selectedRanges != anchor.selectedRanges {
                // 利用者が選択を動かした (クリックや入力を始めた)
                state.releasedPanes.insert(pane)
                continue
            }

            let clipView = contents.scrollView.contentView
            let documentSize = contents.scrollView.documentView?.frame.size ?? .zero
            if let applied = state.appliedOrigins[pane],
               let appliedSize = state.appliedDocumentSizes[pane] {
                let origin = clipView.bounds.origin
                let moved = abs(origin.x - applied.x) > 0.5 || abs(origin.y - applied.y) > 0.5
                if moved, appliedSize == documentSize {
                    // 書類の大きさは変わらないのに位置が動いた = 利用者がスクロールした
                    state.releasedPanes.insert(pane)
                    continue
                }
            }

            if storage.length > 0 {
                if scrollPane(contents, toShow: anchor) {
                    state.appliedOrigins[pane] = clipView.bounds.origin
                    state.appliedDocumentSizes[pane] = contents.scrollView.documentView?.frame.size ?? .zero
                } else {
                    needsAnotherPass = true
                }
            }
            if layoutManager.firstUnlaidCharacterIndex() < storage.length {
                needsAnotherPass = true
            }
        }

        // 0.1 秒 × 100 = 10 秒で打ち切る
        guard repeats, needsAnotherPass, attempt < 100 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.applySplitAnchor(anchor, state: state, generation: generation,
                                   repeats: true, attempt: attempt + 1)
        }
    }

    /// 基準の行が表示領域の先頭に来るよう、ペインをスクロールする。
    /// 基準の行がまだレイアウトされていない (ページが未作成など) ときは false。
    private func scrollPane(_ contents: (scrollView: NSScrollView, textViews: [NSTextView], layoutManager: NSLayoutManager),
                            toShow anchor: SplitAnchor) -> Bool {
        let layoutManager = contents.layoutManager
        guard let storage = layoutManager.textStorage, storage.length > 0 else { return false }
        let characterIndex = min(anchor.characterIndex, storage.length - 1)

        let lineRect: NSRect
        let textView: NSTextView
        switch displayMode {
        case .continuous:
            guard let first = contents.textViews.first else { return false }
            textView = first
            // 手前の行の高さが推定値のままだと、あとで本物の高さに置き換わったときに
            // 表示がずれる。常識的な大きさなら基準の行まで先にレイアウトしておく
            // (巨大な書類では固まるので、0.1 秒おきの見直しに任せる)。
            if characterIndex <= 200_000 {
                layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: characterIndex + 1))
            }
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        case .page:
            // ページは順に作られる。基準の行が載るページができるまで待つ
            // (ここでレイアウトを強制すると、ページ追加の仕組みと再入する)。
            guard layoutManager.firstUnlaidCharacterIndex() > characterIndex else { return false }
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
            guard let container = layoutManager.textContainer(forGlyphAt: glyphIndex,
                                                              effectiveRange: nil,
                                                              withoutAdditionalLayout: true),
                  let pageTextView = container.textView,
                  pageTextView.enclosingScrollView === contents.scrollView else { return false }
            textView = pageTextView
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex,
                                                      effectiveRange: nil,
                                                      withoutAdditionalLayout: true)
        }
        guard lineRect.width > 0 || lineRect.height > 0 else { return false }

        let clipView = contents.scrollView.contentView
        let lineInView = lineRect.offsetBy(dx: textView.textContainerOrigin.x,
                                           dy: textView.textContainerOrigin.y)
        let lineInClip = clipView.convert(lineInView, from: textView)

        // いまのずれと、控えておいたずれとの差だけ動かす
        let delta = anchor.edgeOffset - splitAnchorEdgeOffset(of: lineInClip, in: contents.scrollView)
        var bounds = clipView.bounds
        if isVerticalLayout {
            bounds.origin.x += delta
        } else {
            bounds.origin.y += delta
        }
        let origin = clipView.constrainBoundsRect(bounds).origin
        if abs(origin.x - clipView.bounds.origin.x) > 0.5 || abs(origin.y - clipView.bounds.origin.y) > 0.5 {
            clipView.scroll(to: origin)
            contents.scrollView.reflectScrolledClipView(clipView)
        }
        return true
    }

    /// 分割操作の前にカーソルのあったペインへ、フォーカスを戻す。
    /// 分割を解除した場合は、残ったペインへ移す。
    private func restoreSplitFocus(_ anchor: SplitAnchor) {
        guard let focusedPane = anchor.focusedPane else { return }
        let pane = (splitMode == .none) ? 0 : focusedPane
        guard let textView = splitPaneContents(pane)?.textViews.first,
              textView.window === window,
              window?.firstResponder !== textView else { return }
        window?.makeFirstResponder(textView)
    }

    /// 分割直後の分割線位置を決める。
    /// 前回の分割比率があればそれを、なければ中央（1/2）を使う。
    private func applyInitialSplitPosition() {
        guard let splitView = splitView,
              splitView.subviews.count > 1,
              !splitView.subviews[1].isHidden else { return }

        let available = splitContentLength(of: splitView)
        guard available > 0 else { return }

        let ratio = (splitView.isVertical ? lastVerticalSplitRatio : lastHorizontalSplitRatio) ?? 0.5
        splitView.setPosition((available * ratio).rounded(), ofDividerAt: 0)
    }

    /// 現在の分割比率（第1ペインの割合）を記憶する
    private func captureSplitRatio() {
        guard let splitView = splitView,
              splitView.subviews.count > 1,
              !splitView.subviews[1].isHidden else { return }

        let available = splitContentLength(of: splitView)
        guard available > 0 else { return }

        let firstFrame = splitView.subviews[0].frame
        let firstLength = splitView.isVertical ? firstFrame.width : firstFrame.height
        let ratio = min(max(firstLength / available, 0.05), 0.95)

        if splitView.isVertical {
            lastVerticalSplitRatio = ratio
        } else {
            lastHorizontalSplitRatio = ratio
        }
    }

    /// 分割線の厚みを除いた、ペインに割り当て可能な長さ
    private func splitContentLength(of splitView: NSSplitView) -> CGFloat {
        let total = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        return total - splitView.dividerThickness
    }

    // MARK: - Selection Sync

    /// スプリット時、操作中のペインの選択範囲をもう一方のペインへ写す予約をする。
    /// 2 つのペインは同じ textStorage を別々の layoutManager で表示しているので、
    /// AppKit は選択範囲を共有しない。Jedit Ω と同じく少し遅らせてまとめて写す
    /// (ドラッグ選択やキーリピート中に毎回写さないため)。
    internal func scheduleSelectionSyncAcrossPanes() {
        guard splitMode != .none, !isSyncingSelectionAcrossPanes else { return }
        selectionSyncWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.syncSelectionAcrossPanes()
        }
        selectionSyncWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }

    private func syncSelectionAcrossPanes() {
        selectionSyncWorkItem = nil
        guard splitMode != .none, !isSettingUpSplit,
              let source = focusedOrLastFocusedTextView(),
              let sourceLayoutManager = source.layoutManager else { return }

        // 変換中 (未確定文字あり) は選択範囲が確定していないので、確定後にやり直す
        if source.hasMarkedText() {
            scheduleSelectionSyncAcrossPanes()
            return
        }

        // 編集で相手ペインの選択範囲がずれた場合も、基準は常に操作中のペイン。
        // ページ表示ではペイン内の全ページが layoutManager (＝選択範囲) を共有するので、
        // layoutManager ごとに 1 回設定すれば足りる。
        let ranges = source.selectedRanges
        let affinity = source.selectionAffinity
        isSyncingSelectionAcrossPanes = true
        defer { isSyncingSelectionAcrossPanes = false }
        // 通常表示は各ペインの documentView、ページ表示は各ペインの先頭ページ。
        let candidates: [NSTextView?] = [
            scrollView1?.documentView as? NSTextView,
            scrollView2?.documentView as? NSTextView,
            textViews1.first,
            textViews2.first
        ]
        var doneLayoutManagers: [NSLayoutManager] = [sourceLayoutManager]
        for case let target? in candidates {
            guard let layoutManager = target.layoutManager,
                  !doneLayoutManagers.contains(where: { $0 === layoutManager }),
                  target.textStorage === source.textStorage else { continue }
            doneLayoutManagers.append(layoutManager)
            guard target.selectedRanges != ranges else { continue }
            let jeditTarget = target as? JeditTextView
            jeditTarget?.isMirroringSelection = true
            target.setSelectedRanges(ranges, affinity: affinity, stillSelecting: false)
            jeditTarget?.isMirroringSelection = false
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        // 2つ目のビューが非表示の場合、スプリットバーを非表示にする
        if splitView.subviews.count > 1 {
            return splitView.subviews[1].isHidden
        }
        return false
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        // 通常モードの場合、テキストビューのサイズを更新
        guard displayMode == .continuous else { return }

        // ルーラーの表示状態を更新
        updateRulerVisibility()

        // ルーラー更新後にテキストビューのサイズを更新
        if let scrollView = scrollView1 {
            updateTextViewSize(for: scrollView)
        }

        if let scrollView = scrollView2, !scrollView.isHidden {
            updateTextViewSize(for: scrollView)
        }
    }
}
