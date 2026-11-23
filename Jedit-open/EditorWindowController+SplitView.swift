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
        viewAnchorGeneration += 1
        let anchorGeneration = viewAnchorGeneration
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
        // 分割では、どのペインもカーソルのあったペインと同じ場所を表示する。
        let anchors: [Int: ViewAnchor] = anchor.map { [0: $0, 1: $0] } ?? [:]
        let anchorState = ViewAnchorState()
        if !anchors.isEmpty {
            applyViewAnchors(anchors, state: anchorState, generation: anchorGeneration, repeats: false)
        }

        // スプリット直後はcontentViewのフレームがまだ更新されていない場合があるため、
        // 次のランループでもう一度ルーラーとテキストビューサイズを更新
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if needsRepositioning {
                self.applyInitialSplitPosition()
            }
            self.updateRulerVisibility()
            if let anchor, anchorGeneration == self.viewAnchorGeneration {
                self.restoreSplitFocus(anchor)
                anchorState.forgetAppliedPositions()
                self.applyViewAnchors(anchors, state: anchorState, generation: anchorGeneration, repeats: true)
            }
        }
    }

    /// カーソルのあるペインの表示位置と選択範囲を控える。
    private func captureSplitAnchor() -> ViewAnchor? {
        guard let source = focusedOrLastFocusedTextView(),
              let storage = textDocument?.textStorage,
              source.textStorage === storage else { return nil }

        let sourcePane = (source.enclosingScrollView === scrollView2) ? 1 : 0
        let wasFocused = (window?.firstResponder === source)
        let position = topLinePosition(inPane: sourcePane)
        return ViewAnchor(characterIndex: position?.characterIndex ?? 0,
                          edgeOffset: position?.edgeOffset ?? 0,
                          selectedRanges: source.selectedRanges,
                          selectionAffinity: source.selectionAffinity,
                          focusedPane: wasFocused ? sourcePane : nil)
    }

    /// 分割操作の前にカーソルのあったペインへ、フォーカスを戻す。
    /// 分割を解除した場合は、残ったペインへ移す。
    private func restoreSplitFocus(_ anchor: ViewAnchor) {
        guard let focusedPane = anchor.focusedPane else { return }
        let pane = (splitMode == .none) ? 0 : focusedPane
        guard let textView = paneContents(pane)?.textViews.first,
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
