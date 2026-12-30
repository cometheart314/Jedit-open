//
//  JeditTextView+LineCursor.swift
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

// MARK: - Line Cursor (現在行ハイライト)

extension Notification.Name {
    /// 一般設定 > 詳細 のラインカーソル設定 (オン/オフ・色) が変わったときに送信される。
    static let lineCursorPreferenceDidChange = Notification.Name("lineCursorPreferenceDidChange")
}

// MARK: - ハイライト色

/// ラインカーソルのハイライト色。rawValue は設定ポップアップの tag と
/// UserDefaults に保存される値を兼ねる。既存ユーザの見た目を変えないため
/// gray = 0 (= 従来どおり挿入ポイント色の薄塗り) をデフォルトにしている。
enum LineCursorColor: Int, CaseIterable {
    case gray = 0
    case yellow = 1
    case blue = 2
    case pink = 3
    case green = 4
    case purple = 5
    case orange = 6

    /// UserDefaults から現在の設定を読む。未知の値はデフォルトに落とす。
    static var current: LineCursorColor {
        let raw = UserDefaults.standard.integer(forKey: UserDefaults.Keys.lineCursorColor)
        return LineCursorColor(rawValue: raw) ?? .gray
    }

    /// 色の元になる RGB。gray だけは「挿入ポイント色」を使うため nil を返す。
    /// ライト/ダークどちらの背景でも成立するよう、彩度は控えめにしてある。
    fileprivate var tintColor: NSColor? {
        switch self {
        case .gray:   return nil
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.87, blue: 0.20, alpha: 1.0)
        case .blue:   return NSColor(srgbRed: 0.24, green: 0.55, blue: 1.00, alpha: 1.0)
        case .pink:   return NSColor(srgbRed: 1.00, green: 0.36, blue: 0.62, alpha: 1.0)
        case .green:  return NSColor(srgbRed: 0.24, green: 0.78, blue: 0.36, alpha: 1.0)
        case .purple: return NSColor(srgbRed: 0.63, green: 0.42, blue: 1.00, alpha: 1.0)
        case .orange: return NSColor(srgbRed: 1.00, green: 0.58, blue: 0.15, alpha: 1.0)
        }
    }

    /// 設定ポップアップの色見本用。gray は不透明なグレーで代表させる。
    var swatchBaseColor: NSColor {
        return tintColor ?? NSColor(srgbRed: 0.62, green: 0.62, blue: 0.62, alpha: 1.0)
    }
}

extension JeditTextView {

    /// UserDefaults でラインカーソルが有効か。
    private var isLineCursorEnabled: Bool {
        return UserDefaults.standard.bool(forKey: UserDefaults.Keys.lineCursorEnabled)
    }

