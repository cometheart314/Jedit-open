//
//  LineNumberView.swift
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

// MARK: - Line Number Mode

enum LineNumberMode {
    case none        // 行番号非表示
    case paragraph   // パラグラフ番号
    case row         // 行番号（折り返しを含む）
}

// MARK: - Line Number View

class LineNumberView: NSView {
    var lineNumberMode: LineNumberMode = .none {
        didSet {
            updateSizeAsync()
            needsDisplay = true
            // 縦書きモードでは遅延再描画を行う（スクロール位置が確定するまで待つ）
            if isVerticalLayout {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.needsDisplay = true
                }
            }
        }
    }

    var isVerticalLayout: Bool = false {
        didSet {
            updateSizeAsync()
            needsDisplay = true
            // 遅延再描画を行う（スクロール位置が確定するまで待つ）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.needsDisplay = true
            }
        }
    }

    weak var textView: NSTextView? {
        didSet {
            setupScrollObserver()
        }
    }

    weak var scrollView: NSScrollView?

    /// textView の textStorage が外部から付け替えられた時に呼ぶ。比較パネル等が
    /// textView は維持しつつ layoutManager の textStorage を doc.textStorage に
    /// 切り替えるユースケースで使う。observer を新しい textStorage に張り直し、
    /// パラグラフキャッシュを破棄して再構築をスケジュールする。
    func reattachToCurrentTextStorage() {
        invalidateParagraphCache()
        setupScrollObserver()
        needsDisplay = true
    }

    /// 行番号の文字色
    var lineNumberColor: NSColor = NSColor.secondaryLabelColor {
        didSet {
            needsDisplay = true
        }
    }

    /// 行番号ビューの背景色
    var lineNumberBackgroundColor: NSColor = NSColor.controlBackgroundColor {
        didSet {
            needsDisplay = true
        }
    }

    /// 現在の拡大率（ScalingScrollViewから取得）
    private var magnification: CGFloat = 1.0

    /// 行番号ガターの最小幅。エディタ既定は 40pt。Pro の比較パネル等、より
     /// タイトな幅にしたいケースでは外部から下げて使う。
    /// 桁数が少ないときに広くなりすぎないよう、2 桁ぶん (左右マージン込み) を下限とする。
    /// 1 桁と 2 桁で幅を変えないのは、入力中に 9 行目→10 行目でガター幅が動いて
    /// 本文が横にずれるのを避けるため。3 桁以降は applySize() が実測幅で広げる。
    var minimumWidth: CGFloat = 23.0 {
        didSet {
            if currentWidth < minimumWidth {
                currentWidth = minimumWidth
            }
            updateSizeAsync()
        }
    }

    /// 横書き時の行番号の水平アラインメント。既定は .right (右寄せ)。
    /// 比較パネルの左ペイン用に .left を指定するなど、用途に応じて切替。
    /// .center 等は未対応（描画上は left/right のみ判定）。
    var numberAlignment: NSTextAlignment = .right {
        didSet {
            needsDisplay = true
        }
    }
    private let minimumHeight: CGFloat = 25.0
    private let rightMargin: CGFloat = 5.0
    private let leftMargin: CGFloat = 5.0
    private let topMargin: CGFloat = 3.0
    private let bottomMargin: CGFloat = 3.0
    private var updateWorkItem: DispatchWorkItem?
    private var scrollObserver: Any?
    private var textChangeObserver: Any?
    private var textStorageObserver: Any?
    private var magnificationObserver: Any?

    // サイズ変更通知
    static let widthDidChangeNotification = Notification.Name("LineNumberViewWidthDidChange")
    static let heightDidChangeNotification = Notification.Name("LineNumberViewHeightDidChange")

    // 現在のサイズ
    private(set) var currentWidth: CGFloat = 23.0
    private(set) var currentHeight: CGFloat = 25.0

    // MARK: - パラグラフキャッシュ
    // 各パラグラフの開始文字位置を保持する配列（インデックス0 = パラグラフ1の開始位置）
    // テキスト変更時にのみ再構築し、draw()時にはバイナリサーチで高速に番号を特定する
    private var paragraphStartLocations: [Int] = []
    private var paragraphCacheVersion: Int = 0
    private var lastKnownTextLength: Int = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        self.clipsToBounds = true
        self.currentWidth = minimumWidth
        self.currentHeight = minimumHeight
    }

    // 座標系を上から下に設定（NSTextViewと同じ）
    override var isFlipped: Bool {
        return true
    }

    /// Auto Layout が自然にガター幅 (横書き) ／ ガター高さ (縦書き) を
    /// 計算できるよう intrinsic size を公開する。比較パネルなど明示的な
    /// widthConstraint を使わずに widthAnchor.equalTo で両ガターを同期したい
    /// ケースで、autolayout solver が compression resistance を尊重して
    /// max(intrinsic) を選択できるようになる。エディタは引き続き明示的な
    /// widthConstraint (priority .required) で driven されるので影響なし。
    override var intrinsicContentSize: NSSize {
        if isVerticalLayout {
            return NSSize(width: NSView.noIntrinsicMetric, height: currentHeight)
        } else {
            return NSSize(width: currentWidth, height: NSView.noIntrinsicMetric)
        }
    }

    // MARK: - パラグラフキャッシュ管理

    /// パラグラフの開始位置キャッシュを再構築する
    /// テキスト変更時にのみ呼び出される（draw()からは呼ばない）
    private func rebuildParagraphCacheIfNeeded() {
        guard lineNumberMode != .none else { return }
        guard let textView = textView,
              let textStorage = textView.textStorage else { return }

        let currentLength = textStorage.length
        if currentLength == lastKnownTextLength { return }
        lastKnownTextLength = currentLength

        let textString = textStorage.string
        // バックグラウンドスレッドで構築（大きなファイル対応）
        let version = paragraphCacheVersion + 1
        paragraphCacheVersion = version

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var locations: [Int] = []
            textString.enumerateSubstrings(
                in: textString.startIndex..<textString.endIndex,
                options: .byParagraphs
            ) { _, substringRange, _, _ in
                let nsRange = NSRange(substringRange, in: textString)
                locations.append(nsRange.location)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // 古いバージョンの結果は捨てる
                if self.paragraphCacheVersion == version {
                    self.paragraphStartLocations = locations
                    self.needsDisplay = true
                }
            }
        }
    }

    /// キャッシュを無効化する
    private func invalidateParagraphCache() {
        lastKnownTextLength = -1
    }

    /// 指定した文字位置が属するパラグラフ番号を返す（1始まり）
    /// バイナリサーチでO(log n)
    private func paragraphNumber(forCharacterAt location: Int) -> Int {
        let locations = paragraphStartLocations
        if locations.isEmpty { return 1 }

        // upperBound: locationより大きい最初の要素のインデックスを探す
        var lo = 0
        var hi = locations.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if locations[mid] <= location {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo  // 1始まりのパラグラフ番号（loは「location以下の要素数」）
    }

    deinit {
        updateWorkItem?.cancel()
        // selector ベース observer は self が target なので一括除去で安全。
        NotificationCenter.default.removeObserver(self)
    }

    private func setupScrollObserver() {
        // 既存の observer を一括除去 (selector ベース、self が target)。
        NotificationCenter.default.removeObserver(
            self,
            name: ScalingScrollView.magnificationDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.removeObserver(
            self,
            name: NSView.boundsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.removeObserver(
            self,
            name: NSText.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.removeObserver(
            self,
            name: NSTextStorage.didProcessEditingNotification,
            object: nil
        )
        scrollObserver = nil
        textChangeObserver = nil
        textStorageObserver = nil
        magnificationObserver = nil

        guard let textView = textView,
              let scrollView = textView.enclosingScrollView else { return }

        self.scrollView = scrollView

        // 初期magnificationを取得
        if let scalingScrollView = scrollView as? ScalingScrollView {
            self.magnification = scalingScrollView.magnification
        }

        // 通知監視はすべて selector ベースで登録する。block + queue: .main の組合せ
        // を使うと、書類クローズ後にも main queue 上に block が残り、その release が
        // notification.object 経由で textView/scrollView/textStorage を保持し続ける。
        // 結果として遅延 dealloc の連鎖が発生し、NSTextView dealloc 内で
        // 解放済みオブジェクトに msgSend してクラッシュする。selector ベースなら
        // 通知発火時に同期的に呼ばれるだけで、queue 上に block が残らない。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMagnificationDidChange(_:)),
            name: ScalingScrollView.magnificationDidChangeNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleClipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTextViewDidChange(_:)),
            name: NSText.didChangeNotification,
            object: textView
        )
        if let textStorage = textView.textStorage {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleTextStorageDidProcessEditing(_:)),
                name: NSTextStorage.didProcessEditingNotification,
                object: textStorage
            )
        }
        // スクロールバーのスタイル変更 (システム設定 > 外観 > スクロールバーの表示、
        // またはマウスの着脱) はウィンドウ全体の再レイアウトを伴う。そのさなかに
        // draw が走ると textView.visibleRect が一時的に空になり、行番号が描かれない
        // まま画面に残る。この後スクロールするまで再描画のきっかけがないため、
        // ここで明示的に促す。
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePreferredScrollerStyleDidChange(_:)),
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )

        // 初期サイズを計算＋パラグラフキャッシュを構築
        DispatchQueue.main.async { [weak self] in
            self?.rebuildParagraphCacheIfNeeded()
            self?.updateSizeAsync()
        }
    }

    private func debounceUpdateSize() {
        updateWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            self?.updateSizeAsync()
        }
        updateWorkItem = workItem

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    // MARK: - Notification Handlers (selector-based)

    /// magnification (拡大率) 変更通知の handler
    @objc private func handleMagnificationDidChange(_ notification: Notification) {
        guard let mag = notification.userInfo?["magnification"] as? CGFloat else { return }
        magnification = mag
        // magnification 変更時にサイズを再計算
        updateSizeAsync()
        needsDisplay = true
    }

    /// ClipView の bounds 変更 (スクロール) 通知の handler
    @objc private func handleClipViewBoundsDidChange(_ notification: Notification) {
        needsDisplay = true
    }

    /// スクロールバーのスタイル変更 (NSScroller.preferredScrollerStyleDidChange) の handler
    /// 再レイアウトが落ち着いてから描き直す。
    @objc private func handlePreferredScrollerStyleDidChange(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.needsDisplay = true
        }
        // スクロールバーの付け外しで contentView の寸法が変わり、可視範囲が確定するのが
        // 遅れることがあるため、少し置いてもう一度描き直す（縦書き時と同じ手当て）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.needsDisplay = true
        }
    }

    /// テキスト変更 (NSText.didChangeNotification) の handler
    /// 幅再計算とパラグラフキャッシュ再構築を行う。
    @objc private func handleTextViewDidChange(_ notification: Notification) {
        invalidateParagraphCache()
        rebuildParagraphCacheIfNeeded()
        debounceUpdateSize()
    }

    /// textStorage 編集処理完了 (NSTextStorage.didProcessEditingNotification) の handler
    /// フォントサイズ変更などの属性変更でも幅 / 描画を更新する。
    @objc private func handleTextStorageDidProcessEditing(_ notification: Notification) {
        guard let ts = notification.object as? NSTextStorage else { return }
        let editedMask = ts.editedMask
        if editedMask.contains(.editedCharacters) {
            // テキスト変更時はパラグラフキャッシュを再構築し、ガター幅も再計算する。
            // NSText.didChangeNotification はユーザー編集時のみ発火するため、
            // setString / setAttributedString のような programmatic 変更でも幅が
            // 追従するよう、ここでも debounceUpdateSize を呼ぶ。
            invalidateParagraphCache()
            rebuildParagraphCacheIfNeeded()
            debounceUpdateSize()
        }
        // 属性変更 (フォントサイズ変更等) でも再描画は必要
        needsDisplay = true
        // レイアウトが確定するまで待ってから再描画。
        // この asyncAfter は self を [weak] でしか保持せず、textView/textStorage を
        // 強参照しないので遅延 dealloc 経路には絡まない。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.needsDisplay = true
        }
    }

    private func updateSizeAsync() {
        guard lineNumberMode != .none,
              let textView = textView,
              let layoutManager = textView.layoutManager,
              let textStorage = layoutManager.textStorage,
              textView.textContainer != nil else {
            return
        }
        let mode = lineNumberMode

        switch mode {
        case .none:
            break

        case .paragraph:
            // キャッシュがあればそこからパラグラフ数を取得（O(1)）
            if !paragraphStartLocations.isEmpty {
                let maxLineNumber = paragraphStartLocations.count
                applySize(for: maxLineNumber)
            } else {
                // キャッシュ未構築時はバックグラウンドでカウント
                let textString = textStorage.string
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let self = self else { return }

                    var maxLineNumber = 0
                    textString.enumerateSubstrings(in: textString.startIndex..<textString.endIndex, options: .byParagraphs) { _, _, _, _ in
                        maxLineNumber += 1
                    }

                    DispatchQueue.main.async { [weak self] in
                        self?.applySize(for: maxLineNumber)
                    }
                }
            }

        case .row:
            DispatchQueue.main.async { [weak self] in
                self?.updateSizeForRows()
            }
        }
    }

    /// 表示行の番号を出しているとき、行を数えてサイズを決める。全文を組む。
    func updateSizeForRows() {
        // 長い書類を少しずつ組んでいる間は数えられない。組み終わるときにもう一度呼ばれる
        guard lineNumberMode == .row,
              let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              (textContainer as? EditorTextContainer)?.pause == nil else {
            return
        }

        var maxLineNumber = 0
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        var tracker = VisualRowTracker()
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { rect, _, _, _, _ in
            if tracker.startsNewRow(rect) { maxLineNumber += 1 }
        }

        applySize(for: maxLineNumber)
    }

    private func applySize(for maxLineNumber: Int) {
        // magnificationを適用したフォントサイズでサイズを計算
        let scaledFontSize: CGFloat = 10 * magnification
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaledFontSize)
        ]
        // 幅は最大行番号そのものではなく、同じ桁数の最も幅の広い数字で測る。システムフォントの数字は
        // 字幅が一定でない ("1" が細い) ため、段落数が 472→468 と変わっただけでガター幅が
        // 変わってしまう。ガター幅が変わると本文の幅 → テキストコンテナの幅が変わり、全文の
        // レイアウトが捨てられて推定値の高さに戻り、入力中に画面が大きくスクロールしていた
        // (数行を選択して日本語で置き換えたときに再現)。桁が増減したときだけ幅を変える。
        let widestDigit = (0...9).map(String.init).max { a, b in
            (a as NSString).size(withAttributes: attributes).width
                < (b as NSString).size(withAttributes: attributes).width
        } ?? "8"
        let numberString = String(repeating: widestDigit, count: String(max(maxLineNumber, 1)).count)

        if isVerticalLayout {
            // 縦書き時は高さを計算（上に配置）
            // 90度回転するので、文字列の幅が高さになる
            let size = (numberString as NSString).size(withAttributes: attributes)
            let scaledTopMargin = self.topMargin * magnification
            let scaledBottomMargin = self.bottomMargin * magnification
            let requiredHeight = scaledTopMargin + size.width + scaledBottomMargin
            let scaledMinHeight = self.minimumHeight * magnification
            let newHeight = max(scaledMinHeight, requiredHeight)

            if abs(self.currentHeight - newHeight) > 1.0 {
                self.currentHeight = newHeight
                self.invalidateIntrinsicContentSize()
                NotificationCenter.default.post(name: LineNumberView.heightDidChangeNotification, object: self)
            }
        } else {
            // 横書き時は幅を計算（左に配置）
            let size = (numberString as NSString).size(withAttributes: attributes)
            let scaledLeftMargin = self.leftMargin * magnification
            let scaledRightMargin = self.rightMargin * magnification
            let requiredWidth = scaledLeftMargin + size.width + scaledRightMargin
            let scaledMinWidth = self.minimumWidth * magnification
            let newWidth = max(scaledMinWidth, requiredWidth)

            if abs(self.currentWidth - newWidth) > 1.0 {
                self.currentWidth = newWidth
                self.invalidateIntrinsicContentSize()
                NotificationCenter.default.post(name: LineNumberView.widthDidChangeNotification, object: self)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // 背景を描画
        lineNumberBackgroundColor.setFill()
        dirtyRect.fill()

        // 境界線を描画
        NSColor.separatorColor.setStroke()
        let borderPath = NSBezierPath()
        if isVerticalLayout {
            // 縦書き時は下端に境界線
            borderPath.move(to: NSPoint(x: bounds.minX, y: bounds.maxY - 0.5))
            borderPath.line(to: NSPoint(x: bounds.maxX, y: bounds.maxY - 0.5))
        } else {
            // 横書き時は右端に境界線
            borderPath.move(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.minY))
            borderPath.line(to: NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
        }
        borderPath.lineWidth = 1.0
        borderPath.stroke()

        guard lineNumberMode != .none,
              let textView = textView,
              let layoutManager = textView.layoutManager,
              let textStorage = layoutManager.textStorage,
              let textContainer = textView.textContainer,
              let scrollView = scrollView else {
            return
        }

        // magnificationを適用したフォントサイズ
        let scaledFontSize: CGFloat = 10 * magnification
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: scaledFontSize),
            .foregroundColor: lineNumberColor
        ]

        // スクロールオフセットを取得
        let contentBounds = scrollView.contentView.bounds

        // 可視範囲のglyphRangeを計算（横書き・縦書き共通）
        let textViewVisibleRect = textView.visibleRect
        let glyphRange = layoutManager.glyphRange(forBoundingRect: textViewVisibleRect, in: textContainer)

        if isVerticalLayout {
            // 縦書き時の描画
            drawVerticalLayoutLineNumbers(
                glyphRange: glyphRange,
                layoutManager: layoutManager,
                textContainer: textContainer,
                textStorage: textStorage,
                textView: textView,
                contentBounds: contentBounds,
                attributes: attributes
            )
        } else {
            // 横書き時の描画
            drawHorizontalLayoutLineNumbers(
                glyphRange: glyphRange,
                layoutManager: layoutManager,
                textContainer: textContainer,
                textStorage: textStorage,
                textView: textView,
                contentBounds: contentBounds,
                attributes: attributes,
                dirtyRect: dirtyRect
            )
        }
    }

    private func drawHorizontalLayoutLineNumbers(
        glyphRange: NSRange,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        textStorage: NSTextStorage,
        textView: NSTextView,
        contentBounds: CGRect,
        attributes: [NSAttributedString.Key: Any],
        dirtyRect: NSRect
    ) {
        switch lineNumberMode {
        case .none:
            break

        case .paragraph:
            // キャッシュが未構築の場合は構築を開始して次回描画を待つ
            if paragraphStartLocations.isEmpty {
                rebuildParagraphCacheIfNeeded()
                return
            }

            let mag = self.magnification
            // textContainerInsetはテキストコンテナ座標系の値
            let containerInsetY = textView.textContainerInset.height
            // contentBounds.origin.yはdocumentView座標系（magnification前）の値
            let scrollOffset = contentBounds.origin.y

            // 可視範囲のlineFragmentを列挙し、各行の先頭文字位置からパラグラフ番号を特定する
            var drawnParagraphs = Set<Int>()
            // 表の同じ行の 2 つ目からのセルには描かない (1 つ目のセルの番号と重なる)。
            var tracker = VisualRowTracker()

            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { (rectInContainer, usedRect, textContainerParam, glyphRangeInFrag, stop) in
                let isNewRow = tracker.startsNewRow(rectInContainer)
                // この行の先頭文字位置を取得
                let charIndex = layoutManager.characterIndexForGlyph(at: glyphRangeInFrag.location)

                // キャッシュからO(log n)でパラグラフ番号を特定
                let paraNum = self.paragraphNumber(forCharacterAt: charIndex)

                // 表の同じ行の 2 つ目からのセルの段落は描かず、描いたものとして扱う
                // (セルの中で折り返した下の行に、その段落の番号を描かないため)。
                guard isNewRow else {
                    drawnParagraphs.insert(paraNum)
                    return
                }

                // 同じパラグラフ番号は1回だけ描画（折り返し行では2行目以降をスキップ）
                guard !drawnParagraphs.contains(paraNum) else { return }
                drawnParagraphs.insert(paraNum)

                // テキストコンテナ座標をテキストビュー座標に変換
                let yInTextView = rectInContainer.minY + containerInsetY

                // テキストビュー座標からLineNumberView座標に変換
                let yInLineNumberView = (yInTextView - scrollOffset) * mag

                let scaledLineHeight = rectInContainer.height * mag

                if yInLineNumberView >= dirtyRect.minY - 20 * mag && yInLineNumberView <= dirtyRect.maxY + 20 * mag {
                    let numberString = "\(paraNum)" as NSString
                    let size = numberString.size(withAttributes: attributes)
                    let xPosition = self.numberXPosition(forNumberWidth: size.width, mag: mag)
                    // 行の中央に配置（スケーリングされた行の高さを使用）
                    let yCenter = yInLineNumberView + (scaledLineHeight - size.height) / 2
                    let drawPoint = NSPoint(x: xPosition, y: yCenter)
                    numberString.draw(at: drawPoint, withAttributes: attributes)
                }
            }

        case .row:
            var rowNumber = 0
            let mag = self.magnification
            // textContainerInsetはテキストコンテナ座標系の値
            let containerInsetY = textView.textContainerInset.height

            // contentBounds.origin.yはdocumentView座標系（magnification前）の値
            let scrollOffset = contentBounds.origin.y

            // 表のセルは同じ高さに並ぶので、見た目の行で数え、行の始まりにだけ描く。
            var tracker = VisualRowTracker()
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: glyphRange.location)) { rect, _, _, _, _ in
                if tracker.startsNewRow(rect) { rowNumber += 1 }
            }

            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { (rectInContainer, usedRect, textContainerParam, glyphRangeParam, stop) in
                guard tracker.startsNewRow(rectInContainer) else { return }
                rowNumber += 1

                // テキストコンテナ座標をテキストビュー座標に変換
                let yInTextView = rectInContainer.minY + containerInsetY

                // テキストビュー座標からLineNumberView座標に変換
                // scrollOffsetはdocumentView座標なのでそのまま引き、結果にmagnificationを適用
                let yInLineNumberView = (yInTextView - scrollOffset) * mag

                let scaledLineHeight = rectInContainer.height * mag

                let numberString = "\(rowNumber)" as NSString
                let size = numberString.size(withAttributes: attributes)
                let xPosition = self.numberXPosition(forNumberWidth: size.width, mag: mag)
                // 行の中央に配置（スケーリングされた行の高さを使用）
                let yCenter = yInLineNumberView + (scaledLineHeight - size.height) / 2
                let drawPoint = NSPoint(x: xPosition, y: yCenter)
                numberString.draw(at: drawPoint, withAttributes: attributes)
            }
        }
    }

    /// 横書きレイアウトでの行番号 x 位置を numberAlignment に従って計算する。
    /// 右寄せの基準は currentWidth ではなく `bounds.width` を使う。これにより、
    /// 外部から widthConstraint で frame 幅を変更されても、currentWidth の
    /// 更新タイミングに依存せず常に実フレーム内で正しい位置に描画される。
    private func numberXPosition(forNumberWidth numberWidth: CGFloat, mag: CGFloat) -> CGFloat {
        switch numberAlignment {
        case .left:
            return self.leftMargin * mag
        case .right, .center, .justified, .natural:
            // .center 等は実装簡略化のため右寄せ扱い (既定挙動)。
            return self.bounds.width - numberWidth - self.rightMargin * mag
        @unknown default:
            return self.bounds.width - numberWidth - self.rightMargin * mag
        }
    }

    private func drawVerticalLayoutLineNumbers(
        glyphRange: NSRange,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        textStorage: NSTextStorage,
        textView: NSTextView,
        contentBounds: CGRect,
        attributes: [NSAttributedString.Key: Any]
    ) {
        // 縦書きでは列（行）が右から左に並ぶ
        // lineRect.origin.y = 0 が最初の列（右端）

        let documentWidth = textView.frame.width
        let mag = self.magnification
        // contentBounds.origin.xはdocumentView座標系（magnification前）の値
        let scrollOffsetX = contentBounds.origin.x

        switch lineNumberMode {
        case .none:
            break

        case .paragraph:
            // キャッシュが未構築の場合は構築を開始して次回描画を待つ
            if paragraphStartLocations.isEmpty {
                rebuildParagraphCacheIfNeeded()
                return
            }

            // 可視範囲のlineFragmentのみ列挙し、キャッシュからパラグラフ番号を特定する
            var drawnParagraphs = Set<Int>()
            var tracker = VisualRowTracker()

            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { [self] (lineRect, usedRect, textContainerParam, glyphRangeInFrag, stop) in
                let isNewRow = tracker.startsNewRow(lineRect)
                let charIndex = layoutManager.characterIndexForGlyph(at: glyphRangeInFrag.location)
                let paraNum = self.paragraphNumber(forCharacterAt: charIndex)
                // 表の同じ行の 2 つ目からのセルの段落は描かず、描いたものとして扱う。
                guard isNewRow else {
                    drawnParagraphs.insert(paraNum)
                    return
                }

                guard !drawnParagraphs.contains(paraNum) else { return }
                drawnParagraphs.insert(paraNum)

                let scaledColumnWidth = lineRect.height * mag

                // 縦書き：documentWidth - origin.y - height でドキュメント内のX位置（列の左端）を計算
                // textView座標系でのX位置
                let xInTextView = documentWidth - lineRect.origin.y - lineRect.height
                // スクロールオフセットを引いてからmagnificationを適用
                let xInLineNumberView = (xInTextView - scrollOffsetX) * mag - scaledColumnWidth / 2

                self.drawVerticalNumber(paraNum, at: xInLineNumberView, columnWidth: scaledColumnWidth, attributes: attributes)
            }

        case .row:
            // 可視範囲「前」の行数をカウント（横書きと同じアプローチ）
            var rowNumber = 0
            var tracker = VisualRowTracker()
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: glyphRange.location)) { rect, _, _, _, _ in
                if tracker.startsNewRow(rect) { rowNumber += 1 }
            }

            // 可視範囲のlineFragmentのみ描画
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { [self] (lineRect, usedRect, textContainerParam, glyphRangeInFrag, stop) in
                guard tracker.startsNewRow(lineRect) else { return }
                rowNumber += 1

                let scaledColumnWidth = lineRect.height * mag

                // 縦書き：documentWidth - origin.y - height でドキュメント内のX位置（列の左端）を計算
                // textView座標系でのX位置
                let xInTextView = documentWidth - lineRect.origin.y - lineRect.height
                // スクロールオフセットを引いてからmagnificationを適用
                let xInLineNumberView = (xInTextView - scrollOffsetX) * mag - scaledColumnWidth / 2

                self.drawVerticalNumber(rowNumber, at: xInLineNumberView, columnWidth: scaledColumnWidth, attributes: attributes)
            }
        }
    }

    /// 縦書きの行番号を描画（横書き文字を90度回転、中央揃え）
    private func drawVerticalNumber(_ number: Int, at xPosition: CGFloat, columnWidth: CGFloat, attributes: [NSAttributedString.Key: Any]) {
        let numberString = "\(number)" as NSString
        let font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: 10)
        let charAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: attributes[.foregroundColor] ?? lineNumberColor
        ]

        // 文字列のサイズを計算
        let stringSize = numberString.size(withAttributes: charAttributes)

        // 回転後：幅と高さが入れ替わる
        let rotatedWidth = stringSize.height
        let rotatedHeight = stringSize.width

        // 中央揃え：ビューの中央に配置
        let yPosition = (self.bounds.height - rotatedHeight) / 2

        // 列の中央にX位置を配置
        let xCenter = xPosition + (columnWidth - rotatedWidth) / 2

        // グラフィックスコンテキストを保存
        NSGraphicsContext.current?.saveGraphicsState()

        // 回転の中心点に移動して90度回転（反時計回り）
        let transform = NSAffineTransform()
        transform.translateX(by: xCenter + rotatedWidth / 2, yBy: yPosition + rotatedHeight / 2)
        transform.rotate(byDegrees: 90)
        transform.translateX(by: -stringSize.width / 2, yBy: -stringSize.height / 2)
        transform.concat()

        // 文字列を描画（原点に）
        numberString.draw(at: NSPoint.zero, withAttributes: charAttributes)

        // グラフィックスコンテキストを復元
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    // MARK: - Context Menu

    override func mouseDown(with event: NSEvent) {
        // クリック位置を取得
        let location = convert(event.locationInWindow, from: nil)

        // ビュー内であればメニューを表示
        if bounds.contains(location) {
            showLineNumberMenu(at: location, with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    /// 行番号表示モードを選択するメニューを表示
    private func showLineNumberMenu(at location: NSPoint, with event: NSEvent) {
        let menu = NSMenu(title: "Line Number")

        // None
        let noneItem = NSMenuItem(
            title: "None".localized,
            action: #selector(setLineNumberModeNone(_:)),
            keyEquivalent: ""
        )
        noneItem.target = self
        noneItem.state = (lineNumberMode == .none) ? .on : .off
        menu.addItem(noneItem)

        // Paragraph Number
        let paragraphItem = NSMenuItem(
            title: "Paragraph Number".localized,
            action: #selector(setLineNumberModeParagraph(_:)),
            keyEquivalent: ""
        )
        paragraphItem.target = self
        paragraphItem.state = (lineNumberMode == .paragraph) ? .on : .off
        menu.addItem(paragraphItem)

        // Row Number
        let rowItem = NSMenuItem(
            title: "Row Number".localized,
            action: #selector(setLineNumberModeRow(_:)),
            keyEquivalent: ""
        )
        rowItem.target = self
        rowItem.state = (lineNumberMode == .row) ? .on : .off
        menu.addItem(rowItem)

        // メニューを表示
        menu.popUp(positioning: nil, at: location, in: self)
    }

    @objc private func setLineNumberModeNone(_ sender: Any?) {
        setLineNumberModeAndNotify(.none)
    }

    @objc private func setLineNumberModeParagraph(_ sender: Any?) {
        setLineNumberModeAndNotify(.paragraph)
    }

    @objc private func setLineNumberModeRow(_ sender: Any?) {
        setLineNumberModeAndNotify(.row)
    }

    /// 行番号モードを設定し、変更を通知
    private func setLineNumberModeAndNotify(_ mode: LineNumberMode) {
        lineNumberMode = mode

        // EditorWindowControllerに変更を通知してpresetDataに保存
        NotificationCenter.default.post(
            name: LineNumberView.lineNumberModeDidChangeNotification,
            object: self,
            userInfo: ["mode": mode]
        )
    }

    // 行番号モード変更通知
    static let lineNumberModeDidChangeNotification = Notification.Name("LineNumberViewLineNumberModeDidChange")
}
