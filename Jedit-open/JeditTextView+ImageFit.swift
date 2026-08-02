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

    /// 画像の縮小先となる上限サイズ。
    /// - `alongLine`: 行方向 (横書きなら幅、縦書きなら高さ)
    /// - `acrossLine`: 行と直交する方向 (横書きなら高さ、縦書きなら幅)。
    ///   ページ表示ではページの反対側の辺、連続表示では無制限。
    ///
    /// 直交方向の制限が必要なのは、行方向だけを見て縮小すると、縦長の画像を縦書き
    /// 書類に貼ったときに「高さは収まるが幅がページからはみ出す」状態になり得るため。
    /// はみ出した画像は行に収まらず、レイアウトが破綻する (次のページへ送られたり、
    /// 確保された領域と描画位置がずれたりする)。
    ///
    /// 判定できない場合は nil を返し、その場合は縮小を行わない。
    private var insertedImageSizeLimits: (alongLine: CGFloat, acrossLine: CGFloat)? {
        guard let textContainer = textContainer else { return nil }

        // 縦書きでは containerSize.width が行の長さ (画面上の高さ方向) を表す。
        // 横書き・縦書きのどちらも containerSize は (行方向, 直交方向) の順。
        var lineLength = textContainer.containerSize.width

        // 行折り返しなしの表示ではコンテナ幅が事実上無限大になっているため、
        // 代わりに表示中の領域の大きさを使う。
        if !Self.isFiniteLength(lineLength) {
            guard let clipView = enclosingScrollView?.contentView else { return nil }
            let magnification = enclosingScrollView?.magnification ?? 1.0
            let visibleLength = (layoutOrientation == .vertical)
                ? clipView.frame.height
                : clipView.frame.width
            lineLength = visibleLength / max(magnification, 0.01)
        }

        // lineFragmentPadding は行方向にのみ効く
        let usableLength = lineLength - textContainer.lineFragmentPadding * 2
        guard usableLength > 0 else { return nil }

        // 連続表示では直交方向は無制限 (いくらでも下／左に伸びる)
        let crossLength = textContainer.containerSize.height
        let crossLimit = Self.isFiniteLength(crossLength)
            ? crossLength * Self.insertedImageFitRatio
            : CGFloat.greatestFiniteMagnitude

        return (usableLength * Self.insertedImageFitRatio, crossLimit)
    }

    /// 実質的に無限大 (折り返しなし・連続表示) でない長さかどうか
    private static func isFiniteLength(_ length: CGFloat) -> Bool {
        return length.isFinite && length > 0 && length < 100_000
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
              let limits = insertedImageSizeLimits else { return }

        let isVertical = (layoutOrientation == .vertical)
        var replacements: [(range: NSRange, image: NSImage, fileWrapper: FileWrapper?, size: NSSize)] = []

        textStorage.enumerateAttribute(.attachment,
                                       in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  !existingIdentities.contains(ObjectIdentifier(attachment)),
                  let image = Self.image(for: attachment) else { return }

            let currentSize = Self.displaySize(of: attachment, image: image)
            guard currentSize.width > 0, currentSize.height > 0 else { return }

            // 縦書きでは画面の高さ方向、横書きでは幅方向が行の長さにあたる
            let alongLineExtent = isVertical ? currentSize.height : currentSize.width
            let acrossLineExtent = isVertical ? currentSize.width : currentSize.height

            // 行方向・直交方向の両方に収まる倍率を選ぶ。収まっている画像は拡大しない
            // (縮小のみ)。
            let scale = min(limits.alongLine / alongLineExtent,
                            limits.acrossLine / acrossLineExtent)
            guard scale < 1.0 else { return }

            let fittedSize = NSSize(width: (currentSize.width * scale).rounded(),
                                    height: (currentSize.height * scale).rounded())
            guard fittedSize.width > 0, fittedSize.height > 0 else { return }

            replacements.append((range: range,
                                 image: image,
                                 fileWrapper: attachment.fileWrapper,
                                 size: fittedSize))
        }

        guard !replacements.isEmpty else { return }

        // アタッチメントごと差し替える。
        //
        // セルの displaySize を書き換えるだけでは NSLayoutManager が保持している
        // グリフの寸法が更新されず、確保される領域が縮小前のサイズのまま残る
        // (画像が大きな余白の左に寄って描画される)。invalidateLayout では
        // グリフの寸法までは作り直されないため、文字ごと置き換えて作り直す
        // (画像リサイズパネルの適用処理と同じ方式)。
        //
        // 挿入直後の画像だけが対象で、ペースト/ドロップ全体は 1 つの Undo 操作の
        // ままになる (この置き換え自体は Undo に登録しない)。
        textStorage.beginEditing()
        // 位置ずれを避けるため後ろから置き換える
        for item in replacements.sorted(by: { $0.range.location > $1.range.location }) {
            let newAttachment = NSTextAttachment()
            newAttachment.fileWrapper = item.fileWrapper
            newAttachment.bounds = CGRect(origin: .zero, size: item.size)
            newAttachment.attachmentCell = ResizableImageAttachmentCell(image: item.image,
                                                                        displaySize: item.size)
            // 元の属性 (段落スタイル等) を保持してアタッチメントだけ差し替える
            var attributes = textStorage.attributes(at: item.range.location, effectiveRange: nil)
            attributes[.attachment] = newAttachment
            textStorage.replaceCharacters(in: item.range,
                                          with: NSAttributedString(string: "\u{FFFC}",
                                                                   attributes: attributes))
        }
        textStorage.endEditing()

        for layoutManager in textStorage.layoutManagers {
            let fullRange = NSRange(location: 0, length: textStorage.length)
            layoutManager.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
            layoutManager.ensureLayout(forCharacterRange: fullRange)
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
