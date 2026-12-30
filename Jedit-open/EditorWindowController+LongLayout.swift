//
//  EditorWindowController+LongLayout.swift
//  Jedit-open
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

// MARK: - 長い書類を少しずつ組む
//
// 縦書きの連続表示とページ表示は、全文を組み終わらないと位置が決まらない。開くときや縦書きへの
// 切り替えでは、属性・行の長さ・ビューの大きさを何度も変えるので、長い書類ではそのたびに全文を組み、
// その間ウインドウが止まっていた。そこで長い書類では、
//   (1) 変えている間は、テキストコンテナに「もう入らない」と答えさせて、何も組ませない。
//   (2) 変え終わったら、時間を区切って先頭から少しずつ組み、合間に画面を動かす (進み具合を見せる)。
// 行の折り返しと位置は、一度に組んだときと同じになる。Jedit iOS の ProgressiveLayout と同じ考え方。
//
// 横書きの連続表示は非連続レイアウトで、見えるところだけを組むので対象にしない。

extension NSLayoutManager {
    /// それぞれのテキストコンテナに入っている文字の範囲。`glyphRange(for:)` を文字の範囲に直したものと同じ。
    ///
    /// `glyphRange(for:)` は手前のコンテナを順にたどるので、ページごとに呼ぶとページ数の 2 乗の時間がかかり、
    /// 1000 ページを超える書類では何秒も止まる。組み終わっているところは、先頭から 1 回たどって求める。
    func characterRanges(of containers: [NSTextContainer]) -> [NSRange] {
        guard let last = containers.last else { return [] }
        let count = numberOfGlyphs
        var ranges: [ObjectIdentifier: NSRange] = [:]
        var glyph = 0
        func collect() {
            while glyph < count {
                var range = NSRange(location: NSNotFound, length: 0)
                guard let container = textContainer(forGlyphAt: glyph, effectiveRange: &range, withoutAdditionalLayout: true),
                      range.location != NSNotFound, NSMaxRange(range) > glyph else { return }
                ranges[ObjectIdentifier(container)] = range
                glyph = NSMaxRange(range)
            }
        }
        collect()
        if glyph < count, ranges[ObjectIdentifier(last)] == nil {
            // まだ組んでいないところがあれば、組ませてから続きをたどる。途中まで組んだところでページごとに
            // glyphRange(for:) を呼ぶと、1000 ページで 10 秒以上止まる。
            _ = glyphRange(for: last)
            ranges.removeAll()
            glyph = 0
            collect()
        }
        return containers.map {
            characterRange(forGlyphRange: ranges[ObjectIdentifier($0)] ?? NSRange(location: count, length: 0), actualGlyphRange: nil)
        }
    }
}

/// 組むのを途中で止める指定。EditorTextContainer が行の枠を決めるときに見る。
final class LayoutPause {
    /// 1 回に組む時間。nil なら何も組まない。
    var budget: CFTimeInterval? {
        didSet { deadline = nil }
    }
    /// 次に組み始める文字の位置。最後まで組めたら nil。
    var stoppedAt: Int? = 0
    private var deadline: CFTimeInterval?

    /// この文字から始まる行を組まずに止めるか。
    func stops(at index: Int, in storage: NSTextStorage?) -> Bool {
        if let budget {
            // 組み直す範囲を無効にするのにも時間がかかるので、最初の行を組むときから数える。
            let now = CACurrentMediaTime()
            guard let deadline else {
                self.deadline = now + budget
                return false
            }
            // 続きから組んでも同じ結果になるよう、段落の始まりでだけ止める。表は途中で止めない。
            guard now > deadline, let storage, index < storage.length, index > 0,
                  (storage.string as NSString).character(at: index - 1) == 0x0A,
                  (storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.isEmpty != false
            else { return false }
        }
        stoppedAt = min(stoppedAt ?? .max, index)
        return true
    }
}

/// 連続表示のテキストコンテナ。長い書類を少しずつ組むために、途中で止められる。
final class EditorTextContainer: NSTextContainer {
    var pause: LayoutPause?

