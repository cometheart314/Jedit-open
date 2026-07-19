//
//  FindHighlightManager.swift
//  Jedit-open
//
//  検索マッチのハイライト管理。NSLayoutManager の temporary attributes を使用し、
//  テキストストレージや Undo に影響を与えない。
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

class FindHighlightManager {

    // MARK: - Colors

    static let matchHighlightColor = NSColor.systemYellow.withAlphaComponent(0.4)
    static let currentMatchHighlightColor = NSColor.systemOrange.withAlphaComponent(0.6)

    // MARK: - Tuning

    /// マッチ数がこれを超えたら、可視範囲付近だけをハイライトする方式に切り替える。
    /// temporary attribute の付与は 1 件ごとに表示無効化を伴うため、コストはマッチ数に
    /// 比例する。大きな書類で 1 文字だけ検索するとマッチが数万件になり、全件へ付与すると
    /// メインスレッドが数秒張り付く。これ以下の件数では従来どおり全件へ付与し、
    /// スクロール監視も行わない。
    private static let windowedHighlightThreshold = 2_000

    /// 可視範囲の前後にこの文字数だけ余裕を持たせて適用する。
    /// スクロール中の再適用が追いつくまでの見た目の欠けを減らすための余白。
    private static let highlightWindowMargin = 2_000

    // MARK: - State

    private weak var textStorage: NSTextStorage?

    /// 全マッチ (位置の昇順)。ハイライト適用の有無に関わらず保持する。
    private var allRanges: [NSRange] = []
    private var currentMatchIndex: Int = -1

    /// 実際に temporary attribute を付与した範囲。クリア時はこれだけを除去する。
    private var appliedRanges: [NSRange] = []

    /// 可視範囲限定モードかどうか。
    private var isWindowed = false
    /// 直近に適用した文字範囲ウィンドウ (layoutManager ごとの和集合)。
    private var appliedWindows: [NSRange] = []

    private var scrollObservers: [NSObjectProtocol] = []
    /// 属性付与に伴う再描画がスクロール通知を誘発した際の再入を防ぐ。
    private var isApplying = false

    deinit {
        removeScrollObservers()
    }

    // MARK: - Setup

    func setTextStorage(_ textStorage: NSTextStorage?) {
        if self.textStorage !== textStorage {
            clearAllHighlights()
        }
        self.textStorage = textStorage
    }

    // MARK: - Highlight

    /// 全マッチをハイライトし、currentIndex のマッチを現在のマッチとして強調する。
    /// マッチ数が閾値を超える場合は可視範囲付近だけに適用し、スクロールに追随させる。
    func highlightMatches(_ ranges: [NSRange], currentIndex: Int) {
        clearAllHighlights()

        guard textStorage != nil else { return }

        allRanges = ranges
        currentMatchIndex = currentIndex
        isWindowed = ranges.count > Self.windowedHighlightThreshold

        if isWindowed {
            installScrollObservers()
        }
        applyHighlights()
    }

    /// 現在のマッチインデックスだけ更新（全体のハイライトは維持）
    func updateCurrentMatch(index: Int) {
        guard textStorage != nil else { return }
        guard !allRanges.isEmpty else { return }

        let oldIndex = currentMatchIndex
        currentMatchIndex = index

        if isWindowed {
            // 移動先が現在のウィンドウ外なら再計算が必要。ウィンドウ内でも
            // 旧マッチを黄色へ戻す必要があるため、まとめて再適用する。
            applyHighlights()
            return
        }

        guard let textStorage = textStorage else { return }
        for layoutManager in textStorage.layoutManagers {
            // 旧マッチを通常ハイライトに戻す
            if oldIndex >= 0, oldIndex < allRanges.count {
                let oldRange = allRanges[oldIndex]
                if oldRange.location + oldRange.length <= textStorage.length {
                    layoutManager.addTemporaryAttribute(
                        .backgroundColor,
                        value: Self.matchHighlightColor,
                        forCharacterRange: oldRange
                    )
                }
            }

            // 新マッチを現在のマッチハイライトに変更
            if index >= 0, index < allRanges.count {
                let newRange = allRanges[index]
                if newRange.location + newRange.length <= textStorage.length {
                    layoutManager.addTemporaryAttribute(
                        .backgroundColor,
                        value: Self.currentMatchHighlightColor,
                        forCharacterRange: newRange
                    )
                }
            }
        }
    }

    /// 全ハイライトをクリア
    func clearAllHighlights() {
        removeScrollObservers()
        removeAppliedHighlights()

        allRanges = []
        appliedWindows = []
        currentMatchIndex = -1
        isWindowed = false
    }

    // MARK: - Private: Apply

