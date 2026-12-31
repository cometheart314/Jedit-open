//
//  EditorWindowController+ViewAnchor.swift
//  Jedit-open
//
//  Created by 松本慧 on 2026/11/23.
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

// MARK: - 表示位置の引き継ぎ (分割・拡大縮小)
//
// テキストビューを作り直す分割操作や、倍率を変える拡大縮小のあとも、表示領域の
// 先頭 (横書きは上端、縦書きは右端) にあった行を同じ位置に見せ続けるための仕組み。
//
// どちらの操作も行の折り返しが変わる (ペインの幅が変わる / 倍率で行の長さが変わる)
// ので、ピクセル位置は引き継げない。先頭の行の文字位置と、行の端から表示領域の端
// までのずれを控えておき、操作のあとに同じ見え方になるようスクロールする。

extension EditorWindowController {

    /// 控えておく表示位置 (と、分割では選択範囲・フォーカス)。
    struct ViewAnchor {
        /// 表示領域の先頭 (横書きは上端、縦書きは右端) にあった行の先頭文字
        let characterIndex: Int
        /// その行の端から表示領域の端までのずれ (書類座標)。行の途中までスクロールして
        /// いた場合や、文頭で上の余白が見えていた場合に、見え方をそのまま再現する。
        let edgeOffset: CGFloat
        let selectedRanges: [NSValue]
        let selectionAffinity: NSSelectionAffinity
        /// カーソルのあったペイン (0 または 1)。本文にフォーカスが無かった場合は nil
        let focusedPane: Int?
    }

    /// 表示位置の復元の途中経過 (ペインごと)。
    final class ViewAnchorState {
        /// 選択範囲を復元済みのペイン (選択範囲を復元しない操作では最初から全ペイン)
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

    typealias PaneContents = (scrollView: NSScrollView, textViews: [NSTextView], layoutManager: NSLayoutManager)

    /// ペイン (0 / 1) のスクロールビュー・テキストビュー・レイアウトマネージャ。
    func paneContents(_ pane: Int) -> PaneContents? {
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

    // MARK: 読み直し

    /// 書類を読み直す前に、各ペインの選択範囲と先頭の行を控える。
    func captureViewAnchors() -> [Int: ViewAnchor] {
        var anchors: [Int: ViewAnchor] = [:]
        for pane in 0...1 {
            guard let first = paneContents(pane)?.textViews.first else { continue }
            // 組んでいる途中の長い書類では、行の位置を調べない (調べると残りを一度に組んでしまう)
            let position = isLayingOutLongText ? nil : topLinePosition(inPane: pane)
            anchors[pane] = ViewAnchor(characterIndex: position?.characterIndex ?? 0,
                                       edgeOffset: position?.edgeOffset ?? 0,
                                       selectedRanges: first.selectedRanges,
                                       selectionAffinity: first.selectionAffinity,
                                       focusedPane: nil)
        }
        return anchors
    }

    /// 書類を読み直したあとに、控えた選択範囲と先頭の行に戻す。本文が短くなっていれば、終わりに詰める。
    func restoreViewAnchors(_ anchors: [Int: ViewAnchor]) {
        guard let length = textDocument?.textStorage.length else { return }
        let clamped = anchors.mapValues { anchor in
            var ranges: [NSValue] = []
            for range in anchor.selectedRanges.map(\.rangeValue) {
                let location = min(range.location, length)
                let value = NSValue(range: NSRange(location: location, length: min(range.length, length - location)))
                if !ranges.contains(value) { ranges.append(value) }
            }
            return ViewAnchor(characterIndex: anchor.characterIndex, edgeOffset: anchor.edgeOffset,
                              selectedRanges: ranges, selectionAffinity: anchor.selectionAffinity, focusedPane: nil)
        }
        viewAnchorGeneration += 1
        let generation = viewAnchorGeneration
        // 選択範囲は、続けて入力できるようにすぐ戻す
        for (pane, anchor) in clamped {
            guard let first = paneContents(pane)?.textViews.first, !anchor.selectedRanges.isEmpty,
                  first.textStorage === textDocument?.textStorage else { continue }
            (first as? JeditTextView)?.isMirroringSelection = true
            first.setSelectedRanges(anchor.selectedRanges, affinity: anchor.selectionAffinity, stillSelecting: false)
            (first as? JeditTextView)?.isMirroringSelection = false
        }
        // 本文を入れ替えた直後は組み終わっていないので、位置は次のランループから合わせる
        DispatchQueue.main.async { [weak self] in
            self?.applyViewAnchors(clamped, state: ViewAnchorState(), generation: generation, repeats: true)
        }
    }

    // MARK: 拡大・縮小

    /// 倍率の変更 (`zoom`) の前後で、各ペインの先頭の行を同じ位置に保つ。
    ///
    /// ScalingScrollView は表示領域の中心を基準に倍率を変えるので、そのままでは
    /// 上端に見えていた行が画面外へ出たり、別の行が上端に来たりして、編集していた
    /// 場所を探し直すことになる。ピンチ操作は指の位置を基準にするのが自然なので対象外。
    func performZoomKeepingTopLine(_ zoom: () -> Void) {
        viewAnchorGeneration += 1
        let generation = viewAnchorGeneration

        var anchors: [Int: ViewAnchor] = [:]
        for pane in 0...1 {
            guard let contents = paneContents(pane),
                  let position = topLinePosition(inPane: pane),
                  let first = contents.textViews.first else { continue }
            anchors[pane] = ViewAnchor(characterIndex: position.characterIndex,
                                       edgeOffset: position.edgeOffset,
                                       selectedRanges: first.selectedRanges,
                                       selectionAffinity: first.selectionAffinity,
                                       focusedPane: nil)
        }

        zoom()

        guard !anchors.isEmpty else { return }
        // 選択範囲は倍率では変わらないので触らない
        let state = ViewAnchorState()
        state.selectionRestoredPanes = [0, 1]
        applyViewAnchors(anchors, state: state, generation: generation, repeats: false)
        // 倍率に合わせた行の組み直しは遅れて走ることがあるので、次のランループから
        // 落ち着くまで見直す
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.viewAnchorGeneration else { return }
            state.forgetAppliedPositions()
            self.applyViewAnchors(anchors, state: state, generation: generation, repeats: true)
        }
    }