    /// 長方形だと答える。lineFragmentRect を置き換えた派生クラスは長方形ではないとみなされ、横書きの
    /// 非連続レイアウト (見えるところだけを組む) が効かなくなる。止めている間は lineFragmentRect を呼ばせる。
    override var isSimpleRectangularTextContainer: Bool { pause == nil }

    override func lineFragmentRect(forProposedRect proposedRect: NSRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<NSRect>?) -> NSRect {
        if let pause, pause.stops(at: characterIndex, in: layoutManager?.textStorage) { return .zero }
        return super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                      writingDirection: baseWritingDirection, remaining: remainingRect)
    }
}

/// 少しずつ組んでいる途中の状態。
final class LongLayout {
    /// この文字数より短い書類は、今までどおり一度に組む。
    static let minimumLength = 20_000
    /// この文字数より長ければ、かかる時間を測る前に進み具合を見せる。
    static let lengthShowingProgressAtOnce = 200_000

    let title: String
    /// 縦書き・横書きを切り替えたあとか。
    let isChangingOrientation: Bool
    var progressView: LayoutProgressView?
    var elapsed: CFTimeInterval = 0
    var budget: CFTimeInterval = 0.05
    /// ページ表示で、ペインごとに次に組むページ。
    var nextPage: [EditorWindowController.ScrollViewTarget: Int] = [:]
    var finishedPanes: Set<EditorWindowController.ScrollViewTarget> = []

    init(title: String, isChangingOrientation: Bool) {
        self.title = title
        self.isChangingOrientation = isChangingOrientation
    }
}

extension EditorWindowController {

    var isLayingOutLongText: Bool { longLayout != nil }

    /// 組み終わってから `action` を行う。組んでいなければすぐに行う。
    func whenLongLayoutCompletes(_ action: @escaping () -> Void) {
        if isLayingOutLongText { longLayoutCompletions.append(action) } else { action() }
    }

    // MARK: 連続表示

    private var continuousContainers: [(target: ScrollViewTarget, scrollView: NSScrollView, container: EditorTextContainer)] {
        guard displayMode == .continuous else { return [] }
        let panes: [(ScrollViewTarget, NSScrollView?)] = [(.scrollView1, scrollView1), (.scrollView2, scrollView2)]
        return panes.compactMap { target, scrollView in
            guard let scrollView, let container = (scrollView.documentView as? NSTextView)?.textContainer as? EditorTextContainer else { return nil }
            return (target, scrollView, container)
        }
    }

    /// 縦書きの長い書類か。連続表示では、このときだけ少しずつ組む。
    var laysOutLongVerticalText: Bool { isVerticalLayout && isLongText }

    var isLongText: Bool { (textDocument?.textStorage.length ?? 0) >= LongLayout.minimumLength }

    /// `startLongLayout` まで何も組ませない。対象でなければ何もしない。
    func suspendLongVerticalLayout() {
        guard laysOutLongVerticalText else { return }
        for pane in continuousContainers where pane.container.pause == nil {
            pane.container.pause = LayoutPause()
        }
    }

    // MARK: 始める・やめる

    /// 少しずつ組む用意をして、とても長い書類なら進み具合を見せる。組んでいる途中なら最初からやり直す。
    func prepareLongLayout(changingOrientation: Bool = false) {
        let title: String
        if changingOrientation {
            title = isVerticalLayout ? "Changing to Vertical…".localized : "Changing to Horizontal…".localized
        } else {
            title = window?.isVisible == true ? "Updating Layout…".localized : "Loading…".localized
        }
        let previous = longLayout
        let layout = LongLayout(title: previous?.title ?? title,
                                isChangingOrientation: changingOrientation || previous?.isChangingOrientation == true)
        layout.progressView = previous?.progressView
        longLayout = layout
        if (textDocument?.textStorage.length ?? 0) >= LongLayout.lengthShowingProgressAtOnce { showLayoutProgress(layout) }
    }