    /// 実際に塗る色。
    ///
    /// gray (デフォルト) は従来どおり挿入ポイント色を alpha 0.10 で敷く。
    /// 有彩色は同じ 0.10 だと白背景でほとんど見えないため濃いめのアルファを使い、
    /// 逆にダーク背景では浮きすぎるので少し落とす。文字が読めなくなることを
    /// 避けるのが最優先なので、いずれも「薄い帯」の範囲に収めている。
    private func lineCursorFillColor() -> NSColor {
        let selected = LineCursorColor.current
        guard let tint = selected.tintColor else {
            let baseColor = self.insertionPointColor ?? NSColor.textColor
            return baseColor.withAlphaComponent(0.10)
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return tint.withAlphaComponent(isDark ? 0.18 : 0.26)
    }

    /// 「現在アクティブなカーソル位置」を返す。ページ表示モードでは複数の JeditTextView が
    /// 同じ layoutManager を共有しつつ独立した selectedRanges を持つため、自分の selectedRanges
    /// は古いままで「実際の挿入位置」とは異なることがある。そこでウィンドウの first responder
    /// になっている JeditTextView (= ユーザが見ているカーソル) の selectedRanges を一次ソースに使う。
    private func activeCursorRange() -> NSRange? {
        // ページ表示時の真ソース: ウィンドウの first responder textView
        if let activeTV = window?.firstResponder as? JeditTextView,
           activeTV.layoutManager === self.layoutManager {
            let ranges = activeTV.selectedRanges
            if ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0 {
                return r
            }
            return nil
        }
        // フォールバック: 連続モードや first responder が JeditTextView でないとき
        let ranges = selectedRanges
        guard ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0 else {
            return nil
        }
        return r
    }

    /// 現在の挿入ポイントが属する行フラグメントの矩形 (テキストビュー座標)。
    /// 自分の textContainer 上にカーソルがあるときだけ矩形を返し、それ以外 (他ページ等) は nil。
    private func currentLineFragmentRectInView() -> NSRect? {
        guard let range = activeCursorRange() else {
            return nil
        }
        guard let layoutManager = self.layoutManager,
              let textContainer = self.textContainer else {
            return nil
        }

        let originX = textContainerOrigin.x
        let originY = textContainerOrigin.y
        let charLen = textStorage?.length ?? 0

        // 文末 / 空ドキュメント。優先順位:
        //   1. extraLineFragmentRect (書類が改行で終わるとき) → そのコンテナの末尾余白行
        //   2. 空ドキュメント → ダミー矩形
        //   3. 改行で終わらない書類で挿入点が末尾 (=charLen) → 最後のグリフの行を採用
        if range.location >= charLen {
            let extra = layoutManager.extraLineFragmentRect
            if !extra.isEmpty,
               let extraContainer = layoutManager.extraLineFragmentTextContainer,
               extraContainer === textContainer {
                return extra.offsetBy(dx: originX, dy: originY)
            }
            if charLen == 0 {
                // 空ドキュメント: 1 行ぶんのダミー矩形。
                let fontHeight = (typingAttributes[.font] as? NSFont)?.boundingRectForFont.height
                    ?? (font?.boundingRectForFont.height ?? 16)
                return NSRect(x: originX, y: originY, width: textContainer.size.width, height: fontHeight)
            }
            // 改行で終わらない書類: 挿入点 (charLen) は最終文字と同じ行にある。
            // 最後の文字 (charLen - 1) の行フラグメントを採用する。
            let lastGlyph = layoutManager.glyphIndexForCharacter(at: charLen - 1)
            let lastGlyphContainer = layoutManager.textContainer(forGlyphAt: lastGlyph, effectiveRange: nil)
            guard lastGlyphContainer === textContainer else { return nil }
            let lastFragRect = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil)
            guard !lastFragRect.isEmpty else { return nil }
            return lastFragRect.offsetBy(dx: originX, dy: originY)
        }

        // 挿入点に対応するグリフを取得する。レイアウトは必要に応じて誘発されるが、
        // 通常は setSelectedRanges 直後に NSTextView 自身が caret 配置のために
        // 当該位置のレイアウトを完了させているため再 layout はほぼ走らない。
        // ページ表示モードでの addPage 配列同期の問題は addPage 側で解決済み。
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: range.location)

        // 自分の container 上のグリフでなければ描画対象外 (ページ表示時の他ページ)。
        let glyphContainer = layoutManager.textContainer(forGlyphAt: glyphIndex, effectiveRange: nil)
        guard glyphContainer === textContainer else { return nil }