    // MARK: 控える

    /// 本文が実際に見えている領域 (クリップビューの bounds 座標 = 書類座標)。
    ///
    /// 横書きのルーラーは本文の上に重なり、AppKit はその厚みをクリップビューの bounds
    /// 原点で吸収する (EditorWindowController+ViewConfig.swift の documentScrollOffset
    /// 参照)。拡大縮小中は書類座標でのルーラーの厚みが倍率で変わるので、厚みを足し引き
    /// するのではなく、ルーラーの矩形を書類座標へ変換して重なりを除く。
    /// 縦書きのルーラーは左端に出るので、先頭側 (右端) には影響しない。
    func visibleTextRect(of scrollView: NSScrollView) -> NSRect {
        let clipView = scrollView.contentView
        var visible = clipView.bounds
        guard !isVerticalLayout,
              scrollView.rulersVisible,
              let ruler = scrollView.horizontalRulerView,
              !ruler.isHiddenOrHasHiddenAncestor else { return visible }
        guard clipView.isFlipped else {
            // 想定外 (テキストビューもページビューも flipped)。従来の厚みで近似する
            let thickness = visibleRulerThickness(of: scrollView)
            visible.origin.y += thickness
            visible.size.height = max(0, visible.height - thickness)
            return visible
        }
        let rulerInClip = clipView.convert(ruler.bounds, from: ruler)
        let top = min(max(visible.minY, rulerInClip.maxY), visible.maxY)
        visible.size.height = visible.maxY - top
        visible.origin.y = top
        return visible
    }

    /// 行の矩形 (クリップビュー座標) と、表示領域の先頭側の端とのずれ。
    /// 横書きは上端、縦書きは右端が「先頭側」。
    func anchorEdgeOffset(of lineRect: NSRect, in scrollView: NSScrollView) -> CGFloat {
        let visible = visibleTextRect(of: scrollView)
        if isVerticalLayout {
            return visible.maxX - lineRect.maxX
        }
        return visible.minY - lineRect.minY
    }

    /// ペインの表示領域の先頭にある行の、先頭文字と端からのずれ。
    func topLinePosition(inPane pane: Int) -> (characterIndex: Int, edgeOffset: CGFloat)? {
        guard let storage = textDocument?.textStorage, storage.length > 0,
              let contents = paneContents(pane),
              contents.layoutManager.textStorage === storage else { return nil }

        let clipView = contents.scrollView.contentView
        let visible = visibleTextRect(of: contents.scrollView)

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
            return (min(characterIndex, storage.length - 1),
                    anchorEdgeOffset(of: lineInClip, in: contents.scrollView))
        }
        return nil
    }

    // MARK: 合わせる

    /// 控えておいた表示位置 (と選択範囲) を、ペインごとに適用する。
    ///
    /// 操作の直後はレイアウトが済んでいない。ページ表示はページが順に作られ、
    /// 連続表示も手前の行の高さが推定値のうちは位置がずれる。`repeats` が true のときは、
    /// 全文のレイアウトが済むまで 0.1 秒おきに見直し、ずれていれば合わせ直す。
    /// 利用者が自分でスクロールしたり選択を変えたりしたら、そこで手を引く。
    func applyViewAnchors(_ anchors: [Int: ViewAnchor],
                          state: ViewAnchorState,
                          generation: Int,
                          repeats: Bool,
                          attempt: Int = 0) {
        guard generation == viewAnchorGeneration,
              let storage = textDocument?.textStorage else { return }

        // 長い書類を少しずつ組んでいる間は、行の位置が決まるのを待つ
        if isLayingOutLongText {
            whenLongLayoutCompletes { [weak self] in
                self?.applyViewAnchors(anchors, state: state, generation: generation, repeats: repeats, attempt: attempt)
            }
            return
        }

        var needsAnotherPass = false
        for pane in 0...1 {
            guard let anchor = anchors[pane],
                  !state.releasedPanes.contains(pane),
                  let contents = paneContents(pane) else { continue }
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
            self?.applyViewAnchors(anchors, state: state, generation: generation,
                                   repeats: true, attempt: attempt + 1)
        }
    }

    /// 基準の行が表示領域の先頭に来るよう、ペインをスクロールする。
    /// 基準の行がまだレイアウトされていない (ページが未作成など) ときは false。
    private func scrollPane(_ contents: PaneContents, toShow anchor: ViewAnchor) -> Bool {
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
        let delta = anchor.edgeOffset - anchorEdgeOffset(of: lineInClip, in: contents.scrollView)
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
}