    /// 用意したものを、画面を描かせてから組み始める。
    func startLongLayout(after delay: TimeInterval = 0.05) {
        if let longLayout { scheduleLongLayoutStep(longLayout, after: delay) }
    }

    /// 閉じるときなどに、組むのをやめる。
    func cancelLongLayout() {
        longLayout?.progressView?.removeFromSuperview()
        longLayout = nil
        longLayoutCompletions.removeAll()
    }

    private func scheduleLongLayoutStep(_ layout: LongLayout, after delay: TimeInterval = 0.004) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak layout] in
            // やり直したり閉じたりしたあとに届いたものは捨てる。
            guard let self, let layout, layout === self.longLayout else { return }
            self.takeFocusFromText(layout)
            let start = CACurrentMediaTime()
            let fraction = self.displayMode == .page ? self.layOutPages(layout) : self.layOutContinuousText(layout)
            layout.elapsed += CACurrentMediaTime() - start
            guard let fraction else { return self.finishLongLayout(layout) }
            // 短い書類で一瞬だけ出さないよう、残りが 0.3 秒より長くかかりそうなときだけ見せる。
            if layout.progressView == nil, fraction > 0, layout.elapsed / fraction - layout.elapsed > 0.3 {
                self.showLayoutProgress(layout)
            }
            layout.progressView?.progress = fraction
            self.scheduleLongLayoutStep(layout)
        }
    }

    /// 連続表示の本文を 1 回分だけ組み、進んだ割合を返す。全部済んだら nil。
    private func layOutContinuousText(_ layout: LongLayout) -> Double? {
        let panes = continuousContainers
        guard let pane = panes.first(where: { $0.container.pause != nil }),
              let pause = pane.container.pause,
              let layoutManager = pane.container.layoutManager else { return nil }
        let length = layoutManager.textStorage?.length ?? 0
        let start = CACurrentMediaTime()
        let from = min(pause.stoppedAt ?? 0, length)
        pause.stoppedAt = nil
        pause.budget = layout.budget
        layoutManager.invalidateLayout(forCharacterRange: NSRange(location: from, length: length - from),
                                       actualCharacterRange: nil)
        layoutManager.ensureLayout(for: pane.container)
        pause.budget = nil
        // 残りを無効にする時間は文字数で決まる。遅い Mac でそればかりにならないよう、組む時間をそれより長くする。
        layout.budget = min(0.3, max(0.05, (CACurrentMediaTime() - start - layout.budget) * 1.5))
        if pause.stoppedAt == nil { pane.container.pause = nil }
        let remaining = panes.filter { $0.container.pause != nil }
        guard !remaining.isEmpty else { return nil }
        let done = Double(panes.count - remaining.count) + Double(pause.stoppedAt ?? 0) / Double(max(length, 1))
        return done / Double(panes.count)
    }

    // MARK: ページ表示

    /// ページ表示を 1 回分だけ組み、進んだ割合を返す。全部済んだら nil。ページは要る分だけ作りながら進む。
    private func layOutPages(_ layout: LongLayout) -> Double? {
        let deadline = CACurrentMediaTime() + layout.budget
        var panes: [(ScrollViewTarget, NSScrollView, NSLayoutManager)] = []
        if let scrollView1, let layoutManager1 { panes.append((.scrollView1, scrollView1, layoutManager1)) }
        if let scrollView2, let layoutManager2 { panes.append((.scrollView2, scrollView2, layoutManager2)) }
        guard let (target, scrollView, layoutManager) = panes.first(where: { !layout.finishedPanes.contains($0.0) }) else { return nil }
        let length = layoutManager.textStorage?.length ?? 0
        repeat {
            let page = layout.nextPage[target] ?? 0
            let count = target == .scrollView1 ? textContainers1.count : textContainers2.count
            // 最後のページを組む前に、次のページを用意する (理由は appendPages)。
            if page + 1 >= count { appendPages(count: 8, to: layoutManager, in: scrollView, target: target) }
            layoutManager.ensureLayout(for: target == .scrollView1 ? textContainers1[page] : textContainers2[page])
            layout.nextPage[target] = page + 1
        } while CACurrentMediaTime() < deadline

        // glyphRange(for:) はページ数が多いと 1 回に 1 ミリ秒以上かかるので、最後に組んだページだけを調べる。
        // 本文の終わりを過ぎて作ったページは空になり、組み終わったところで取り除く。
        let lastPage = (layout.nextPage[target] ?? 1) - 1
        let glyphs = layoutManager.glyphRange(for: target == .scrollView1 ? textContainers1[lastPage] : textContainers2[lastPage])
        let laidOut = NSMaxRange(layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        if glyphs.length == 0 || laidOut >= length { layout.finishedPanes.insert(target) }
        guard layout.finishedPanes.count < panes.count else { return nil }
        let done = Double(layout.finishedPanes.count)
            + (layout.finishedPanes.contains(target) ? 0 : Double(laidOut) / Double(max(length, 1)))
        return done / Double(panes.count)
    }

    /// 本文の終わりより後ろに作ったページを取り除く。空のページの glyphRange(for:) は、ページ数が多いと 1 回に
    /// 10 ミリ秒以上かかるので、ページごとに調べる removeExcessPages より先に行う。
    private func removeEmptyPages(from layoutManager: NSLayoutManager, target: ScrollViewTarget) {
        guard layoutManager.numberOfGlyphs > 0,
              let last = layoutManager.textContainer(forGlyphAt: layoutManager.numberOfGlyphs - 1, effectiveRange: nil,
                                                     withoutAdditionalLayout: true),
              let index = (target == .scrollView1 ? textContainers1 : textContainers2).firstIndex(where: { $0 === last }) else { return }
        let textViews = target == .scrollView1 ? textViews1 : textViews2
        for page in stride(from: textViews.count - 1, to: index, by: -1) {
            // つながったまま外すと、描き直す範囲を全ページから探すので、先に切り離す。
            layoutManager.removeTextContainer(at: page)
            textViews[page].removeFromSuperview()
        }
        if target == .scrollView1 {
            textViews1.removeSubrange((index + 1)...)
            textContainers1.removeSubrange((index + 1)...)
        } else {
            textViews2.removeSubrange((index + 1)...)
            textContainers2.removeSubrange((index + 1)...)
        }
    }

    // MARK: 終える

    private func finishLongLayout(_ layout: LongLayout) {
        if displayMode == .page {
            longLayout = nil
            // 余ったページを除いてから、ページ数・フレーム・スクロール位置を、いつもの組み終わりと同じように決める。
            for (target, layoutManager) in [(ScrollViewTarget.scrollView1, layoutManager1), (.scrollView2, layoutManager2)] {
                guard let layoutManager else { continue }
                removeEmptyPages(from: layoutManager, target: target)
                if let last = layoutManager.textContainers.last {
                    self.layoutManager(layoutManager, didCompleteLayoutFor: last, atEnd: true)
                }
                updateAllTextViewFrames(for: target)
                // 枠を決めている間に、TextKit が後回しにしていたテキストビューの大きさの調整が行われ、
                // ページの枠が整数に丸められることがある。ずれたページだけ元に戻す。
                if let pagesView = target == .scrollView1 ? pagesView1 : pagesView2 {
                    for (page, textView) in (target == .scrollView1 ? textViews1 : textViews2).enumerated()
                    where textView.frame != pagesView.documentRect(forPageNumber: page) {
                        textView.frame = pagesView.documentRect(forPageNumber: page)
                        applyPrintScale(to: textView, pagesView: pagesView)
                    }
                }
            }
            pagesView1?.needsDisplay = true
            pagesView2?.needsDisplay = true
            // 縦書きでは右端 (1 ページ目) を見せる。選択範囲やスクロール位置の復元は、このあとで行う。
            if isVerticalLayout { scrollToFirstPageForVerticalLayout() }
        } else {
            // 組み終わった長さでビューの大きさと行番号の余白を決める。行の長さが変わったら、もう一度組む
            // (updateTextViewSize が止めておく)。
            for pane in continuousContainers where !pane.scrollView.isHidden {
                updateTextViewSize(for: pane.scrollView)
            }
            lineNumberView1?.updateSizeForRows()
            lineNumberView2?.updateSizeForRows()
            guard continuousContainers.allSatisfy({ $0.container.pause == nil }) else {
                return scheduleLongLayoutStep(layout)
            }
            longLayout = nil
            for pane in continuousContainers {
                pane.scrollView.documentView?.needsDisplay = true
            }
            lineNumberView1?.needsDisplay = true
            lineNumberView2?.needsDisplay = true
        }

        if let progressView = layout.progressView {
            let hadFocus = window?.firstResponder === progressView
            progressView.removeFromSuperview()
            if hadFocus, let textView = paneContents(0)?.textViews.first {
                window?.makeFirstResponder(textView)
            }
        }
        scheduleStatisticsUpdate()
        let completions = longLayoutCompletions
        longLayoutCompletions.removeAll()
        completions.forEach { $0() }
    }

    // MARK: 進み具合

    private func showLayoutProgress(_ layout: LongLayout) {
        guard layout.progressView == nil, let splitView, let superview = splitView.superview else { return }
        let background = textDocument?.presetData?.fontAndColors.colors.background.nsColor ?? .textBackgroundColor
        let progressView = LayoutProgressView(title: layout.title, background: background)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        superview.addSubview(progressView, positioned: .above, relativeTo: splitView)
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: splitView.topAnchor),
            progressView.bottomAnchor.constraint(equalTo: splitView.bottomAnchor),
            progressView.leadingAnchor.constraint(equalTo: splitView.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: splitView.trailingAnchor),
        ])
        layout.progressView = progressView
        takeFocusFromText(layout)
    }

    /// 見えない本文に入力させない。本文のメニューも、入力先が本文でない間は使えなくなる。
    /// 開くときは進み具合を見せたあとで本文が入力先になるので、組むたびに確かめる。
    private func takeFocusFromText(_ layout: LongLayout) {
        guard let progressView = layout.progressView, let window,
              let textView = window.firstResponder as? JeditTextView,
              textView === scrollView1?.documentView || textView === scrollView2?.documentView
                || textViews1.contains(textView) || textViews2.contains(textView) else { return }
        window.makeFirstResponder(progressView)
    }
}

