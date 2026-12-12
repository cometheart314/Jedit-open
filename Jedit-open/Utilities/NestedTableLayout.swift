//
//  NestedTableLayout.swift
//  Jedit-open
//
//  表のセルの最後が入れ子の表のとき、セルの高さに入れ子の表の下の余白と罫線を含める。
//

import AppKit
import ObjectiveC

/// 表のセルの最後が入れ子の表のとき、セルの高さに入れ子の表の下の余白と罫線を含める。
///
/// AppKit は、セルの中身の範囲 (contentRect) を、セルの中の行の矩形を合わせたものにする。
/// セルの最後が入れ子の表だと、入れ子の表の最後の行のセルの下の余白・罫線がこの範囲に入らないので、
/// 外のセルの下端が入れ子の表の下端より上になり、外のセルの罫線と次の段落が入れ子の表に重なる。
///
/// NSTextTableBlock の `boundsRect(forContentRect:in:textContainer:characterRange:)` を差し替え、
/// 中身の範囲に入れ子の表の範囲 (すでに並べ終えて、レイアウトマネージャが持っている) を含めてから元の処理に渡す。
/// 行の高さと次の段落の位置は、AppKit がこの値から決める。入れ子の表のないセルでは何もしない。
/// Jedit iOS は TextKit の別の不具合 (表の下の余白を空けない) を `TableBottomLayout` で直している。
enum NestedTableLayout {

    /// 起動時に 1 度だけ呼ぶ。
    static func install() {
        _ = installation
    }

    private static let installation: Void = {
        let original = #selector(NSTextTableBlock.boundsRect(forContentRect:in:textContainer:characterRange:))
        let replacement = #selector(NSTextTableBlock.jedit_boundsRect(forContentRect:in:textContainer:characterRange:))
        // NSTextTableBlock が自分の実装を持つときだけ入れ替える (NSTextBlock の実装を入れ替えないため)。
        guard let originalMethod = class_getInstanceMethod(NSTextTableBlock.self, original),
              let replacementMethod = class_getInstanceMethod(NSTextTableBlock.self, replacement),
              let blockMethod = class_getInstanceMethod(NSTextBlock.self, original),
              method_getImplementation(originalMethod) != method_getImplementation(blockMethod) else { return }
        method_exchangeImplementations(originalMethod, replacementMethod)
    }()

    /// セルの中の入れ子の表 (セルのすぐ内側の深さ) の範囲を合わせたもの。なければ nil。
    fileprivate static func nestedTablesRect(in cell: NSTextTableBlock, characterRange: NSRange,
                                             textContainer: NSTextContainer) -> NSRect? {
        guard characterRange.length > 0,
              let layoutManager = textContainer.layoutManager,
              let textStorage = layoutManager.textStorage,
              NSMaxRange(characterRange) <= textStorage.length else { return nil }
        var result: NSRect?
        var seen = Set<ObjectIdentifier>()
        textStorage.enumerateAttribute(.paragraphStyle, in: characterRange, options: []) { value, range, _ in
            guard let blocks = (value as? NSParagraphStyle)?.textBlocks,
                  let index = blocks.firstIndex(where: { $0 === cell }), index + 1 < blocks.count,
                  let table = (blocks[index + 1] as? NSTextTableBlock)?.table,
                  seen.insert(ObjectIdentifier(table)).inserted else { return }
            let tableRange = textStorage.range(of: table, at: range.location)
            let glyphs = layoutManager.glyphRange(forCharacterRange: tableRange, actualCharacterRange: nil)
            let bounds = layoutManager.boundsRect(for: table, glyphRange: glyphs)
            guard bounds.height > 0 else { return }
            result = result.map { $0.union(bounds) } ?? bounds
        }
        return result
    }
}

extension NSTextTableBlock {
    /// 差し替えたあとの boundsRect(forContentRect:in:textContainer:characterRange:)。
    /// method_exchangeImplementations のあとは、jedit_boundsRect の呼び出しが元の実装を呼ぶ。
    @objc fileprivate func jedit_boundsRect(forContentRect contentRect: NSRect, in rect: NSRect,
                                            textContainer: NSTextContainer, characterRange: NSRange) -> NSRect {
        var content = contentRect
        // 縦書きでは表を扱わない (横書きの行の上下だけを直す)。
        if textContainer.layoutOrientation == .horizontal,
           let nested = NestedTableLayout.nestedTablesRect(in: self, characterRange: characterRange,
                                                           textContainer: textContainer) {
            let top = min(content.minY, nested.minY)
            let bottom = max(content.maxY, nested.maxY)
            content.origin.y = top
            content.size.height = bottom - top
        }
        return jedit_boundsRect(forContentRect: content, in: rect, textContainer: textContainer,
                                characterRange: characterRange)
    }
}
