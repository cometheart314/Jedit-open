//
//  JeditTextView+ImageFit.swift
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

// MARK: - 挿入した画像を書類の幅に合わせる
//
// ペースト・ドロップ・添付で挿入された画像が書類からはみ出さないように、行の長さの
// 95% に収まるサイズへ縮小する。縮小のみで、元から収まっている画像は拡大しない
// (小さな画像を引き伸ばすと粗くなるため)。
//
// 対象は「今回挿入されたアタッチメント」だけ。挿入前のアタッチメント一覧を
// snapshotImageAttachmentIdentities() で控えておき、挿入後に差分だけを縮小する。
// super.paste / super.performDragOperation のように AppKit 側がアタッチメントを
// 挿入する経路でも、挿入位置を知らずに対象を特定できる。

extension JeditTextView {

    /// 挿入した画像を収める割合 (行の長さに対する比率)
    static let insertedImageFitRatio: CGFloat = 0.95

    /// 画像の縮小先となる上限サイズ (横書きなら幅、縦書きなら高さ)。
    /// 判定できない場合は nil を返し、その場合は縮小を行わない。
    private var insertedImageSizeLimit: CGFloat? {
        guard let textContainer = textContainer else { return nil }

        // 縦書きでは containerSize.width が行の長さ (画面上の高さ方向) を表す。
        // 横書き・縦書きのどちらも「行の長さ」がそのまま書類の幅／高さにあたる。
        var lineLength = textContainer.containerSize.width

        // 行折り返しなしの表示ではコンテナ幅が事実上無限大になっているため、
        // 代わりに表示中の領域の大きさを使う。
        if !lineLength.isFinite || lineLength > 100_000 {
            guard let clipView = enclosingScrollView?.contentView else { return nil }
            let magnification = enclosingScrollView?.magnification ?? 1.0
            let visibleLength = (layoutOrientation == .vertical)
                ? clipView.frame.height
                : clipView.frame.width
            lineLength = visibleLength / max(magnification, 0.01)
        }

        let usableLength = lineLength - textContainer.lineFragmentPadding * 2
        guard usableLength > 0 else { return nil }
        return usableLength * Self.insertedImageFitRatio
    }

    /// 現在の書類にあるアタッチメントの一覧を控える (挿入前に呼ぶ)
    func snapshotImageAttachmentIdentities() -> Set<ObjectIdentifier> {
        guard let textStorage = textStorage, textStorage.length > 0 else { return [] }
        var identities: Set<ObjectIdentifier> = []
        textStorage.enumerateAttribute(.attachment,
                                       in: NSRange(location: 0, length: textStorage.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment {
                identities.insert(ObjectIdentifier(attachment))
            }
        }
        return identities
    }

    /// 控えた一覧に無いアタッチメント (= 今回挿入された画像) を書類に収まるサイズへ縮小する
    func fitInsertedImageAttachments(excluding existingIdentities: Set<ObjectIdentifier>) {
        guard !isPlainText,
              let textStorage = textStorage,
              textStorage.length > 0,
              let sizeLimit = insertedImageSizeLimit else { return }

        let isVertical = (layoutOrientation == .vertical)
        var resizedRanges: [NSRange] = []

        textStorage.enumerateAttribute(.attachment,
                                       in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  !existingIdentities.contains(ObjectIdentifier(attachment)),
                  let image = Self.image(for: attachment) else { return }

            let currentSize = Self.displaySize(of: attachment, image: image)
            guard currentSize.width > 0, currentSize.height > 0 else { return }

            // 縦書きでは画面の高さ方向、横書きでは幅方向が行の長さで制限される
            let constrainedExtent = isVertical ? currentSize.height : currentSize.width
            // 収まっている画像は拡大しない (縮小のみ)
            guard constrainedExtent > sizeLimit else { return }

            let scale = sizeLimit / constrainedExtent
            let fittedSize = NSSize(width: (currentSize.width * scale).rounded(),
                                    height: (currentSize.height * scale).rounded())
            guard fittedSize.width > 0, fittedSize.height > 0 else { return }

            // 挿入直後のアタッチメントなので、テキストを編集せずその場で差し替える
            // (ペースト全体が 1 つの Undo 操作のままになる)。
            attachment.bounds = CGRect(origin: .zero, size: fittedSize)
            if let cell = attachment.attachmentCell as? ResizableImageAttachmentCell {
                cell.displaySize = fittedSize
            } else {
                // AppKit 既定のセルは cellSize() が画像の原寸を返すため差し替える
                // (グレー枠の描画も防げる)
                attachment.attachmentCell = ResizableImageAttachmentCell(image: image,
                                                                         displaySize: fittedSize)
            }
            resizedRanges.append(range)
        }

        guard !resizedRanges.isEmpty else { return }

        // セルの大きさが変わったことをレイアウトに反映させる
        for layoutManager in textStorage.layoutManagers {
            for range in resizedRanges {
                layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            }
        }
        needsDisplay = true
    }

    /// 挿入処理を実行し、挿入された画像を書類に収まるサイズへ縮小する
    func fittingInsertedImages(_ body: () -> Void) {
        let existing = snapshotImageAttachmentIdentities()
        body()
        fitInsertedImageAttachments(excluding: existing)
    }

    // MARK: - Helpers

    /// アタッチメントの画像を取得する
    private static func image(for attachment: NSTextAttachment) -> NSImage? {
        if let cell = attachment.attachmentCell as? NSTextAttachmentCell, let image = cell.image {
            return image
        }
        // シンボリックリンク型 FileWrapper では regularFileContents が例外を投げるため
        // isRegularFile を確認してから読む
        if let fileWrapper = attachment.fileWrapper,
           fileWrapper.isRegularFile,
           let data = fileWrapper.regularFileContents {
            return NSImage(data: data)
        }
        return nil
    }

    /// アタッチメントの現在の表示サイズを求める
    private static func displaySize(of attachment: NSTextAttachment, image: NSImage) -> NSSize {
        if let cell = attachment.attachmentCell as? ResizableImageAttachmentCell,
           cell.displaySize.width > 0, cell.displaySize.height > 0 {
            return cell.displaySize
        }
        if attachment.bounds.size.width > 0, attachment.bounds.size.height > 0 {
            return attachment.bounds.size
        }
        return image.size
    }
}