// MARK: - 進み具合のビュー

/// 長い書類を組んでいる間、本文を隠して進み具合を見せるビュー。
final class LayoutProgressView: NSView {
    private let background: NSColor
    private let spinner = NSProgressIndicator()
    private let bar = NSProgressIndicator()

    init(title: String, background: NSColor) {
        self.background = background
        super.init(frame: .zero)
        // 書類の背景色の上で読めるように、明るさに合わせた外観にする。
        if let color = background.usingColorSpace(.sRGB) {
            let brightness = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
            appearance = NSAppearance(named: brightness < 0.5 ? .darkAqua : .aqua)
        }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: title)
        label.textColor = .secondaryLabelColor
        bar.style = .bar
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        let row = NSStackView(views: [spinner, label])
        row.spacing = 8
        let column = NSStackView(views: [row, bar])
        column.orientation = .vertical
        column.spacing = 12
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.centerXAnchor.constraint(equalTo: centerXAnchor),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 200),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel(title)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(1)
        setAccessibilityValue(0)
        setAccessibilityChildren([])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) は使わない") }

    var progress: Double = 0 {
        didSet {
            bar.doubleValue = progress
            setAccessibilityValue(progress)
        }
    }

    override var isOpaque: Bool { background.alphaComponent == 1 }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        dirtyRect.fill()
    }

    // 隠している本文へ、キーやマウスの操作を通さない。
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}