    /// 適用済みの範囲だけを除去する。
    /// （全範囲一括だと layoutManager の glyph 同期前にクラッシュする場合がある）
    private func removeAppliedHighlights() {
        guard let textStorage = textStorage else {
            appliedRanges = []
            return
        }
        let length = textStorage.length
        guard length > 0 else {
            appliedRanges = []
            return
        }

        if !appliedRanges.isEmpty {
            for layoutManager in textStorage.layoutManagers {
                for range in appliedRanges where range.location < length {
                    let safeRange = NSRange(location: range.location,
                                            length: min(range.length, length - range.location))
                    layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: safeRange)
                }
            }
        } else {
            // 適用記録が空でも、取りこぼしがないよう全範囲をクリアする
            // (呼び出しは layoutManager ごとに 1 回なのでコストはマッチ数に依存しない)
            let safeRange = NSRange(location: 0, length: length)
            for layoutManager in textStorage.layoutManagers {
                layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: safeRange)
            }
        }
        appliedRanges = []
    }

    private func applyHighlights() {
        guard !isApplying else { return }
        guard let textStorage = textStorage else { return }

        isApplying = true
        defer { isApplying = false }

        removeAppliedHighlights()

        let length = textStorage.length
        var applied: [NSRange] = []
        var windows: [NSRange] = []

        for layoutManager in textStorage.layoutManagers {
            let targets: [NSRange]
            if isWindowed {
                guard let window = visibleCharacterRange(for: layoutManager, textLength: length) else { continue }
                windows.append(window)
                targets = ranges(in: window)
            } else {
                targets = allRanges
            }

            for range in targets {
                guard range.location + range.length <= length else { continue }
                layoutManager.addTemporaryAttribute(
                    .backgroundColor,
                    value: Self.matchHighlightColor,
                    forCharacterRange: range
                )
            }
            applied.append(contentsOf: targets)

            // 現在のマッチはウィンドウ外でも常に強調する
            // (Find Next 直後など、スクロールが未反映のタイミングがあるため)
            if currentMatchIndex >= 0, currentMatchIndex < allRanges.count {
                let currentRange = allRanges[currentMatchIndex]
                if currentRange.location + currentRange.length <= length {
                    layoutManager.addTemporaryAttribute(
                        .backgroundColor,
                        value: Self.currentMatchHighlightColor,
                        forCharacterRange: currentRange
                    )
                    applied.append(currentRange)
                }
            }
        }

        appliedRanges = applied
        appliedWindows = windows
    }

    /// layoutManager の可視文字範囲に余白を加えた範囲を返す。
    private func visibleCharacterRange(for layoutManager: NSLayoutManager, textLength: Int) -> NSRange? {
        guard let textView = layoutManager.firstTextView,
              let container = textView.textContainer else { return nil }

        let visibleRect = textView.visibleRect
        guard !visibleRect.isEmpty else { return nil }

        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let start = max(0, charRange.location - Self.highlightWindowMargin)
        let end = min(textLength, charRange.location + charRange.length + Self.highlightWindowMargin)
        guard end > start else { return nil }
        return NSRange(location: start, length: end - start)
    }

    /// 昇順に並んだ allRanges から、window に交差するものを二分探索で切り出す。
    private func ranges(in window: NSRange) -> [NSRange] {
        guard !allRanges.isEmpty else { return [] }

        let windowEnd = window.location + window.length

        // window の開始位置以降に終端を持つ最初のマッチを探す
        var low = 0
        var high = allRanges.count
        while low < high {
            let mid = (low + high) / 2
            if allRanges[mid].location + allRanges[mid].length <= window.location {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var result: [NSRange] = []
        var i = low
        while i < allRanges.count, allRanges[i].location < windowEnd {
            result.append(allRanges[i])
            i += 1
        }
        return result
    }

    // MARK: - Private: Scroll Tracking

    private func installScrollObservers() {
        removeScrollObservers()
        guard let textStorage = textStorage else { return }

        for layoutManager in textStorage.layoutManagers {
            guard let textView = layoutManager.firstTextView,
                  let clipView = textView.enclosingScrollView?.contentView else { continue }
            clipView.postsBoundsChangedNotifications = true
            let observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                self?.handleVisibleRangeChanged()
            }
            scrollObservers.append(observer)
        }
    }

    private func removeScrollObservers() {
        for observer in scrollObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        scrollObservers = []
    }

    private func handleVisibleRangeChanged() {
        guard isWindowed, !isApplying else { return }
        guard let textStorage = textStorage else { return }

        // 可視範囲が適用済みウィンドウに収まったままなら再適用しない。
        // スクロールのたびに数千件の属性を付け直すのを避ける。
        let length = textStorage.length
        var needsUpdate = false
        var index = 0
        for layoutManager in textStorage.layoutManagers {
            guard let visible = visibleCharacterRange(for: layoutManager, textLength: length) else { continue }
            // 余白を除いた実可視部分が、適用済みウィンドウに収まっているか
            let core = NSRange(location: visible.location + Self.highlightWindowMargin,
                               length: max(0, visible.length - Self.highlightWindowMargin * 2))
            if index >= appliedWindows.count {
                needsUpdate = true
                break
            }
            let applied = appliedWindows[index]
            if core.location < applied.location ||
                core.location + core.length > applied.location + applied.length {
                needsUpdate = true
                break
            }
            index += 1
        }

        if needsUpdate {
            applyHighlights()
        }
    }
}