        let fragRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        guard !fragRect.isEmpty else { return nil }
        return fragRect.offsetBy(dx: originX, dy: originY)
    }

    /// 描画用に「ビュー全幅に伸ばしたライン矩形」を返す。
    private func fullWidthLineCursorRect() -> NSRect? {
        guard isLineCursorEnabled, let line = currentLineFragmentRectInView() else {
            return nil
        }
        return NSRect(x: bounds.minX, y: line.minY, width: bounds.width, height: line.height)
    }

    /// drawBackground(in:) からフックされる現在行ハイライト描画。
    /// JeditTextView.draw(_:) からも呼べるよう internal にしておく。
    @objc internal func drawLineCursorHighlight(in dirtyRect: NSRect) {
        guard let lineRect = fullWidthLineCursorRect() else {
            // 描画対象なし。dirtyRect が旧 highlight を完全に覆っていれば
            // super.drawBackground が既にビットマップを消去済みなので追跡をクリア。
            if let old = lineCursorLastDrawnRect, dirtyRect.contains(old) {
                lineCursorLastDrawnRect = nil
            }
            return
        }
        let drawRect = lineRect.intersection(dirtyRect)
        guard !drawRect.isEmpty else { return }

        lineCursorFillColor().setFill()
        drawRect.fill()

        // lineRect 全体が dirtyRect でカバーされた場合は「実際にビットマップに
        // 描かれている矩形」が確定するので追跡を更新する。スクロール等で
        // 部分描画になった場合は、cursor 位置が変わっていない限り
        // lineCursorLastDrawnRect は既に同じ値のはずなので、上書きしない。
        if dirtyRect.contains(lineRect) {
            lineCursorLastDrawnRect = lineRect
        }
    }

    /// 選択変更や設定変更で「直前のハイライト矩形」と「新しいハイライト矩形」の
    /// 和集合に対して再描画を予約する。
    ///
    /// 旧実装は最後に `lineCursorLastDrawnRect = newRect` で無条件に更新していたが、
    /// トラックパッドのタップ等で setSelectedRanges が一瞬 length>0 の中間状態を
    /// 経由するケースで newRect が nil になり、ビットマップ上に残っている旧
    /// highlight 矩形の追跡が失われていた。結果として後続 invalidate で旧位置の
    /// クリア命令が出ず、画面に残像が累積する。
    /// 現在は draw 側で「実際に描いた矩形」を追跡し、ここでは
    /// `setNeedsDisplay` だけ行う。
    @objc internal func invalidateLineCursorRegion() {
        let newRect = fullWidthLineCursorRect()

        var dirty = NSRect.zero
        if let old = lineCursorLastDrawnRect {
            dirty = old
        }
        if let n = newRect {
            dirty = dirty.isEmpty ? n : dirty.union(n)
        }
        if !dirty.isEmpty {
            setNeedsDisplay(dirty)
        }
    }

    /// 現在行のあるテキストコンテナ。空の書類や、本文にフォーカスがないときなど、1 つに決まらないときは nil。
    private func lineCursorContainer() -> NSTextContainer? {
        guard let layoutManager, (window?.firstResponder as? JeditTextView)?.layoutManager === layoutManager,
              let length = textStorage?.length, length > 0, let range = activeCursorRange() else { return nil }
        if range.location >= length, !layoutManager.extraLineFragmentRect.isEmpty { return layoutManager.extraLineFragmentTextContainer }
        return layoutManager.textContainer(forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(range.location, length - 1)),
                                           effectiveRange: nil)
    }

    /// `textViews` (同じ書類の同じペインのもの) の現在行を描き直させる。
    /// ページごとに行を調べると、何百ページもある書類では入力やカーソルの移動のたびに時間がかかるので、
    /// ページ表示では、カーソルのあるページと、前に描いたページだけにする。
    static func invalidateLineCursors(of textViews: [JeditTextView]) {
        guard textViews.count > 1, let first = textViews.first, let container = first.lineCursorContainer() else {
            textViews.forEach { $0.invalidateLineCursorRegion() }
            return
        }
        for textView in textViews where textView.lineCursorLastDrawnRect != nil || textView.textContainer === container {
            textView.invalidateLineCursorRegion()
        }
    }

    /// 同ウィンドウのすべての JeditTextView で invalidateLineCursorRegion を呼ぶ。
    /// ページ表示モードで複数 textView がカーソル位置を共有するため、選択変更/responder 変化の
    /// たびにブロードキャストすることで、旧 textView のハイライトクリアと新 textView の描画を
    /// 同時に成立させる。
    @objc internal func invalidateLineCursorAcrossWindow() {
        if let wc = window?.windowController as? EditorWindowController {
            wc.invalidateAllLineCursors()
        } else {
            invalidateLineCursorRegion()
        }
    }

    // 通知購読は EditorWindowController に集約 (各 textView ごとに observer を持つと
    // init/deinit override が必要になり、そこで NSTextView 内部の初期化フローと
    // 競合するリスクがある。ページ表示モードでの printInfo 取扱とぶつかった経緯がある)。
}

// 注: 直前のライン矩形 (lineCursorLastDrawnRect) は NSRect が ObjC ブリッジ非対応
// な値型のため Associated Object に格納すると `as? NSRect` キャストが失敗する。
// JeditTextView 本体クラスの stored property として保持する。
