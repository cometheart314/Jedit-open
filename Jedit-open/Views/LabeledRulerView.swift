//
//  LabeledRulerView.swift
//  Jedit-open
//
//  Created by Claude on 2026/01/22.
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

/// ルーラーの右端にタイプラベルを表示するカスタムNSRulerView
class LabeledRulerView: NSRulerView {

    /// タブストップの種類
    enum TabStopType: Int {
        case left = 0
        case center = 1
        case right = 2
        case decimal = 3

        var alignment: NSTextAlignment {
            switch self {
            case .left: return .left
            case .center: return .center
            case .right: return .right
            case .decimal: return .right
            }
        }
    }

    /// 選択されているタブストップの種類（全ルーラーで共有）
    static var selectedTabStopType: TabStopType = .left

    /// ルーラータイプのラベルテキスト
    var typeLabel: String = "" {
        didSet {
            needsDisplay = true
        }
    }

    /// キャレット（挿入点）のルーラー上の位置（ドキュメント座標系）
    /// 横ルーラーの場合はX座標、縦ルーラーの場合はY座標
    var caretPosition: CGFloat? {
        didSet {
            needsDisplay = true
        }
    }

    /// キャレットスリットの色
    var caretSlitColor: NSColor = NSColor.systemRed.withAlphaComponent(0.8)

    /// アクセサリビュー (段落スタイルの操作 UI) を受け付けないか。プレーンテキストで true。
    ///
    /// NSTextView の updateRuler は打鍵のたびにアクセサリビューを取り付け、その厚み
    /// (実測 29→59pt) を確保する。以前は直後に JeditTextView.updateRuler で外していたが、
    /// 付け外しのたびにスクロールビューが tile し直し、クリップビューの幅が一時的に
    /// 揺れる (実測 754↔756)。幅が変わるとテキストコンテナの幅が設定し直され、全文の
    /// レイアウトが捨てられて推定値の高さに戻り、入力位置を見失うほどスクロールしていた。
    /// 取り付けそのものをここで断ち、厚みを動かさないようにする。
    var suppressesAccessoryView = false {
        didSet {
            guard suppressesAccessoryView, !oldValue else { return }
            if super.accessoryView != nil { super.accessoryView = nil }
            if super.reservedThicknessForAccessoryView != 0 { super.reservedThicknessForAccessoryView = 0 }
        }
    }

    override var accessoryView: NSView? {
        get { super.accessoryView }
        set {
            if suppressesAccessoryView {
                if super.accessoryView != nil { super.accessoryView = nil }
                return
            }
            super.accessoryView = newValue
        }
    }

    override var reservedThicknessForAccessoryView: CGFloat {
        get { super.reservedThicknessForAccessoryView }
        set {
            let value = suppressesAccessoryView ? 0 : newValue
            guard value != super.reservedThicknessForAccessoryView else { return }
            super.reservedThicknessForAccessoryView = value
        }
    }

    override var isFlipped: Bool {
        return true  // 上から下への座標系を使用
    }

    // MARK: - Context Menu (Tab Stop Type Selection)

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()

        let items: [(String, TabStopType)] = [
            ("Left Tab".localized, .left),
            ("Center Tab".localized, .center),
            ("Right Tab".localized, .right),
            ("Decimal Tab".localized, .decimal),
        ]

        for (title, type) in items {
            let item = NSMenuItem(title: title, action: #selector(selectTabStopType(_:)), keyEquivalent: "")
            item.tag = type.rawValue
            item.state = Self.selectedTabStopType == type ? .on : .off
            item.target = self
            item.image = Self.tabStopImage(for: type)
            menu.addItem(item)
        }

        return menu
    }

    @objc private func selectTabStopType(_ sender: NSMenuItem) {
        if let type = TabStopType(rawValue: sender.tag) {
            Self.selectedTabStopType = type
        }
    }

    /// タブストップ種類のアイコン画像を生成
    private static func tabStopImage(for type: TabStopType) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            NSColor.labelColor.setStroke()

