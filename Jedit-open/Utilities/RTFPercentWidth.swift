//
//  RTFPercentWidth.swift
//  Jedit-open
//
//  Jedit-open、Jedit Pro、Jedit iOS で同じファイルを使う。変えるときは Jedit-open で変えてから 3 つとも同じにする。
//

import Foundation

/// 割合で指定した表とセルの幅 (`\trwWidth4000\trftsWidth2`、`\clwWidth1500\clftsWidth2`) を正しく読み書きする。
///
/// RTF の決まりでは、割合の幅は 1/50 % 単位 (4000 = 80%)。macOS と iOS の RTF の書き出しはそのとおりに書くが、
/// 読み込みは 1/20 % 単位として読む (4000 = 200%)。そのため、開くと幅が 2.5 倍になり、保存するたびに値が 2.5 倍になる。
/// 読む前に値を 2/5 にして正しい割合で読ませ、書いたあとは読み込んだときの値に戻す (丸めで値がずれないように)。
///
/// コピーとペーストでも同じことが起きる (書き出しが書いたものを読むと 2.5 倍になる)。ペーストボードなどの
/// RTF・RTFD を読むときも、読む前に直す (`corrected(rtf:)`、`corrected(flatRTFD:)`)。戻す必要はない。
enum RTFPercentWidth {

    private static let pattern = try! NSRegularExpression(
        pattern: #"\\(trwWidth|clwWidth)(\d+)(\\(?:trfts|clfts)Width2)(?!\d)"#)

    /// 読む前の RTF: 割合の幅を、読み込みが正しい割合になる値に替える。
    /// 戻り値の辞書は「書き出しが書く値 → 元の値」。保存するときに `restoring` に渡す。
    static func correcting(inRTF data: Data) -> (Data, [Int: Int]) {
        guard let rtf = String(data: data, encoding: .isoLatin1) else { return (data, [:]) }
        var originals: [Int: Int] = [:]
        let result = replacing(in: rtf) { value in
            let corrected = Int((Double(value) * 0.4).rounded())
            // 書き出しは「読んだ割合 × 50」= corrected × 2.5。端数の丸め方によらず戻せるよう両方を覚える。
            let written = Double(corrected) * 2.5
            originals[Int(written.rounded(.down))] = value
            originals[Int(written.rounded(.up))] = value
            return corrected
        }
        guard let result, let corrected = result.data(using: .isoLatin1) else { return (data, [:]) }
        return (corrected, originals)
    }

    /// 書いたあとの RTF: 読み込んだときの値に戻す。覚えていない値 (幅を変えた表など) は書き出しの値のまま。
    static func restoring(inRTF data: Data, originals: [Int: Int]) -> Data {
        guard !originals.isEmpty, let rtf = String(data: data, encoding: .isoLatin1),
              let result = replacing(in: rtf, { originals[$0] ?? $0 }) else { return data }
        return result.data(using: .isoLatin1) ?? data
    }

    /// RTFD のパッケージの中の TXT.rtf を読む前に直す。ほかのファイルはそのまま。
    static func correcting(inRTFD wrapper: FileWrapper) -> (FileWrapper, [Int: Int]) {
        var originals: [Int: Int] = [:]
        let result = rewritingRTF(inRTFD: wrapper) { data in
            let (corrected, found) = correcting(inRTF: data)
            originals = found
            return corrected
        }
        return (result, originals)
    }

    /// 書いた RTFD のパッケージの中の TXT.rtf を、読み込んだときの値に戻す。
    static func restoring(inRTFD wrapper: FileWrapper, originals: [Int: Int]) -> FileWrapper {
        guard !originals.isEmpty else { return wrapper }
        return rewritingRTF(inRTFD: wrapper) { restoring(inRTF: $0, originals: originals) }
    }

    // MARK: - ペーストボードなど (戻さない)

    /// 読む前の RTF を直したもの。ペーストボードや、書き出したものを読み直すときに使う。
    static func corrected(rtf data: Data) -> Data {
        correcting(inRTF: data).0
    }

    /// 読む前の、1 つのデータにまとめた RTFD (ペーストボードの RTFD、com.apple.flat-rtfd) を直したもの。
    static func corrected(flatRTFD data: Data) -> Data {
        guard let wrapper = FileWrapper(serializedRepresentation: data) else { return data }
        let (corrected, originals) = correcting(inRTFD: wrapper)
        guard !originals.isEmpty, let result = corrected.serializedRepresentation else { return data }
        return result
    }

    // MARK: - Private

    /// 割合の幅を書き換える。割合の幅がなければ nil。
    private static func replacing(in rtf: String, _ transform: (Int) -> Int) -> String? {
        let ns = rtf as NSString
        let matches = pattern.matches(in: rtf, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }
        let result = NSMutableString(string: rtf)
        for match in matches.reversed() {
            guard let value = Int(ns.substring(with: match.range(at: 2))) else { continue }
            result.replaceCharacters(in: match.range(at: 2), with: String(transform(value)))
        }
        return result as String
    }

    /// TXT.rtf だけを書き換えた RTFD のパッケージを作る。TXT.rtf がなければ元のまま。
    private static func rewritingRTF(inRTFD wrapper: FileWrapper, _ transform: (Data) -> Data) -> FileWrapper {
        guard wrapper.isDirectory, let children = wrapper.fileWrappers,
              let rtf = children["TXT.rtf"]?.regularFileContents else { return wrapper }
        let rewritten = transform(rtf)
        guard rewritten != rtf else { return wrapper }
        let result = FileWrapper(directoryWithFileWrappers: [:])
        for (name, child) in children {
            if name == "TXT.rtf" {
                result.addRegularFile(withContents: rewritten, preferredFilename: name)
            } else {
                child.preferredFilename = name
                result.addFileWrapper(child)
            }
        }
        return result
    }
}
