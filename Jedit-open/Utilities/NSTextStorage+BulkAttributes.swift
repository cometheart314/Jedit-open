//
//  NSTextStorage+BulkAttributes.swift
//  Jedit-open
//
//  広い範囲 (書類全体など) へ属性を一括で加える/取り除くためのヘルパー。
//

import Cocoa

extension NSMutableAttributedString {

    /// 範囲内の全ランに属性を加える (`addAttributes(_:range:)` と同じ結果)。
    ///
    /// 標準の `addAttributes` / `addAttribute` はランごとに `setAttributes` して
    /// 隣のランと結合するため、フォント代替で細かく分かれた本文 (5MB の TSV で
    /// 数十万ラン) にフォントを当て直すと O(ラン数²) になり、アプリが固まる。
    /// ここでは結果が同じになる隣接ランを先にまとめ、まとまりごとに 1 回だけ
    /// `setAttributes` する。後ろから適用するので、ラン配列の詰め直しも
    /// 適用済みの (少ない) まとまりの分しか発生しない。
    /// beginEditing/endEditing で囲むので、NSTextStorage では処理 (フォント代替・
    /// レイアウト無効化) も最後に 1 回だけ走る。
    func jeditAddAttributes(_ attributes: [NSAttributedString.Key: Any], range: NSRange) {
        jeditRewriteAttributes(in: range, keys: Array(attributes.keys), transform: { attrs in
            attrs.merge(attributes) { _, new in new }
        }, standard: { storage, range in
            storage.addAttributes(attributes, range: range)
        })
    }

    /// 範囲全体の `key` を `value` にする。すでに範囲全体がその値なら何もしない。
    ///
    /// 同じ値を当て直しても NSTextStorage は全文を編集扱いにし、フォント代替
    /// (fixAttributes) とレイアウト無効化を全文に走らせる (7 万行の TSV で 1 回
    /// 数百ミリ秒)。書類を開くまでに文字色・段落スタイルは何度も同じ値で
    /// 設定されるので、変わらないときは触らない。
    func jeditSetAttributeIfNeeded(_ key: NSAttributedString.Key, value: Any, range: NSRange) {
        let range = NSIntersectionRange(range, NSRange(location: 0, length: length))
        guard range.length > 0 else { return }
        var effective = NSRange()
        if let current = attribute(key, at: range.location, longestEffectiveRange: &effective, in: range) as? NSObject,
           NSMaxRange(effective) >= NSMaxRange(range),
           current.isEqual(value) {
            return
        }
        jeditAddAttributes([key: value], range: range)
    }

    /// 範囲内の全ランから属性を取り除く (`removeAttribute(_:range:)` と同じ結果)。
    /// 理由は `jeditAddAttributes` と同じ。
    func jeditRemoveAttribute(_ key: NSAttributedString.Key, range: NSRange) {
        jeditRewriteAttributes(in: range, keys: [key], transform: { attrs in
            attrs.removeValue(forKey: key)
        }, standard: { storage, range in
            storage.removeAttribute(key, range: range)
        })
    }

    /// 範囲内の各ランの属性を `transform` で書き換え、結果が等しい隣接ランを
    /// まとめて `setAttributes` する。
    /// 書き換えるキーの値が範囲内で一定なら、ランが結合することはない
    /// (例: フォントの違うランに色を足す)。その場合は標準の処理の方が速いので
    /// `standard` で適用する。まとまりが 1 つもできなかった場合も同じ。
    private func jeditRewriteAttributes(
        in range: NSRange,
        keys: [NSAttributedString.Key],
        transform: (inout [NSAttributedString.Key: Any]) -> Void,
        standard: (NSMutableAttributedString, NSRange) -> Void
    ) {
        let range = NSIntersectionRange(range, NSRange(location: 0, length: length))
        guard range.length > 0 else { return }

        let keysVary = keys.contains { key in
            var effective = NSRange()
            _ = attribute(key, at: range.location, longestEffectiveRange: &effective, in: range)
            return NSMaxRange(effective) < NSMaxRange(range)
        }
        guard keysVary else {
            beginEditing()
            standard(self, range)
            endEditing()
            return
        }

        var segments: [(range: NSRange, attrs: NSDictionary)] = []
        var runCount = 0
        enumerateAttributes(in: range, options: []) { runAttrs, runRange, _ in
            runCount += 1
            var attrs = runAttrs
            transform(&attrs)
            let dict = attrs as NSDictionary
            if let last = segments.last,
               NSMaxRange(last.range) == runRange.location,
               last.attrs.isEqual(dict) {
                segments[segments.count - 1].range.length += runRange.length
            } else {
                segments.append((runRange, dict))
            }
        }

        beginEditing()
        if segments.count == runCount {
            standard(self, range)
        } else {
            for segment in segments.reversed() {
                setAttributes(segment.attrs as? [NSAttributedString.Key: Any], range: segment.range)
            }
        }
        endEditing()
    }
}

extension NSTextView {

    /// プレーンテキスト書類の `font = ` / `textColor = ` の代わり。
    /// 本文全体と typingAttributes に同じ属性を設定する。
    ///
    /// 標準の setter は素の addAttribute で全文に当てるため、フォント代替で
    /// 細かく分かれた本文では O(ラン数²) になる (7 万行の TSV でフォント 1 回
    /// 約 3 秒)。また同じ値でも毎回全文の fixAttributes が走る。
    func jeditSetWholeTextAttribute(_ key: NSAttributedString.Key, value: Any) {
        if let storage = textStorage {
            storage.jeditSetAttributeIfNeeded(key, value: value,
                                              range: NSRange(location: 0, length: storage.length))
        }
        var attrs = typingAttributes
        attrs[key] = value
        typingAttributes = attrs
    }

    /// 複数の範囲をまとめて置換する (「すべて置換」用)。Undo 対応。
    ///
    /// 一致ごとに shouldChangeText → replaceCharacters → didChangeText を繰り返すと、
    /// 一致の数だけ処理 (フォント代替・レイアウト無効化・変更通知・プレーンテキストの
    /// 段落スタイル統一など) が走る。ここでは NSTextFinder と同じく、変更の可否確認・
    /// Undo 登録を 1 回で行い、置換は beginEditing/endEditing の中でまとめて行う。
    /// 置換文字列には各範囲の先頭の文字の属性を引き継ぐ。
    /// - Parameters:
    ///   - ranges: 置換する範囲。昇順で重なりがないこと。
    ///   - replacements: 各範囲の置換文字列 (`ranges` と同じ数)。
    /// - Returns: 置換したら true。変更が許可されなかったら false。
    @discardableResult
    func jeditReplaceAll(ranges: [NSRange], with replacements: [String]) -> Bool {
        guard let storage = textStorage,
              !ranges.isEmpty,
              ranges.count == replacements.count else { return false }
        guard shouldChangeText(inRanges: ranges.map { NSValue(range: $0) },
                               replacementStrings: replacements) else { return false }

        storage.beginEditing()
        for (range, replacement) in zip(ranges, replacements).reversed() {
            let attrs: [NSAttributedString.Key: Any] = storage.length > 0
                ? (storage as NSAttributedString).attributes(
                    at: min(range.location, storage.length - 1), effectiveRange: nil)
                : typingAttributes
            storage.replaceCharacters(
                in: range, with: NSAttributedString(string: replacement, attributes: attrs))
        }
        storage.endEditing()
        didChangeText()
        return true
    }
}