            switch type {
            case .left:
                // 右向き三角形（左寄せタブ）
                let path = NSBezierPath()
                path.move(to: NSPoint(x: 3, y: 2))
                path.line(to: NSPoint(x: 10, y: 6))
                path.line(to: NSPoint(x: 3, y: 10))
                path.close()
                path.fill()
            case .center:
                // ダイヤモンド（中央揃えタブ）
                let path = NSBezierPath()
                path.move(to: NSPoint(x: 6, y: 1))
                path.line(to: NSPoint(x: 11, y: 6))
                path.line(to: NSPoint(x: 6, y: 11))
                path.line(to: NSPoint(x: 1, y: 6))
                path.close()
                path.fill()
            case .right:
                // 左向き三角形（右寄せタブ）
                let path = NSBezierPath()
                path.move(to: NSPoint(x: 9, y: 2))
                path.line(to: NSPoint(x: 2, y: 6))
                path.line(to: NSPoint(x: 9, y: 10))
                path.close()
                path.fill()
            case .decimal:
                // 円（位置揃えタブ）
                let path = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 8, height: 8))
                path.lineWidth = 1.5
                path.stroke()
            }

            return true
        }
        image.isTemplate = true
        return image
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        // リサイズ終了時に全体を再描画してラベルが正しい位置に表示されるようにする
        needsDisplay = true
    }

    /// スクロール監視中の clip view（重複登録・解除のため弱参照で保持）
    private weak var observedClipView: NSClipView?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setupScrollObservation()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// 所属スクロールビューの contentView の bounds 変化（＝スクロール）を監視する
    private func setupScrollObservation() {
        guard let clipView = scrollView?.contentView else { return }
        if observedClipView === clipView { return }
        if let old = observedClipView {
            NotificationCenter.default.removeObserver(
                self, name: NSView.boundsDidChangeNotification, object: old)
        }
        clipView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollContentBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: clipView)
        observedClipView = clipView
    }

    @objc private func scrollContentBoundsDidChange(_ notification: Notification) {
        // 可視領域の端に追従するタイプラベル／キャレットスリットは、NSRulerView の
        // コピーオンスクロール最適化により前フレームの描画が残り二重表示になることがある。
        // オーバーレイがある場合に限りルーラー全体を再描画してゴーストを消す。
        guard !typeLabel.isEmpty || caretPosition != nil else { return }
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // フレームサイズが変わったら再描画
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        // 先にラベルを描画（目盛りの下に表示）
        if orientation == .horizontalRuler {
            drawTypeLabel()
        } else if orientation == .verticalRuler {
            drawVerticalRulerLabel()
        }

        // 目盛りとラベルを描画（ラベルの上に表示）
        super.drawHashMarksAndLabels(in: rect)

        // キャレット位置のスリットを描画（目盛りの上に表示）
        drawCaretSlit()
    }

    /// キャレット位置を示すスリット（細線）を描画
    private func drawCaretSlit() {
        guard let position = caretPosition else { return }
        guard let scrollView = self.scrollView else { return }

        // ルーラーのオリジン（baselineLocation）を考慮
        let baseline = baselineLocation

        // ズーム倍率を取得
        let magnification = scrollView.magnification

        if orientation == .horizontalRuler {
            // 横ルーラー：キャレットのX位置に縦線を描画
            // caretPositionはテキストコンテナ座標系の値
            // ズーム倍率を適用し、スクロール位置とoriginOffset（ズーム適用済み）を考慮
            let clipView = scrollView.contentView
            let scrollOffsetX = clipView.bounds.origin.x
            // originOffsetもズーム倍率の影響を受ける（ページモードでのマージン）
            let scaledOriginOffset = originOffset * magnification
            let xInRuler = position * magnification - scrollOffsetX + scaledOriginOffset

            // スリットの描画
            let slitRect = NSRect(
                x: xInRuler - 0.5,
                y: baseline,
                width: 1.0,
                height: bounds.height - baseline
            )

            // 可視範囲内かチェック
            if slitRect.minX >= visibleRect.minX && slitRect.maxX <= visibleRect.maxX {
                caretSlitColor.setFill()
                slitRect.fill()

                // 小さな三角形のインジケータを上部に描画
                let trianglePath = NSBezierPath()
                let triangleSize: CGFloat = 4.0
                let centerX = xInRuler
                let topY = baseline

                trianglePath.move(to: NSPoint(x: centerX, y: topY + triangleSize))
                trianglePath.line(to: NSPoint(x: centerX - triangleSize, y: topY))
                trianglePath.line(to: NSPoint(x: centerX + triangleSize, y: topY))
                trianglePath.close()
                trianglePath.fill()
            }
        } else if orientation == .verticalRuler {
            // 縦ルーラー：キャレットのY位置に横線を描画
            // caretPositionはテキストコンテナ座標系の値
            // ズーム倍率を適用し、スクロール位置とoriginOffset（ズーム適用済み）を考慮
            let clipView = scrollView.contentView
            let scrollOffsetY = clipView.bounds.origin.y
            // originOffsetもズーム倍率の影響を受ける（ページモードでのマージン）
            let scaledOriginOffset = originOffset * magnification
            let yInRuler = position * magnification - scrollOffsetY + scaledOriginOffset

            // スリットの描画
            let slitRect = NSRect(
                x: baseline,
                y: yInRuler - 0.5,
                width: bounds.width - baseline,
                height: 1.0
            )

            // 可視範囲内かチェック
            if slitRect.minY >= visibleRect.minY && slitRect.maxY <= visibleRect.maxY {
                caretSlitColor.setFill()
                slitRect.fill()

                // 小さな三角形のインジケータを左側に描画
                let trianglePath = NSBezierPath()
                let triangleSize: CGFloat = 4.0
                let centerY = yInRuler
                let leftX = baseline

                trianglePath.move(to: NSPoint(x: leftX + triangleSize, y: centerY))
                trianglePath.line(to: NSPoint(x: leftX, y: centerY - triangleSize))
                trianglePath.line(to: NSPoint(x: leftX, y: centerY + triangleSize))
                trianglePath.close()
                trianglePath.fill()
            }
        }
    }

    /// 縦ルーラー用のラベル描画（縦書き）
    private func drawVerticalRulerLabel() {
        guard !typeLabel.isEmpty else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        let labelSize = typeLabel.size(withAttributes: attributes)

        // 縦ルーラー: 下端に縦書きで描画
        let visibleRect = self.visibleRect

        // 回転後の描画位置を計算
        // 回転の中心点を設定し、-90度回転させて縦書きにする
        let rotatedWidth = labelSize.height
        let rotatedHeight = labelSize.width

        // 右寄せ、目盛の下の線（ドキュメント側）に接する位置
        let x: CGFloat = bounds.width - rotatedWidth
        let y: CGFloat = visibleRect.maxY - rotatedHeight

        // グラフィックスコンテキストを保存
        NSGraphicsContext.current?.saveGraphicsState()

        // 回転の中心点を設定
        let transform = NSAffineTransform()
        transform.translateX(by: x + rotatedWidth / 2, yBy: y + rotatedHeight / 2)
        transform.rotate(byDegrees: -90)
        transform.translateX(by: -labelSize.width / 2, yBy: -labelSize.height / 2)
        transform.concat()

        // 背景を描画
        let bgRect = NSRect(x: 0, y: 0, width: labelSize.width, height: labelSize.height).insetBy(dx: -2, dy: -1)
        let bgColor = NSColor.controlBackgroundColor.withAlphaComponent(0.9)
        bgColor.setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: 2, yRadius: 2).fill()

        // テキストを描画
        let labelRect = NSRect(x: 0, y: 0, width: labelSize.width, height: labelSize.height)
        typeLabel.draw(in: labelRect, withAttributes: attributes)

        // グラフィックスコンテキストを復元
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    private func drawTypeLabel() {
        guard !typeLabel.isEmpty else { return }

        // グレーの文字でラベルを描画
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        let labelSize = typeLabel.size(withAttributes: attributes)

        // ルーラーの方向に応じて描画位置を決定
        let labelRect: NSRect
        if orientation == .horizontalRuler {
            // 横ルーラー: 可視領域の右端、目盛の下線に接する位置に描画
            let visibleRect = self.visibleRect
            let x = visibleRect.maxX - labelSize.width - 4
            let y = bounds.height - labelSize.height  // 目盛の下線に接する位置（flipped座標系）
            labelRect = NSRect(x: x, y: y, width: labelSize.width, height: labelSize.height)
        } else {
            // 縦ルーラー: 可視領域の下端に描画
            let visibleRect = self.visibleRect
            let x = visibleRect.minX + 2
            let y = visibleRect.maxY - labelSize.height - 4  // 下端（flipped座標系）
            labelRect = NSRect(x: x, y: y, width: labelSize.width, height: labelSize.height)
        }

        // 背景を描画
        let bgRect = labelRect.insetBy(dx: -2, dy: -1)
        let bgColor = NSColor.controlBackgroundColor.withAlphaComponent(0.9)
        bgColor.setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: 2, yRadius: 2).fill()

        typeLabel.draw(in: labelRect, withAttributes: attributes)
    }
}
